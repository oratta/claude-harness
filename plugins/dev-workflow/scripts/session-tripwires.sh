#!/usr/bin/env bash
# SessionStart hook: 昇格トリップワイヤーの常駐ルール + Fable 残量モード（自動導出）を
# セッション文脈に注入する。メモリ索引が閾値を超えていれば memory-tripwire.sh の 1 行を先頭に足す。
# 本文の single source of truth は templates/escalation-tripwires.md（複製を持たない）。
# 中で失敗したとき（references/hook-failure.md）: テンプレートの欠損・節の抽出の失敗は、終了コード 1 と stderr の 1 行
# （セッション開始は止まらない）。文脈を出せるときの失敗（usage_view.py を読めない等）は同じ JSON の systemMessage。
# 画面に知らせを出せないサブエージェントの中だけで働く hook の部品（git-guard-scratchpad.py・
# token_thresholds.py とその表）も、ここで確かめて知らせる。
# python3 が無いことは team-mode-warning.sh が知らせるので、ここでは黙って抜ける。
#
# TRIPWIRES_SCOPE=subagent-budget（subagent-start-context.sh が使う）のときは、残量モードの
# ブロック（「## Fable 残量モード（自動導出）」から共有枠モードの効果の行まで）だけを JSON でなく
# 本文テキストで出す。この範囲では usage-probe・メモリ索引の検知・トリップワイヤー節の抽出を
# 行わず、親向けの「W を再開する前に測る」行も出さない。テンプレートが無くても出す。
# DEVELOP_ROLE が空でない通常呼び出しも同じ本文だけを SessionStart JSON に包む。
# それ以外の通常呼び出しは {"hookSpecificOutput": {"hookEventName": "SessionStart",
# "additionalContext": <本文>}} の JSON を出す（トップレベルに additionalContext を置かない。#1673）。
#
# 残量モードの式（明示 env の優先・閾値の比較）は usage_view.py の budget_mode_details の 1 か所に
# あり、ここでは結果を表示するだけで写しを持たない。usage_view.py は CLAUDE_PLUGIN_ROOT ではなく
# このスクリプト自身のディレクトリから読む（空の CLAUDE_PLUGIN_ROOT でも明示 env が効き、
# カレントディレクトリも指さない。#847）。読み込めなければ明示 env も読まず conserve / ok を出す。
set -uo pipefail

SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" 2>/dev/null && pwd)" || SELF_DIR=""

ROOT="${CLAUDE_PLUGIN_ROOT:-}"
TEMPLATE="${ROOT:+${ROOT}/templates/escalation-tripwires.md}"
SCOPE="${TRIPWIRES_SCOPE:-}"
FORMAT="json"
if [ "$SCOPE" = "subagent-budget" ]; then
  FORMAT="text"
elif [ -n "${DEVELOP_ROLE:-}" ]; then
  SCOPE="subagent-budget"
else
  SCOPE="session"
fi

SNAPSHOT="${USAGE_SNAPSHOT:-$HOME/.claude/.usage-snapshot}"
MEMORY_NOTICE=""

command -v python3 >/dev/null 2>&1 || exit 0

if [ "$SCOPE" = "session" ]; then
  # CLAUDE_PLUGIN_ROOT が空のときは、テンプレートが無いときと同じく何も出さない。空のまま進むと
  # "${ROOT}/templates/…" と "${ROOT}/scripts/…" がファイルシステムのルート直下を指す（#847）。
  [ -n "$ROOT" ] || exit 0
  if [ ! -f "$TEMPLATE" ]; then
    echo "[dev-workflow session-tripwires] 効いていない: 昇格の規則と残量モードの差し込み（${TEMPLATE} が無い）" >&2
    exit 1
  fi

  # usage-probe を best-effort 実行（失敗しても snapshot は壊れず、導出は conserve 既定に倒れる）。
  PROBE="${ROOT}/scripts/usage-probe.sh"
  [ -x "$PROBE" ] && "$PROBE" >/dev/null 2>&1 || true

  # メモリ索引の検知（閾値超のときだけ 1 行。失敗しても無出力で先へ進む）。
  MEMORY_NOTICE="$("${ROOT}/scripts/memory-tripwire.sh" 2>/dev/null)" || MEMORY_NOTICE=""
fi

# 導出は active スロットの実効値（セッション記録と snapshot を突き合わせた値）から行う。
# 実効値の規則（正本: openspec/specs/usage-session-records）も残量モードの式も usage_view.py にある。
TEMPLATE="$TEMPLATE" SNAPSHOT="$SNAPSHOT" MEMORY_NOTICE="$MEMORY_NOTICE" SCOPE="$SCOPE" FORMAT="$FORMAT" \
  USAGE_VIEW_DIR="$SELF_DIR" python3 -I <<'PY'
import json, os, re, sys, time

SCOPE = os.environ.get("SCOPE", "session")

failures = []  # 効いていないもの。出力の JSON の systemMessage で知らせる


def failed(what, cause):
    if isinstance(cause, BaseException):
        cause = f"{type(cause).__name__}: {cause}"
    failures.append(f"{what}（{' '.join(str(cause).split())}）")


def failure_notice():
    return "[dev-workflow session-tripwires] 効いていない: " + "／".join(failures)


def unexpected(kind, error, tb):
    failed("昇格の規則と残量モードの差し込みが途中で落ちた", error)
    print(failure_notice(), file=sys.stderr)


sys.excepthook = unexpected


def emit(context):
    # Claude Code が SessionStart の文脈に足すのは hookSpecificOutput の形だけ（トップレベルの
    # additionalContext は hook の記録に残るだけで文脈に入らない。#1673）
    out = {"hookSpecificOutput": {"hookEventName": "SessionStart", "additionalContext": context}}
    if failures:
        out["systemMessage"] = failure_notice()
    print(json.dumps(out, ensure_ascii=False))

# --- トリップワイヤー節の抽出（single source of truth） ---
tripwire = ""
if SCOPE == "session":
    try:
        text = open(os.environ["TEMPLATE"], encoding="utf-8").read()
        m = re.search(r"^## 昇格トリップワイヤー.*", text, flags=re.S | re.M)
        tripwire = m.group(0).strip() if m else ""
        cause = "「## 昇格トリップワイヤー」の節が無い"
    except Exception as e:
        cause = e
    if not tripwire:
        failed("昇格の規則と残量モードの差し込み", cause)
        print(failure_notice(), file=sys.stderr)
        raise SystemExit(1)

now = os.environ.get("USAGE_PROBE_NOW")
now = int(now) if (now and now.lstrip("-").isdigit()) else int(time.time())

# --- active スロットの実効値と残量モード（式は usage_view.budget_mode_details の 1 か所） ---
UNREADABLE = "既定（usage_view.py を読めない）"
slot = {}
try:
    if not os.environ["USAGE_VIEW_DIR"]:
        # 自分の場所が求まらない。空文字列を検索パスに入れるとカレントディレクトリを指すので読まない（#847）
        raise RuntimeError("no script dir")
    sys.path.insert(0, os.environ["USAGE_VIEW_DIR"])
    import usage_view
    details = usage_view.budget_mode_details  # 読めなければ明示 env も読まない（優先の判定も式の一部）
    elapsed_of = usage_view.elapsed_pct
except Exception as e:
    usage_view = None
    failed("残量モードの導出（既定値の conserve / ok を使う）", e)
try:
    if usage_view is None:
        raise RuntimeError("usage_view.py unavailable")
    view = usage_view.build_view(snapshot_path=os.environ["SNAPSHOT"], now=now)
    slot = view["accounts"].get(view["active"]) or {}
except Exception as e:
    slot = {}
    if usage_view is not None:
        failed("残量モードの導出に使う使用量の読み取り", e)

DEFAULTS = {"fable": {"mode": "conserve", "shown": "conserve", "source": UNREADABLE},
            "shared": {"mode": "ok", "shown": "ok", "source": UNREADABLE}}
try:
    if usage_view is None:
        raise RuntimeError("usage_view.py unavailable")
    modes = details(slot, now)
except Exception as e:
    if usage_view is not None:
        failed("残量モードの導出（既定値の conserve / ok を使う）", e)
    modes, slot = DEFAULTS, {}
    elapsed_of = lambda resets_epoch, now: None

# --- サブエージェントの中だけで働く hook の部品（そこで失敗しても主の画面に出ないので、ここで確かめる） ---
if os.environ["FORMAT"] == "json":
    try:
        if not os.environ["USAGE_VIEW_DIR"]:
            raise RuntimeError("no script dir")
        path = os.path.join(os.environ["USAGE_VIEW_DIR"], "git-guard-scratchpad.py")
        with open(path, encoding="utf-8") as fh:
            src = fh.read()
        part = {"__name__": "git_guard_scratchpad"}
        exec(compile(src, path, "exec"), part)
        # 2 つの hook の load_common() が要求する関数の和集合。1 つでも欠けると、その hook は部品を使わない
        lacking = [name for name in ("key_of", "check", "check_rm", "is_rm_command", "append_log", "check_base",
                                     "write_json_atomic", "write_text_atomic", "read_json_nofollow", "read_int_nofollow")
                   if not callable(part.get(name))]
        if lacking:
            raise RuntimeError("git-guard-scratchpad.py に関数が無い: " + "、".join(lacking))
    except Exception as e:
        failed("サブエージェントの操作の許可の判定（git-destructive-guard・rm-permission-guard）", e)
    if os.environ.get("DEV_WORKFLOW_CONTEXT_TRIPWIRE") != "off":
        try:
            if not os.environ["USAGE_VIEW_DIR"]:
                raise RuntimeError("no script dir")
            import token_thresholds
            # 確かめるのは部品だけ。しきい値の環境変数の不正は context-tripwire.sh が動いたときに知らせる
            resolve = token_thresholds.resolve_thresholds
            resolve(None, {})  # 表が無い・壊れているときは、ここで理由つきの例外になる
            with open(token_thresholds.TABLE_PATH, encoding="utf-8") as fh:
                rows = [None, *json.load(fh)["models"]]
            # 共通処理は CLI のために 0 を許すが、context-tripwire.sh は両方の上限に正の整数を求める
            for row in rows:
                limits = resolve(row, {})["thresholds"]
                for metric in ("context_cap", "context_hard_cap"):
                    value = limits[metric]["value"]
                    if isinstance(value, bool) or not isinstance(value, int) or value <= 0:
                        raise ValueError(f"表の {row or 'fallback'} の {metric} が正の整数でない: {value!r}")
        except Exception as e:
            failed("サブエージェントのコンテキストの上限の判定（context-tripwire）", e)

pct = slot.get("fable_weekly_pct")
all_pct = slot.get("weekly_all_pct")
# 表示だけに使う（Fable の週経過は Fable の窓のリセット時刻から求める）
try:
    elapsed_pct = elapsed_of(slot.get("fable_resets_epoch"), now)
except Exception:
    elapsed_pct = None

mode, source = modes["fable"]["shown"], modes["fable"]["source"]
shared, shared_source = modes["shared"]["shown"], modes["shared"]["source"]

# 効果の文は decision-criteria.md の残量モードと共有枠モードの優先順位の表と、model-tier-resolution の
# 「残量モードを格に適用する」の格の語（最安・中位・上位・最上位）に合わせ、Claude のモデル名を添える。
EFFECT = {
    "abundant": "どの役割の既定も上げない（Fable が使われる経路は決める役 担当種別: dev-workflow:decider だけ）。余った Fable 枠は人間の対話と verify に回す。",
    "conserve": "役割表の既定どおり（W=sonnet、R1=opus、G=sonnet）。Fable は決める役（担当種別: dev-workflow:decider）だけで、事前分類（マージ権限・層間契約・課金/法務）に当たる読んで判断する役（R1 / G が要求するレビュアー）に使う。実行役 W はどの事前分類でも opus 止まり。",
    "reserve":  "conserve に加え、自動実行（unmanned/cron/loop）では Fable をどの役でも使わず、上限は上位（opus）。interactive は conserve と同一。",
    "exhausted":"Fable 週次枠を実質使い切った。interactive/unmanned を問わず Fable を一切使わず、上限は上位（opus）。rate-limit 実エラーは reactive に opus へ降格。",
}
effect = EFFECT.get(mode, "未知のモード指定。conserve 相当（安全側）で扱う。")

SHARED_EFFECT = {
    "ok":        "制約なし。役割の既定は decision-criteria の役割表どおり（W=sonnet、R1=opus、G=sonnet）。",
    "throttled": "全モデル枠の消費が週の経過ペースより速い。上げていない役（W / R1 / G と G が要求するレビュアー）の既定を中位（sonnet）に落とし、上限は上位（opus）。abundant の押し上げは無効。最安の役（explore と summarize）はそのまま（haiku）。",
    "depleted":  "全モデル枠を実質使い切った。最安の役（explore と summarize）はそのまま（haiku）、それ以外の役は中位（sonnet）が上限・昇格なし。事前分類に当たっても上位・最上位（opus / fable）を使わない。",
}
shared_effect = SHARED_EFFECT.get(shared, "未知のモード指定。throttled 相当（安全側）で扱う。")

lines = ["## Fable 残量モード（自動導出）",
         f"- 現在の FABLE_BUDGET_MODE: {mode}（{source}）"]
if pct is not None:
    rem = round(100 - pct)
    ep = f"{round(elapsed_pct)}" if elapsed_pct is not None else "不明"
    lines.append(f"- Fable 週次: 使用 {round(pct)}% / 残 {rem}%（週経過 {ep}%）")
else:
    lines.append("- Fable 週次: usage データなし（snapshot 未取得）→ conserve 既定")
lines.append(f"- {mode} の効果: {effect}")
lines.append(f"- 共有枠モード SHARED_BUDGET_MODE: {shared}（{shared_source}）")
if all_pct is not None:
    lines.append(f"- 全モデル週次: 使用 {round(all_pct)}% / 残 {round(100 - all_pct)}%")
lines.append(f"- {shared} の効果: {shared_effect}")
if SCOPE == "subagent-budget":
    # サブエージェント向け: 残量ブロックだけを本文テキストで出す（包む JSON は呼び出し側が作る）
    body = "\n".join(lines)
    if os.environ["FORMAT"] == "text":
        print(body)
    else:
        emit(body)
    raise SystemExit(0)
lines.append("- サブエージェントのコンテキスト上限: W を op:role-resume で再開する前に "
             "op:context-refresh の本体別対応で測る（欠測時は再開しない）"
             f"（上限 {os.environ.get('DEV_WORKFLOW_CONTEXT_CAP', '150000')} tokens。exit 2 が上限超）。"
             "上限超のあとの扱い（送ってよい／送ってはならない op:role-resume・手渡しを行ってよい条件・"
             "return の 1 行目の宣言・前任が動作中のまま交代させる手順）の正本は "
             "`<plugin>/skills/develop/references/decision-criteria.md`"
             "「コンテキスト上限（サブエージェントの手渡し）」。"
             "**正本を読むまで手渡さない**（条件をここに再掲しないのは、同じ規則の言い換えが"
             "複数の面に散らばっていたことが書き換え漏れの原因だったため）")
budget = "\n".join(lines)

notice = (os.environ.get("MEMORY_NOTICE") or "").strip()
head = notice + "\n\n" if notice else ""

emit(head + budget + "\n\n" + tripwire)
PY

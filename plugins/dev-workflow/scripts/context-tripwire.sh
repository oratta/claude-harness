#!/usr/bin/env bash
# PostToolUse（全ツール）/ PreToolUse（Edit|Write|NotebookEdit|Bash）hook:
# サブエージェントが 1 回の起動の中で膨らませたコンテキストを途中で測り、2 段で止める。
#
#   通知     DEV_WORKFLOW_CONTEXT_CAP（既定 150000）超  → PostToolUse で additionalContext を出す
#   強制停止 DEV_WORKFLOW_CONTEXT_HARD_CAP（既定 220000）超 → PreToolUse で編集系を deny する
#   経過時間 最初の起動から 10 分の区切りごとに一度 → PostToolUse で additionalContext を出す（#2078）
#   全解除   DEV_WORKFLOW_CONTEXT_TRIPWIRE=off
#
# 強制停止で拒否したら印を残す。subagent-stop-guard.sh が印を見て、報告の 1 行目が
# `工程中断: <理由>` でなければ差し戻す（#2334）。
#
# 理由: 本体が SendMessage で再開する直前にしか測られないので、1 起動の中で膨らむぶんは
# 誰も止めない。規範の正本は、閾値と本体の扱いが
# skills/develop/references/decision-criteria.md「コンテキスト上限」、通知・強制停止を受けた
# W と G の扱いが skills/develop/references/return-declaration.md。
#
# DEVELOP_ROLE が空でない独立した役（有効な agent_id なし）は transcript_path 自身を測る。
# 既存 subagent の計測対象は payload の transcript_path そのものではない。transcript_path は hook が発火した
# セッション（サブエージェントの中でも親）のトランスクリプトを指すので、その親ディレクトリと
# session_id・agent_id から <親ディレクトリ>/<session_id>/subagents/agent-<agent_id>.jsonl を
# 導出する。直接パスが無ければ subagents/ 以下を深さ 3 段まで（上限つきで）探す。
#
# 計測の式（正本は spec「コンテキスト量の計測の式は 1 つに定める」。subagent-context.sh と同じ）:
#   対象トランスクリプトの最後の assistant レコードの
#   input_tokens + cache_creation_input_tokens + cache_read_input_tokens
#
# fail-open: 判定できないときは、終了コード 1 と stderr の 1 行で知らせて通す（references/hook-failure.md。経過時間の通知や
# 拒否も出すときは、同じ JSON の systemMessage）。この hook は install 先の全セッションで発火するので、判定の失敗で
# 全ユーザーのツール実行を止めてはならない。usage がまだ無い・開始時刻が無い・表に無いモデルは正常な場面で起きるので、
# 失敗に数えない。python3 が無いことは team-mode-warning.sh が知らせる。
set -uo pipefail

[ "${DEV_WORKFLOW_CONTEXT_TRIPWIRE:-on}" = "off" ] && exit 0
command -v python3 >/dev/null 2>&1 || exit 0   # fail-open（判定できなければ止めない）

# メインスレッド（agent_id 無し）は全ユーザーの全ツール呼び出しの大多数なので、
# python3 の起動コストを課さない。この判定は JSON をパースせず、必要条件だけで切る。
#
# 必要条件が成り立つ根拠: JSON のキーは文字列リテラルなので、agent_id の 8 文字を生の文字
# 以外で書く手段は文字列エスケープしかない。\uXXXX 以外の 8 種（\" \\ \/ \b \f \n \r \t）が
# 生む文字は " \ / とバックスペース・改頁・改行・復帰・タブで、英小文字もアンダースコアも
# 作れない。つまり生表記でないキーは必ず \uXXXX を含む。さらに agent_id の 8 文字は
# U+005F〜U+0074 に収まるので、その \uXXXX 表記は上位 2 桁が必ず 00 になる（16 進の大文字
# 小文字の揺れは下位 2 桁にしか出ない）。よって前置 4 文字 \u00 まで見て切ってよい。
#
# 誤検知は「余計に python3 を起動して無音で終わる」向きにしか起きない（コマンド文字列に
# agent_id と書いたメインスレッド呼び出し、tool_response に \u00 を含む出力が入った呼び出し）。
# その先で agent_id フィールドが無いと判定されて fail-open するだけなので無害。逆向き
# （agent_id を持つ payload を早期 exit させること）は spec が MUST NOT で禁じている。
payload="$(cat)" || exit 0
if [ -z "${DEVELOP_ROLE:-}" ]; then
case "$payload" in
  *'"agent_id"'*) ;;   # 生表記（実運用のほぼ全て）
  *'\u00'*) ;;         # Unicode エスケープ表記かもしれない → 判定は python3 のパースに任せる
  *) exit 0 ;;
esac
fi

# Python 本体はヒアドキュメントで変数に読み、-c の引数で渡す。payload は stdin のまま読ませる
# （payload を環境変数や引数に載せると、長い入力で ARG_MAX を超えて hook が落ちる。本体は固定長で数十 KB）。
# 本体を fd 3 のヒアドキュメントに付けて /dev/fd/3 として python3 に読ませる形は使わない: Python 3.9（macOS 標準の
# /usr/bin/python3 など）は複数行の本体を実行せず rc=0・無出力で終わり、hook が何もしないまま通す（#869）。
# -I（隔離モード）で起動し、PYTHON* の環境変数・ユーザー site・カレントディレクトリを検索パスに使わない。
PY_SRC=""
IFS= read -r -d '' PY_SRC <<'PY' || true
import datetime, fcntl, importlib.util, json, os, stat, sys, tempfile, time
from pathlib import Path
sys.dont_write_bytecode = True

TAIL = 256 * 1024        # 末尾だけ読む。環境変数化しない（design Decision 5）
ENTRY_BUDGET = 200       # 探索で走査するディレクトリエントリの上限
SCAN_SEC = 0.020         # 探索に費やす時間の上限
ELAPSED_SLOT_SEC = 600   # 経過時間を見せる区切り（10 分）。環境変数化しない（#2078）

# 上限超の通知。2 行目（強制停止の線）は hard と計測値で 3 通りに書き分ける（#2078）。
# 拒否の予告は hard > cap かつ計測値 > hard のときだけ（拒否の境界は PreToolUse の ctx > hard のまま）。
NOTIFY = (
    "[dev-workflow 途中計測] このサブエージェントのコンテキストは {ctx} tokens で、"
    "上限 DEV_WORKFLOW_CONTEXT_CAP={cap} を超えた。\n"
    "{hard_line}\n"
    "残りで今の工程を終えられるかを判断し、終えられるならそのまま続けて工程の終わりで return する。"
    "足りなければ次のツールを呼ばずに今の工程を締め、成果（編集済みファイル・通ったテスト・判明した事実・"
    "埋めた決定・残作業）を列挙して return せよ。\n"
    "return の 1 行目は、そのとき進めていた tasks グループの項目がすべて済んでいれば「工程完了:」、"
    "1 つでも残っていれば「工程中断:」にする"
    "（tasks.md が無い場合は本体から渡された作業項目、G は pr-review-gate の手順 1〜5 を 1 グループとみなす）。"
)


def hard_line(ctx, cap, hard):
    if hard <= cap:
        return (f"強制停止の線 DEV_WORKFLOW_CONTEXT_HARD_CAP={hard} が上限以下の設定なので、"
                "強制停止は働かない。")
    if ctx > hard:
        return (f"強制停止の線 DEV_WORKFLOW_CONTEXT_HARD_CAP={hard} を超えたので残り 0 tokens。"
                "編集のツール（Edit・Write・NotebookEdit）と Bash は拒否される。")
    return f"強制停止の線 DEV_WORKFLOW_CONTEXT_HARD_CAP={hard} まで残り {hard - ctx} tokens。"

STOP = (
    "[dev-workflow 強制停止] このサブエージェントのコンテキストは {ctx} tokens で、"
    "強制停止の閾値 DEV_WORKFLOW_CONTEXT_HARD_CAP={hard} を超えた。"
    "ここから Bash はコマンド内容によらず一切通らない（git も含む）。"
    "作業ツリー {cwd} の変更は commit できないまま残る。commit は本体が行う。"
    "編集済みファイルの一覧と、この作業ツリーのパス（{cwd}）を return に書いて締めよ。"
    "return の 1 行目は必ず「工程中断:」にする（拒否された時点で予定していた作業が残っているため）。"
)

ELAPSED = (
    "[dev-workflow 経過時間] このサブエージェントは最初の起動（{start} UTC）から {minutes} 分たった。\n"
    "残りの作業をこの進み方で終えられるかを見て進め方を決める。この通知だけを理由に今の作業を止めない。"
)

REVALIDATE = (
    "[dev-workflow 再検証通知] 要求モデルがしきい値の根拠モデルと異なるため、"
    "案内した手順でしきい値を再検証する必要がある。\n"
    "{items}\n"
    "手順: {guide}\n"
    "この通知だけを理由に今の作業を止めない。自分で再検証も始めない。"
    "次の return に、再検証が要る旨（要求モデル・根拠モデル・対象指標）を書く。"
)


failures = []     # 効いていないもの。最後に 1 行にまとめて知らせる
diagnostics = []  # 失敗ではない stderr の診断。知らせを 1 行目にするため最後に出す


def failed(what, cause):
    if isinstance(cause, BaseException):
        cause = f"{type(cause).__name__}: {cause}"
    failures.append(f"{what}（{' '.join(str(cause).split())}）")


def finish(event=None, **fields):
    """結果を出して終わる。fields（hookSpecificOutput の中身）があれば JSON、無ければ操作を黙って通す。"""
    notice = "[dev-workflow context-tripwire] 効いていない: " + "／".join(failures) if failures else ""
    if fields:
        out = {"hookSpecificOutput": {"hookEventName": event, **fields}}
        if notice:
            out["systemMessage"] = notice
        print(json.dumps(out, ensure_ascii=False))
    elif notice:
        print(notice, file=sys.stderr)
    for line in diagnostics:
        print(line, file=sys.stderr)
    sys.exit(1 if notice and not fields else 0)


def crashed(kind, error, tb):
    failed("コンテキストの途中計測が途中で落ちた", error)
    finish()


sys.excepthook = crashed


def find_transcript(root, fname):
    """subagents/ 以下を深さ 3 段まで幅優先で探す（直下を 1 段目と数える）。
    上限（エントリ数・時間）に達したら打ち切って None を返す。"""
    deadline = time.monotonic() + SCAN_SEC
    scanned = 0
    level = [root]
    for _ in range(3):
        nxt = []
        for d in level:
            try:
                with os.scandir(d) as it:
                    for e in it:
                        scanned += 1
                        if scanned > ENTRY_BUDGET or time.monotonic() > deadline:
                            return None
                        try:
                            if e.name == fname and e.is_file():
                                return e.path
                            if e.is_dir():
                                nxt.append(e.path)
                        except OSError:
                            continue
            except OSError:
                continue
        if not nxt:
            return None
        level = nxt
    return None


def measure(path):
    """末尾 TAIL バイトに現れる最後の assistant usage を合算する。usage がまだ無ければ None。"""
    size = os.path.getsize(path)
    with open(path, "rb") as f:
        if size > TAIL:
            f.seek(size - TAIL)
            f.readline()              # 途中で切れた 1 行目は捨てる
        data = f.read()
    for line in reversed(data.splitlines()):
        if b'"assistant"' not in line:      # 全行を JSON パースしないための前段フィルタ
            continue
        try:
            d = json.loads(line)
        except Exception:
            continue                        # 壊れた行は読み飛ばす
        if not isinstance(d, dict) or d.get("type") != "assistant":
            continue
        msg = d.get("message")
        u = msg.get("usage") if isinstance(msg, dict) else None
        if not isinstance(u, dict):
            continue

        def n(k):
            v = u.get(k)
            return int(v) if isinstance(v, (int, float)) and not isinstance(v, bool) else 0

        model = msg.get("model")
        if not isinstance(model, str) or not model.strip():
            model = None
        return n("input_tokens") + n("cache_creation_input_tokens") + n("cache_read_input_tokens"), model
    return None


def parse_start(value):
    """開始時刻の文字列を UTC の aware な datetime にする。解釈できない・UTC にできなければ None。"""
    if not isinstance(value, str) or not value:
        return None
    try:
        t = datetime.datetime.fromisoformat(value.replace("Z", "+00:00"))
        if t.tzinfo is None:
            return None
        return t.astimezone(datetime.timezone.utc)
    except Exception:
        return None


def own_state_dir():
    """記録の置き場を用意してパスを返す。使えなければ OSError。"""
    # TMPDIR が指定されていれば（空文字も含めて）そこだけを使い、別の一時領域に逃げない。
    # 既定の一時領域を選ぶのは未設定のときだけ（#2078 F6）
    if "TMPDIR" in os.environ:
        base = os.environ["TMPDIR"]
    else:
        base = tempfile.gettempdir()
    if not os.path.isdir(base):             # 空文字もここで落ちる
        raise OSError(f"一時領域 {base!r} がディレクトリでない")
    state_dir = os.path.join(base, "dev-workflow-context-tripwire")
    try:
        os.mkdir(state_dir, 0o700)
    except FileExistsError:
        pass
    # 共有の一時領域なので、自分の持ち物の本物のディレクトリだけを使う（symlink・他人の物は見送る）
    st = os.lstat(state_dir)
    if not stat.S_ISDIR(st.st_mode) or st.st_uid != os.getuid():
        raise OSError(f"{state_dir} が自分の持ち物のディレクトリでない")
    return state_dir


def mark_hard_stop(key):
    """強制停止の印（差し戻しの回数 0）を残す。既にあれば回数を戻さない。書けなくても拒否は変えない。
    印のパスを通常のファイルでないものが塞いでいるときも、書けなかったものとして知らせる。"""
    try:
        mark = os.path.join(own_state_dir(), "hard-stop-%s-%s.count" % (session_id, key))
        try:
            fd = os.open(mark, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600)
        except FileExistsError:
            if not stat.S_ISREG(os.lstat(mark).st_mode):
                raise OSError(f"{mark} が通常のファイルでない")
            return
        with os.fdopen(fd, "w") as f:
            f.write("0")
    except Exception as error:
        failed("強制停止のあとの報告の検査。印を書けない", error)


def elapsed_notice(path, key):
    """最初の起動（対象トランスクリプトの先頭のレコードの timestamp）から 10 分の区切りをまたいで
    まだ見せていなければ、通知の文を返して区切りを記録する。開始時刻が読めない・10 分未満・
    同じ区切りを見せ済みのときは None。区切りの記録を読めない／書けないときも None だが、失敗として知らせる。
    どちらでも他の判定は変えない。"""
    try:
        with open(path, "rb") as f:
            head = f.readline()             # 先頭のレコードは長さで切らない（#2078 F5）
        start = json.loads(head).get("timestamp")
    except Exception:
        return None                         # 会話記録を開けないことは measure の側で知らせる
    t0 = parse_start(start)                 # UTC にできない時刻はここで落とす（#2078 F4）
    if t0 is None:
        return None
    sec = (datetime.datetime.now(datetime.timezone.utc) - t0).total_seconds()
    if sec < ELAPSED_SLOT_SEC:
        return None
    slot = int(sec // ELAPSED_SLOT_SEC)
    text = ELAPSED.format(start=t0.strftime("%Y-%m-%d %H:%M"), minutes=int(sec // 60))
    lock = None
    try:
        state = os.path.join(own_state_dir(), "elapsed-%s-%s.json" % (session_id, key))
        lock = os.open(state + ".lock", os.O_RDWR | os.O_CREAT | os.O_NOFOLLOW, 0o600)
        # 確認から記録までをセッションと agent ごとに排他にする（#2078 F2）。待たない:
        # 並んだ呼び出しが持っていれば（正常な動き）、経過時間の通知だけを見送る
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            return None
        shown = 0
        try:
            mode = os.lstat(state).st_mode  # 切れたリンクを「記録が無い」と取り違えないよう、リンク自体を見る
        except FileNotFoundError:
            pass                            # 記録が無い = このセッションと agent で初めて
        else:
            if not stat.S_ISREG(mode):
                raise OSError(f"{state} が通常のファイルでない")
            with open(state, encoding="utf-8") as f:
                rec = json.load(f)
            # 読めた値は null も含めて必ず確かめる。初回扱いはファイルが無いときだけ（#2078 F3）。上書きもしない
            rec_slot = rec.get("slot") if isinstance(rec, dict) else None
            if isinstance(rec_slot, bool) or not isinstance(rec_slot, int) or rec_slot <= 0 \
                    or parse_start(rec.get("start")) is None:
                raise ValueError(f"{state} の中身が区切りの記録でない")
            if rec.get("start") == start:
                shown = rec_slot
        if slot <= shown:
            return None
        tmp = "%s.%d.tmp" % (state, os.getpid())
        with open(tmp, "w", encoding="utf-8") as f:
            json.dump({"start": start, "slot": slot}, f)
        os.replace(tmp, state)
        return text
    except Exception as error:              # 書けないときも、毎回出し続けないよう見せない
        failed("経過時間の通知。区切りの記録を読み書きできない", error)
        return None
    finally:
        if lock is not None:
            os.close(lock)                  # 閉じればロックも外れる


try:
    payload = json.load(sys.stdin)
except Exception as error:
    failed("コンテキストの途中計測。入力を読めない", error)
    finish()
if not isinstance(payload, dict):
    failed("コンテキストの途中計測。入力を読めない", "JSON のオブジェクトでない")
    finish()

agent_id = payload.get("agent_id")
session_id = payload.get("session_id")
transcript_path = payload.get("transcript_path")
event = payload.get("hook_event_name")
is_child = isinstance(agent_id, str) and bool(agent_id)
is_role = not is_child and bool(os.environ.get("DEVELOP_ROLE"))
if not (is_child or is_role):
    sys.exit(0)
if event not in ("PostToolUse", "PreToolUse"):
    sys.exit(0)
# 導出先がディレクトリの外に出る値は測らない
bad = lambda v: not isinstance(v, str) or not v or os.sep in v or v in (".", "..")
if (is_child and bad(agent_id)) or bad(session_id) or not isinstance(transcript_path, str) or not transcript_path:
    failed("コンテキストの途中計測", "agent_id / session_id / transcript_path が読めない")
    finish()

if is_role:
    # Independent sessions own transcript_path; never borrow another session's usage.
    target = transcript_path
else:
    root = os.path.join(os.path.dirname(transcript_path), session_id, "subagents")
    fname = "agent-%s.jsonl" % agent_id
    target = os.path.join(root, fname)
    if not os.path.isfile(target):
        target = find_transcript(root, fname)
if not target or not os.path.isfile(target):
    failed("コンテキストの途中計測", "会話記録が見つからない")
    finish()

# 経過時間は使用量・閾値と独立に決める（PostToolUse だけ）。使用量や閾値が得られずに
# 判定を見送るときも、経過時間の通知だけは出す（#2078）。
state_key = agent_id if is_child else "role"
elapsed = elapsed_notice(target, state_key) if event == "PostToolUse" else None


def done():
    """上限超・強制停止の判定を見送って終える。経過時間の通知があればそれだけを出す。"""
    if elapsed:
        finish(event, additionalContext=elapsed)
    finish()


try:
    measurement = measure(target)
except OSError as error:
    failed("コンテキストの途中計測。会話記録を開けない", error)
    done()
except Exception as error:                  # 経過時間の区切りは記録し終えているので、ここで落とすと二度と見せない
    failed("コンテキストの途中計測が途中で落ちた", error)
    done()
if measurement is None:
    done()

ctx, model = measurement


def resolver_unavailable(error):
    failed("コンテキストの上限の判定", f"resolver_unavailable: {type(error).__name__}: {error}")
    done()


# 共通処理との境界。取得・callable 確認・呼出し・必須結果の取り出しと診断の準備を終えてから出力する
# （捕捉は Exception まで。BaseException や処理全体の握り潰しには広げない）。
try:
    plugin = Path(sys.argv[1]).resolve().parent.parent
    spec = importlib.util.spec_from_file_location("token_thresholds", plugin / "scripts/token_thresholds.py")
    resolver = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(resolver)
    resolve = resolver.resolve_thresholds
    if not callable(resolve):
        raise TypeError("resolve_thresholds is not callable")
except Exception as error:
    resolver_unavailable(error)
env = {key: os.environ[key] for key in ("DEV_WORKFLOW_CONTEXT_CAP", "DEV_WORKFLOW_CONTEXT_HARD_CAP")
       if key in os.environ}
try:
    resolved = resolve(model, env)
except ValueError as error:
    failed("コンテキストの上限の判定", str(error))
    done()
except Exception as error:
    resolver_unavailable(error)
try:
    cap = resolved["thresholds"]["context_cap"]["value"]
    hard = resolved["thresholds"]["context_hard_cap"]["value"]
    for value in (cap, hard):
        if isinstance(value, bool) or not isinstance(value, int):
            raise TypeError("threshold value is not an integer")
    guide = plugin / "skills/develop/references/token-thresholds.md"
    lines = []
    revalidations = []
    for diagnostic in resolved["diagnostics"]:
        if diagnostic["code"] == "unknown_model":
            lines.append(f"context-tripwire: {diagnostic['message']}")
        elif diagnostic.get("metric") in ("context_cap", "context_hard_cap"):
            lines.append(f"context-tripwire: revalidation_required: {model or '不明'}; "
                         f"根拠モデル={diagnostic['decided_models']}; 対象={diagnostic['metric']}; 手順={guide}")
            revalidations.append(f"- 要求モデル={model or '不明'}; 根拠モデル={diagnostic['decided_models']}; "
                                 f"対象指標={diagnostic['metric']}")
except Exception as error:
    resolver_unavailable(error)
diagnostics += lines
if cap <= 0 or hard <= 0:
    failed("コンテキストの上限の判定", f"invalid_hook_threshold: cap={cap}, hard={hard}; 両方に正数が必要")
    done()

# 本人に届く再検証通知（exit 0 の stderr は Claude に届かないので additionalContext にも入れる）。
# 診断だけでは締め・拒否を要求しない。
notice = None
if revalidations:
    notice = REVALIDATE.format(items="\n".join(revalidations), guide=guide)

if event == "PostToolUse":
    # 並びは 上限超の通知 → 経過時間の通知 → 再検証通知。どれも無ければ stdout は空
    parts = [NOTIFY.format(ctx=ctx, cap=cap, hard_line=hard_line(ctx, cap, hard))] if ctx > cap else []
    parts += [x for x in (elapsed, notice) if x]
    if parts:
        finish(event, additionalContext="\n\n".join(parts))
    finish()

# --- PreToolUse（強制停止）---
tool = payload.get("tool_name")
if hard > cap and ctx > hard and tool in ("Edit", "Write", "NotebookEdit", "Bash"):
    # Bash はコマンド内容によらず全件拒否する（窓を開けない。#269 決定・2 回目）。
    # 検査側のトークン化（このプロセス）と実行するシェル（zsh/bash）のトークン化は
    # 一致を保証できず、受理する経路が1つでもあれば迂回が再発するため、内容は一切見ない。
    cwd = payload.get("cwd")
    cwd = cwd if isinstance(cwd, str) and cwd else "(cwd 不明)"
    out = {"permissionDecision": "deny",
           "permissionDecisionReason": STOP.format(ctx=ctx, hard=hard, cwd=cwd)}
    if notice:
        out["additionalContext"] = notice
    mark_hard_stop(state_key)               # 書けなかったことも同じ JSON で知らせるので、出力より先に書く
    finish(event, **out)
if notice:
    finish(event, additionalContext=notice)
finish()
PY
if [ -z "$PY_SRC" ]; then
  # 本体を読めなかった（ヒアドキュメントの一時ファイルを作れない等）。空の本体を python3 に渡すと
  # rc=0・無出力で終わって黙って通すので、渡さずに stderr で知らせる。
  echo "context-tripwire: 判定の本体を読めなかったため、判定していない" >&2
  exit 1
fi
# 終了コード 2 は操作を止めるので、失敗はどれも 1 にする
printf '%s' "$payload" | python3 -I -c "$PY_SRC" "${BASH_SOURCE[0]}" || exit 1

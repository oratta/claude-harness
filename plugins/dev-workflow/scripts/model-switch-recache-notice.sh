#!/usr/bin/env bash
# PreModelSwitch hook: モデルを切り替えるときに、会話を切替先のモデルで読み直すトークン数と、
# キャッシュ書き込みの推定費用を systemMessage で知らせる（issue #714）。
#
# 返すのは {"systemMessage": "..."} だけ。decision・hookSpecificOutput（permissionDecision）・
# continue は返さない（切替を止めず、本体の確認画面も飛ばさない）。
#
# この event では exit 2 と時間切れが切替を止め、0 と 2 以外の終了コードは標準エラーが画面に出る。
# だから、中で失敗したら exit 1 と標準エラーの 1 行で知らせ、切替は止めない（references/hook-failure.md）。待ちが発生しないよう、stdin だけを読み、
# ネットワークにもファイルにも触らない（入力の transcript_path は開かない）。
#
# 出さない条件: prompt_cache_warm が false／context_tokens が 0／伝える数字が無い／
# hook_event_name が PreModelSwitch でない／python3 が無い（team-mode-warning.sh が知らせる）。
# 仕様: openspec の dev-workflow-model-switch-recache-notice
set -uo pipefail

# ファイルサイズ上限（ulimit -f）が小さい環境では、ヒアドキュメントの一時ファイルへの書き込みで SIGXFSZ が飛び、
# シェルごと signal 終了（exit 153）になる。無視して書き込みの失敗（エラー）に落とし、下の空チェックで知らせる。
trap '' XFSZ

command -v python3 >/dev/null 2>&1 || exit 0

# Python 本体はヒアドキュメントで変数に読み、-c の引数で渡す。payload は stdin のまま読ませる
# （payload を環境変数や引数に載せると、長い入力で ARG_MAX を超えて hook が落ちる。本体は固定長で数十 KB）。
# 本体を fd 3 のヒアドキュメントに付けて /dev/fd/3 として python3 に読ませる形は使わない: Python 3.9（macOS 標準の
# /usr/bin/python3 など）は複数行の本体を実行せず rc=0・無出力で終わり、hook が何もしないまま通す（#869）。
# -I（隔離モード）で起動し、PYTHON* の環境変数・ユーザー site・カレントディレクトリを検索パスに使わない。
PY_SRC=""
{ IFS= read -r -d '' PY_SRC <<'PY' || true
import json, math, sys


def tell(what, cause):
    if isinstance(cause, BaseException):
        cause = f"{type(cause).__name__}: {cause}"
    print(f"[dev-workflow model-switch-recache-notice] 効いていない: {what}（{' '.join(str(cause).split())}）", file=sys.stderr)
    sys.exit(1)

def unexpected(kind, error, tb):
    try:
        tell("モデルの切り替えの費用の知らせが途中で落ちた", error)
    except SystemExit:
        pass  # この受け口を通ると終了コードは 1 になる

sys.excepthook = unexpected

def number(v):
    # 真偽値は数値とみなさない。NaN・無限大も弾く。
    if isinstance(v, bool) or not isinstance(v, (int, float)):
        return None
    if not math.isfinite(v):
        return None
    return v


def clean(v):
    # 空でない文字列だけを通し、制御文字（U+0000〜U+001F と U+007F）を除く。
    if not isinstance(v, str):
        return ""
    return "".join(c for c in v if ord(c) > 0x1F and ord(c) != 0x7F)


PRICING = {
    "catalog": "定価",
    "configured": "組織の設定単価",
    "default": "単価が不明なため既定の単価で計算",
}


def build(d):
    if d.get("hook_event_name") != "PreModelSwitch":
        return None
    warm = d.get("prompt_cache_warm")
    if warm is False:
        return None

    tokens = number(d.get("context_tokens"))
    cost = number(d.get("estimated_cache_write_usd"))
    if tokens is not None and tokens == 0:
        return None
    tokens_ok = tokens is not None and tokens > 0
    cost_ok = cost is not None and cost >= 0
    if not tokens_ok and (not cost_ok or cost == 0):
        return None

    head = "モデル切替"
    src, dst = clean(d.get("from_model")), clean(d.get("to_model"))
    if src and dst:
        head += f"（{src} → {dst}）"
    parts = []
    if tokens_ok:
        parts.append(f"会話の約 {round(tokens):,} トークンを切替先のモデルで読み直します。")
    if cost_ok:
        amount = "$0.01 未満" if 0 < cost < 0.01 else f"${cost:.2f}"
        pricing = d.get("pricing")
        note = PRICING.get(pricing) if isinstance(pricing, str) else None
        if note:
            amount += f"（{note}）"
        parts.append(f"キャッシュ書き込みの推定費用は {amount}。")
    if warm is True:
        parts.append("切替前のモデルのキャッシュは、切り替えると使えなくなります。")
    return head + ": " + "".join(parts)


try:
    data = json.loads(sys.stdin.buffer.read())
except Exception as e:
    tell("モデルの切り替えの費用の知らせ。入力を読めない", e)
if not isinstance(data, dict):
    tell("モデルの切り替えの費用の知らせ。入力を読めない", "JSON のオブジェクトでない")
msg = build(data)
if msg:
    out = json.dumps({"systemMessage": msg}, ensure_ascii=False) + "\n"
    sys.stdout.buffer.write(out.encode("utf-8"))
    sys.stdout.buffer.flush()
PY
} 2>/dev/null
if [ -z "$PY_SRC" ]; then
  # 本体を読めなかった（ヒアドキュメントの一時ファイルを作れない等）。空の本体を python3 に渡すと
  # rc=0・無出力で終わって黙るので、渡さずに知らせる。シェルのエラー文は、知らせが 1 行目になるように上の 2>/dev/null で消す。
  echo "[dev-workflow model-switch-recache-notice] 効いていない: モデルの切り替えの費用の知らせ（判定の本体を読めない）" >&2
  exit 1
fi
python3 -I -c "$PY_SRC" || exit 1  # exit 2 は切替を止めるので、失敗はどれも 1 にする
exit 0

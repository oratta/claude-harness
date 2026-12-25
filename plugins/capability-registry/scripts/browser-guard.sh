#!/usr/bin/env bash
# PreToolUse hook: ブラウザ系 MCP ツール呼び出しのセッション初回に、
# CLI 代替の検討を促す注意喚起を additionalContext で注入する。
# deny はしない（permissionDecision: allow）。案内を出せないときも操作は通し、効いていないことを
# 終了コード 1 と stderr の 1 行で知らせる（決まり: plugins/dev-workflow/references/hook-failure.md）。
set -uo pipefail

tell() {
  echo "[capability-registry browser-guard] 効いていない: ブラウザを使う前に CLI を確かめる案内（$1）" >&2
  exit 1
}

INPUT="$(cat 2>/dev/null || true)"
SESSION_ID=""
[[ "$INPUT" =~ \"session_id\"[[:space:]]*:[[:space:]]*\"([^\"\\]+)\" ]] && SESSION_ID="${BASH_REMATCH[1]}"
# マーカーファイル名に使うため英数と - _ . 以外を落とす
SESSION_ID="${SESSION_ID//[^A-Za-z0-9._-]/}"
MARKER="${TMPDIR:-/tmp}/capability-registry-warned-${SESSION_ID}"

NO_PYTHON=""
command -v python3 >/dev/null 2>&1 || NO_PYTHON="python3 が無い"
# サブエージェントの呼び出しは知らせが画面に出ないので、控えを見ず、作らず、毎回知らせる
if [ -n "$NO_PYTHON" ] && [[ "$INPUT" =~ \"agent_id\"[[:space:]]*:[[:space:]]*\"[^\"] ]]; then tell "$NO_PYTHON"; fi

# session_id か控えが無いと 1 回だけに絞れないので、案内は出さずに知らせる
[ -n "$SESSION_ID" ] || tell "${NO_PYTHON:-入力から session_id を読めない}"
# 有無を見てから作ると、同時に動いた呼び出しが 2 本とも出す。排他的に作り、作れた 1 本だけが先へ進む
if ! (set -C; : >"$MARKER") 2>/dev/null; then
  [ -e "$MARKER" ] && exit 0
  tell "${NO_PYTHON:-控え $MARKER を作れない}"
fi
[ -z "$NO_PYTHON" ] || tell "$NO_PYTHON"

python3 -I <<'PY' || exit 1  # 2 を返すとツールの呼び出しが止まる
import json, sys
def unexpected(kind, error, tb):
    cause = " ".join(f"{kind.__name__}: {error}".split())
    print(f"[capability-registry browser-guard] 効いていない: ブラウザを使う前に CLI を確かめる案内（{cause}）", file=sys.stderr)
sys.excepthook = unexpected
ctx = (
    "ブラウザツールを使おうとしています。実行前に capability-registry スキルの索引で確認してください: "
    "(1) この操作に CLI 代替は無いか（索引に無いサービスならネガティブエントリも見る）、"
    "(2) 認証・トークンの在処はオーナーの環境の索引があればそちらで確かめたか"
    "（ログインが要るときだけ主にログインを頼み、ログインのあとの操作は自分で行う）、"
    "(3) それでもブラウザが必要なら『CLI で不可能な理由』を一言明示してから進むこと。"
    "CLI でできない操作と分かっていれば、そのまま進んで構いません。"
)
print(json.dumps({
    "hookSpecificOutput": {
        "hookEventName": "PreToolUse",
        "permissionDecision": "allow",
        "additionalContext": ctx,
    }
}, ensure_ascii=False))
PY
exit 0

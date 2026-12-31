#!/usr/bin/env bash
# dev-dir-env-check.sh — SessionStart hook (#1234)
#
# CLAUDE_HARNESS_DEV_DIR（開発用 clone の場所）が未設定か空のとき、harness のリポジトリ
# （marketplace.json の name が oratta-claude-harness）でだけ 1 行警告する。
# それ以外は無出力。python3 が無い・想定外の例外のときは、終了コード 1 と stderr の 1 行で知らせる
# （決まり: plugins/dev-workflow/references/hook-failure.md）。

set -uo pipefail

tell() {
  echo "[worktree dev-dir-env-check] 効いていない: CLAUDE_HARNESS_DEV_DIR が未設定のときの警告（$1）" >&2
  exit 1
}

cat >/dev/null 2>&1 || true

[ -n "${CLAUDE_HARNESS_DEV_DIR:-}" ] && exit 0

TOP=$(git rev-parse --show-toplevel 2>/dev/null) || exit 0
MP="$TOP/.claude-plugin/marketplace.json"
[ -f "$MP" ] || exit 0

command -v python3 >/dev/null 2>&1 || tell "python3 が無い"
MP="$MP" python3 -I -c '
import json, os, sys
def unexpected(kind, error, tb):
    cause = " ".join(f"{kind.__name__}: {error}".split())
    print(f"[worktree dev-dir-env-check] 効いていない: CLAUDE_HARNESS_DEV_DIR が未設定のときの警告（{cause}）", file=sys.stderr)
sys.excepthook = unexpected
try:
    name = json.load(open(os.environ["MP"])).get("name")
except Exception:
    sys.exit(0)
if name != "oratta-claude-harness":
    sys.exit(0)
msg = ("環境変数 CLAUDE_HARNESS_DEV_DIR（harness の開発用 clone の場所）が未設定です。"
       "別のプロジェクトから harness を直す手順が止まるので、README の「ローカル開発」の節を見て ~/.claude/settings.json の env に入れてください。")
print(json.dumps({"systemMessage": msg}, ensure_ascii=False))
' || exit 1

exit 0

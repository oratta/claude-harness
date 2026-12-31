#!/usr/bin/env bash
# wt-setup-guard.sh — SessionStart hook（保険）
#
# `git worktree add` を人が直接叩いた worktree や、外部ツールが用意した worktree は
# WorktreeCreate hook を通らない。その取りこぼしをセッション開始時に拾う。
#
# 発火は毎セッションだが、**出力するのは未セットアップの worktree の初回だけ**。
# それ以外（メインリポ、git 外、セットアップ済み）は無出力で即終了し、会話に何も出さない。
#
# 失敗してもセッション開始をブロックしない。python3 か wt-setup.sh が無いときは、終了コード 1 と stderr の
# 1 行で、wt-setup.sh が失敗したときは出力する JSON の systemMessage で知らせる
# （決まり: plugins/dev-workflow/references/hook-failure.md）。これも worktree ごとに初回だけ。

set -uo pipefail

tell() {
  echo "[worktree wt-setup-guard] 効いていない: 未セットアップの worktree の自動セットアップ（$1）" >&2
  exit 1
}

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# stdin は読み捨てる（詰まり防止）
cat >/dev/null 2>&1 || true

# --- worktree 判定 ---
GIT_DIR=$(git rev-parse --git-dir 2>/dev/null) || exit 0
case "$GIT_DIR" in
  */worktrees/*) ;;
  *) exit 0 ;;   # メインリポジトリ or git 外 → 無出力
esac

# git-dir は worktree 内では相対パスで返りうるので絶対化する
GIT_DIR=$(cd "$GIT_DIR" 2>/dev/null && pwd) || exit 0

MARKER="$GIT_DIR/wt-setup-done"
[ -f "$MARKER" ] && exit 0   # 済み → 無出力

# --- ここから初回のみ ---
SETUP=""
[ -f "$SCRIPT_DIR/wt-setup.sh" ] && SETUP="$SCRIPT_DIR/wt-setup.sh"
SETUP_OUT="" SETUP_FAILED=""
if [ -n "$SETUP" ]; then
  SETUP_OUT=$(bash "$SETUP" 2>&1) || SETUP_FAILED="wt-setup.sh が終了コード $? で終わった"
fi

# 一度処理したら以降は黙る（ユーザーが .worktreeinclude を作らない方針でも鳴り続けないため）
touch "$MARKER" 2>/dev/null || true
[ -n "$SETUP" ] || tell "wt-setup.sh が無い"

# --- Claude に渡す残タスクを組み立てる ---
NOTES=""
if [ -n "$SETUP_FAILED" ]; then
  NOTES="${NOTES}
- ${SETUP_FAILED}。上の実行結果を見て、済んでいないセットアップを補うこと。"
fi
if [ ! -f .worktreeinclude ]; then
  NOTES="${NOTES}
- \`.worktreeinclude\` が無いため gitignore 対象ファイル（.env 等）はコピーされていない。必要なら wt-setup スキルの Step 2 の手順で生成すること。"
fi
if printf '%s' "$SETUP_OUT" | grep -q 'NEEDS_NPM_INSTALL=true'; then
  NOTES="${NOTES}
- \`node_modules\` が無い。\`npm install\` の要否をユーザーに確認すること。"
fi

CONTEXT="[wt-setup] この worktree は未セットアップだったため、セッション開始時に wt-setup.sh を自動実行した（.claude/ の symlink と .worktreeinclude 対象ファイルのコピー）。

実行結果:
${SETUP_OUT}"

if [ -n "$NOTES" ]; then
  CONTEXT="${CONTEXT}

残っている判断:${NOTES}"
else
  CONTEXT="${CONTEXT}

残タスクなし。この件をユーザーに報告する必要はない。"
fi

# --- JSON で additionalContext を返す ---
command -v python3 >/dev/null 2>&1 || tell "${SETUP_FAILED:-セットアップは実行した}。python3 が無いので結果と残りの作業を Claude に渡せない"
CONTEXT="$CONTEXT" SETUP_FAILED="$SETUP_FAILED" python3 -I -c '
import json, os, sys
def unexpected(kind, error, tb):
    cause = " ".join(f"{kind.__name__}: {error}".split())
    print(f"[worktree wt-setup-guard] 効いていない: 未セットアップの worktree の自動セットアップ（{cause}）", file=sys.stderr)
sys.excepthook = unexpected
out = {
    "hookSpecificOutput": {
        "hookEventName": "SessionStart",
        "additionalContext": os.environ["CONTEXT"],
    }
}
if os.environ["SETUP_FAILED"]:
    out["systemMessage"] = ("[worktree wt-setup-guard] 効いていない: 未セットアップの worktree の自動セットアップ（"
                            + os.environ["SETUP_FAILED"] + "）")
print(json.dumps(out))
' || exit 1

exit 0

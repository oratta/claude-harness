#!/usr/bin/env bats
#
# /develop コマンド定義と /work-issue エイリアスの構造検証（issue #203）
# 旧 work-issue-command.bats（#36: 5 分岐・issueify フォールバック）と
# issue-draft-sections.bats（#47: fail-soft ドラフトの承認判断 2 節）を統合したもの。
# frontmatter・manifest への登録・入口のリンク先・置き換わらない変数の形だけを見る。
# 手順の文が書いてあるかは確かめない（#2307）。
#
# spec: dev-workflow-issue-entry, dev-workflow-develop

setup() {
  PLUGIN_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  CMD="$PLUGIN_DIR/skills/develop/references/entry.md"
  WRAPPER="$PLUGIN_DIR/commands/develop.md"
  ALIAS="$PLUGIN_DIR/commands/work-issue.md"
  MANIFEST="$PLUGIN_DIR/.claude-plugin/plugin.json"
}

frontmatter() { awk 'NR==1 && /^---$/{f=1; next} f && /^---$/{exit} f' "$1"; }

@test "command: develop.md and work-issue.md both exist" {
  [ -f "$CMD" ]
  [ -f "$ALIAS" ]
}

@test "command: allowed-tools includes Agent and SendMessage and excludes Edit" {
  tools="$(frontmatter "$WRAPPER" | awk -F': ' '/^allowed-tools:/{print $2; exit}')"
  grep -qw 'Agent' <<<"$tools"
  grep -qw 'SendMessage' <<<"$tools"
  ! grep -qw 'Edit' <<<"$tools" || return 1
  ! grep -qw 'Write' <<<"$tools" || return 1
}

# --- manifest ---

@test "manifest: registers develop skill and both commands, not the old skill" {
  jq -e '.skills | index("./skills/develop")' "$MANIFEST" >/dev/null
  jq -e '.skills | index("./skills/github-" + "issue") == null' "$MANIFEST" >/dev/null
  jq -e '.commands | index("./commands/develop.md")' "$MANIFEST" >/dev/null
  jq -e '.commands | index("./commands/work-issue.md")' "$MANIFEST" >/dev/null
}

# commands/ に置いただけでは読み込まれない（#523 で /ci-watch が一覧に出なかった）
@test "manifest: every commands/*.md is registered in plugin.json commands" {
  local f rel
  for f in "$PLUGIN_DIR"/commands/*.md; do
    rel="./commands/$(basename "$f")"
    jq -e --arg p "$rel" '.commands | index($p) != null' "$MANIFEST" >/dev/null \
      || { echo "not registered: $rel"; return 1; }
  done
}

# Claude Code がコマンド本文で置き換えるのは ${CLAUDE_PLUGIN_ROOT} の字面だけで、:- の形は置き換わらない（#523）
@test "commands: no command uses the \${CLAUDE_PLUGIN_ROOT:- form" {
  run grep -n 'CLAUDE_PLUGIN_ROOT:-' "$PLUGIN_DIR"/commands/*.md
  [ "$status" -eq 1 ] || { echo "$output"; return 1; }
}

@test "entry: Claude command and explicit Codex skill resolve the same fixture contract" {
  run python3 -B - "$PLUGIN_DIR" <<'PY'
from pathlib import Path
import re, sys
p = Path(sys.argv[1])
command = p/'commands/develop.md'; skill = p/'skills/develop/SKILL.md'
def entry(path):
    link = re.search(r'\[共通入口\]\(([^)]+)\)', path.read_text())
    assert link, path
    return (path.parent/link[1]).resolve()
assert entry(command) == entry(skill) == (p/'skills/develop/references/entry.md').resolve()
PY
  [ "$status" -eq 0 ]
}

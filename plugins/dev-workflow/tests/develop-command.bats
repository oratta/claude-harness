#!/usr/bin/env bats
#
# /develop コマンド定義と /work-issue エイリアスの構造検証（issue #203）
# 旧 work-issue-command.bats（#36: 5 分岐・issueify フォールバック）と
# issue-draft-sections.bats（#47: fail-soft ドラフトの承認判断 2 節）を統合したもの。
# command md は実行コードではないため、仕様の記述が存在することを検証する。
#
# spec: dev-workflow-issue-entry, dev-workflow-develop

load lib/develop-docs

setup() {
  PLUGIN_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  CMD="$PLUGIN_DIR/skills/develop/references/entry.md"
  WRAPPER="$PLUGIN_DIR/commands/develop.md"
  PROVIDER="$PLUGIN_DIR/references/develop-providers/claude.md"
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

@test "branch 2: nonexistent issue number triggers typo check first, then entry-0 unless issueify is chosen" {
  grep -q 'typo' "$CMD"
  b2="$(grep -n '数字のみだが issue が存在しない' "$CMD" | head -1)"
  [ -n "$b2" ]
  grep -q '入口 0' <<<"$b2"
}

@test "branch 4: unmatched natural-language request defaults to entry-0 (Draft PR), issueify only when tracking is needed" {
  b4="$(grep -n 'マッチしな' "$CMD" | head -1)"
  [ -n "$b4" ]
  grep -q '入口 0' <<<"$b4"
  grep -q 'Draft PR' <<<"$b4"
  grep -q '追跡・キュー・議論' <<<"$b4"
}

@test "fallback: fail-soft degrades to minimal gh issue create" {
  grep -qE 'fail-soft|フォールバック' "$CMD"
  grep -q 'gh issue create' "$CMD"
}

@test "fallback: approval gate before filing" {
  grep -q '承認' "$CMD"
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
text = entry(command).read_text()
# Document fixtures: both hosts consume exactly the same rule and question, rather than
# two independently maintained parsers. Live model/tool execution is task 6, not this test.
fixtures = {
    '42 / issues/42; issue exists': ('①', 'gh issue view', '記録先'),
    '42 / pull/42; PR exists': ('gh pr view', '関連 issue', '重複作成しない'),
    '42; successful queries find neither': ('②', 'typo', '入口 0'),
    'natural language matching issue': ('③', '自然文', '記録先'),
    'natural language unmatched': ('④', '追跡・キュー・議論', 'Draft PR'),
    'empty input': ('⑤', '新しいタスクを説明して着手する', '新しいタスクを説明して issue 化する'),
    'query unavailable': ('照会不能', '不存在', '停止'),
    'existing handover': ('引き継ぎ: 主の返事待ち', 'handover.md', 'needs-approval'),
}
for fixture, expected in fixtures.items():
    for value in expected: assert value in text, (fixture, value)
assert 'エピックは `epic.md` に進み' in text and '親を持つ子' in text
assert '[op:child-session]' in text and '[op:epic-watch]' in text
PY
  [ "$status" -eq 0 ]
}

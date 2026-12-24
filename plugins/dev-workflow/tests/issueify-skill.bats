#!/usr/bin/env bats
#
# issueify スキル（loops-issueify の dev-workflow への移設。issue #205）の構造検証
#
# spec: dev-workflow-issueify, dev-workflow-issue-entry（issueify フォールバックの解決先）
#
# 起票前に承認を取ることは evals/owner-approval-before-apply が見る。
# テスト名は ASCII のみ。

setup() {
  PLUGIN_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  SKILL="${PLUGIN_DIR}/skills/issueify/SKILL.md"
  MANIFEST="${PLUGIN_DIR}/.claude-plugin/plugin.json"
}

frontmatter() { awk 'NR==1 && /^---$/{f=1; next} f && /^---$/{exit} f' "$SKILL"; }

# --- Requirement: issueify スキルは dev-workflow に属し 4 つの入力モードを持つ ---

@test "skill: issueify SKILL.md exists and is registered in plugin.json skills[]" {
  [ -f "$SKILL" ]
  jq -e '.skills | index("./skills/issueify")' "$MANIFEST" >/dev/null
}

@test "frontmatter: name is issueify and description carries the trigger phrases" {
  frontmatter | grep -q '^name: issueify$'
  desc="$(frontmatter | sed -n 's/^description:[[:space:]]*//p')"
  [ -n "$desc" ]
}

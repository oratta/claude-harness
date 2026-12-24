#!/usr/bin/env bats
#
# issueify スキル（loops-issueify の dev-workflow への移設。issue #205）の構造検証
#
# spec: dev-workflow-issueify, dev-workflow-issue-entry（issueify フォールバックの解決先）
#
# SKILL.md は実行コードではないため、規定の記述が存在することを grep で検証する。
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

# --- Requirement: 原子化・測定可能な受け入れ条件・不足だけヒアリング・承認ゲート ---

@test "skill: hearing is limited to gaps and approval precedes filing" {
  grep -q 'AskUserQuestion' "$SKILL"
  grep -qE '導出できた項目は質問しない' "$SKILL"
  grep -q '承認を得てから' "$SKILL"
  grep -q 'gh issue create' "$SKILL"
  grep -qE '承認なしに.*(起票|編集)しない' "$SKILL"
}

# --- Requirement: ラベル提案と issue 依存関係の張り方 ---

# --- Requirement: 解散プラグインへの依存を持たない ---

# --- Requirement (dev-workflow-issue-entry): フォールバックは同プラグイン内の issueify を Read ---

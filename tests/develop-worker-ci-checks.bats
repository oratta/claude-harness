#!/usr/bin/env bats
# issue #508: (3a) の検査指示と return 契約を固定する。
# issue #1211: テストの全体実行は手元で回さず CI に任せる（作業者・レビュアー・ゲートの担当）。

setup() {
  REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  PASS="$REPO_ROOT/plugins/dev-workflow/skills/pr-review-gate/stages/pass.md"
}

pass_step4() {
  awk '/^### 4\. 動作確認/ {printing=1; next} /^### 5\. / {printing=0} printing' "$PASS"
}

human_merge_paragraph() {
  awk 'BEGIN {RS=""} /マージは人間の操作待ち/' "$PASS"
}

@test "gate uses the CI result of the target HEAD for the full test run" {
  section="$(pass_step4)"
  [[ "$section" == *'テストの全体実行を手元で行わない'* ]] || return 1
  [[ "$section" == *'対象 HEAD の CI の結果'* && "$section" == *'gh pr checks'* ]] || return 1
  [[ "$section" == *'結論がまだ無い'* && "$section" == *'CI の見張り'* ]] || return 1
  [[ "$section" == *'失敗した run の URL'* ]] || return 1
  [[ "$section" == *'成功として書かない'* ]] || return 1
  [[ "$section" == *'作業者が PR に載せた証拠'* ]] || return 1
  [[ "$section" == *'「テストが通った」だけは証拠にならない'* ]] || return 1
}

@test "human-merge note carries the CI state when CI is failing or undecided" {
  section="$(human_merge_paragraph)"
  [[ -n "$section" ]] || return 1
  [[ "$section" == *'CI の状態'* ]] || return 1
  [[ "$section" == *'失敗か未決着'* ]] || return 1
  [[ "$section" == *'見張りが結論を出すまでマージしない'* ]] || return 1
}

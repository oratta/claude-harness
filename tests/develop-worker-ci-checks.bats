#!/usr/bin/env bats
# issue #508: (3a) の検査指示と return 契約を固定する。
# issue #1211: テストの全体実行は手元で回さず CI に任せる（作業者・レビュアー・ゲートの担当）。

setup() {
  REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  WORKER="$REPO_ROOT/plugins/dev-workflow/skills/develop/references/roles/worker/implement.md"
  REVIEWER_BRIEF="$REPO_ROOT/plugins/dev-workflow/skills/pr-review-gate/stages/reviewer-brief.md"
  PASS="$REPO_ROOT/plugins/dev-workflow/skills/pr-review-gate/stages/pass.md"
}

common_principles() {
  awk '$0 == "**全経路共通の大原則**:" {printing=1; next} /^\*\*G から一覧を求められた指摘/ {printing=0} printing' "$WORKER"
}

return_contract() {
  awk '/^\*\*\(3a\) の return に書くこと/ {printing=1; next} /^## \(3b\)/ {printing=0} printing' "$WORKER"
}

reviewer_stance() {
  awk '/^#### 2-1\. / {printing=1; next} /^\*\*レビュアー向け指示ブロック\*\*/ {printing=0} printing' "$REVIEWER_BRIEF"
}

pass_step4() {
  awk '/^### 4\. 動作確認/ {printing=1; next} /^### 5\. / {printing=0} printing' "$PASS"
}

human_merge_paragraph() {
  awk 'BEGIN {RS=""} /マージは人間の操作待ち/' "$PASS"
}

@test "worker runs the full test locally only when no CI job runs it" {
  section="$(common_principles)"
  [[ "$section" == *'全体のテストを回すジョブが無い'* && "$section" == *'手元で全体を実行する'* ]] || return 1
  [[ "$section" == *'Draft'* ]] || return 1
}

@test "return lists collected checks and each result without treating missing tools as success" {
  section="$(return_contract)"
  [[ "$section" == *'収集した検査コマンド'* && "$section" == *'各 exit code'* ]] || return 1
  [[ "$section" == *'未導入'* && "$section" == *'合格扱いしない'* ]] || return 1
  [[ "$section" != *'openspec validate'* ]] || return 1
  [[ "$section" == *'changed-tests-check.py'* ]] || return 1
  [[ "$section" == *'関係するテストを探したコマンド'* ]] || return 1
  [[ "$section" == *'CI に任せた検査'* && "$section" == *'ジョブ名'* ]] || return 1
  [[ "$section" != *'フルテストを回し直す'* ]] || return 1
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

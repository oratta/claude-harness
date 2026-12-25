#!/usr/bin/env bats
#
# 仕様化判断の記録と、書いた仕様の実装前レビュー（issue #191 → #203 で develop 構造に移行）
#
# 仕様レビュー（references/roles/spec-reviewer.md の R1）まわりの決まりを検証する。
# 事前分類に当たる変更は APPROVE まで実装せず、当たらなければ理由つきで省略すること、
# 戻し経路での事前分類の当て直し、往復の上限、指摘の条件を決める段。
# 既存文（事前分類節・残量モード行）で偽合格しないよう、節を切り出してから grep する。
#
# spec: dev-workflow-spec-review, dev-workflow-develop

setup() {
  PLUGIN_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  PLUGIN_ROOT="$(cd "${PLUGIN_DIR}/../.." && pwd)"
  SKILL="${PLUGIN_DIR}/skills/develop/SKILL.md"
  WORKER="${PLUGIN_DIR}/skills/develop/references/roles/worker/spec.md"
  FIX_CHECK="${PLUGIN_DIR}/skills/develop/references/fix-check.md"
  CRITERIA="${PLUGIN_DIR}/skills/develop/references/spec-decision.md"
  BUDGET_DC="${PLUGIN_DIR}/skills/develop/references/decision-criteria.md"
  MANIFEST="${PLUGIN_DIR}/.claude-plugin/plugin.json"
  MARKETPLACE="${PLUGIN_ROOT}/.claude-plugin/marketplace.json"
}

section() { awk -v h="## $2" 'index($0, h)==1 && $0 !~ /^### /{f=1; print; next} /^## /{f=0} f' "$1"; }

# SKILL.md の 1 ループ節
loop_sec() { section "$SKILL" '1 ループ'; }

# SKILL.md の実行モード節
mode_sec() { section "$SKILL" '実行モード'; }

# fix-check.md の条件の確かめの節（#1121）
fix_cond_sec() { section "$FIX_CHECK" '残った指摘の条件を確かめる'; }

# SKILL.md の 1 ループの (2)
step2_sec() { loop_sec | awk '/^\(2\) /{f=1} /^\(3\) /{f=0} f'; }

# --- Requirement: 書いた仕様は実装前に別コンテキストがレビューする ---

@test "loop: references spec-reviewer.md and blocks apply until APPROVE is recorded" {
  loop_sec | grep -q 'references/roles/spec-reviewer.md'
  loop_sec | grep -q 'APPROVE'
  loop_sec | grep -qE 'まで.*(apply|実装).*(進まない|進めない|進んではならない|入らない|再開しない)'
}

@test "loop: recovery paths re-apply the pre-class before waiting for R1" {
  D="${PLUGIN_DIR}/skills"
  check() {
    local f="$1" marker="$2" line
    line=$(grep -F -- "$marker" "$f")
    [ -n "$line" ] || { echo "no line with '$marker' in $f"; return 1; }
    printf '%s\n' "$line" | grep -qF '事前分類' || { echo "no 事前分類 in $f"; return 1; }
    [ "${3:-}" = "no-skip" ] && return 0
    printf '%s\n' "$line" | grep -qF '仕様レビュー: 省略' || { echo "no skip in $f"; return 1; }
  }
  check "$D/pr-review-gate/stages/prepare-scenario.md" '本体は W を `段: spec` で再開して `変えるテスト:` の行を足した'
  check "$D/develop/references/roles/gate-runner.md" '本体は W を `段: spec` で再開して `変えるテスト:` の行を足した'
  # #2077: 本文の (4) は 1 行に縮め、省略の中身は gate-runner.md（上で検査）にだけ残した
  check "$SKILL" '`原因: 変えるテストの記録漏れ` は W を `段: spec` で再開' no-skip
  check "$WORKER" 'ゲートが `原因: 変えるテストの記録漏れ` で戻したときは'
  check "$D/develop/references/light-path.md" '関係がある、または無関係と判断できない場合は'
}

@test "loop: a yes-decision change outside the pre-classes skips R1 and records the skip with a reason" {
  yes_line="$(loop_sec | grep -F '「する」なら')"
  printf '%s' "$yes_line" | grep -qF '事前分類'
  # #2077: 「当たれば R1 を起こし、外れれば省略」に言い換えた
  printf '%s' "$yes_line" | grep -qF '事前分類に当たれば R1 を起こし'
  printf '%s' "$yes_line" | grep -qF '外れれば `仕様レビュー: 省略`'
  printf '%s' "$yes_line" | grep -qF '`理由:`'
  loop_sec | grep -E 'まで.*実装.*進めない' | grep -qF '理由つきの省略'
}

#!/usr/bin/env bats
#
# develop スキルの役割別指示書（W / R1 / G）の構造検証（issue #203）
#
#   references/roles/worker/*.md      W: 仕様化判断の記録・Draft PR 記録先の作成順序・TDD（索引は references/roles/worker.md、#556）
#   references/pre-classification.md  事前分類表（#556 で worker.md から移した）
#   references/roles/spec-reviewer.md R1: 6 観点（守備範囲を含む）・読み取り専用・2 周キャップ・結果書式・判断記録の契約
#   references/roles/gate-runner.md   G: pr-review-gate 手順 1〜5・Codex の呼び方・needs-reviewer・failed の原因分類
#
# spec: dev-workflow-develop, dev-workflow-spec-review

load lib/gate-docs

setup() {
  export LC_ALL=C.UTF-8
  PLUGIN_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  DECLARATIONS="${PLUGIN_DIR}/skills/pr-review-gate/declarations.md"
  REVIEW_RUN="${PLUGIN_DIR}/skills/pr-review-gate/stages/review-run.md"
  REVIEWER_BRIEF="${PLUGIN_DIR}/skills/pr-review-gate/stages/reviewer-brief.md"
  PASS_STAGE="${PLUGIN_DIR}/skills/pr-review-gate/stages/pass.md"
  ROLES="${PLUGIN_DIR}/skills/develop/references/roles"
  W_SPEC="${ROLES}/worker/spec.md"
  REVIEWER="${ROLES}/spec-reviewer.md"
  GATE="${ROLES}/gate-runner.md"
  gate_test_docs
}

# G の否定の検査（その文言が G の読むどこにも無いこと）は gate-runner.md と段のファイル全部で見る
gate_all() { cat "$ALL_GATE_DOCS"; }

load lib/develop-docs
section() { awk -v h="## $2" 'index($0, h)==1 && $0 !~ /^### /{f=1; print; next} /^## /{f=0} f' "$1"; }

@test "worker: records the spec decision with the exact first-line regex via gh, and does not proceed before" {
  grep -qF '^仕様化判断: (する|しない)$' "$W_SPEC"
  grep -qE 'gh (issue|pr) comment' "$W_SPEC"
  grep -qE '記録(する|して)(前|まで)|記録せずに.*進(ま|んでは)' "$W_SPEC"
}

@test "worker: openspec CLI degraded path returns to main for the same spec review" {
  s="$(section "$W_SPEC" '仕様化する場合（(1) の終わり）')"
  grep -qF '1 行目が `仕様シナリオ`' <<<"$s"
  grep -F '投稿したら本体に return し' <<<"$s" | grep -q '仕様レビュー'
  if grep -qF 'openspec CLI' "$W_SPEC"; then echo "worker/spec.md still has the openspec CLI path"; return 1; fi
}

@test "reviewer: result comment format and posting steps" {
  grep -qF '^仕様レビュー: (APPROVE|REQUEST_CHANGES)$' "$REVIEWER"
  grep -qE 'gh (issue|pr) comment' "$REVIEWER"
  grep -qE '周回|周目' "$REVIEWER"
}

@test "reviewer: decision-record contract (latest one wins, Closes/Fixes/Refs, PR comments fallback)" {
  section "$REVIEWER" '判断記録の契約' | grep -q '最新'
  section "$REVIEWER" '判断記録の契約' | grep -qE 'Closes.*Fixes.*Refs|Refs.*Closes'
  section "$REVIEWER" '判断記録の契約' | grep -q 'PR 自身のコメント'
  section "$REVIEWER" '判断記録の契約' | grep -qF '^仕様化判断: (する|しない)$'
}

# ===== 指摘の仕分け表（issue #354）=====

@test "gate-runner (#355): first-pass tables are mechanically checked before triage" {
  first="$(section "$GATE" '一周目の三表を機械照合する')"
  [ -n "$first" ] || { echo 'no first-pass reconciliation section'; return 1; }
  for token in '受け入れ条件' '変更点 ID' 'review-hit-set.py' '全ヒット集合' '固定した PR diff' '全ハンク' '指摘の仕分け前'; do
    grep -qF "$token" <<<"$first" || { echo "missing: $token"; return 1; }
  done
}

@test "gate-runner (#166): the pass stage row and the Status-field index both name the 4-2 failed" {
  g="$(cat "$GATE")"
  grep -E '^\| 合格処理 \|' "$GATE" | grep -qF 'failed（確かめ方の非 0、手順 4-2 の食い違い、または'
  grep -F 'Status ごとの欄の書式は各段の' "$GATE" | grep -qF '`failed`（手順 4-2 の説明の食い違い）が `stages/pass.md`'
}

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

@test "gate-runner (#582): after the hold release, pass enters step 5 only when a risk declaration for the current HEAD exists" {
  inp="$(awk '/^### この段で起こされたときの入力/{f=1;next} /^##/{f=0} f' "$PASS_STAGE")"
  # 照合と振り分けのあとは段で見分け、保留の解除が返す `次の段: 合格処理` と重ならない
  grep -qF '前の Gate Result が `段: 照合と振り分け`' <<<"$inp"
  if grep -qF '前の Gate Result が `次の段: 合格処理`' <<<"$inp"; then echo "overlapping entry"; return 1; fi
  rel="$(echo "$inp" | grep -F '段: 保留の解除')"
  grep -qF '`## リスク宣言`' <<<"$rel"
  grep -qF '真正性確認' <<<"$rel"
  grep -qF '`declarations.md` の手順 3' <<<"$rel"
}

# ===== 論点なしの確認（issue #1653）=====

@test "gate-runner (#1653): Status list and next-stage table carry needs-no-point-check routed to the pass stage" {
  common="$(awk '/^## Gate Result/{f=1} f&&/^```$/{exit} f' "$GATE")"
  echo "$common" | grep -E '^- Status: ' | grep -qF 'needs-no-point-check'
  grep -qxF '| needs-no-point-check | `合格処理` |' "$GATE"
  grep -F 'Status ごとの欄の書式は' "$GATE" | grep -qF '`needs-no-point-check` は `stages/hold.md`'
}

@test "gate-runner (#1653): the pass rows take the no-point check record" {
  row="$(grep -E '^\| 合格処理 \|' "$GATE")"
  grep -qF '論点なしの確認を受け取ったとき' <<<"$row"
  grep -qF '論点なしの確認の記録の URL' <<<"$row"
  grep -qF '`needs-no-point-check`' <<<"$row"
  rf="$(grep -E '^\| 合格処理（手順 3' "$GATE")"
  grep -qF '`needs-no-point-check` を返すとき' <<<"$rf"
}

@test "gate-runner (#166): the pass stage row and the Status-field index both name the 4-2 failed" {
  g="$(cat "$GATE")"
  grep -E '^\| 合格処理 \|' "$GATE" | grep -qF 'failed（確かめ方の非 0、手順 4-2 の食い違い、または'
  grep -F 'Status ごとの欄の書式は各段の' "$GATE" | grep -qF '`failed`（手順 4-2 の説明の食い違い）が `stages/pass.md`'
}

#!/usr/bin/env bats
#
# product-handover プラグインの構造テスト（issue #206）
#
# agent-owner を product-handover に作り直す変更の受け入れ条件を固定する:
#   (a) 旧 plugins/agent-owner/ が消えていること
#   (b) product-handover が「法務ドラフト・サポート窓口・教訓ログ」の雛形と
#       README / plugin.json だけで構成されること（オーケストレーターを持たない）
#   (c) marketplace.json が product-handover に差し替わり agent-owner を含まないこと
#   (d) 旧名の参照が repo に残っていないこと。例外は2つだけで、移行手順を書く
#       CHANGELOG.md と、その不在を検査する本テスト自身
#
# テスト名は ASCII のみ（bats はマルチバイトのテスト名を扱えない）。

setup() {
  PLUGIN_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  REPO_ROOT="$(cd "${PLUGIN_DIR}/../.." && pwd)"
  MARKETPLACE="${REPO_ROOT}/.claude-plugin/marketplace.json"
  TPL="${PLUGIN_DIR}/templates"
}

# --- (a) 旧プラグインの削除 ---

@test "old plugins/agent-owner directory is gone" {
  [ ! -e "${REPO_ROOT}/plugins/agent-owner" ]
}

# --- (b) 新プラグインの構成 ---

@test "plugin.json parses, name is product-handover, no version (issue #447)" {
  local pj="${PLUGIN_DIR}/.claude-plugin/plugin.json"
  [ -f "$pj" ]
  run jq . "$pj"
  [ "$status" -eq 0 ]
  [ "$(jq -r .name "$pj")" = "product-handover" ]
  jq -e 'has("version") | not' "$pj" >/dev/null
}

@test "README.md exists" {
  [ -f "${PLUGIN_DIR}/README.md" ]
}

@test "legal draft templates exist (terms, privacy, refund)" {
  [ -f "${TPL}/legal/terms.md" ]
  [ -f "${TPL}/legal/privacy-policy.md" ]
  [ -f "${TPL}/legal/refund-policy.md" ]
}

@test "legal drafts are marked as pre-review drafts" {
  for f in terms privacy-policy refund-policy tokushoho; do
    grep -q "ドラフト" "${TPL}/legal/${f}.md"
  done
}

@test "support desk template exists" {
  [ -f "${TPL}/support-desk.md" ]
}

# --- (b') issue #214 で足した2雛形: 特商法表記とインシデント対応手順書 ---

@test "tokushoho template exists and is a pre-review draft" {
  [ -f "${TPL}/legal/tokushoho.md" ]
  head -1 "${TPL}/legal/tokushoho.md" | grep -q "ドラフト"
  grep -q "レビュー前" "${TPL}/legal/tokushoho.md"
}

@test "tokushoho forbids the LLM from guessing operator details" {
  grep -q "推測で埋めてはならない" "${TPL}/legal/tokushoho.md"
  grep -q "<!-- 人間が穴埋め" "${TPL}/legal/tokushoho.md"
}

@test "tokushoho has the article 11 disclosure sections" {
  local f="${TPL}/legal/tokushoho.md"
  for h in 事業者名 所在地 電話番号 メールアドレス 販売責任者 販売価格 商品代金以外の必要料金 支払方法 支払時期 引渡時期 返品 動作環境; do
    grep -Eq "^## [0-9]+\. .*${h}" "$f"
  done
}

@test "tokushoho defers refund conditions to refund-policy" {
  grep -q "refund-policy.md" "${TPL}/legal/tokushoho.md"
  grep -q "tokushoho.md" "${TPL}/legal/refund-policy.md"
}

@test "incident runbook template exists and is a pre-review draft" {
  [ -f "${TPL}/ops/incident-runbook.md" ]
  head -1 "${TPL}/ops/incident-runbook.md" | grep -q "ドラフト"
  grep -q "レビュー前" "${TPL}/ops/incident-runbook.md"
}

@test "incident runbook states the PPC reporting deadlines and user notification" {
  local f="${TPL}/ops/incident-runbook.md"
  grep -q "個人情報保護委員会" "$f"
  grep -Eq "3〜5 ?日" "$f"
  grep -Eq "30 ?日" "$f"
  grep -Eq "60 ?日" "$f"
  grep -q "本人への通知" "$f"
}

@test "incident runbook has the required sections" {
  local f="${TPL}/ops/incident-runbook.md"
  for h in 検知 初動 影響範囲の特定 報告と通知 事後対応と再発防止 連絡先一覧; do
    grep -Eq "^## [0-9]+\. .*${h}" "$f"
  done
}

@test "incident runbook is reachable from privacy policy and support desk" {
  grep -q "incident-runbook.md" "${TPL}/legal/privacy-policy.md"
  grep -q "incident-runbook.md" "${TPL}/support-desk.md"
}

@test "incident runbook covers pre-acquisition leaks in both detection and 4.1 (issue #628)" {
  local f="${PLUGIN_DIR}/templates/ops/incident-runbook.md"
  # 検知節の切り分け（4.1 より前）と 4.1 以降の両方に入っていること
  local detect report
  detect="$(sed -n '/^## 1\./,/^## 2\./p' "$f")"
  report="$(sed -n '/^### 4\.1/,/^### 4\.2/p' "$f")"
  echo "$detect" | grep -qE '取得しようとしている|取得予定|取得前'
  echo "$report" | grep -qE '取得しようとしている|取得予定|取得前'
  grep -q '該当性の判断は人間と専門家が行う' "$f"
}

@test "tokushoho address is the actually-active address only (issue #628)" {
  local f="${PLUGIN_DIR}/templates/legal/tokushoho.md"
  [ "$(grep -c '登記上または' "$f")" -eq 0 ]
  grep -q '現に活動している住所' "$f"
  grep -q '活動実態と一致' "$f"
  grep -q '専門家レビュー' "$f"
}

@test "plugin README explains replacing relative references on deployment (issue #628)" {
  grep -q 'incident-runbook.md' "${PLUGIN_DIR}/README.md"
  grep -q '相対参照' "${PLUGIN_DIR}/README.md"
}

@test "top-level README counts four templates (issue #628)" {
  [ "$(grep -c '雛形3種' "${REPO_ROOT}/README.md")" -eq 0 ]
  grep -q '雛形4種だけ' "${REPO_ROOT}/README.md"
}

@test "autonomy lessons template exists" {
  [ -f "${TPL}/autonomy-lessons-skeleton.md" ]
}

@test "no orchestrator skill remains" {
  [ ! -d "${PLUGIN_DIR}/skills" ]
  run jq -e '.skills' "${PLUGIN_DIR}/.claude-plugin/plugin.json"
  [ "$status" -ne 0 ]
}

@test "no dependency on the loops dev-agent-install command" {
  # 検査するのは「現に依存しているか」なので、稼働する部品（雛形・plugin.json・README）だけを見る。
  # tests/ と CHANGELOG.md は依存を外したこと自体を記録するため旧コマンド名を持つ。
  run bash -c "grep -rn 'dev-agent-install' '${TPL}' '${PLUGIN_DIR}/README.md' '${PLUGIN_DIR}/.claude-plugin/plugin.json'"
  [ "$status" -ne 0 ]
}

@test "README states the default SACRED range of the auto-merge template (issue #2305)" {
  local readme="${PLUGIN_DIR}/README.md"
  local workflow="${PLUGIN_DIR}/../dev-workflow/templates/auto-merge/.github/workflows/auto-merge.yml"
  # README が書く範囲の前提。テンプレートの既定が変わったら README も直す
  grep -qF "SACRED='^\.github/workflows/|^\.claude/(settings[^/]*\.json$|hooks/)'" "$workflow"
  local para
  para="$(awk '/dev-workflow の既定/,/^$/' "$readme")"
  [ -n "$para" ]
  grep -qF '`.github/workflows/`・`.claude/settings*.json`・`.claude/hooks/`' <<<"$para"
  # CLAUDE.md と憲法 doc は既定に含まれず、人間マージにしたければ自分で足すと読める
  grep -qF '`CLAUDE.md`・スキル・手順書は既定に含まれず' <<<"$para"
  ! grep -qF '自己言及コア' "$readme" || return 1
  ! grep -qF '憲法 doc' "$readme" || return 1
}

@test "auto-merge wiring templates are not duplicated here" {
  run bash -c "find '${TPL}' -name 'auto-merge.yml' -o -name 'staging-smoke.yml' -o -name 'settings-permissions-deny.json' | grep ."
  [ "$status" -ne 0 ]
}

@test "README states the setup order and the repo-side / resident-side split" {
  local readme="${PLUGIN_DIR}/README.md"
  grep -q "infra" "$readme"
  grep -q "dev-workflow" "$readme"
  grep -q "auto-merge" "$readme"
  grep -q "product-handover" "$readme"
  grep -q "SNS" "$readme"
  grep -q "住人側" "$readme"
  # 公開版の README は固有名（flatmate・new-resident・sns-autopilot）を持たない（#1168）
  ! grep -q -e "new-resident" -e "flatmate" -e "sns-autopilot" "$readme" || return 1
}

# --- (c) marketplace.json ---

@test "marketplace.json lists product-handover and not agent-owner" {
  run jq -e '.plugins[] | select(.name == "product-handover")' "$MARKETPLACE"
  [ "$status" -eq 0 ]
  run jq -e '.plugins[] | select(.name == "agent-owner")' "$MARKETPLACE"
  [ "$status" -ne 0 ]
  [ "$(jq -r '.plugins[] | select(.name == "product-handover") | .source' "$MARKETPLACE")" = "./plugins/product-handover" ]
}

@test "marketplace.json bundles reference product-handover only" {
  run jq -e '.bundles[] | select(.plugins | index("agent-owner"))' "$MARKETPLACE"
  [ "$status" -ne 0 ]
  run jq -e '.bundles[] | select(.name == "all") | select(.plugins | index("product-handover"))' "$MARKETPLACE"
  [ "$status" -eq 0 ]
}

# --- (d) 旧名の残存 ---

@test "no old plugin name references remain outside changelog and this suite" {
  # 見る場所を列挙する許可リストではなく、repo 全体から2ファイルを除く除外リスト方式にする。
  # 許可リストだと .github/ や openspec/ など新しい場所への再混入を捕まえられない。
  # 除外は2つだけ: 移行手順を書く CHANGELOG.md と、旧名を検査語として持つ本テスト自身。
  # _longruns/ は過去の自律実行のアーカイブなので対象外（scripts/test.sh の除外と同じ理由）。
  # .claude/worktrees/ はサブエージェント用に埋め込まれた別チェックアウトで、.gitignore 済み。
  # この repo のファイルではないので、そこに残る旧名は「再混入」ではない。
  # 除外は行頭アンカー付きで書く（部分一致だと他所の同名ファイルまで隠れる）。
  # grep -r の出力は実装により './' が付く場合と付かない場合があるので両方を受ける。
  run bash -c "cd '${REPO_ROOT}' && grep -rn 'agent-owner' . --exclude-dir=.git --exclude-dir=_longruns | grep -vE '^[.]?/?([.]claude/worktrees/|plugins/product-handover/(CHANGELOG[.]md|tests/plugin-structure[.]bats):)'"
  [ "$status" -ne 0 ]
}

@test "CHANGELOG documents the uninstall/install migration steps" {
  local cl="${PLUGIN_DIR}/CHANGELOG.md"
  [ -f "$cl" ]
  grep -q "plugin uninstall agent-owner@oratta-claude-harness" "$cl"
  grep -q "plugin install product-handover@oratta-claude-harness" "$cl"
}

#!/usr/bin/env bats
#
# pr-body-format: エージェントが書く PR / issue 本文フォーマット（issue #47。
# #205 で loops から dev-workflow/references へ移設）
#
# reference は実行コードではないため、仕様（5 セクション順・翻訳例・軽量モード・
# 2 節追加・参照配線）の記述が存在することを grep で検証する。
#
# spec: dev-workflow-shared-references（旧 loops-pr-body-format の reference 要件を引き継ぐ）

setup() {
  PLUGIN_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  REF="${PLUGIN_DIR}/references/pr-body-format.md"
  ISSUEIFY="${PLUGIN_DIR}/skills/issueify/SKILL.md"
}

# --- Requirement: PR 本文フォーマット reference ---

# spec: split-pr-on-growth（区切りの PR は Refs で issue を閉じず、最後の PR だけが Closes で閉じる）
@test "reference: split PRs use Refs, copy the criteria verbatim and leave Closes to the last PR" {
  grep -q '## 区切りの PR の本文' "$REF"
  grep -q '`Refs #<番号>` にし、`Closes`・`Fixes` を書かない' "$REF"
  grep -q '`## この PR で満たす受け入れ条件` の節を置き、記録先の受け入れ条件のうちこの PR で満たすものを原文のまま写す' "$REF"
  grep -q '最後の PR だけが今までどおり `Closes #<番号>`' "$REF"
}

#!/usr/bin/env bats
#
# casting-delegation: 委任＝「許可ツール × 任された観点」の定義正本・委任宣言の書式・
# /casting:policy-interview・返信前チェック手順③のツール側確認（issue #207）
# spec: openspec/specs/casting-delegation/spec.md
#   Requirement: 委任の定義正本 / 委任宣言の書式と置き場 /
#                /casting:policy-interview による policy 文書の対話生成 /
#                全文未把握の外部規約を前提として書ける /
#                返信前チェック手順③でツール側も確認する
# テスト名は ASCII のみ（bats はマルチバイトのテスト名を扱えない）。

setup() {
  PLUGIN_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  REPO_ROOT="$(cd "${PLUGIN_DIR}/../.." && pwd)"
  TEMPLATE="${PLUGIN_DIR}/templates/delegation.md"
  INTERVIEW="${PLUGIN_DIR}/commands/policy-interview.md"
  INJECTION="${PLUGIN_DIR}/catalog/injection.md"
  RULE="${REPO_ROOT}/rules/perspective-casting.md"
  PLUGIN_JSON="${PLUGIN_DIR}/.claude-plugin/plugin.json"
}

has() { LC_ALL=C grep -qF -- "$2" "$1"; }

# --- Scenario: 定義正本に 2 プリミティブと正本の所在が書かれている ---

@test "delegation template: carries catalog_version 1 front matter" {
  head -3 "$TEMPLATE" | grep -qx 'catalog_version: 1'
}

# --- Scenario: コマンド定義が存在し手順を持つ ---

@test "policy-interview: command file has the right name" {
  [ -f "$INTERVIEW" ]
  head -5 "$INTERVIEW" | grep -q '^name: casting:policy-interview$'
}

# --- Scenario: 対応表に無い観点は生成しない ---

@test "plugin.json: registers the policy-interview command" {
  has "$PLUGIN_JSON" "./commands/policy-interview.md"
}

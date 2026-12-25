#!/usr/bin/env bats
# shipped-text-no-openspec-commands.bats — 配る文が openspec のコマンドを指さないことを確かめる（issue #2037）
#
# 常時注入の文・全員に配るルール・ほかのプラグインの文は、openspec を入れていない環境で
# 存在しないコマンド（/opsx:explore・/opsx:archive・opsx proposal）へ誘導してはいけない。
# このファイル自身が同じ grep に当たらないよう、パターンは分割して持つ。
# 履歴の記録（CHANGELOG.md と changes/）は当時の事実なので対象にしない。
#
# テスト名は ASCII のみ（bats はマルチバイトのテスト名を扱えない。既存スイートと同じ制約）。

setup() {
  REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
}

@test "shipped text does not point at openspec commands" {
  local head='opsx:' tail='(explore|archive)' alt='opsx pro' alt2='posal'
  run git -C "$REPO_ROOT" grep -n -E "${head}${tail}|${alt}${alt2}" -- plugins rules README.md \
    ':!plugins/*/CHANGELOG.md' ':!plugins/*/changes/*'
  [ "$status" -eq 1 ] || { printf '%s\n' "$output" >&2; return 1; }
}

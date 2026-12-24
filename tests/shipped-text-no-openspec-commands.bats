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

@test "PR operation signal is the same in the rule, the reference and the rules index" {
  local f marker='作業完了（テスト・lint 済み' n
  for f in rules/git-commit-policy.md plugins/dev-workflow/references/commit-and-pr-operations.md rules/README.md; do
    n="$(LC_ALL=C grep -oF -- "$marker" "$REPO_ROOT/$f" | wc -l | tr -d '[:space:]')"
    [ "$n" = "1" ] || { echo "$f: $n" >&2; return 1; }
    if LC_ALL=C grep -F -- "$marker" "$REPO_ROOT/$f" | LC_ALL=C grep -qF 'archive'; then echo "$f の合図の行に archive が残っている" >&2; return 1; fi
  done
}

#!/usr/bin/env bats
# always-on-injection-scope.bats — 常時注入する rules の置き方の検査（issue #260）
#
# テスト名は ASCII のみ（bats はマルチバイトのテスト名を扱えない。既存スイートと同じ制約）。

setup() {
  REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
}

@test "the three always-on rules are real files without a paths frontmatter" {
  local f
  for f in destructive-git-guard.md dev-server.md browser-infra-env-capture.md; do
    [ -f "$REPO_ROOT/rules/$f" ]
    [ ! -L "$REPO_ROOT/rules/$f" ]
    ! grep -q '^paths:' "$REPO_ROOT/rules/$f" || return 1
  done
}

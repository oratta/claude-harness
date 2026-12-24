#!/usr/bin/env bats
#
# 主に問いを返す文章の書き方の正本（output-styles/readable.md）を指すパスの形の検査（issue #1176）。文の良し悪しは見ない。
#
# テスト名は ASCII のみ（bats はマルチバイトのテスト名を扱えない。既存スイートと同じ制約）。

setup() {
  REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
}

# 正本を参照する各所。下の `referrers:` のテストが見るファイルの一覧で、ここに無いファイルは見ない
referrers() {
  printf '%s\n' \
    plugins/dev-workflow/skills/develop/SKILL.md \
    plugins/dev-workflow/skills/develop/references/handover.md \
    plugins/dev-workflow/skills/develop/references/channel.md \
    plugins/dev-workflow/skills/develop/references/epic-loop.md \
    plugins/dev-workflow/skills/develop/references/epic-stop.md \
    plugins/dev-workflow/skills/develop/references/epic-merge-wait.md \
    plugins/dev-workflow/skills/develop/references/epic-subagent.md \
    plugins/dev-workflow/skills/develop/references/epic-child-stop.md \
    plugins/dev-workflow/skills/pr-review-gate/stages/hold.md \
    plugins/dev-workflow/skills/pr-review-gate/stages/pass.md \
    plugins/dev-workflow/references/ci-watch.md \
    rules/one-off-no-script.md \
    plugins/dev-workflow/references/one-off-operations.md \
    plugins/casting/skills/casting/SKILL.md \
    rules/perspective-casting.md
}

@test "referrers: readable.md is named by the home path" {
  local f
  while IFS= read -r f; do
    if sed 's|~/\.claude/output-styles/readable\.md||g' "${REPO_ROOT}/$f" | grep -qF 'output-styles/readable.md'; then
      echo "repo-relative path: $f"; return 1
    fi
  done < <(referrers)
}

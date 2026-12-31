#!/usr/bin/env bats
#
# 主に問いを返す文章の書き方の正本（output-styles/readable.md の節 3）と、短い版
# （rules/communication-style.md の 3 番目）と、正本を参照する各所の文面の検査（issue #1176）。
#
# spec: owner-question-style
#
# 守備範囲: 正本と短い版が決まりの語を持つこと、参照先に旧い型の写しと自前の 1 行目の形が
# 残っていないこと、正本を指すパスの形。個々の発言が型を守っているか、文の良し悪しは見ない。
#
# テスト名は ASCII のみ（bats はマルチバイトのテスト名を扱えない。既存スイートと同じ制約）。

setup() {
  REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  READABLE="${REPO_ROOT}/output-styles/readable.md"
  SHORT="${REPO_ROOT}/rules/communication-style.md"
}

# 正本の節 3（`## 3. ` から次の `## ` の手前まで）
section3() {
  awk '/^## 3\. /{f=1; print; next} /^## /{f=0} f' "$READABLE"
}

# 短い版の 3 番目（`3. ` で始まる行）
short3() {
  grep -E '^3\. ' "$SHORT"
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

@test "issue1209: the risk declaration does not demand a made-up risk" {
  local f="${REPO_ROOT}/plugins/dev-workflow/skills/pr-review-gate/declarations.md"
  ! grep -qF 'この形式以外で主にリスク承認を求めない' "$f" || return 1
  ! grep -qF 'というリスクが生まれる' "$f" || return 1
  grep -qF '論点なし' "$f"
  grep -qF '~/.claude/output-styles/readable.md' "$f"
  # 照合される行頭と行は変えない
  grep -qF 'リスクなし — この変更で' "$f"
  grep -qxF '主のリスク許容が必要。' "$f"
  grep -qF '対象 HEAD: <$HEAD_SHA 40桁フル>' "$f"
}

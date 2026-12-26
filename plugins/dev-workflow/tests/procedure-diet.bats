#!/usr/bin/env bats
#
# procedure-diet スキルとコマンド（#1688）: 登録と、手順の欠かせない要素が本文にあること

setup() {
  PLUGIN_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  SKILL="${PLUGIN_DIR}/skills/procedure-diet/SKILL.md"
  COMMAND="${PLUGIN_DIR}/commands/procedure-diet.md"
  MANIFEST="${PLUGIN_DIR}/.claude-plugin/plugin.json"
}

@test "skill and command exist" {
  [ -f "$SKILL" ]
  [ -f "$COMMAND" ]
}

@test "manifest: procedure-diet is registered in skills and commands" {
  python3 - "$MANIFEST" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
assert "./skills/procedure-diet" in d["skills"], d["skills"]
assert "./commands/procedure-diet.md" in d["commands"], d["commands"]
PY
}

@test "command: thin wrapper that reads the skill; no argument means the develop procedures" {
  grep -q 'skills/procedure-diet/SKILL.md' "$COMMAND"
  grep -q 'Skill tool は使わないこと' "$COMMAND"
  grep -q 'develop の手順書' "$COMMAND"
  grep -q 'plugins/dev-workflow/skills/develop/' "$SKILL"
  grep -q 'plugins/dev-workflow/references/' "$SKILL"
  grep -q 'skills/pr-review-gate/' "$SKILL"
}

@test "skill: is at most 200 lines" {
  [ "$(wc -l < "$SKILL")" -le 200 ]
}

@test "skill: the seven steps are present with their key words" {
  grep -q '^| 1 | 対象の今の大きさ' "$SKILL"
  grep -q '^| 2 | Claude Code の最新の仕様' "$SKILL"
  grep -q '^| 3 | 対象を「だれがどの場面で読むか」' "$SKILL"
  grep -q '^| 4 | 書き換えの足かせ' "$SKILL"
  grep -q '^| 5 | 進行中の PR と未着手の issue' "$SKILL"
  grep -q '^| 6 | 子 issue に分ける' "$SKILL"
  grep -q '^| 7 | 主に案を出し' "$SKILL"
  grep -q 'claude-code-guide' "$SKILL"
  grep -q 'changelog' "$SKILL"
  grep -q 'injection-budget.txt' "$SKILL"
  grep -q 'auto-merge.yml' "$SKILL"
  grep -q 'blocked_by' "$SKILL"
  grep -q '触るファイルが重ならないこと' "$SKILL"
}

@test "skill: requires an explicit model for subagents and forbids the top-tier model" {
  grep -q '`model` を必ず明示' "$SKILL"
  grep -q '最上位モデル' "$SKILL"
  grep -q 'fable' "$SKILL"
}

@test "skill: asks the owner before creating the epic and never executes the diet" {
  grep -q '作る前に、必ず主の OK を受ける' "$SKILL"
  grep -q 'OK の前に `gh issue create` を実行しない' "$SKILL"
  grep -q '実行はしない' "$SKILL"
}

@test "skill: decision rules (no numeric target, unverified estimates, resend on missing report)" {
  grep -q '削減目標の数字は置かない' "$SKILL"
  grep -q '調査役の見込みで未検証' "$SKILL"
  grep -q 'SendMessage' "$SKILL"
  grep -q 'git-guard-permit' "$SKILL"
}

@test "step 1 lists every file and counts section characters outside code fences" {
  ! grep -q 'head -40' "$SKILL" || return 1
  cmd="$(grep -o "LC_ALL=C awk '.*' <ファイル> | sort -rn" "$SKILL")"
  printf '## 見出し\n日本語\n```sh\n# not a heading\n```\n## b\n' > "$BATS_TEST_TMPDIR/s.md"
  run bash -c "${cmd/<ファイル>/$BATS_TEST_TMPDIR/s.md}"
  [ "$status" -eq 0 ] || return 1
  [[ "$output" == *"30 ## 見出し"* ]] || { echo "$output"; return 1; }
  [[ "$output" != *"# not a heading"* ]] || return 1
}

@test "step 5 fetches beyond the default limit and reads issue bodies" {
  grep -q 'gh pr list --state open --limit 1000' "$SKILL"
  grep -q 'gh issue list --state open --limit 1000 --json number,title,body' "$SKILL"
}

@test "skill and command allow SendMessage" {
  for f in "$SKILL" "${SKILL%/skills/*}/commands/procedure-diet.md"; do
    grep -q '^allowed-tools:.*SendMessage' "$f" || { echo "$f"; return 1; }
  done
}

#!/usr/bin/env bats
#
# procedure-diet スキルとコマンド（#1688）: 登録と、手順 1 のコマンド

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

@test "step 1 command counts section characters outside code fences" {
  cmd="$(grep -o "LC_ALL=C awk '.*' <ファイル> | sort -rn" "$SKILL")"
  printf '## 見出し\n日本語\n```sh\n# not a heading\n```\n## b\n' > "$BATS_TEST_TMPDIR/s.md"
  run bash -c "${cmd/<ファイル>/$BATS_TEST_TMPDIR/s.md}"
  [ "$status" -eq 0 ] || return 1
  [[ "$output" == *"30 ## 見出し"* ]] || { echo "$output"; return 1; }
  [[ "$output" != *"# not a heading"* ]] || return 1
}

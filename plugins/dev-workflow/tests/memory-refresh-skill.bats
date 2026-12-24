#!/usr/bin/env bats
#
# memory-refresh スキルとコマンド（#295）: 登録と、控えを作るコマンドの実行（承認と適用の順は evals/owner-approval-before-apply が見る）

setup() {
  PLUGIN_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  SKILL="${PLUGIN_DIR}/skills/memory-refresh/SKILL.md"
  COMMAND="${PLUGIN_DIR}/commands/memory-refresh.md"
  MANIFEST="${PLUGIN_DIR}/.claude-plugin/plugin.json"
}

@test "skill and command exist" {
  [ -f "$SKILL" ]
  [ -f "$COMMAND" ]
}

@test "manifest: memory-refresh is registered in skills and commands" {
  python3 - "$MANIFEST" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
assert "./skills/memory-refresh" in d["skills"], d["skills"]
assert "./commands/memory-refresh.md" in d["commands"], d["commands"]
PY
}

@test "skill: the backup snippet refuses an existing path and passes on a fresh one" {
  work="$(mktemp -d)"
  mkdir -p "$work/memory" && printf 'x\n' > "$work/memory/a.md"
  snippet="$(awk '/^B="\$\{M\}\.bak-/{p=1} p{print} /^else echo "STOP/{exit}' "$SKILL")"
  run bash -c "M='$work/memory'; $snippet"
  [[ "$output" == "BACKUP OK: $work/memory.bak-"* ]] || return 1
  bak="${output#BACKUP OK: }"
  [ -f "$bak/a.md" ]
  run bash -c "M='$work/memory'; date() { printf '%s' '${bak##*.bak-}'; }; $snippet"
  [[ "$output" == "STOP: "* ]] || return 1
  [ ! -e "$bak/memory" ]
  rm -rf "$work"
}

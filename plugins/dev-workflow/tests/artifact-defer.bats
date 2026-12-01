#!/usr/bin/env bats
#
# hooks/register.ts（mod）: Artifact ツールの説明文を起動時に読み込ませない（isDeferred）。#1903
# 静的な確認は常に走る。mod を実際に動かす確認は、.ts を読める node が無い環境では skip する。
# 本体が mod を読み込むか・トークンが減るかは、実機の Claude Code で確かめる（ここでは保証しない）。

setup() {
  PLUGIN_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  HOOKS_JSON="${PLUGIN_DIR}/hooks/hooks.json"
  MOD="${PLUGIN_DIR}/hooks/register.ts"
}

@test "hooks.json: modules lists register.ts only, and the file exists" {
  jq -e '.modules == ["./register.ts"]' "$HOOKS_JSON"
  [ -f "$MOD" ]
}

@test "hooks.json: the command hooks remain next to modules" {
  jq -e 'keys == ["hooks", "modules"]' "$HOOKS_JSON"
  # 登録ごとの中身は各 hook のテストが見る。ここは modules と同居できていることだけを見る。
  jq -e '[.hooks[][].hooks[] | select(.type == "command")] | length > 0' "$HOOKS_JSON"
}

@test "register.ts: imports only the claude-code types and targets only Artifact" {
  [ "$(grep -c 'import' "$MOD")" -eq 1 ]
  grep -qxF "import type { Register } from 'claude-code'" "$MOD"
  [ "$(grep -cE '\bon\(' "$MOD")" -eq 1 ]
  grep -qF "on('tool.describe', { tool: 'Artifact' }," "$MOD"
}

@test "register.ts: keeps what next() returned and sets isDeferred" {
  printf 'export const x: number = 1\n' > "${BATS_TEST_TMPDIR}/probe.ts"
  node --input-type=module -e "await import('file://${BATS_TEST_TMPDIR}/probe.ts')" 2>/dev/null \
    || skip "この環境の node は .ts を読み込めない（または node が無い）"
  cp "$MOD" "${BATS_TEST_TMPDIR}/register.mts"
  cat > "${BATS_TEST_TMPDIR}/run.mjs" <<'JS'
import assert from 'node:assert/strict'
import { register } from './register.mts'
const calls = []
register((...args) => calls.push(args))
assert.equal(calls.length, 1)
const [event, matcher, hook] = calls[0]
assert.equal(event, 'tool.describe')
assert.deepEqual(matcher, { tool: 'Artifact' })
const e = { tool: 'Artifact' }
let seen
const out = await hook({}, e, async (a) => { seen = a; return { description: 'd', isDeferred: false, extra: 1 } })
assert.equal(seen, e)
assert.deepEqual(out, { description: 'd', isDeferred: true, extra: 1 })
JS
  run node "${BATS_TEST_TMPDIR}/run.mjs"
  echo "$output"
  [ "$status" -eq 0 ]
}

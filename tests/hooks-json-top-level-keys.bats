#!/usr/bin/env bats
#
# plugins/*/hooks/hooks.json の最上位キー（openspec/specs/artifact-tool-defer）。#1903
# codex-cli は最上位の未知キーを拒否してファイル全体を捨てるので、mod の登録（modules）と
# command hook（hooks）を 1 つのファイルに置かない。.hooks の内側と hooks/codex/hooks.json は見ない。

setup() {
  ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  FIXTURE="${BATS_TEST_TMPDIR}/hooks.json"
}

keys_ok() {
  jq -e 'if has("modules") then (keys - ["description","modules"]) == [] else (keys - ["description","hooks"]) == [] end' "$1"
}

@test "every tracked plugin hooks.json keeps modules and hooks apart" {
  # git ls-files の * は / にも一致するので、Codex の役が使う hooks/codex/hooks.json を除く。
  local files f count=0
  files="$(git -C "$ROOT" ls-files -- 'plugins/*/hooks/hooks.json' ':(exclude)plugins/dev-workflow/hooks/codex/hooks.json')"
  while IFS= read -r f; do
    count=$((count + 1))
    keys_ok "${ROOT}/${f}" || { echo "violation: ${f}"; return 1; }
  done <<<"$files"
  echo "checked: ${count}"
  [ "$count" -ge 6 ]
}

@test "modules next to hooks is rejected" {
  printf '{"modules":["./register.ts"],"hooks":{}}\n' > "$FIXTURE"
  run keys_ok "$FIXTURE"
  [ "$status" -eq 1 ]
}

@test "an unknown top-level key is rejected" {
  printf '{"hooks":{},"x":1}\n' > "$FIXTURE"
  run keys_ok "$FIXTURE"
  [ "$status" -eq 1 ]
}

@test "mistakes inside hooks are not checked here" {
  printf '{"description":"d","hooks":{"NoSuchEvent":[{"hooks":1}]}}\n' > "$FIXTURE"
  run keys_ok "$FIXTURE"
  [ "$status" -eq 0 ]
}

#!/usr/bin/env bats
# openspec 1.3.1 の strict 検証は、要件の見出しの次の本文 1 行目に SHALL か MUST が無いと落ちる（#1553）。
# CLI を取得せずに同じ形を確かめる。

setup() {
  ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
}

@test "every openspec requirement has SHALL or MUST on its first body line (#1553)" {
  run awk '
    FNR == 1 { req = "" }
    /^### Requirement:/ { req = FILENAME ": " $0; next }
    req != "" && NF && $0 !~ /^\*\*[A-Za-z]+\*\*:/ {
      if ($0 !~ /(^|[^A-Za-z])(SHALL|MUST)([^A-Za-z]|$)/ || $0 ~ /^#/) print req
      req = ""
    }
  ' "$ROOT"/openspec/specs/*/spec.md
  [ "$status" -eq 0 ]
  printf '%s\n' "$output"
  [ -z "$output" ]
}

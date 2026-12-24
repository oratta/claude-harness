#!/usr/bin/env bats

setup() {
  ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
}

@test "gate contracts: conditional details remain reachable from their stage" {
  python3 -B "$ROOT/tests/gate_contracts.py" links "$ROOT"
}

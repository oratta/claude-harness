#!/usr/bin/env bats
# scripts/codex-shared-instructions.py and scripts/sync.sh regression tests.
setup() {
  ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
}
@test "codex shared generation and stale artifact detection" {
  python3 -B "$ROOT/tests/test_codex_shared_instructions.py" Shared.test_generation
}
@test "codex explicit sync preserves home bytes and settings" {
  python3 -B "$ROOT/tests/test_codex_shared_instructions.py" Shared.test_sync
}
@test "codex account table rejects invalid input" {
  python3 -B "$ROOT/tests/test_codex_shared_instructions.py" Shared.test_accounts
}
@test "codex unsafe homes fail without overwriting" {
  python3 -B "$ROOT/tests/test_codex_shared_instructions.py" Shared.test_unsafe
}
@test "codex overlays follow permission and revocation" {
  python3 -B "$ROOT/tests/test_codex_shared_instructions.py" Shared.test_overlays
}
@test "codex UTF8 capacity fixed fixture and local discovery" {
  python3 -B "$ROOT/tests/test_codex_shared_instructions.py" Shared.test_capacity
}
@test "codex capacity explicitly rejects all profile arguments" {
  python3 -B "$ROOT/tests/test_codex_shared_instructions.py" Shared.test_profile_rejected
}
@test "codex documented capacity defaults to home for unset and empty CODEX_HOME" {
  python3 -B "$ROOT/tests/test_codex_shared_instructions.py" Shared.test_capacity_documented_default_home
}
@test "codex empty CLAUDE_CONFIG_DIR preserves allowed personal rules" {
  python3 -B "$ROOT/tests/test_codex_shared_instructions.py" Shared.test_empty_claude_config_dir
}
@test "codex generated public and overlay markers fail before writing" {
  python3 -B "$ROOT/tests/test_codex_shared_instructions.py" Shared.test_generated_markers_rejected
}
@test "codex atomic sync retains original bytes and modes on IO failures" {
  python3 -B "$ROOT/tests/test_codex_shared_instructions.py" Shared.test_atomic_sync_failures
}
@test "codex account options require explicit distribution before side effects" {
  python3 -B "$ROOT/tests/test_codex_shared_instructions.py" Shared.test_account_options_require_codex
}

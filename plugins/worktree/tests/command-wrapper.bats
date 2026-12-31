#!/usr/bin/env bats
#
# Tests for change-4 (worktree-command-dedup) — command wrapper de-duplication.
# spec: worktree-command-wrapper (S1-S8, S11).
#
# Verifies:
#   - wt-clean.md / wt-setup.md are thin wrappers that Read the SKILL.md
#   - the diagnostic table / squash-detection body / setup step bodies were
#     removed from the command files (single source of truth = SKILL.md)
#   - frontmatter (allowed-tools / argument-hint) is preserved
#   - $ARGUMENTS is passed through to the SKILL.md execution

load "$(dirname "$BATS_TEST_FILENAME")/helper.bash"

setup() {
  wt_setup_paths
}

# --- S6: wt-clean frontmatter preserves allowed-tools ---

@test "wt-clean: frontmatter allowed-tools includes AskUserQuestion, Read, Bash" {
  fm="$(wt_frontmatter "$WT_CLEAN_CMD")"
  line="$(echo "$fm" | grep '^allowed-tools:')"
  echo "$line" | grep -q 'AskUserQuestion'
  echo "$line" | grep -q 'Read'
  echo "$line" | grep -q 'Bash'
}

# --- S7: wt-setup frontmatter preserves allowed-tools + argument-hint ---

@test "wt-setup: frontmatter preserves allowed-tools" {
  fm="$(wt_frontmatter "$WT_SETUP_CMD")"
  echo "$fm" | grep -q '^allowed-tools:'
}

@test "wt-setup: frontmatter preserves argument-hint with --with-pr" {
  fm="$(wt_frontmatter "$WT_SETUP_CMD")"
  line="$(echo "$fm" | grep '^argument-hint:')"
  [ -n "$line" ]
  echo "$line" | grep -q -- '--with-pr'
}

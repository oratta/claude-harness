#!/usr/bin/env bats
#
# spec-touch-check.sh（issue #191）— 規範を持ちうるパスへの接触と openspec/ 差分の有無を報告する。
# spec: dev-workflow-pr-review-gate「spec-touch-check スクリプトが規範パス接触と openspec 差分を報告する」

setup() {
  PLUGIN_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  SCRIPT="${PLUGIN_DIR}/scripts/spec-touch-check.sh"
  cd "$BATS_TEST_TMPDIR"
}

@test "script exists and is executable" {
  [ -x "$SCRIPT" ]
}

@test "normative path touched without openspec diff -> exit 2" {
  SPEC_TOUCH_FILES=$'docs/foo.md\nlib/a.ts' run "$SCRIPT" owner/repo 1
  [ "$status" -eq 2 ]
  printf '%s\n' "$output" | grep -qx 'SPEC_TOUCH=yes'
  printf '%s\n' "$output" | grep -qx 'OPENSPEC_DIFF=no'
  printf '%s\n' "$output" | grep -qx 'docs/foo.md'
  ! printf '%s\n' "$output" | grep -qx 'lib/a.ts' || return 1
}

@test "openspec diff present -> exit 0" {
  SPEC_TOUCH_FILES=$'docs/foo.md\nopenspec/specs/x/spec.md' run "$SCRIPT" owner/repo 1
  [ "$status" -eq 0 ]
  printf '%s\n' "$output" | grep -qx 'SPEC_TOUCH=yes'
  printf '%s\n' "$output" | grep -qx 'OPENSPEC_DIFF=yes'
}

@test "no normative path touched -> exit 0" {
  SPEC_TOUCH_FILES='lib/a.ts' run "$SCRIPT" owner/repo 1
  [ "$status" -eq 0 ]
  printf '%s\n' "$output" | grep -qx 'SPEC_TOUCH=no'
  printf '%s\n' "$output" | grep -qx 'OPENSPEC_DIFF=no'
}

@test "default normative prefixes include CLAUDE.md and .claude/" {
  SPEC_TOUCH_FILES=$'CLAUDE.md\n.claude/skills/x/SKILL.md' run "$SCRIPT" owner/repo 1
  [ "$status" -eq 2 ]
  printf '%s\n' "$output" | grep -qx 'CLAUDE.md'
  printf '%s\n' "$output" | grep -qx '.claude/skills/x/SKILL.md'
}

@test ".spec-touch-paths replaces the defaults" {
  printf '# comment\nhandbook/\n' > .spec-touch-paths
  SPEC_TOUCH_FILES=$'docs/foo.md\nhandbook/a.md' run "$SCRIPT" owner/repo 1
  [ "$status" -eq 2 ]
  printf '%s\n' "$output" | grep -qx 'SPEC_TOUCH=yes'
  printf '%s\n' "$output" | grep -qx 'handbook/a.md'
  ! printf '%s\n' "$output" | grep -qx 'docs/foo.md' || return 1
}

@test "missing arguments -> exit 1" {
  run "$SCRIPT"
  [ "$status" -eq 1 ]
}

@test "file-name entries match exactly (CLAUDE.md.bak is not a touch)" {
  SPEC_TOUCH_FILES=$'CLAUDE.md.bak\nAGENTS.md.old\ndocs-old/x.md\nscripts.md' run "$SCRIPT" owner/repo 1
  [ "$status" -eq 0 ]
  printf '%s\n' "$output" | grep -qx 'SPEC_TOUCH=no'
}

@test "empty or comment-only .spec-touch-paths -> exit 1 (config error, not fail-open)" {
  printf '# nothing\n\n' > .spec-touch-paths
  SPEC_TOUCH_FILES='docs/foo.md' run "$SCRIPT" owner/repo 1
  [ "$status" -eq 1 ]
}

@test "no readable input -> exit 1 (fail-closed)" {
  SPEC_TOUCH_FILES=$'\n' run "$SCRIPT" owner/repo 1
  [ "$status" -eq 1 ]
}

@test "runs under bash 3.2 semantics (empty arrays with set -u)" {
  SPEC_TOUCH_FILES='lib/a.ts' run /bin/bash "$SCRIPT" owner/repo 1
  [ "$status" -eq 0 ]
}

# --- シナリオの流れ（issue #1977）。spec: dev-workflow-scenario-flow「シナリオの流れの PR は openspec の差分が無いことで落とさない」

@test "--flow scenario: no exit 2 and reports SPEC_FLOW and SHEET_DIFF=no" {
  # --flow は無くなったので exit 1。SHEET_DIFF は --flow なしで常に出る
  SPEC_TOUCH_FILES='scripts/a.sh' run "$SCRIPT" owner/repo 1 --flow scenario
  [ "$status" -eq 1 ]
  SPEC_TOUCH_FILES='scripts/a.sh' run "$SCRIPT" owner/repo 1
  printf '%s\n' "$output" | grep -qx 'SHEET_DIFF=no'
  printf '%s\n' "$output" | grep -qx 'SPEC_TOUCH=yes'
  if printf '%s\n' "$output" | grep -q 'SPEC_FLOW='; then echo "SPEC_FLOW is still reported"; return 1; fi
}

@test "--flow scenario: a change under specs/ reports SHEET_DIFF=yes" {
  SPEC_TOUCH_FILES=$'scripts/a.sh\nspecs/dev-workflow-spec-flow.md' run "$SCRIPT" owner/repo 1
  printf '%s\n' "$output" | grep -qx 'SHEET_DIFF=yes'
}

@test "--flow omitted: same as before (OPENSPEC_DIFF=no and exit 2)" {
  SPEC_TOUCH_FILES='scripts/a.sh' run "$SCRIPT" owner/repo 1
  [ "$status" -eq 2 ]
  printf '%s\n' "$output" | grep -qx 'OPENSPEC_DIFF=no'
  printf '%s\n' "$output" | grep -qx 'SHEET_DIFF=no'
  ! printf '%s\n' "$output" | grep -q 'SPEC_FLOW=' || return 1
}

@test "--flow openspec: same as before (exit 2)" {
  SPEC_TOUCH_FILES='scripts/a.sh' run "$SCRIPT" owner/repo 1 --flow openspec
  [ "$status" -eq 1 ]
}

@test "--flow with an unknown value -> exit 1" {
  SPEC_TOUCH_FILES='scripts/a.sh' run "$SCRIPT" owner/repo 1 --flow other
  [ "$status" -eq 1 ]
}

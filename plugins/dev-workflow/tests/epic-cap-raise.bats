#!/usr/bin/env bats
#
# epic-cap-raise.sh: 親の権限（天井）まで子の PR トークン上限を上げ、4 行コメント・再計測・needs-approval 外しを 1 コマンドで行う。
# gh と pr-token-measure.sh はスタブにする。呼ばれた引数は $CALLS に追記される。
#
# spec: openspec/changes/epic-cap-raise-command（dev-workflow-pr-token-budget）

bats_require_minimum_version 1.5.0

setup() {
  PLUGIN_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  WORK="$(cd "$(mktemp -d)" && pwd -P)"
  SD="${WORK}/scripts"
  mkdir -p "$SD" "${WORK}/references" "${WORK}/bin"
  cp "${PLUGIN_DIR}/scripts/epic-cap-raise.sh" "$SD/" 2>/dev/null || true
  cp "${PLUGIN_DIR}/scripts/token_thresholds.py" "$SD/"
  cp "${PLUGIN_DIR}/references/token-thresholds.json" "${WORK}/references/"
  SCRIPT="${SD}/epic-cap-raise.sh"
  export CALLS="${WORK}/calls"
  : > "$CALLS"
  export EPIC_JSON="${WORK}/epic.jsonl" CHILD_JSON="${WORK}/child.jsonl"
  : > "$EPIC_JSON"; : > "$CHILD_JSON"
  export DEV_WORKFLOW_PR_TOKEN_CAP=30000000
  # gh のスタブ: コメント取得は epic.jsonl / child.jsonl（1 行 1 コメントの JSON）を返し、書き込みは $CALLS に残す
  cat > "${WORK}/bin/gh" <<'SH'
#!/usr/bin/env bash
echo "gh $*" >> "$CALLS"
case "$1 $2" in
  "api repos/o/r/issues/9/comments") cat "$EPIC_JSON" ;;
  "api repos/o/r/issues/5/comments") cat "$CHILD_JSON" ;;
  "issue comment") while [ $# -gt 0 ]; do [ "$1" = "--body" ] && printf '%s' "$2" > "${CALLS}.body"; shift; done ;;
  "issue edit"|"pr edit") exit "${GH_EDIT_EXIT:-0}" ;;
  *) echo "unexpected gh $*" >&2; exit 1 ;;
esac
SH
  cat > "${SD}/pr-token-measure.sh" <<'SH'
#!/usr/bin/env bash
echo "measure $*" >> "$CALLS"
echo '{"total_tokens":1}'
exit "${PM_EXIT:-0}"
SH
  chmod +x "${WORK}/bin/gh" "${SD}/pr-token-measure.sh"
  export PATH="${WORK}/bin:$PATH"
}

teardown() { rm -rf "$WORK"; }

# epic_cap <URL の番号> <値> [投稿者] [2 行目]
epic_cap() { printf '{"a":"%s","u":"%s","b":"%s%s"}\n' "${3:-OWNER}" "https://x/epic-$1" "子の PR トークン権限: $2" "${4:+\\n$4}" >> "$EPIC_JSON"; }
child_cap() { printf '{"a":"OWNER","u":"https://x/c","b":"PR トークン上限: %s\\n決めた人: x"}\n' "$1" >> "$CHILD_JSON"; }
run_raise() { run --separate-stderr "$SCRIPT" --repo o/r --epic 9 --child 5 --decider "親エピック #9 の判断" "$@"; }
no_writes() { ! grep -qE '^(gh issue comment|gh issue edit|gh pr edit|measure)' "$CALLS"; }

@test "raises to the ceiling: posts 4 lines, re-measures, removes the label" {
  epic_cap 1 60000000
  child_cap 30000000
  run_raise --stop-url https://x/stop --codex-home /h1 --session-records /s.jsonl
  [ "$status" -eq 0 ]
  [ "$(sed -n 1p "${CALLS}.body")" = "PR トークン上限: 60000000" ]
  [ "$(sed -n 2p "${CALLS}.body")" = "決めた人: 親エピック #9 の判断" ]
  [ "$(sed -n 3p "${CALLS}.body")" = "権限: https://x/epic-1" ]
  [ "$(sed -n 4p "${CALLS}.body")" = "停止の記録: https://x/stop" ]
  grep -q -- "measure --repo o/r --cap 60000000 --codex-home /h1 --session-records /s.jsonl 5" "$CALLS"
  grep -q "gh issue edit 5 -R o/r --remove-label needs-approval" "$CALLS"
  [[ "$output" == *'"total_tokens":1'* ]] || return 1
}

@test "without --stop-url writes none; with --pr removes the PR label and measures it too" {
  epic_cap 1 60000000
  run_raise --pr 7
  [ "$status" -eq 0 ]
  [ "$(sed -n 4p "${CALLS}.body")" = "停止の記録: なし" ]
  grep -q "measure --repo o/r --cap 60000000 5 7" "$CALLS"
  grep -q "gh pr edit 7 -R o/r --remove-label needs-approval" "$CALLS"
}

@test "reads the latest ceiling by OWNER/MEMBER/COLLABORATOR only" {
  epic_cap 1 60000000
  epic_cap 2 999999999 NONE
  epic_cap 3 100000000 MEMBER "主の発言: 1 億まで"
  run_raise
  [ "$status" -eq 0 ]
  [ "$(sed -n 1p "${CALLS}.body")" = "PR トークン上限: 100000000" ]
  [ "$(sed -n 3p "${CALLS}.body")" = "権限: https://x/epic-3" ]
}

@test "keeps the label and returns the measure exit code when re-measure fails" {
  epic_cap 1 60000000
  PM_EXIT=2 run_raise
  [ "$status" -eq 2 ]
  [ -f "${CALLS}.body" ]
  ! grep -q "remove-label" "$CALLS" || return 1
}

@test "without --decider writes nothing and exits 1" {
  epic_cap 1 60000000
  run --separate-stderr "$SCRIPT" --repo o/r --epic 9 --child 5
  [ "$status" -eq 1 ]
  no_writes
}

@test "without a ceiling comment writes nothing, exits 3 and asks to post one first" {
  run_raise
  [ "$status" -eq 3 ]
  [[ "$stderr" == *"権限コメント"* ]] || return 1
  no_writes
}

@test "a non-numeric ceiling exits 3" {
  epic_cap 1 たくさん
  run_raise
  [ "$status" -eq 3 ]
  no_writes
}

@test "a child already at the ceiling exits 3" {
  epic_cap 1 60000000
  child_cap 60000000
  run_raise
  [ "$status" -eq 3 ]
  no_writes
}

@test "a child without a cap comment is compared with the default cap" {
  epic_cap 1 60000000
  run_raise
  [ "$status" -eq 0 ]
  : > "$CALLS"; : > "$CHILD_JSON"
  DEV_WORKFLOW_PR_TOKEN_CAP=60000000 run_raise
  [ "$status" -eq 3 ]
  no_writes
}

@test "after the ceiling is widened it raises to the new value" {
  epic_cap 1 60000000
  epic_cap 2 100000000 OWNER "主の発言: 1 億までは増やしていい"
  child_cap 60000000
  run_raise
  [ "$status" -eq 0 ]
  [ "$(sed -n 1p "${CALLS}.body")" = "PR トークン上限: 100000000" ]
}

@test "a ceiling wider than the default without the owner line writes nothing and exits 3" {
  epic_cap 1 60000000
  epic_cap 2 100000000 MEMBER "親の判断で広げた"
  child_cap 60000000
  run_raise
  [ "$status" -eq 3 ]
  [[ "$stderr" == *"主の発言:"* ]] || return 1
  no_writes
}

@test "a ceiling at or below the default needs no owner line" {
  epic_cap 1 50000000
  run_raise
  [ "$status" -eq 0 ]
  [ "$(sed -n 1p "${CALLS}.body")" = "PR トークン上限: 50000000" ]
}

@test "a failing label removal does not fail the whole run" {
  epic_cap 1 60000000
  GH_EDIT_EXIT=1 run_raise
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"needs-approval"* ]] || return 1
}

@test "rejects --to" {
  epic_cap 1 60000000
  run_raise --to 100000000
  [ "$status" -eq 1 ]
  no_writes
}

@test "pr-token-budget.md explains the ceiling and the advance permission" {
  f="${PLUGIN_DIR}/skills/develop/references/pr-token-budget.md"
  l="$(grep -F "主に聞かずに上げてよい天井" "$f")"
  grep -qF "超えたら主に聞く" <<<"$l"
  grep -qF '親が `主の発言:` の行つきで権限コメントを投稿し直す' <<<"$l"
  grep -qF "scripts/epic-cap-raise.sh" <<<"$l"
}

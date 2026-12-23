#!/usr/bin/env bats
# 前の仕組みの `主の委任:` コメントがあるエピックで、引き継いでいない知らせを 1 回だけ出す（epic-denylist.sh notice）。
# gh はスタブで、issue view は $ISSUE の JSON に --jq の式を掛けて返す。

bats_require_minimum_version 1.5.0

setup() {
  PLUGIN_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  SCRIPT="$PLUGIN_DIR/scripts/epic-denylist.sh"
  T="$BATS_TEST_TMPDIR"
  export EPIC_STATE_ROOT="$T/state" ISSUE="$T/issue.json" GH_FAIL="$T/gh-fail"
  mkdir -p "$T/bin" "$T/repo"
  cat > "$T/bin/gh" <<'SH'
#!/usr/bin/env bash
if [ "$1 $2" = "issue comment" ]; then echo "https://github.com/o/r/issues/$3#issuecomment-1"; exit 0; fi
[ -f "$GH_FAIL" ] && exit 1
while [ $# -gt 0 ]; do [ "$1" = "--jq" ] && { jq -r "$2" "$ISSUE"; exit $?; }; shift; done
exit 1
SH
  chmod +x "$T/bin/gh"
  export PATH="$T/bin:$PATH"
  unset EPIC_DENYLIST_FILE DEV_WORKFLOW_DENYLIST_PRESET_DIR
  DL="$EPIC_STATE_ROOT/o.r-9/denylist"
  NOTE='前の委任は引き継いでいない。任せるなら「このエピックは任せる」と打つ'
  issue OPEN OWNER '主の委任: リスク許容'
}

dl() { (cd "$T/repo" && bash "$SCRIPT" "$@"); }
issue() { jq -n --arg s "$1" --arg a "$2" --arg b "$3" '{state: $s, comments: [{authorAssociation: $a, body: ($b + "\n期間: x")}]}' > "$ISSUE"; }

@test "notice: printed once after the first init, and the list stays default" {
  dl init --epic 9 --repo o/r
  dl init --epic 9 --repo o/r
  run dl notice --epic 9 --repo o/r
  [ "$status" -eq 0 ]
  [ "$output" = "$NOTE" ]
  dl init --epic 9 --repo o/r
  run dl notice --epic 9 --repo o/r
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ "$(cat "$DL/preset")" = default ]
  grep -q '^pr-risk' "$DL/epic.txt"
}

@test "notice: not printed again after the epic state is cleared and initialized again" {
  dl init --epic 9 --repo o/r
  run dl notice --epic 9 --repo o/r
  [ "$output" = "$NOTE" ]
  rm -r "$EPIC_STATE_ROOT/o.r-9"
  dl init --epic 9 --repo o/r
  run dl notice --epic 9 --repo o/r
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "notice: nothing when the list existed before (no pending mark)" {
  dl init --epic 9 --repo o/r
  rm "$DL/notice-pending"
  dl init --epic 9 --repo o/r
  run dl notice --epic 9 --repo o/r
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "notice: nothing without an old delegation, after a revocation, from a non-member, or on a closed epic" {
  local n=0
  for c in 'OPEN|OWNER|ただのコメント' 'OPEN|OWNER|主の委任: 取り消し' 'OPEN|NONE|主の委任: リスク許容' 'CLOSED|OWNER|主の委任: リスク許容'; do
    n=$((n + 1))
    IFS='|' read -r s a b <<<"$c"
    issue "$s" "$a" "$b"
    dl init --epic "$n" --repo o/r
    run dl notice --epic "$n" --repo o/r
    [ "$status" -eq 0 ]
    [ -z "$output" ]
  done
}

@test "notice: an unreadable epic exits 1 and the next call still prints it" {
  dl init --epic 9 --repo o/r
  touch "$GH_FAIL"
  run dl notice --epic 9 --repo o/r
  [ "$status" -eq 1 ]
  rm "$GH_FAIL"
  run dl notice --epic 9 --repo o/r
  [ "$output" = "$NOTE" ]
}

@test "notice: the parent's documents call it before the first report" {
  grep -q 'epic-denylist.sh notice --epic <E>' "$PLUGIN_DIR/skills/develop/references/epic-delegation.md"
  grep -q 'epic-denylist.sh notice --epic <E>' "$PLUGIN_DIR/skills/develop/references/epic-loop.md"
}

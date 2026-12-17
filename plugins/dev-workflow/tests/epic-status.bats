#!/usr/bin/env bats
# epic-status.sh: gh をスタブで差し替え、実在の GitHub・ホームの状態には触れない。
bats_require_minimum_version 1.5.0
setup() {
  PLUGIN_DIR="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  SCRIPT="$PLUGIN_DIR/scripts/epic-status.sh"
  export HOME="$BATS_TEST_TMPDIR/home" EPIC_STATE_ROOT="$BATS_TEST_TMPDIR/state" EPIC_STATE_LOCK_TIMEOUT=0
  FIX="$BATS_TEST_TMPDIR/fix"; export FIX
  mkdir -p "$HOME" "$EPIC_STATE_ROOT/o.r-1" "$FIX" "$BATS_TEST_TMPDIR/bin" "$BATS_TEST_TMPDIR/work"
  git init -q "$BATS_TEST_TMPDIR/work"
  git -C "$BATS_TEST_TMPDIR/work" remote add origin git@github.com:o/r.git
  cat > "$BATS_TEST_TMPDIR/bin/gh" <<'STUB'
#!/usr/bin/env bash
echo "$*" >> "$FIX/calls"
if [ "$1" = pr ] && [ "$2" = list ]; then cat "$FIX/prs.json" 2>/dev/null || exit 1; exit 0; fi
if [ "$1" = api ]; then
  case "$2" in
    */dependencies/blocked_by) n="${2%/dependencies/blocked_by}"; n="${n##*/}"; f="$FIX/blocked-$n.json"; [ -f "$f" ] || { echo '[]'; exit 0; } ;;
    */sub_issues) n="${2%/sub_issues}"; n="${n##*/}"; f="$FIX/sub-$n.json"; [ -f "$f" ] || { echo '[]'; exit 0; } ;;
    *) n="${2##*/}"; f="$FIX/issue-$n.json" ;;
  esac
  cat "$f" 2>/dev/null || exit 1; exit 0
fi
exit 1
STUB
  chmod +x "$BATS_TEST_TMPDIR/bin/gh"; cd "$BATS_TEST_TMPDIR/work" || return 1
  export PATH="$BATS_TEST_TMPDIR/bin:$PATH"
  source "$PLUGIN_DIR/scripts/epic-state.sh"
  echo '[]' > "$FIX/prs.json"
  issue 1 open '- [ ] 子 #7 #8 #9'
}
issue() { jq -cn --arg s "$2" --arg b "${3:-}" --arg l "${4:-}" \
  '{state:$s, body:$b, labels:([$l | select(. != "") | split(",")[] | {name:.}])}' > "$FIX/issue-$1.json"; }
record() { # <n> <stop> [stop_uuid] [told_uuid]
  es_new_record o/r 1 o/r "$1" orca /parent /w/"$1" b main running "$2" \
    | jq -c --arg u "${3:-}" --arg t "${4:-}" '.stop_uuid=$u | if $t != "" then .told_uuid=$t else . end' \
    > "$EPIC_STATE_ROOT/o.r-1/o.r-$1.json"; }
# <n> <STATE> <labels> <checks-json> [body]
pr() {
  jq -c --argjson n "$1" --arg s "$2" --arg l "$3" --argjson c "$4" --arg b "${5:-Closes #$1}" --arg u "${6:-2026-01-01T00:00:00Z}" \
    '. + [{number:($n+100), state:$s, body:$b, updatedAt:$u, url:"u", labels:([$l | select(. != "") | split(",")[] | {name:.}]), statusCheckRollup:$c}]' \
    "$FIX/prs.json" > "$FIX/p.tmp" && mv "$FIX/p.tmp" "$FIX/prs.json"; }
OK='[{"status":"COMPLETED","conclusion":"SUCCESS"}]'
# sub <epic> <repo>:<n>... — sub-issue の API の応答を作る（repo は owner/repo）
sub() { local e=$1; shift; printf '%s\n' "$@" | jq -Rsc 'split("\n") | map(select(. != "") | split(":") | {number:(.[1] | tonumber), repository_url:("https://api.github.com/repos/" + .[0])})' > "$FIX/sub-$e.json"; }
row() { grep -E "^#$1 " <<<"$output"; }

@test "owner list: needs-approval open PR waits on owner" {
  issue 7 open; issue 8 open; issue 9 open
  pr 7 OPEN "agent-review:pending,needs-approval" "$OK"
  pr 8 MERGED "agent-review:passed" "$OK"; pr 9 MERGED "" "$OK"
  run "$SCRIPT" 1
  [ "$status" -eq 0 ]
  [[ "$(row 7)" == *主* ]] || return 1
  [[ "$output" == *"主が次にすること:"* ]] || return 1
  [[ "$output" == *"- #7 "* ]] || return 1
}

@test "nothing for the owner when all merged" {
  issue 7 closed; issue 8 closed; issue 9 closed
  pr 7 MERGED "" "$OK"; pr 8 MERGED "" "$OK"; pr 9 MERGED "" "$OK"
  run "$SCRIPT" 1
  [ "$status" -eq 0 ]
  [[ "$output" == *"主が次にすること: なし"* ]] || return 1
  [[ "$(row 7)" == *なし* ]] || return 1
}

@test "children are the union of records and epic body" {
  issue 1 open $'| 1 | #8 | x |\n- [x] #9 完了\n- 関係ない行 #99'
  issue 7 open; issue 8 open; issue 9 open
  record 7 ""
  run "$SCRIPT" 1
  [ "$status" -eq 0 ]
  [ "$(grep -cE '^#(7|8|9) ' <<<"$output")" -eq 3 ]
  [[ "$output" != *"#99"* ]] || return 1
}

@test "sub-issues replace the epic body: other-repo sub-issues and body-only numbers are not children" {
  issue 1 open $'| 元 issue | #50 |\n- [ ] #51 完了条件'
  sub 1 o/r:7 o/r:8 other/x:9
  issue 7 open; issue 8 open; issue 9 open; issue 50 open; issue 51 open; issue 60 open
  record 60 ""
  run "$SCRIPT" 1
  [ "$status" -eq 0 ]
  [ "$(grep -cE '^#[0-9]+ ' <<<"$output")" -eq 3 ]
  [ -n "$(row 7)" ]
  [ -n "$(row 8)" ]
  [ -n "$(row 60)" ]
  [[ "$output" != *"#9 "* ]] || return 1
  [[ "$output" != *"#50"* ]] || return 1
  [[ "$output" != *"#51"* ]] || return 1
  ! grep -qx 'api repos/o/r/issues/1' "$FIX/calls" || return 1
}

@test "epic body references to another repository are not children" {
  issue 1 open $'| 子 | genetta/flatmate#12 |\n- [ ] o2/r2#13 と #8\n| #9 | x |'
  issue 8 open; issue 9 open; issue 12 open; issue 13 open
  run "$SCRIPT" 1
  [ "$status" -eq 0 ]
  [ -n "$(row 8)" ]
  [ -n "$(row 9)" ]
  [[ "$output" != *"#12"* ]] || return 1
  [[ "$output" != *"#13"* ]] || return 1
}

@test "sub-issue fetch failure falls back to the epic body with exit 2" {
  echo 'not json' > "$FIX/sub-1.json"
  issue 7 open; issue 8 open; issue 9 open
  run --separate-stderr "$SCRIPT" 1
  [ "$status" -eq 2 ]
  [ "$(grep -cE '^#(7|8|9) ' <<<"$output")" -eq 3 ]
  [[ "$stderr" == *"sub-issues"* ]] || return 1
}

@test "open PR is chosen over closed PR for the same child" {
  issue 7 open; issue 8 open; issue 9 open
  pr 7 CLOSED "" "$OK" "Closes #7" "2026-03-01T00:00:00Z"
  jq '.[0].number = 555' "$FIX/prs.json" > "$FIX/p.tmp" && mv "$FIX/p.tmp" "$FIX/prs.json"
  pr 7 OPEN "agent-review:pending" "$OK" "Closes #7" "2026-01-01T00:00:00Z"
  run "$SCRIPT" 1
  [[ "$(row 7)" == *"#107 open"* ]] || return 1
}

@test "PR without issue reference links to no child" {
  issue 7 open; issue 8 open; issue 9 open
  pr 7 OPEN "" "$OK" "関係なし"
  run "$SCRIPT" 1
  [[ "$(row 7)" == *"作業中"* ]] || return 1
  [[ "$output" != *"#107"* ]] || return 1
}

@test "gate result and CI split the waiting party" {
  issue 7 open; issue 8 open; issue 9 open
  pr 7 OPEN "agent-review:passed" "$OK"
  pr 8 OPEN "agent-review:pending" '[{"status":"COMPLETED","conclusion":"FAILURE"}]'
  pr 9 OPEN "agent-review:pending" "$OK"
  run "$SCRIPT" 1
  [[ "$(row 7)" == *"親"*"マージ判断"* ]] || return 1
  [[ "$(row 8)" == *CI* ]] || return 1
  [[ "$(row 9)" == *"子"*"ゲート中"* ]] || return 1
}

@test "passed with failing or running checks waits on CI, not the parent" {
  issue 7 open; issue 8 open; issue 9 open
  pr 7 OPEN "agent-review:passed" '[{"status":"COMPLETED","conclusion":"FAILURE"}]'
  pr 8 OPEN "agent-review:passed" '[{"status":"IN_PROGRESS"}]'
  run "$SCRIPT" 1
  [[ "$(row 7)" == *CI* ]] || return 1
  [[ "$(row 8)" == *CI* ]] || return 1
  [[ "$(row 7)" != *"マージ判断"* ]] || return 1
}

@test "passed with cancelled or pending status-context checks waits on CI (same verdict as pr-state.sh)" {
  issue 7 open; issue 8 open; issue 9 open
  pr 7 OPEN "agent-review:passed" '[{"status":"COMPLETED","conclusion":"CANCELLED"}]'
  pr 8 OPEN "agent-review:passed" '[{"state":"PENDING"}]'
  pr 9 OPEN "agent-review:passed" '[{"status":"COMPLETED","conclusion":"ACTION_REQUIRED"},{"state":"SUCCESS"}]'
  run "$SCRIPT" 1
  [[ "$(row 7)" == *"CI"*"チェックが失敗している"* ]] || return 1
  [[ "$(row 8)" == *"CI"*"チェックが実行中"* ]] || return 1
  [[ "$(row 9)" == *"CI"*"チェックが失敗している"* ]] || return 1
  [[ "$output" != *"マージ判断"* ]] || return 1
}

@test "passed with no checks and neutral or skipped checks waits on the parent" {
  issue 7 open; issue 8 open; issue 9 open
  pr 7 OPEN "agent-review:passed" '[]'
  pr 8 OPEN "agent-review:passed" '[{"status":"COMPLETED","conclusion":"NEUTRAL"},{"status":"COMPLETED","conclusion":"SKIPPED"},{"state":"SUCCESS"}]'
  run "$SCRIPT" 1
  [[ "$(row 7)" == *"親"*"マージ判断"* ]] || return 1
  [[ "$(row 8)" == *"親"*"マージ判断"* ]] || return 1
}

@test "passed plus parent-merge-approved is waiting for auto-merge" {
  issue 7 open; issue 8 open; issue 9 open
  pr 7 OPEN "agent-review:passed,parent-merge-approved" "$OK"
  run "$SCRIPT" 1
  [[ "$(row 7)" == *"自動マージの処理待ち"* ]] || return 1
}

@test "gate failed with passing checks stays with the child" {
  issue 7 open; issue 8 open; issue 9 open
  pr 7 OPEN "agent-review:failed" "$OK"
  run "$SCRIPT" 1
  [[ "$(row 7)" == *"ゲート不合格・修正中"* ]] || return 1
  [[ "$(row 7)" == *"子"* ]] || return 1
}

@test "not-yet-started child waits on dependency" {
  issue 7 open; issue 8 open; issue 9 open
  echo '[{"number":8,"state":"open"}]' > "$FIX/blocked-7.json"
  run "$SCRIPT" 1
  [[ "$(row 7)" == *"依存先 #8"* ]] || return 1
  [[ "$(row 7)" == *"子"* ]] || return 1
}

@test "stop seen by parent is not shown to owner" {
  issue 7 open; issue 8 open; issue 9 open
  record 7 stopped-seen u1 ""
  run "$SCRIPT" 1
  [[ "$(row 7)" == *"親"* ]] || return 1
  [[ "$output" == *"主が次にすること: なし"* ]] || return 1
}

@test "stop told to owner is shown to owner" {
  issue 7 open; issue 8 open; issue 9 open
  record 7 stopped-seen u1 u1
  run "$SCRIPT" 1
  [[ "$(row 7)" == *"主"* ]] || return 1
  [[ "$output" == *"- #7 "* ]] || return 1
}

@test "dependency stop is the child" {
  issue 7 open; issue 8 open; issue 9 open
  record 7 stopped-seen u1 ""
  echo '[{"number":9,"state":"open"}]' > "$FIX/blocked-7.json"
  run "$SCRIPT" 1
  [[ "$(row 7)" == *"依存先 #9"* ]] || return 1
  [[ "$output" == *"主が次にすること: なし"* ]] || return 1
}

@test "earlier rule wins: merged beats stopped" {
  issue 7 open; issue 8 open; issue 9 open
  record 7 stopped
  pr 7 MERGED "" "$OK"
  run "$SCRIPT" 1
  [[ "$(row 7)" == *"なし"* ]] || return 1
}

# spec: split-pr-on-growth（区切りの PR だけがマージ済みの子は完了にしない）
@test "split PR: a merged Refs PR alone does not complete an open child" {
  issue 7 open; issue 8 open; issue 9 open
  pr 7 MERGED "agent-review:passed" "$OK" "Refs #7"
  run "$SCRIPT" 1
  [[ "$(row 7)" != *"完了"* ]] || return 1
  [[ "$(row 7)" == *"子"*"区切りの PR #107 はマージ済み・残りを作業中"* ]] || return 1
}

# spec: split-pr-on-growth（最後の PR がマージされたら完了）
@test "split PR: a newer merged Closes PR after a Refs PR completes the child" {
  issue 7 open; issue 8 open; issue 9 open
  pr 7 MERGED "" "$OK" "Refs #7" "2026-01-01T00:00:00Z"
  pr 7 MERGED "" "$OK" "Closes #7" "2026-01-02T00:00:00Z"
  run "$SCRIPT" 1
  [[ "$(row 7)" == *"なし"*"完了"* ]] || return 1
}

@test "child without mark resumed shows the recorded value" {
  issue 7 open; issue 8 open; issue 9 open
  record 7 stopped
  run "$SCRIPT" 1
  [[ "$(row 7)" == *"親"* ]] || return 1
}

@test "one issue fetch failure continues with exit 2" {
  issue 8 open; issue 9 open
  run --separate-stderr "$SCRIPT" 1
  [ "$status" -eq 2 ]
  [[ "$(row 7)" == *不明* ]] || return 1
  [[ "$(row 8)" == *"作業中"* ]] || return 1
  [[ "$stderr" == *"#7"* ]] || return 1
  [[ "$stderr" != *"#8"* ]] || return 1
}

@test "PR list failure: PR and gate unknown, record-based waits kept, exit 2" {
  issue 7 open; issue 8 closed; issue 9 open
  record 9 stopped
  rm "$FIX/prs.json"
  run "$SCRIPT" 1
  [ "$status" -eq 2 ]
  [[ "$(row 7)" == *不明* ]] || return 1
  [[ "$(row 8)" == *"なし"* ]] || return 1
  [[ "$(row 9)" == *"親"* ]] || return 1
  [[ "$(row 7)" != *"作業中"* ]] || return 1
  for n in 7 8 9; do
    [ "$(row "$n" | awk '{print $2, $3}')" = "不明 不明" ] || return 1
  done
}

@test "PR list at the limit warns on stderr and stays exit 0" {
  issue 7 open; issue 8 open; issue 9 open
  jq -n '[range(0;200) | {number:(1000+.), state:"CLOSED", body:"", updatedAt:"2026-01-01T00:00:00Z", url:"u", labels:[], statusCheckRollup:[]}]' > "$FIX/prs.json"
  run --separate-stderr "$SCRIPT" 1
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"truncated"* ]] || return 1
}

@test "epic body failure uses records only with exit 2" {
  rm "$FIX/issue-1.json"
  issue 7 open
  record 7 ""
  run "$SCRIPT" 1
  [ "$status" -eq 2 ]
  [[ "$(row 7)" == *"作業中"* ]] || return 1
}

@test "unreadable record is unknown with exit 2" {
  issue 7 open; issue 8 open; issue 9 open
  echo '{broken' > "$EPIC_STATE_ROOT/o.r-1/o.r-7.json"
  run "$SCRIPT" 1
  [ "$status" -eq 2 ]
  [[ "$(row 7)" == *不明* ]] || return 1
}

@test "bad arguments exit 1" {
  run "$SCRIPT"
  [ "$status" -eq 1 ]
  run "$SCRIPT" abc
  [ "$status" -eq 1 ]
}

@test "does not write state or touch the home" {
  issue 7 open; issue 8 open; issue 9 open
  before="$(find "$EPIC_STATE_ROOT" -type f | sort | xargs cat | shasum)"
  run "$SCRIPT" 1
  after="$(find "$EPIC_STATE_ROOT" -type f | sort | xargs cat | shasum)"
  [ "$before" = "$after" ]
  [ ! -e "$HOME/.claude/epic-state" ]
}

@test "epic-loop.md tells the parent when to run epic-status.sh and that it feeds the status table" {
  f="$PLUGIN_DIR/skills/develop/references/epic-loop.md"
  line="$(grep -F 'epic-status.sh <エピック番号>' "$f")"
  [ -n "$line" ]
  for w in 'マージ通知' '「マージした」' '状況の質問' '状態表の材料' '`child-log`' '会話ログを優先'; do
    printf '%s\n' "$line" | grep -qF "$w" || return 1
  done
}

@test "epic-merge-wait.md runs epic-status.sh after handling a merge-waiting child" {
  f="$PLUGIN_DIR/skills/develop/references/epic-merge-wait.md"
  line="$(grep -F 'epic-status.sh' "$f")"
  [ -n "$line" ]
  printf '%s\n' "$line" | grep -qF '処理を終えたら' || return 1
  printf '%s\n' "$line" | grep -qF '全体の状況' || return 1
}

# #1952: macOS の /bin/bash（3.2）は連想配列を持たない。CI の bash 4 以降では stderr に出ないので宣言も見る
@test "runs on /bin/bash without associative arrays and prints nothing on stderr" {
  ! grep -qE '(declare|local|typeset) +-[a-zA-Z]*A' "$SCRIPT" || return 1
  issue 7 open; issue 8 open; issue 9 open
  run --separate-stderr /bin/bash "$SCRIPT" 1
  [ "$status" -eq 0 ]
  [ -z "$stderr" ]
  [ "$(grep -cE '^#(7|8|9) ' <<<"$output")" -eq 3 ]
}

# #1952: 番号を配列の添字にすると、先頭の 0 が八進数として読まれる
@test "a child number with a leading zero does not cut the list short" {
  issue 1 open '- [ ] 子 #7 #08 #9'
  issue 7 open; issue 08 open; issue 9 open
  run /bin/bash "$SCRIPT" 1
  [ -n "$(row 7)" ]
  [ -n "$(row 08)" ]
  [ -n "$(row 9)" ]
  [[ "$output" != *"value too great for base"* ]] || return 1
}

@test "an unreadable record numbered 010 does not mark child 8 as unknown" {
  issue 8 open
  issue 1 open '- [ ] 子 #8'
  echo '{broken' > "$EPIC_STATE_ROOT/o.r-1/o.r-010.json"
  run /bin/bash "$SCRIPT" 1
  [ "$status" -eq 2 ]
  [[ "$(row 8)" == *"作業中"* ]] || return 1
  [[ "$(row 010)" == *"読めない記録"* ]] || return 1
}

# #2193: 同じ workflow の同名チェックは新しい run で判定する（規則は pr-state.sh。gh run list もスタブする）
# rerun_checks <新しい run の行の status> <新しい run の行の conclusion>
rerun_checks() {
  jq -cn --arg s "$1" --arg c "$2" '[
    {name:"test", status:"COMPLETED", conclusion:"CANCELLED", detailsUrl:"https://github.com/o/r/actions/runs/100/job/1"},
    {name:"test", status:$s, conclusion:$c, detailsUrl:"https://github.com/o/r/actions/runs/200/job/2"}]'
}
# runs_stub [<run 100 の workflow> <run 200 の workflow>] — 引数なしは run 一覧の取得失敗
runs_stub() {
  local body='exit 1'
  [ $# -eq 0 ] || body="echo '[{\"status\":\"completed\",\"databaseId\":100,\"workflowDatabaseId\":$1},{\"status\":\"completed\",\"databaseId\":200,\"workflowDatabaseId\":$2}]'; exit 0"
  local gh="$BATS_TEST_TMPDIR/bin/gh"
  { echo '#!/usr/bin/env bash'
    echo "if [ \"\$1\" = run ] && [ \"\$2\" = list ]; then $body; fi"
    tail -n +2 "$gh"; } > "$gh.new" && mv "$gh.new" "$gh" && chmod +x "$gh"
}
one_child() {
  issue 1 open '- [ ] 子 #7'; issue 7 open
  pr 7 OPEN "agent-review:passed" "$1"
  jq -c 'map(.headRefOid = "abc")' "$FIX/prs.json" > "$FIX/p.tmp" && mv "$FIX/p.tmp" "$FIX/prs.json"
}

@test "same workflow same check: an old CANCELLED run is replaced by a newer SUCCESS" {
  one_child "$(rerun_checks COMPLETED SUCCESS)"; runs_stub 5 5
  run "$SCRIPT" 1
  [ "$status" -eq 0 ]
  [[ "$(row 7)" == *"親"*"マージ判断"* ]] || return 1
  [[ "$output" != *"チェックが失敗している"* ]] || return 1
  grep -q 'headRefOid' "$FIX/calls"
}

@test "same workflow same check: a newer run still in progress is running" {
  one_child "$(rerun_checks IN_PROGRESS "")"; runs_stub 5 5
  run "$SCRIPT" 1
  [ "$status" -eq 0 ]
  [[ "$(row 7)" == *"CI"*"チェックが実行中"* ]] || return 1
}

@test "same check name in different workflows is not replaced" {
  one_child "$(rerun_checks COMPLETED SUCCESS)"; runs_stub 5 6
  run "$SCRIPT" 1
  [ "$status" -eq 0 ]
  [[ "$(row 7)" == *"CI"*"チェックが失敗している"* ]] || return 1
}

@test "run list failure with a check name on several runs decides neither failure nor success" {
  one_child "$(rerun_checks COMPLETED SUCCESS)"; runs_stub
  run "$SCRIPT" 1
  [ "$status" -eq 2 ]
  [[ "$(row 7)" == *"CI"*"チェックの run 一覧を取得できない"* ]] || return 1
  [[ "$output" != *"マージ判断"* ]] || return 1
}

@test "run list failure with a failed check on a single run stays failed" {
  one_child '[{"name":"test","status":"COMPLETED","conclusion":"FAILURE","detailsUrl":"https://github.com/o/r/actions/runs/100/job/1"}]'; runs_stub
  run "$SCRIPT" 1
  [ "$status" -eq 0 ]
  [[ "$(row 7)" == *"CI"*"チェックが失敗している"* ]] || return 1
}

@test "run list failure: an external status URL that only resembles a run URL is not another run" {
  one_child '[
    {"name":"test","status":"COMPLETED","conclusion":"CANCELLED","detailsUrl":"https://github.com/o/r/actions/runs/100/job/1"},
    {"context":"test","state":"SUCCESS","targetUrl":"https://ci.example.com/actions/runs/200-summary"}]'; runs_stub
  run "$SCRIPT" 1
  [ "$status" -eq 0 ]
  [[ "$(row 7)" == *"CI"*"チェックが失敗している"* ]] || return 1
}

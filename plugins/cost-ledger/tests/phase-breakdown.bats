#!/usr/bin/env bats
#
# spec: cost-ledger-phase-breakdown
#
# phase_breakdown.py の collect（会話ログ → 工程別 CSV）と compare（2 組の中央値）を固定する。
# 見本の会話ログはテストの中で合成し、実環境の ~/.claude は読まない。
# 重み: 入力 1・キャッシュ書き 1.25・キャッシュ読み 0.1・出力 5。見本の usage は
# 入力 100・書き 200・読み 1000・出力 10 → 100 + 250 + 100 + 50 = 500。

bats_require_minimum_version 1.5.0
load helper

setup() {
  export LC_ALL=C.UTF-8 TZ=UTC
  cl_setup
  PB="$PLUGIN_DIR/scripts/phase_breakdown.py"
  PROJ="$BATS_TEST_TMPDIR/projects/-x-claude-harness-issue-100"
  mkdir -p "$PROJ"
  OUT="$BATS_TEST_TMPDIR/out.csv"
  NOLEDGER="$BATS_TEST_TMPDIR/none.jsonl"
}

pb() { python3 "$PB" "$@"; }

# $1=ファイル $2=type(user|assistant) $3=時刻 $4=message の JSON
line() { printf '{"type":"%s","timestamp":"%s","message":%s}\n' "$2" "$3" "$4" >> "$1"; }
usage() { printf '{"input_tokens":%s,"cache_creation_input_tokens":%s,"cache_read_input_tokens":%s,"output_tokens":%s}' "${1:-100}" "${2:-200}" "${3:-1000}" "${4:-10}"; }
# $1=id $2=usage $3=content(JSON 配列)
amsg() { printf '{"id":"%s","usage":%s,"content":%s}' "$1" "$2" "${3:-[]}"; }
utext() { printf '{"content":"%s"}' "$1"; }

# 列 $2 の値を、issue $1 の行から取る
cellof() {
  python3 - "$OUT" "$1" "$2" <<'PY'
import csv, sys
for r in csv.DictReader(open(sys.argv[1])):
    if r['issue'] == sys.argv[2]:
        print(r[sys.argv[3]]); break
else:
    print('NOROW')
PY
}

# 本体 + worker(spec) + worker(implement) + 仕様レビュー + gate-runner を持つ見本
make_sample() {
  local S="$PROJ/sess1"
  line "$PROJ/sess1.jsonl" assistant 2026-12-01T00:00:00Z "$(amsg m1 "$(usage)" '[{"type":"tool_use","id":"t1","name":"Bash","input":{"command":"bats tests/a.bats"}}]')"
  line "$PROJ/sess1.jsonl" user 2026-12-01T00:00:30Z '{"content":[{"type":"tool_result","tool_use_id":"t1"}]}'
  line "$PROJ/sess1.jsonl" assistant 2026-12-01T00:01:00Z "$(amsg m2 "$(usage)" '[{"type":"tool_use","id":"t2","name":"Bash","input":{"command":"openspec validate x"}}]')"
  mkdir -p "$S/subagents"
  echo '{"agentType":"dev-workflow:worker"}' > "$S/subagents/agent-ws.meta.json"
  line "$S/subagents/agent-ws.jsonl" user 2026-12-01T01:00:00Z "$(utext '[消費記録 工程=spec 試行=1] 作る')"
  line "$S/subagents/agent-ws.jsonl" assistant 2026-12-01T01:01:40Z "$(amsg w1 "$(usage)")"
  echo '{"agentType":"dev-workflow:worker"}' > "$S/subagents/agent-wi.meta.json"
  line "$S/subagents/agent-wi.jsonl" user 2026-12-01T02:00:00Z "$(utext '[消費記録 工程=implement 試行=1] 作る')"
  line "$S/subagents/agent-wi.jsonl" assistant 2026-12-01T02:00:50Z "$(amsg w2 "$(usage)")"
  echo '{"agentType":"dev-workflow:worker"}' > "$S/subagents/agent-rv.meta.json"
  line "$S/subagents/agent-rv.jsonl" user 2026-12-01T03:00:00Z "$(utext 'roles/spec-reviewer.md を読め')"
  line "$S/subagents/agent-rv.jsonl" assistant 2026-12-01T03:00:20Z "$(amsg r1 "$(usage)")"
  echo '{"agentType":"dev-workflow:gate-runner"}' > "$S/subagents/agent-g.meta.json"
  line "$S/subagents/agent-g.jsonl" user 2026-12-01T04:00:00Z "$(utext 'gate')"
  line "$S/subagents/agent-g.jsonl" assistant 2026-12-01T04:00:10Z "$(amsg g1 "$(usage)")"
}

collect() { pb collect 2026-11-01 "$OUT" --ledger "$NOLEDGER" --projects-dir "$BATS_TEST_TMPDIR/projects" "$@"; }

@test "phase-breakdown collect: a sample log yields the per-phase breakdown" {
  make_sample
  run collect
  [ "$status" -eq 0 ]
  [ "$(cellof 100 消費/main)" = 1000 ]
  [ "$(cellof 100 消費/worker/spec)" = 500 ]
  [ "$(cellof 100 消費/worker/implement)" = 500 ]
  [ "$(cellof 100 消費/spec-review)" = 500 ]
  [ "$(cellof 100 消費/gate-runner)" = 500 ]
  [ "$(cellof 100 消費/合計)" = 3000 ]
  [ "$(cellof 100 出力tok)" = 60 ]
  [ "$(cellof 100 秒/worker/spec)" = 100 ]
  [ "$(cellof 100 秒/worker/implement)" = 50 ]
  [ "$(cellof 100 秒/spec-review)" = 20 ]
  [[ "$output" == *"issue 数 1"* ]]
}

@test "phase-breakdown collect: counts test runs, their seconds, and openspec responses" {
  make_sample
  run collect
  [ "$status" -eq 0 ]
  [ "$(cellof 100 テスト実行回数)" = 1 ]
  [ "$(cellof 100 テスト実行秒)" = 30 ]
  [ "$(cellof 100 消費/テスト実行の応答)" = 500 ]
  [ "$(cellof 100 消費/openspecに触れた応答)" = 500 ]
}

@test "phase-breakdown collect: header matches the baseline CSV column names" {
  make_sample
  run collect
  [ "$status" -eq 0 ]
  head -1 "$OUT" | grep -q '^issue,開始,終了,'
  [ "$(cellof 100 開始)" = "2026-12-01 00:00" ]
  [ "$(cellof 100 終了)" = "2026-12-01 04:00" ]
}

@test "phase-breakdown collect: logs older than the start date are not read" {
  make_sample
  # 判定はファイルごとの更新日時。本体のログもサブエージェントのログも古くする
  find "$PROJ" -name '*.jsonl' -exec touch -t 202001010000 {} +
  run collect
  [ "$status" -eq 0 ]
  [ "$(cellof 100 消費/main)" = NOROW ]
}

@test "phase-breakdown collect: duplicate message with equal output tokens keeps the later line" {
  line "$PROJ/s.jsonl" assistant 2026-12-01T00:00:00Z "$(amsg d1 "$(usage 100 0 0 10)")"
  line "$PROJ/s.jsonl" assistant 2026-12-01T00:00:01Z "$(amsg d1 "$(usage 300 0 0 10)")"
  run collect
  [ "$status" -eq 0 ]
  [ "$(cellof 100 消費/main)" = 350 ]
}

@test "phase-breakdown collect: duplicate message keeps the line with more output tokens" {
  line "$PROJ/s.jsonl" assistant 2026-12-01T00:00:00Z "$(amsg d1 "$(usage 100 0 0 20)")"
  line "$PROJ/s.jsonl" assistant 2026-12-01T00:00:01Z "$(amsg d1 "$(usage 100 0 0 5)")"
  run collect
  [ "$(cellof 100 消費/main)" = 200 ]
}

@test "phase-breakdown collect: active seconds cap at 600 per gap" {
  local S="$PROJ/sess1"; mkdir -p "$S/subagents"
  echo '{"agentType":"gate-runner"}' > "$S/subagents/agent-g.meta.json"
  line "$S/subagents/agent-g.jsonl" user 2026-12-01T04:00:00Z "$(utext x)"
  line "$S/subagents/agent-g.jsonl" assistant 2026-12-01T04:11:40Z "$(amsg g1 "$(usage)")"
  run collect
  [ "$(cellof 100 秒/gate-runner)" = 600 ]
}

@test "phase-breakdown collect: the ledger attribution beats the path issue number" {
  mkdir -p "$BATS_TEST_TMPDIR/projects/-x-claude-harness-issue-200"
  line "$BATS_TEST_TMPDIR/projects/-x-claude-harness-issue-200/sessL.jsonl" assistant 2026-12-01T00:00:00Z "$(amsg l1 "$(usage)")"
  echo '{"session_id":"sessL","issues":[300]}' > "$BATS_TEST_TMPDIR/ledger.jsonl"
  run pb collect 2026-11-01 "$OUT" --ledger "$BATS_TEST_TMPDIR/ledger.jsonl" --projects-dir "$BATS_TEST_TMPDIR/projects"
  [ "$status" -eq 0 ]
  [ "$(cellof 300 消費/main)" = 500 ]
  [ "$(cellof 200 消費/main)" = NOROW ]
}

@test "phase-breakdown collect: without a ledger the path issue number attributes" {
  line "$PROJ/s.jsonl" assistant 2026-12-01T00:00:00Z "$(amsg l1 "$(usage)")"
  run collect
  [ "$(cellof 100 消費/main)" = 500 ]
}

@test "phase-breakdown collect: a session that cannot be attributed is left out" {
  mkdir -p "$BATS_TEST_TMPDIR/projects/-x-claude-harness-noissue"
  line "$BATS_TEST_TMPDIR/projects/-x-claude-harness-noissue/s.jsonl" assistant 2026-12-01T00:00:00Z "$(amsg n1 "$(usage)")"
  run collect
  [ "$status" -eq 0 ]
  [ "$(tail -n +2 "$OUT" | wc -l | tr -d ' ')" = 0 ]
}

@test "phase-breakdown collect: --project-glob narrows the projects read" {
  line "$PROJ/s.jsonl" assistant 2026-12-01T00:00:00Z "$(amsg l1 "$(usage)")"
  run collect --project-glob '*nomatch*'
  [ "$(tail -n +2 "$OUT" | wc -l | tr -d ' ')" = 0 ]
}

@test "phase-breakdown collect: a malformed start date prints usage and exits non-zero" {
  run pb collect 2026/11/05 "$OUT"
  [ "$status" -ne 0 ]
  [[ "$output" == *"YYYY-MM-DD"* ]]
}

@test "phase-breakdown collect: a bats word in a Bash command counts as one test run even when overcounted" {
  line "$PROJ/s.jsonl" assistant 2026-12-01T00:00:00Z "$(amsg c1 "$(usage)" '[{"type":"tool_use","id":"c","name":"Bash","input":{"command":"git commit -m \"bats を直す\""}}]')"
  run collect
  [ "$(cellof 100 テスト実行回数)" = 1 ]
}

# --- compare ---

mkcsv() {  # $1=ファイル $2...=issue:値 の並び（列は 消費/合計 のみ）
  local f="$1"; shift
  { echo 'issue,開始,終了,消費/合計'; local x; for x in "$@"; do echo "${x%%:*},2026-12-01 00:00,2026-12-01 01:00,${x##*:}"; done; } > "$f"
}

@test "phase-breakdown compare: call form gives medians, difference, rate and the --csv copy" {
  mkcsv "$BATS_TEST_TMPDIR/a.csv" 1:100 2:200 3:300 9:9000
  mkcsv "$BATS_TEST_TMPDIR/b.csv" 4:50 5:100 6:150 8:7000
  run pb compare --before "$BATS_TEST_TMPDIR/a.csv" --before-issues 1,2,3 --after "$BATS_TEST_TMPDIR/b.csv" --after-issues 4,5,6 --csv "$BATS_TEST_TMPDIR/c.csv"
  [ "$status" -eq 0 ]
  [[ "$output" == *"前: 3 件 / 後: 3 件"* ]]
  printf '%s\n' "$output" | grep -qxF "$(printf '消費/合計\t200\t100\t-100\t-50.0%%')"
  grep -q '^消費/合計,200,100,-100,-50.0%$' "$BATS_TEST_TMPDIR/c.csv"
}

@test "phase-breakdown compare: even count takes the upper median" {
  mkcsv "$BATS_TEST_TMPDIR/a.csv" 1:1 2:2 3:3 4:4
  mkcsv "$BATS_TEST_TMPDIR/b.csv" 5:10
  run pb compare --before "$BATS_TEST_TMPDIR/a.csv" --after "$BATS_TEST_TMPDIR/b.csv"
  printf '%s\n' "$output" | grep -qxF "$(printf '消費/合計\t3\t10\t7\t233.3%%')"
}

@test "phase-breakdown compare: rate is empty when the before value is 0" {
  mkcsv "$BATS_TEST_TMPDIR/a.csv" 1:0
  mkcsv "$BATS_TEST_TMPDIR/b.csv" 2:5
  run pb compare --before "$BATS_TEST_TMPDIR/a.csv" --after "$BATS_TEST_TMPDIR/b.csv"
  printf '%s\n' "$output" | grep -qxF "$(printf '消費/合計\t0\t5\t5\t')"
}

@test "phase-breakdown compare: a column on one side only counts as 0 on the other" {
  printf 'issue,開始,終了,消費/合計,消費/decider\n1,x,y,100,40\n' > "$BATS_TEST_TMPDIR/a.csv"
  mkcsv "$BATS_TEST_TMPDIR/b.csv" 2:100
  run pb compare --before "$BATS_TEST_TMPDIR/a.csv" --after "$BATS_TEST_TMPDIR/b.csv"
  printf '%s\n' "$output" | grep -qxF "$(printf '消費/decider\t40\t0\t-40\t-100.0%%')"
}

@test "phase-breakdown compare: an issue missing from the CSV is not counted and goes to stderr" {
  mkcsv "$BATS_TEST_TMPDIR/a.csv" 1:100
  mkcsv "$BATS_TEST_TMPDIR/b.csv" 2:100
  run --separate-stderr pb compare --before "$BATS_TEST_TMPDIR/a.csv" --before-issues 1,77 --after "$BATS_TEST_TMPDIR/b.csv"
  [ "$status" -eq 0 ]
  [[ "$output" == *"前: 1 件"* ]]
  [[ "$stderr" == *"77"* ]]
}

@test "phase-breakdown compare: collect output works as a baseline-shaped CSV" {
  make_sample
  collect
  run pb compare --before "$OUT" --after "$OUT"
  [ "$status" -eq 0 ]
  printf '%s\n' "$output" | grep -qxF "$(printf '消費/合計\t3000\t3000\t0\t0.0%%')"
}

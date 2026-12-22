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
        print(r.get(sys.argv[3], 'NOCOL')); break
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
  [ "$status" -eq 0 ]
  [ -f "$OUT" ]
  [ "$(tail -n +2 "$OUT" | wc -l | tr -d ' ')" = 0 ]
}

@test "phase-breakdown collect: a malformed start date prints usage and exits non-zero" {
  run --separate-stderr pb collect 2026/11/05 "$OUT"
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"YYYY-MM-DD"* ]]
}

@test "phase-breakdown collect: omitting the output path exits non-zero and names it on stderr" {
  run --separate-stderr pb collect 2026-11-01
  [ "$status" -eq 2 ]
  [[ "$stderr" == *"required: out"* ]]
}

@test "phase-breakdown collect: a bats word in a Bash command counts as one test run even when overcounted" {
  line "$PROJ/s.jsonl" assistant 2026-12-01T00:00:00Z "$(amsg c1 "$(usage)" '[{"type":"tool_use","id":"c","name":"Bash","input":{"command":"git commit -m \"bats を直す\""}}]')"
  run collect
  [ "$(cellof 100 テスト実行回数)" = 1 ]
}

@test "phase-breakdown collect: a tool_result returning 3600 seconds or later is not counted as test time" {
  local run='[{"type":"tool_use","id":"t","name":"Bash","input":{"command":"bats tests/a.bats"}}]'
  local res='{"content":[{"type":"tool_result","tool_use_id":"t"}]}'
  line "$PROJ/s.jsonl" assistant 2026-12-01T00:00:00Z "$(amsg c1 "$(usage)" "$run")"
  line "$PROJ/s.jsonl" user 2026-12-01T01:00:00Z "$res"
  # 列が出るように、上限の 1 秒手前で返る別の issue を置く
  local P2="$BATS_TEST_TMPDIR/projects/-x-claude-harness-issue-200"; mkdir -p "$P2"
  line "$P2/s2.jsonl" assistant 2026-12-01T00:00:00Z "$(amsg c2 "$(usage)" "$run")"
  line "$P2/s2.jsonl" user 2026-12-01T00:59:59Z "$res"
  run collect
  [ "$status" -eq 0 ]
  [ "$(cellof 100 テスト実行回数)" = 1 ]
  [ "$(cellof 100 テスト実行秒)" = 0 ]
  [ "$(cellof 200 テスト実行秒)" = 3599 ]
}

@test "phase-breakdown collect: the most frequent ledger issue wins and subagents follow the parent session" {
  local P="$BATS_TEST_TMPDIR/projects/-x-claude-harness-issue-200"
  mkdir -p "$P/sessL/subagents"
  line "$P/sessL.jsonl" assistant 2026-12-01T00:00:00Z "$(amsg l1 "$(usage)")"
  echo '{"agentType":"dev-workflow:gate-runner"}' > "$P/sessL/subagents/agent-g.meta.json"
  line "$P/sessL/subagents/agent-g.jsonl" assistant 2026-12-01T00:01:00Z "$(amsg g1 "$(usage)")"
  printf '{"session_id":"sessL","issues":[%s]}\n' 300 400 400 500 > "$BATS_TEST_TMPDIR/ledger.jsonl"
  run pb collect 2026-11-01 "$OUT" --ledger "$BATS_TEST_TMPDIR/ledger.jsonl" --projects-dir "$BATS_TEST_TMPDIR/projects"
  [ "$status" -eq 0 ]
  [ "$(cellof 400 消費/main)" = 500 ]
  [ "$(cellof 400 消費/gate-runner)" = 500 ]
  [ "$(tail -n +2 "$OUT" | wc -l | tr -d ' ')" = 1 ]
}

@test "phase-breakdown collect: a realistic log with split messages, milliseconds, attachments and a decider review" {
  local u; u="$(usage)"
  # 同じ message.id がブロックごとの複数行に分かれる。印の付くブロックは最後の行に無い
  line "$PROJ/sess1.jsonl" assistant 2026-12-01T00:00:00.100Z "$(amsg m1 "$u" '[{"type":"tool_use","id":"o","name":"Read","input":{"file_path":"openspec/a.md"}}]')"
  line "$PROJ/sess1.jsonl" assistant 2026-12-01T00:00:00.100Z "$(amsg m1 "$u" '[{"type":"tool_use","id":"t","name":"Bash","input":{"command":"bats tests/a.bats"}}]')"
  line "$PROJ/sess1.jsonl" assistant 2026-12-01T00:00:00.200Z "$(amsg m1 "$u" '[{"type":"text","text":"ok"}]')"
  line "$PROJ/sess1.jsonl" user 2026-12-01T00:00:30.900Z '{"content":[{"type":"tool_result","tool_use_id":"t"}]}'
  local S="$PROJ/sess1/subagents"; mkdir -p "$S"
  echo '{"agentType":"dev-workflow:decider"}' > "$S/agent-d.meta.json"
  line "$S/agent-d.jsonl" user 2026-12-01T01:00:00.000Z '{"content":[{"type":"text","text":"roles/spec-reviewer.md を読め"}]}'
  # message を持たない attachment 型の行も、稼働秒の区切りになる
  printf '{"type":"attachment","timestamp":"2026-12-01T01:08:20.000Z","attachment":{"type":"file"}}\n' >> "$S/agent-d.jsonl"
  line "$S/agent-d.jsonl" assistant 2026-12-01T01:16:40.000Z "$(amsg d1 "$u")"
  run collect
  [ "$status" -eq 0 ]
  [ "$(cellof 100 消費/main)" = 500 ]
  [ "$(cellof 100 消費/openspecに触れた応答)" = 500 ]
  [ "$(cellof 100 消費/テスト実行の応答)" = 500 ]
  [ "$(cellof 100 テスト実行回数)" = 1 ]
  [ "$(cellof 100 テスト実行秒)" = 31 ]
  [ "$(cellof 100 出力tok)" = 20 ]
  [ "$(cellof 100 消費/spec-review)" = 500 ]
  [ "$(cellof 100 秒/spec-review)" = 1000 ]
  [ "$(cellof 100 消費/合計)" = 1000 ]
  [ "$(cellof 100 消費/decider)" = NOCOL ]
}

@test "phase-breakdown collect: rows are sorted by total, missing columns are 0, and totals go to stdout" {
  local n P
  for n in 100:1000000 200:3200000 300:2000000; do
    P="$BATS_TEST_TMPDIR/projects/-x-claude-harness-issue-${n%:*}"; mkdir -p "$P"
    line "$P/s${n%:*}.jsonl" assistant 2026-12-01T00:00:00Z "$(amsg "m${n%:*}" "$(usage "${n#*:}" 0 0 0)")"
  done
  # 本体に 2 行目があっても、本体の稼働秒は数えない（量は 0）
  line "$P/s300.jsonl" assistant 2026-12-01T00:01:00Z "$(amsg z "$(usage 0 0 0 0)")"
  # 工程の印が無い worker は issue 100 だけに置く。本体だけの並びと合計の並びが変わる量にする
  mkdir -p "$PROJ/s100/subagents"
  echo '{"agentType":"dev-workflow:worker"}' > "$PROJ/s100/subagents/agent-w.meta.json"
  line "$PROJ/s100/subagents/agent-w.jsonl" user 2026-12-01T01:00:00Z "$(utext '印なし')"
  line "$PROJ/s100/subagents/agent-w.jsonl" assistant 2026-12-01T01:00:10Z "$(amsg w "$(usage 2500000 0 0 0)")"
  run --separate-stderr collect
  [ "$status" -eq 0 ]
  [ "$output" = "issue 数 3 合計 8.7 M 1 件の中央値 3.2 M" ]
  [ "$(tail -n +2 "$OUT" | cut -d, -f1 | tr '\n' ' ')" = "100 200 300 " ]
  [ "$(cellof 100 消費/worker/-)" = 2500000 ]
  [ "$(cellof 100 秒/worker/-)" = 10 ]
  [ "$(cellof 200 秒/worker/-)" = 0 ]
  [ "$(cellof 200 消費/worker/-)" = 0 ]
  [ "$(cellof 200 秒/main)" = NOCOL ]
}

@test "phase-breakdown collect: reads CLAUDE_CONFIG_DIR projects and COST_LEDGER_PATH by default" {
  local envledger="$BATS_TEST_TMPDIR/env-ledger.jsonl"
  export CLAUDE_CONFIG_DIR="$BATS_TEST_TMPDIR" COST_LEDGER_PATH="$envledger"
  line "$PROJ/sessE.jsonl" assistant 2026-12-01T00:00:00Z "$(amsg e1 "$(usage)")"
  echo '{"session_id":"sessE","issues":[300]}' > "$envledger"
  run pb collect 2026-11-01 "$OUT"
  [ "$status" -eq 0 ]
  [ "$(cellof 300 消費/main)" = 500 ]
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

# 基準値 CSV（issue #1980 のコメント）の見出しと 3 行
baseline_csv() {
  cat > "$1" <<'CSV'
issue,開始,終了,テスト実行回数,テスト実行秒,出力tok,消費/claude-code-guide,消費/decider,消費/gate-runner,消費/general-purpose,消費/main,消費/openspecに触れた応答,消費/reviewer,消費/spec-review,消費/web-fetch,消費/worker/-,消費/worker/finish,消費/worker/implement,消費/worker/spec,消費/テスト実行の応答,消費/合計,秒/claude-code-guide,秒/decider,秒/gate-runner,秒/general-purpose,秒/reviewer,秒/spec-review,秒/web-fetch,秒/worker/-,秒/worker/finish,秒/worker/implement,秒/worker/spec
1917,2026-12-01 20:07,2026-12-05 12:07,56,1365,1305444,0,49418,3655778,0,48381172,4459641,774501,191190,0,0,628808,500151,114999,1215958,54296017,0,8,3110,0,507,60,0,0,1468,608,147
1685,2026-11-19 07:06,2026-11-20 17:36,200,1875,1150042,0,0,1878887,0,8534808,4123661,14011430,0,0,315716,0,539978,0,3454843,25280820,0,0,748,0,8337,0,0,1196,0,1031,0
1687,2026-11-18 20:28,2026-11-19 10:12,167,1671,1001632,0,143270,947542,0,7042052,2948958,11370070,0,0,0,0,2876190,0,2528431,22379123,0,61,409,0,7467,0,0,0,0,3751,0
CSV
}

@test "phase-breakdown compare: reads the baseline CSV header and rows" {
  baseline_csv "$BATS_TEST_TMPDIR/base.csv"
  run pb compare --before "$BATS_TEST_TMPDIR/base.csv" --after "$BATS_TEST_TMPDIR/base.csv" --after-issues 1687
  [ "$status" -eq 0 ]
  [[ "$output" == *"前: 3 件 / 後: 1 件"* ]]
  printf '%s\n' "$output" | grep -qxF "$(printf '消費/合計\t25280820\t22379123\t-2901697\t-11.5%%')"
  printf '%s\n' "$output" | grep -qxF "$(printf '消費/main\t8534808\t7042052\t-1492756\t-17.5%%')"
  printf '%s\n' "$output" | grep -qxF "$(printf '秒/gate-runner\t748\t409\t-339\t-45.3%%')"
  # 件数の行と見出し行のほかに、数値の 29 列ぶんが出る（issue・開始・終了は比べない）
  [ "${#lines[@]}" -eq 31 ]
}

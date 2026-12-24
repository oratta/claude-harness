#!/usr/bin/env bats
#
# ci-watch.sh: ゲート合格後の PR の CI を見張る。wait は決着するまで黙って待って 1 行の JSON を出し、
# next は PR を取り直して pr-state.sh の annotations → observe → decide に通し、PR ごとの状態ファイルを
# 書き換える。あわせて、見張りの手順の正本 references/ci-watch.md と、それを参照する
# pr-review-gate / develop / gate-runner の記述を確かめる。
#
# spec: openspec/changes/ci-watch-after-gate（dev-workflow-ci-watch / dev-workflow-pr-review-gate /
#       dev-workflow-develop）

bats_require_minimum_version 1.5.0

LOST='The self-hosted runner lost communication with the server.'
# ジョブが上限時間（timeout-minutes）で打ち切られたときに GitHub が付ける annotation
TIMED_OUT='The job running on runner mac-1 has exceeded the maximum execution time of 40 minutes.'
CANCELED='The operation was canceled.'

load lib/develop-docs
load lib/gate-docs

setup() {
  PLUGIN_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  SCRIPT="${PLUGIN_DIR}/scripts/ci-watch.sh"
  REF="${PLUGIN_DIR}/references/ci-watch.md"
  GATE_SKILL="${PLUGIN_DIR}/skills/pr-review-gate/SKILL.md"
  PASS_STAGE="${PLUGIN_DIR}/skills/pr-review-gate/stages/pass.md"
  HOLD="${PLUGIN_DIR}/skills/pr-review-gate/stages/hold.md"
  DEVELOP="${PLUGIN_DIR}/skills/develop/SKILL.md"
  GATE_RUNNER="${PLUGIN_DIR}/skills/develop/references/roles/gate-runner.md"
  WORK="$(cd "$(mktemp -d)" && pwd -P)"
  GH_LOG="${WORK}/gh.log"
  STATE_DIR="${WORK}/state"
  mkdir -p "${WORK}/bin" "${WORK}/view" "${WORK}/ann" "${WORK}/runs"
  # gh の偽物: 呼び出しを記録する。pr view は呼ばれた回数 n ごとに view/<n>.json を返し、無ければ
  # 最後に返したものを返す。view/fail があれば非 0 で終わる。check-runs/<job>/annotations には
  # ann/<job>.json（無ければ []）を返す。それ以外の呼び出しは記録だけして 0 で終わる
  cat > "${WORK}/bin/gh" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "${GH_LOG}"
if [ "\$1 \$2" = "pr view" ]; then
  [ -e "${WORK}/view/fail" ] && { echo "gh: HTTP 502" >&2; exit 1; }
  n=\$(( \$(cat "${WORK}/view/count" 2>/dev/null || echo 0) + 1 ))
  echo "\$n" > "${WORK}/view/count"
  [ -e "${WORK}/view/\${n}.json" ] && cp "${WORK}/view/\${n}.json" "${WORK}/view/last.json"
  cat "${WORK}/view/last.json"
  exit 0
fi
if [ "\$1 \$2" = "run list" ]; then
  [ -e "${WORK}/runs/fail" ] && { echo "gh: HTTP 502" >&2; exit 1; }
  n=\$(( \$(cat "${WORK}/runs/count" 2>/dev/null || echo 0) + 1 ))
  echo "\$n" > "${WORK}/runs/count"
  [ -e "${WORK}/runs/\${n}.json" ] && cp "${WORK}/runs/\${n}.json" "${WORK}/runs/last.json"
  cat "${WORK}/runs/last.json" 2>/dev/null || echo '[]'
  exit 0
fi
job="\$(printf '%s' "\$*" | sed -nE 's#.*check-runs/([0-9]+)/annotations.*#\1#p')"
if [ -n "\$job" ]; then
  cat "${WORK}/ann/\${job}.json" 2>/dev/null || echo '[]'
fi
exit 0
EOF
  chmod +x "${WORK}/bin/gh"
  export PATH="${WORK}/bin:${PATH}"
  export DEV_WORKFLOW_PR_STATE_DIR="$STATE_DIR"
  export DEV_WORKFLOW_CI_WATCH_INTERVAL=1
  export DEV_WORKFLOW_CI_WATCH_TIMEOUT=30
  gate_test_docs
}

teardown() {
  rm -rf "$WORK"
}

# Actions のチェック: $1=名前 $2=conclusion（空なら実行中） $3=run $4=job
actions_check() {
  if [ -n "$2" ]; then
    jq -cn --arg n "$1" --arg c "$2" --arg u "https://github.com/o/r/actions/runs/$3/job/$4" \
      '{name: $n, status: "COMPLETED", conclusion: $c, detailsUrl: $u}'
  else
    jq -cn --arg n "$1" --arg u "https://github.com/o/r/actions/runs/$3/job/$4" \
      '{name: $n, status: "IN_PROGRESS", conclusion: "", detailsUrl: $u}'
  fi
}

# gh pr view の JSON を view/<n>.json に置く: $1=n $2=state $3=mergeable $4=statusCheckRollup $5=headRefOid
put_view() {
  jq -cn --arg s "$2" --arg m "$3" --argjson c "$4" --arg h "$5" \
    '{state: $s, mergeable: $m, statusCheckRollup: $c, headRefOid: $h}' > "${WORK}/view/$1.json"
}

state_file() {
  printf '%s/o__r__5.json' "$STATE_DIR"
}

pr_view_calls() {
  grep -c '^pr view' "$GH_LOG" || true
}

# ── wait ──────────────────────────────────────────────────

@test "wait: stays silent while running and prints settled once the CI fails" {  # 実行中は黙り、落ちたら settled
  put_view 1 OPEN MERGEABLE "[$(actions_check build '' 11 77)]" h1
  put_view 2 OPEN MERGEABLE "[$(actions_check build FAILURE 11 77)]" h1
  run --separate-stderr "$SCRIPT" wait o/r 5
  [ "$status" -eq 0 ]
  [ "$(printf '%s\n' "$output" | wc -l | tr -d ' ')" -eq 1 ]
  [ "$(jq -r .result <<<"$output")" = settled ]
  [ "$(jq -r .obs.state <<<"$output")" = ci-fail ]
  [ "$(jq -c .obs.runs <<<"$output")" = '["11"]' ]
}

@test "wait: fetches annotations only on the settled observation" {  # 決着した回だけ annotation を取る
  put_view 1 OPEN MERGEABLE "[$(actions_check build '' 11 77)]" h1
  put_view 2 OPEN MERGEABLE "[$(actions_check build FAILURE 11 77)]" h1
  run --separate-stderr "$SCRIPT" wait o/r 5
  [ "$status" -eq 0 ]
  [ "$(grep -c 'check-runs/77/annotations' "$GH_LOG")" -eq 1 ]
  # annotation の呼び出しは 2 回目の pr view より後にある
  [ "$(grep -n 'check-runs/77/annotations' "$GH_LOG" | cut -d: -f1)" -gt "$(grep -n '^pr view' "$GH_LOG" | sed -n 2p | cut -d: -f1)" ]
}

@test "wait: a runner-lost annotation reaches the settled observation" {  # 通信切れの annotation は観測に入る
  put_view 1 OPEN MERGEABLE "[$(actions_check build FAILURE 11 77)]" h1
  jq -cn --arg m "$LOST" '[{message: $m}]' > "${WORK}/ann/77.json"
  run --separate-stderr "$SCRIPT" wait o/r 5
  [ "$status" -eq 0 ]
  [ "$(jq -r '.obs.checks[0].cause' <<<"$output")" = runner-lost ]
  [ "$(jq -r .obs.retry <<<"$output")" = true ]
}

@test "wait: a time-limit annotation reaches the settled observation as job-timeout" {  # 打ち切りの annotation は観測に入る
  put_view 1 OPEN MERGEABLE "[$(actions_check test CANCELLED 11 77)]" h1
  jq -cn --arg m "$TIMED_OUT" --arg c "$CANCELED" '[{message: $m}, {message: $c}]' > "${WORK}/ann/77.json"
  run --separate-stderr "$SCRIPT" wait o/r 5
  [ "$status" -eq 0 ]
  [ "$(jq -r .result <<<"$output")" = settled ]
  [ "$(jq -r '.obs.checks[0].cause' <<<"$output")" = job-timeout ]
  [ "$(jq -r .obs.retry <<<"$output")" = true ]
}

@test "wait: prints merged when the PR is merged" {  # マージされたら merged
  put_view 1 MERGED UNKNOWN "[$(actions_check build SUCCESS 11 77)]" h1
  run --separate-stderr "$SCRIPT" wait o/r 5
  [ "$status" -eq 0 ]
  [ "$output" = '{"result":"merged","obs":null}' ]
}

@test "wait: prints closed when the PR is closed" {  # 閉じられたら closed
  put_view 1 CLOSED MERGEABLE "[$(actions_check build FAILURE 11 77)]" h1
  run --separate-stderr "$SCRIPT" wait o/r 5
  [ "$status" -eq 0 ]
  [ "$output" = '{"result":"closed","obs":null}' ]
}

@test "wait: settles on ready without --until-merged" {  # --until-merged なしは ready で決着
  put_view 1 OPEN MERGEABLE "[$(actions_check build SUCCESS 11 77)]" h1
  run --separate-stderr "$SCRIPT" wait o/r 5
  [ "$status" -eq 0 ]
  [ "$(jq -r .result <<<"$output")" = settled ]
  [ "$(jq -r .obs.state <<<"$output")" = ready ]
}

@test "wait: --until-merged keeps waiting through ready" {  # --until-merged は ready でも待つ
  put_view 1 OPEN MERGEABLE "[$(actions_check build SUCCESS 11 77)]" h1
  put_view 2 MERGED UNKNOWN "[$(actions_check build SUCCESS 11 77)]" h1
  run --separate-stderr "$SCRIPT" wait o/r 5 --until-merged
  [ "$status" -eq 0 ]
  [ "$output" = '{"result":"merged","obs":null}' ]
  [ "$(pr_view_calls)" -eq 2 ]
}

@test "wait: --until-merged settles on ci-fail after ready without waiting for the timeout" {  # ready のあとの失敗は settled
  put_view 1 OPEN MERGEABLE "[$(actions_check build SUCCESS 11 77)]" h1
  put_view 2 OPEN MERGEABLE "[$(actions_check build FAILURE 12 78)]" h1
  jq -cn --arg m "$LOST" '[{message: $m}]' > "${WORK}/ann/78.json"
  DEV_WORKFLOW_CI_WATCH_TIMEOUT=13 run --separate-stderr "$SCRIPT" wait o/r 5 --until-merged
  [ "$status" -eq 0 ]
  [ "$(jq -r .result <<<"$output")" = settled ]
  [ "$(jq -r .obs.state <<<"$output")" = ci-fail ]
  [ "$(jq -r '.obs.checks[0].cause' <<<"$output")" = runner-lost ]
  [ "$(grep -c 'check-runs/78/annotations' "$GH_LOG")" -eq 1 ]
  [ "$(pr_view_calls)" -eq 2 ]
}

@test "wait: --until-merged settles on conflict after ready without waiting for the timeout" {  # ready のあとの競合は settled
  put_view 1 OPEN MERGEABLE "[$(actions_check build SUCCESS 11 77)]" h1
  put_view 2 OPEN CONFLICTING "[$(actions_check build SUCCESS 11 77)]" h1
  DEV_WORKFLOW_CI_WATCH_TIMEOUT=13 run --separate-stderr "$SCRIPT" wait o/r 5 --until-merged
  [ "$status" -eq 0 ]
  [ "$(jq -r .result <<<"$output")" = settled ]
  [ "$(jq -r .obs.state <<<"$output")" = conflict ]
  [ "$(pr_view_calls)" -eq 2 ]
}

@test "wait: prints timeout with the last observation when the limit passes" {  # 上限時間を超えたら timeout
  put_view 1 OPEN MERGEABLE "[$(actions_check build '' 11 77)]" h1
  DEV_WORKFLOW_CI_WATCH_TIMEOUT=3 run --separate-stderr "$SCRIPT" wait o/r 5
  [ "$status" -eq 0 ]
  [ "$(jq -r .result <<<"$output")" = timeout ]
  [ "$(jq -r .obs.state <<<"$output")" = wait ]
}

@test "wait: prints error after five consecutive gh failures" {  # gh が 5 回続けて失敗したら error
  touch "${WORK}/view/fail"
  run --separate-stderr "$SCRIPT" wait o/r 5
  [ "$status" -eq 0 ]
  [ "$output" = '{"result":"error","obs":null}' ]
  [ "$(pr_view_calls)" -eq 5 ]
  [ -n "$stderr" ]
}

@test "wait: does not touch the state directory" {  # 状態ファイルに触れない
  mkdir -p "$STATE_DIR"
  put_view 1 OPEN MERGEABLE "[$(actions_check build FAILURE 11 77)]" h1
  run --separate-stderr "$SCRIPT" wait o/r 5
  [ "$status" -eq 0 ]
  [ -z "$(ls -A "$STATE_DIR")" ]
}

@test "wait: missing arguments exit non-zero with empty stdout" {  # 引数不足は非 0
  run --separate-stderr "$SCRIPT" wait o/r
  [ "$status" -ne 0 ]
  [ -z "$output" ]
}

# ── next ──────────────────────────────────────────────────

@test "next: first sight decides from an empty state and writes the state file" {  # 初見で状態ファイルを作る
  put_view 1 OPEN MERGEABLE "[$(actions_check build FAILURE 11 77)]" h1
  run --separate-stderr "$SCRIPT" next o/r 5
  [ "$status" -eq 0 ]
  [ "$(jq -r .act <<<"$output")" = fix ]
  [ -f "$(state_file)" ]
  [ "$(jq -r .fixes "$(state_file)")" = 1 ]
  [ "$(jq -r .head "$(state_file)")" = h1 ]
}

@test "next: reads the previous state and escalates on the third failure" {  # 前回の状態を読んで escalate
  mkdir -p "$STATE_DIR"
  echo '{"state":"ci-fail","head":"h1","fixes":2}' > "$(state_file)"
  put_view 1 OPEN MERGEABLE "[$(actions_check build FAILURE 11 77)]" h2
  run --separate-stderr "$SCRIPT" next o/r 5
  [ "$status" -eq 0 ]
  [ "$(jq -r .act <<<"$output")" = escalate ]
  [ "$(jq -r .raised "$(state_file)")" = true ]
}

@test "next: passes --unrelated to observe and reruns" {  # --unrelated を observe に渡して rerun
  put_view 1 OPEN MERGEABLE "[$(actions_check flaky FAILURE 11 77)]" h1
  run --separate-stderr "$SCRIPT" next o/r 5 --unrelated flaky
  [ "$status" -eq 0 ]
  [ "$(jq -r .act <<<"$output")" = rerun ]
  [ "$(jq -r '.obs.checks[0].cause' <<<"$output")" = unrelated ]
  [ "$(jq -r .reran_head "$(state_file)")" = h1 ]
}

@test "next: the first job-timeout is rerun without counting a fix" {  # 1 回目の打ち切りはやり直す
  put_view 1 OPEN MERGEABLE "[$(actions_check test CANCELLED 11 77)]" h1
  jq -cn --arg m "$TIMED_OUT" '[{message: $m}]' > "${WORK}/ann/77.json"
  run --separate-stderr "$SCRIPT" next o/r 5
  [ "$status" -eq 0 ]
  [ "$(jq -r .act <<<"$output")" = rerun ]
  [ "$(jq -r .reran_head "$(state_file)")" = h1 ]
  [ "$(jq -r .fixes "$(state_file)")" = null ]
}

@test "next: a job-timeout on a HEAD whose rerun is used up escalates" {  # やり直しを使い切った HEAD の打ち切りはオーナーに上げる
  mkdir -p "$STATE_DIR"
  echo '{"state":"wait","head":"h1","reran_head":"h1"}' > "$(state_file)"
  put_view 1 OPEN MERGEABLE "[$(actions_check test CANCELLED 11 77)]" h1
  jq -cn --arg m "$TIMED_OUT" '[{message: $m}]' > "${WORK}/ann/77.json"
  run --separate-stderr "$SCRIPT" next o/r 5
  [ "$status" -eq 0 ]
  [ "$(jq -r .act <<<"$output")" = escalate ]
  [ "$(jq -r '.obs.checks[0].cause' <<<"$output")" = job-timeout ]
  [ "$(jq -r .raised "$(state_file)")" = true ]
  [ "$(jq -r .fixes "$(state_file)")" = null ]
}

@test "next: the same timed-out job after rerun is none and preserves the previous state" {
  mkdir -p "$STATE_DIR"
  local previous='{"state":"wait","head":"h1","reran_head":"h1","reran_jobs":["77"]}'
  echo "$previous" > "$(state_file)"
  put_view 1 OPEN MERGEABLE "[$(actions_check test CANCELLED 11 77)]" h1
  jq -cn --arg m "$TIMED_OUT" '[{message: $m}]' > "${WORK}/ann/77.json"
  run --separate-stderr "$SCRIPT" next o/r 5
  [ "$status" -eq 0 ]
  [ "$(jq -r .act <<<"$output")" = none ]
  [ "$(jq -r .obs.state <<<"$output")" = ci-fail ]
  [ "$(jq -r .next.state <<<"$output")" = wait ]
  [ "$(jq -c .next <<<"$output")" = "$previous" ]
  [ "$(cat "$(state_file)")" = "$previous" ]
}

@test "next: a different timed-out job after rerun escalates without counting a fix" {
  mkdir -p "$STATE_DIR"
  echo '{"state":"wait","head":"h1","reran_head":"h1","reran_jobs":["76"]}' > "$(state_file)"
  put_view 1 OPEN MERGEABLE "[$(actions_check test CANCELLED 11 77)]" h1
  jq -cn --arg m "$TIMED_OUT" '[{message: $m}]' > "${WORK}/ann/77.json"
  run --separate-stderr "$SCRIPT" next o/r 5
  [ "$status" -eq 0 ]
  [ "$(jq -r .act <<<"$output")" = escalate ]
  [ "$(jq -r .next.raised <<<"$output")" = true ]
  [ "$(jq -r .raised "$(state_file)")" = true ]
  jq -e 'has("fixes") | not' "$(state_file)"
}

@test "next: a cancel without the time-limit annotation is fix as before" {  # 上限時間の annotation が無い取り消しは直しに回る
  put_view 1 OPEN MERGEABLE "[$(actions_check test CANCELLED 11 77)]" h1
  jq -cn --arg c "$CANCELED" '[{message: $c}]' > "${WORK}/ann/77.json"
  run --separate-stderr "$SCRIPT" next o/r 5
  [ "$status" -eq 0 ]
  [ "$(jq -r .act <<<"$output")" = fix ]
  [ "$(jq -r '.obs.checks[0].cause' <<<"$output")" = real ]
}

@test "next: --after-fix reruns an unrelated failure on the same HEAD and keeps fixes" {  # 直しの担い手が関係ないと返したあと
  mkdir -p "$STATE_DIR"
  echo '{"state":"ci-fail","head":"h1","fixes":1}' > "$(state_file)"
  put_view 1 OPEN MERGEABLE "[$(actions_check flaky FAILURE 11 77)]" h1
  run --separate-stderr "$SCRIPT" next o/r 5 --unrelated flaky --after-fix
  [ "$status" -eq 0 ]
  [ "$(jq -r .act <<<"$output")" = rerun ]
  [ "$(jq -r .fixes "$(state_file)")" = 1 ]
  [ "$(jq -r .reran_head "$(state_file)")" = h1 ]
}

@test "next: without --after-fix the same failure on the same HEAD is none" {  # --after-fix なしは規則 3 で none
  mkdir -p "$STATE_DIR"
  echo '{"state":"ci-fail","head":"h1","fixes":1}' > "$(state_file)"
  put_view 1 OPEN MERGEABLE "[$(actions_check flaky FAILURE 11 77)]" h1
  run --separate-stderr "$SCRIPT" next o/r 5 --unrelated flaky
  [ "$status" -eq 0 ]
  [ "$(jq -r .act <<<"$output")" = none ]
}

@test "next: a gh failure leaves the state file unchanged" {  # gh の失敗で状態を書き換えない
  mkdir -p "$STATE_DIR"
  echo '{"fixes":1}' > "$(state_file)"
  touch "${WORK}/view/fail"
  run --separate-stderr "$SCRIPT" next o/r 5
  [ "$status" -ne 0 ]
  [ -z "$output" ]
  [ "$(cat "$(state_file)")" = '{"fixes":1}' ]
}

@test "next: an unreadable state file exits non-zero and is left as is" {  # 読めない状態ファイルで非 0
  mkdir -p "$STATE_DIR"
  echo 'not json' > "$(state_file)"
  put_view 1 OPEN MERGEABLE "[$(actions_check build FAILURE 11 77)]" h1
  run --separate-stderr "$SCRIPT" next o/r 5
  [ "$status" -ne 0 ]
  [ -z "$output" ]
  [ "$(cat "$(state_file)")" = 'not json' ]
}

@test "next: does not run the move itself (no gh run rerun)" {  # 一手を実行しない
  put_view 1 OPEN MERGEABLE "[$(actions_check flaky FAILURE 11 77)]" h1
  run --separate-stderr "$SCRIPT" next o/r 5 --unrelated flaky
  [ "$status" -eq 0 ]
  [ "$(jq -r .act <<<"$output")" = rerun ]
  ! grep -q '^run rerun' "$GH_LOG" || return 1
}

@test "next: state directory defaults under XDG_STATE_HOME" {  # 状態ディレクトリの既定
  unset DEV_WORKFLOW_PR_STATE_DIR
  put_view 1 OPEN MERGEABLE "[$(actions_check build FAILURE 11 77)]" h1
  XDG_STATE_HOME="${WORK}/xdg" run --separate-stderr "$SCRIPT" next o/r 5
  [ "$status" -eq 0 ]
  [ -f "${WORK}/xdg/dev-workflow/pr-state/o__r__5.json" ]
}

# ── references/ci-watch.md ────────────────────────────────

@test "reference: the LLM never merges" {  # gh pr merge を叩かない
  grep -qF 'LLM が `gh pr merge` や merge API を叩いてはならない' "$REF"
}

@test "reference: ready checks the four merge-blocking labels and until-merged timeout asks for the merge" {
  for l in human-merge needs-human-merge human-only needs-approval; do
    grep -qF -- "\`$l\`" "$REF" || { echo "missing label: $l"; return 1; }
  done
  grep -q '待たずに PR の URL を添えてオーナーにマージを頼み' "$REF"
  grep -q '`--until-merged` を付けて起動した `wait` なら、マージされなかったとして' "$REF"
}

@test "reference: after a fix push the watch resumes with passed removed and the gate is re-run only at ready" {
  grep -q '`agent-review:passed` を外したまま同じ状態ファイルで `wait` から始め直し' "$REF"
  grep -q 'ゲートの取り直しは `ready` になってから行う' "$REF"
  grep -q 'push のあとすぐにはゲートを取り直さない' "$REF"
  grep -q '`agent-review:pending` が付いている.*先にゲートを取り直す' "$REF"
  grep -q '合格するまで.*マージ待ち・マージ依頼.*に進まない' "$REF"
}

@test "reference: passed removal and gate re-run are limited to PRs that had agent-review:passed" {
  grep -q '`agent-review:passed` が付いていた PR のとき' "$REF"
  grep -q '`agent-review:passed` を外した PR' "$REF"
  grep -q '`ready` を受けたあとの扱いは呼び出し側が決める' "$REF"
}

# ── pr-review-gate / develop / gate-runner ────────────────

@test "gate skill: run_in_background sits after the step-5 check and before the step-6 heading" {
  local after before lines l
  # 手順 5 は stages/pass.md、手順 6 は stages/hold.md に分かれた。pass.md の中で手順 5 の実測確認より後、
  # 手順 5 の後ろの節（G として動くとき）より前にあること、手順 6 の見出しが hold.md にあることで見る
  grep -q '^### 6\. 保留処理' "$HOLD"
  after="$(grep -n '最後の実測確認は次の' "$PASS_STAGE" | head -1 | cut -d: -f1)"
  before="$(grep -n '^## G として動くとき' "$PASS_STAGE" | head -1 | cut -d: -f1)"
  [ -n "$after" ] && [ -n "$before" ]
  lines="$(grep -n 'op:role-wait.*背景起動' "$PASS_STAGE" | cut -d: -f1)"
  [ -n "$lines" ]
  for l in $lines; do
    [ "$l" -gt "$after" ] && [ "$l" -lt "$before" ] || { echo "line $l out of range ($after, $before)"; return 1; }
  done
}

@test "gate skill: refers to references/ci-watch.md and a subagent returns passed without watching" {
  grep -qF 'references/ci-watch.md' "$PASS_STAGE"
  grep -q 'サブエージェント.*見張りを始めずに `passed` を return' "$PASS_STAGE"
  grep -q '直しで commit が積まれたら.*`ready`.*手順 1 から' "$PASS_STAGE"
  grep -q '合格するまでマージ待ち・マージ依頼に進まない' "$PASS_STAGE"
}

@test "develop skill: (4) hands passed to the main session's watch and loops fix through W and G" {
  body="$(develop_procedures)"
  grep -q 'passed → 本体が .*ci-watch.md.*見張りを始める' <<<"$body"
  grep -q 'ci-watch\.md.* 全文を Read' <<<"$body"
  grep -qF 'CI 見張りの fix からの戻し方' <<<"$body"
  # 手順本体は既存正本へ集約。push 後は passed を外したまま wait/next、ready 後に再ゲート。
  grep -q 'push したら.*`agent-review:passed` を外したまま.*`wait`' "$REF"
  grep -q '`wait` → `next` を続け.*`ready` になってからゲートを取り直す' "$REF"
  grep -qF '通常経路のゲート取り直しは前提確認と重さ判定の新しい G から' <<<"$body"

}

@test "gate-runner: G returns passed without starting the CI watch" {
  grep -q 'G は CI の見張りを始めずに `passed` を return する' "$PASS_STAGE"
}

# ── Ready 化直後: 同じ HEAD の run が終わるまで ready にしない（#1580）──────────

# gh run list の n 回目の応答を置く: $1=n $2..=run の status（以降の回は最後のものを返す）
put_runs() {
  local n="$1"
  shift
  jq -cn '[$ARGS.positional[] | {status: .}]' --args "$@" > "${WORK}/runs/${n}.json"
}

@test "next: only skipped checks and a queued run on the same HEAD is not ready" {  # skipping だけ＋queued の run
  put_view 1 OPEN MERGEABLE "[$(actions_check test SKIPPED 11 77)]" h1
  put_runs 1 completed queued
  run --separate-stderr "$SCRIPT" next o/r 5
  [ "$status" -eq 0 ]
  [ "$(jq -r .act <<<"$output")" = none ]
  [ "$(jq -r .obs.state <<<"$output")" = wait ]
  grep -q '^run list --repo o/r --commit h1 ' "$GH_LOG"
}

@test "next: only skipped checks and every run completed is ready" {  # 全 run が決着済みなら従来どおり
  put_view 1 OPEN MERGEABLE "[$(actions_check test SKIPPED 11 77)]" h1
  put_runs 1 completed completed
  run --separate-stderr "$SCRIPT" next o/r 5
  [ "$status" -eq 0 ]
  [ "$(jq -r .act <<<"$output")" = ready ]
}

@test "next: a run list failure exits non-zero and leaves the state file unchanged" {  # run 一覧を取れなければ非 0
  mkdir -p "$STATE_DIR"
  echo '{"state":"wait","head":"h0"}' > "$(state_file)"
  put_view 1 OPEN MERGEABLE "[$(actions_check test SKIPPED 11 77)]" h1
  touch "${WORK}/runs/fail"
  run --separate-stderr "$SCRIPT" next o/r 5
  [ "$status" -ne 0 ]
  [ -z "$output" ]
  [ "$(cat "$(state_file)")" = '{"state":"wait","head":"h0"}' ]
}

@test "wait: keeps waiting while a run on the HEAD is queued and settles once it completes" {  # run が終わってから決着
  put_view 1 OPEN MERGEABLE "[$(actions_check test SKIPPED 11 77)]" h1
  put_runs 1 queued
  put_runs 2 in_progress
  put_runs 3 completed
  run --separate-stderr "$SCRIPT" wait o/r 5
  [ "$status" -eq 0 ]
  [ "$(jq -r .obs.state <<<"$output")" = ready ]
  [ "$(cat "${WORK}/runs/count")" -eq 3 ]
}

@test "wait: times out with a wait observation while a run stays queued" {  # queued のままなら timeout
  put_view 1 OPEN MERGEABLE "[$(actions_check test SKIPPED 11 77)]" h1
  put_runs 1 queued
  DEV_WORKFLOW_CI_WATCH_TIMEOUT=2 run --separate-stderr "$SCRIPT" wait o/r 5
  [ "$status" -eq 0 ]
  [ "$(jq -r .result <<<"$output")" = timeout ]
  [ "$(jq -r .obs.state <<<"$output")" = wait ]
}

@test "wait: five consecutive run list failures print error, not ready" {  # run 一覧の連続失敗は error
  put_view 1 OPEN MERGEABLE "[$(actions_check test SKIPPED 11 77)]" h1
  touch "${WORK}/runs/fail"
  run --separate-stderr "$SCRIPT" wait o/r 5
  [ "$status" -eq 0 ]
  [ "$output" = '{"result":"error","obs":null}' ]
}

@test "wait: run list failures that alternate with healthy observations do not add up to error" {  # 断続した失敗は 5 回でも error にならない
  # 奇数回は run 照会が要る候補（SKIPPED だけ）で一覧の取得に失敗し、偶数回は実行中で照会しない正常な観測
  local i
  for i in 1 3 5 7 9 11 13 15 17 19; do
    put_view "$i" OPEN MERGEABLE "[$(actions_check test SKIPPED 11 77)]" h1
    put_view "$((i + 1))" OPEN MERGEABLE "[$(actions_check build '' 11 77)]" h1
  done
  touch "${WORK}/runs/fail"
  DEV_WORKFLOW_CI_WATCH_TIMEOUT=13 run --separate-stderr "$SCRIPT" wait o/r 5
  [ "$status" -eq 0 ]
  [ "$(jq -r .result <<<"$output")" = timeout ]
}

@test "wait: a run list failure does not replace the last observation reported on timeout" {  # 取れなかった回は最後の観測を潰さない
  put_view 1 OPEN MERGEABLE "[$(actions_check build '' 11 77)]" hA
  put_view 2 OPEN MERGEABLE "[$(actions_check test SKIPPED 11 77)]" hB
  touch "${WORK}/runs/fail"
  DEV_WORKFLOW_CI_WATCH_TIMEOUT=3 run --separate-stderr "$SCRIPT" wait o/r 5
  [ "$status" -eq 0 ]
  [ "$(jq -r .result <<<"$output")" = timeout ]
  [ "$(jq -r .obs.head <<<"$output")" = hA ]
}

# ── 同じ HEAD に古い run の行が残っているときは新しい run で判定する（#1595）──────────

# run 11 と 12 が同じ workflow の run である、という gh run list の応答
put_same_workflow_runs() {
  echo '[{"status":"completed","databaseId":11,"workflowDatabaseId":1},{"status":"completed","databaseId":12,"workflowDatabaseId":1}]' > "${WORK}/runs/1.json"
}

@test "next: an old cancelled run next to a newer successful run of the same check is ready" {
  put_view 1 OPEN MERGEABLE "[$(actions_check test CANCELLED 11 77),$(actions_check test SUCCESS 12 78)]" h1
  put_same_workflow_runs
  run --separate-stderr "$SCRIPT" next o/r 5
  [ "$status" -eq 0 ]
  [ "$(jq -r .act <<<"$output")" = ready ]
}

@test "wait: an old cancelled run does not settle while the newer run of the same check is running" {
  put_view 1 OPEN MERGEABLE "[$(actions_check test CANCELLED 11 77),$(actions_check test '' 12 78)]" h1
  put_view 2 OPEN MERGEABLE "[$(actions_check test CANCELLED 11 77),$(actions_check test SUCCESS 12 78)]" h1
  put_same_workflow_runs
  run --separate-stderr "$SCRIPT" wait o/r 5
  [ "$status" -eq 0 ]
  [ "$(jq -r .result <<<"$output")" = settled ]
  [ "$(jq -r .obs.state <<<"$output")" = ready ]
  [ "$(pr_view_calls)" -eq 2 ]
}

@test "wait: an old failed run does not settle while the newer run of the same check is running" {
  put_view 1 OPEN MERGEABLE "[$(actions_check test FAILURE 11 77),$(actions_check test '' 12 78)]" h1
  put_same_workflow_runs
  DEV_WORKFLOW_CI_WATCH_TIMEOUT=2 run --separate-stderr "$SCRIPT" wait o/r 5
  [ "$status" -eq 0 ]
  [ "$(jq -r .result <<<"$output")" = timeout ]
  [ "$(jq -r .obs.state <<<"$output")" = wait ]
}

@test "wait: an old cancelled or failed run does not settle while the newer run of the same check is queued" {
  local c
  for c in CANCELLED FAILURE; do
    put_view 1 OPEN MERGEABLE "[$(actions_check test "$c" 11 77),$(actions_check test '' 12 78 | jq -c '.status = "QUEUED"')]" h1
    put_same_workflow_runs
    DEV_WORKFLOW_CI_WATCH_TIMEOUT=2 run --separate-stderr "$SCRIPT" wait o/r 5
    [ "$status" -eq 0 ]
    [ "$(jq -r .result <<<"$output")" = timeout ]
    [ "$(jq -r .obs.state <<<"$output")" = wait ]
  done
}

@test "next: a run list failure with the same check in two runs does not rerun the old run" {
  put_view 1 OPEN MERGEABLE "[$(actions_check test CANCELLED 11 77),$(actions_check test '' 12 78)]" h1
  touch "${WORK}/runs/fail"
  run --separate-stderr "$SCRIPT" next o/r 5 --unrelated test
  [ "$status" -ne 0 ]
  [ -z "$output" ]
  [ ! -e "$(state_file)" ]
}

@test "wait: a run list failure with the same check in two runs does not settle as ci-fail" {
  put_view 1 OPEN MERGEABLE "[$(actions_check test CANCELLED 11 77),$(actions_check test '' 12 78)]" h1
  touch "${WORK}/runs/fail"
  run --separate-stderr "$SCRIPT" wait o/r 5
  [ "$status" -eq 0 ]
  [ "$output" = '{"result":"error","obs":null}' ]
}

@test "wait: a newer run that appears between the two run lists does not settle" {
  put_view 1 OPEN MERGEABLE "[$(actions_check test CANCELLED 11 77),$(actions_check test '' 12 78)]" h1
  echo '[{"status":"completed","databaseId":11,"workflowDatabaseId":1}]' > "${WORK}/runs/1.json"
  echo '[{"status":"completed","databaseId":11,"workflowDatabaseId":1},{"status":"queued","databaseId":12,"workflowDatabaseId":1}]' > "${WORK}/runs/2.json"
  DEV_WORKFLOW_CI_WATCH_TIMEOUT=3 run --separate-stderr "$SCRIPT" wait o/r 5
  [ "$status" -eq 0 ]
  [ "$(jq -r .result <<<"$output")" = timeout ]
  [ "$(jq -r .obs.state <<<"$output")" = wait ]
}

@test "next: a run list failure does not rerun the old run when the newer check carries targetUrl" {
  put_view 1 OPEN MERGEABLE "[$(actions_check test CANCELLED 11 77),$(actions_check test '' 12 78 | jq -c '.targetUrl = .detailsUrl | del(.detailsUrl)')]" h1
  touch "${WORK}/runs/fail"
  run --separate-stderr "$SCRIPT" next o/r 5 --unrelated test
  [ "$status" -ne 0 ]
  [ ! -e "$(state_file)" ]
}

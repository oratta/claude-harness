#!/usr/bin/env bash
# PR の状態を分類し、前回の状態から次の一手を決める。セッションと常駐の見張り（pr-watch など）が
# 同じ判断を呼ぶための共有部品で、状態の保存・依頼の列・あなた待ち・`gh run rerun` の実行は
# 呼び出し側が持つ。
#
#   view="$(gh pr view "$n" --repo "$repo" --json mergeable,statusCheckRollup,headRefOid)"
#   printf '%s' "$view" | pr-state.sh annotations "$repo" > "$hints"
#   printf '%s' "$view" | pr-state.sh observe --hints "$hints" [--unrelated <check名>]... \
#     | pr-state.sh decide "$prev"      # → {"act":..., "next":{...}, "obs":{...}}
#
# サブコマンド（入力はどれも標準入力、出力は 1 行 JSON）:
#   observe [--hints <file>] [--runs <file>] [--unrelated <check名>]...
#       gh pr view の JSON → {head, state, failed, runs, checks, retry}
#       state: conflict / ci-fail / ready / wait。--runs（runs の出力）に status が completed でない
#       run が 1 つでもあれば、ready でなく wait（Ready 化直後は Draft のときの skipping だけが
#       チェックに残り、新しい run はまだチェックに現れないため）。checks は落ちたチェックごとの
#       {name, run, job, cause}、cause は runner-lost（--hints の annotations_by_job.<job> に
#       通信切れの文言）→ job-timeout（同じく、ジョブの上限時間での打ち切りの文言）→
#       unrelated（--unrelated の名前）→ real の順。retry は ci-fail で、
#       落ちたチェックがすべて real でなく、すべてに run ID があるときだけ true
#       同じ workflow の同名のチェックが複数の run にあるときは、run ID が新しい run の行だけを数える
#       （打ち切られた古い run の行が statusCheckRollup に残るため）。workflow は --runs の
#       workflowDatabaseId で、名前は置き換え前の字で突き合わせる。--runs に無い run の行は置き換えず、
#       新しい run の行が SKIPPED / NEUTRAL のときも置き換えない
#   decide [<前回の状態の JSON>]
#       observe の出力 → {act, next, obs}。act: none / ready / rerun / fix / escalate
#       状態のキー: state / head / reran_head（やり直した HEAD）/
#       reran_jobs（やり直し前のジョブ ID の並び）/ fixes（PR ごとの修正回数の累計）/
#       raised（オーナーに上げ済み）。知らないキーは next にそのまま引き継ぐ。
#       前回の状態が省略・null・{} なら初見。やり直しは HEAD ごとに 1 回、fix は 2 回まで、
#       3 回目は escalate。やり直しを使い切った HEAD で、real が混ざらず job-timeout を含む
#       失敗を見たら、fix でなく escalate（fixes は増やさない。前回の原因は見ない）
#       やり直した HEAD で、観測のジョブ ID がすべて reran_jobs に含まれる失敗を見たら none
#       （next は前回の状態のまま。古い結果の読み飛ばし）
#   annotations <owner/repo>
#       gh pr view の JSON → {"annotations_by_job": {"<job>": [<message>, ...]}}
#       落ちた Actions のジョブごとに gh api repos/<owner/repo>/check-runs/<job>/annotations を呼ぶ
#       （Actions ではジョブ ID とチェックラン ID が同じ）。gh の認証と対象リポジトリの checks の
#       読み取り権限が要る。1 件の取得に失敗したらそのジョブを除いて警告し、残りを続けて exit 0
#
#   runs <owner/repo>
#       gh pr view の JSON → headRefOid の workflow run の一覧 [{"status": ...}, ...]（新しい順に 100 件）
#       取得に失敗したら標準出力に何も出さず exit 1
#
# gh を呼ぶのは annotations と runs だけ。observe / decide は入力だけで決まる。
# 読めない入力（JSON でない標準入力・前回の状態・--hints）は標準出力に何も出さず exit 1。
# 仕様の正本: openspec の dev-workflow-pr-state。
set -uo pipefail

# 実行マシンの通信切れを示す annotation の文言（GitHub が変えたらここだけ直す）
RUNNER_LOST_MSG='The self-hosted runner lost communication with the server'
# ジョブが上限時間（timeout-minutes）で打ち切られたことを示す annotation の文言。全文は
# "The job running on runner <名前> has exceeded the maximum execution time of <N> minutes." の形で
# ランナー名と分数が入るので、変わらない部分だけを見る（GitHub が変えたらここだけ直す）
JOB_TIMEOUT_MSG='maximum execution time'

PR_STATE_JQ='
def verdict:
  ((.conclusion // "") | tostring) as $c
  | (if $c != "" then $c else ((.state // .status // "") | tostring) end) | ascii_upcase
  | if IN("SUCCESS","NEUTRAL","SKIPPED") then "ok"
    elif IN("PENDING","EXPECTED","QUEUED","IN_PROGRESS","WAITING","REQUESTED","") then "pending"
    else "fail" end;
def checks($runs):
  ([$runs[] | select(.databaseId != null and .workflowDatabaseId != null)
    | {key: (.databaseId | tostring), value: .workflowDatabaseId}] | from_entries) as $wfs
  |
  [.statusCheckRollup[]?
   | ((.detailsUrl // .targetUrl // "") | tostring) as $u
   | ((.name // .context // "?") | tostring) as $raw
   | ($u | (capture("/actions/runs/(?<id>[0-9]+)(/|$)") | .id) // null) as $run
   | { name: ($raw | gsub("[\t\n,]"; " ")), raw: $raw,
       v: verdict,
       run: $run,
       job: ($u | (capture("/actions/runs/[0-9]+/job/(?<id>[0-9]+)") | .id) // null),
       wf: (if $run == null then null else $wfs[$run] end),
       skip: ((.conclusion // "") | tostring | ascii_upcase | IN("NEUTRAL","SKIPPED")) }]
  | . as $all
  | map(select(. as $c
      | $c.wf == null
        or (any($all[];
              .wf == $c.wf and .raw == $c.raw and (.skip | not)
              and (.run | tonumber) > ($c.run | tonumber)) | not))
    | del(.wf, .skip, .raw));
def observe($hints; $runs; $unrelated):
  checks($runs) as $cs
  | ($cs | map(select(.v == "fail"))) as $f
  | ($f | map({name, run, job,
               cause: (.job as $j | .name as $n
                       | (if $j != null then [($hints.annotations_by_job[$j] // [])[] | tostring]
                          else [] end) as $msgs
                       | if any($msgs[]; contains($lost)) then "runner-lost"
                         elif any($msgs[]; contains($timedout)) then "job-timeout"
                         elif any($unrelated[]; tostring | gsub("[\t\n,]"; " ") == $n) then "unrelated"
                         else "real" end)})) as $fc
  | (if .mergeable == "CONFLICTING" then "conflict"
     elif .mergeable == "UNKNOWN" then "wait"
     elif ($f | length) > 0 then "ci-fail"
     elif .mergeable == "MERGEABLE" and all($cs[]; .v == "ok") and all($runs[]; .status == "completed") then "ready"
     else "wait" end) as $state
  | { head: ((.headRefOid // "") | tostring),
      state: $state,
      failed: ($f | map(.name) | unique),
      runs: ($f | map(.run // empty) | unique),
      checks: $fc,
      retry: ($state == "ci-fail" and ($fc | length) > 0
              and all($fc[]; .cause != "real" and .run != null)) };
def job_ids($obs): [($obs.checks // [])[] | .job];
def decide($prev; $obs):
  ($prev // {}) as $p
  | ($p + {state: $obs.state, head: $obs.head}) as $seen
  | if $obs.state == "wait" then {act: "none", next: (if $p.head == $obs.head then $p else $seen end)}
    elif $obs.state == "ready" then {act: "ready", next: $seen}
    elif $p.state == $obs.state and $p.head == $obs.head then {act: "none", next: $seen}
    elif $p.raised == true then {act: "none", next: $seen}
    elif $obs.state == "ci-fail" and $p.reran_head == $obs.head
         and ($p.reran_jobs | type) == "array" and $p.reran_jobs != [] and all($p.reran_jobs[]; . != null)
         and job_ids($obs) != [] and all(job_ids($obs)[]; IN($p.reran_jobs[]))
      then {act: "none", next: $p}
    elif $obs.state == "ci-fail" and $obs.retry == true and $p.reran_head != $obs.head
      then {act: "rerun", next: ($seen + {state: "wait", reran_head: $obs.head, reran_jobs: job_ids($obs)})}
    elif $obs.state == "ci-fail" and $obs.retry == true
         and any(($obs.checks // [])[]; .cause == "job-timeout")
      then {act: "escalate", next: ($seen + {raised: true})}
    elif ($p.fixes // 0) >= 2 then {act: "escalate", next: ($seen + {raised: true})}
    else {act: "fix", next: ($seen + {fixes: (($p.fixes // 0) + 1)})} end
  | . + {obs: $obs};
'

die() { echo "pr-state.sh: $*" >&2; exit 1; }

cmd_observe() {
  local hints='{}' runs='[]' unrelated=()
  while [ $# -gt 0 ]; do
    case "$1" in
      --hints)
        [ -n "${2-}" ] || die "--hints needs a file"
        hints="$(jq -cse 'if length == 1 and (.[0] | type == "object") and ((.[0].annotations_by_job // {}) | type == "object" and all(.[]; type == "array" or type == "null")) then .[0] else error("bad hints") end' "$2" 2>/dev/null)" \
          || die "cannot read --hints file: $2"
        shift 2 ;;
      --runs)
        [ -n "${2-}" ] || die "--runs needs a file"
        runs="$(jq -cse 'if length == 1 and (.[0] | type == "array" and all(.[]; type == "object")) then .[0] else error("bad runs") end' "$2" 2>/dev/null)" \
          || die "cannot read --runs file: $2"
        shift 2 ;;
      --unrelated)
        [ -n "${2-}" ] || die "--unrelated needs a check name"
        unrelated+=("$2"); shift 2 ;;
      *) die "unknown argument: $1" ;;
    esac
  done
  local names
  names="$(jq -cn '$ARGS.positional' --args ${unrelated[@]+"${unrelated[@]}"})"
  jq -ce --arg lost "$RUNNER_LOST_MSG" --arg timedout "$JOB_TIMEOUT_MSG" --argjson hints "$hints" --argjson runs "$runs" --argjson unrelated "$names" \
    "$PR_STATE_JQ"' if type == "object" then observe($hints; $runs; $unrelated) else error("not an object") end' \
    2>/dev/null || die "cannot read gh pr view JSON from stdin"
}

cmd_decide() {
  local prev="${1:-null}" obs
  jq -e 'type == "object" or type == "null"' <<<"$prev" >/dev/null 2>&1 \
    || die "cannot read previous state: $prev"
  obs="$(jq -ce 'if type == "object" then . else error("not an object") end' 2>/dev/null)" \
    || die "cannot read observe output from stdin"
  jq -cn --argjson p "$prev" --argjson o "$obs" "$PR_STATE_JQ"' decide($p; $o)'
}

cmd_annotations() {
  local repo="${1-}" view jobs job msgs out='{}'
  [ -n "$repo" ] || die "usage: pr-state.sh annotations <owner/repo>"
  view="$(jq -ce 'if type == "object" then . else error("not an object") end' 2>/dev/null)" \
    || die "cannot read gh pr view JSON from stdin"
  jobs="$(jq -r "$PR_STATE_JQ"' [checks([])[] | select(.v == "fail" and .job != null) | .job] | unique[]' <<<"$view")"
  for job in $jobs; do
    if ! msgs="$(gh api "repos/${repo}/check-runs/${job}/annotations?per_page=100" 2>/dev/null \
                 | jq -ce '[.[] | .message // empty | tostring]' 2>/dev/null)"; then
      echo "pr-state.sh: warning: cannot fetch annotations for job ${job} in ${repo}" >&2
      continue
    fi
    out="$(jq -c --arg j "$job" --argjson m "$msgs" '.[$j] = $m' <<<"$out")"
  done
  jq -cn --argjson a "$out" '{annotations_by_job: $a}'
}

cmd_runs() {
  local repo="${1-}" head
  [ -n "$repo" ] || die "usage: pr-state.sh runs <owner/repo>"
  head="$(jq -er 'if type == "object" then .headRefOid // empty else error("not an object") end' 2>/dev/null)" \
    && [ -n "$head" ] || die "cannot read headRefOid from stdin"
  gh run list --repo "$repo" --commit "$head" --limit 100 --json status,databaseId,workflowDatabaseId 2>/dev/null \
    | jq -ce 'if type == "array" then . else error("not an array") end' 2>/dev/null \
    || die "cannot list workflow runs for ${head} in ${repo}"
}

case "${1-}" in
  runs) shift; cmd_runs "$@" ;;
  observe) shift; cmd_observe "$@" ;;
  decide) shift; cmd_decide "$@" ;;
  annotations) shift; cmd_annotations "$@" ;;
  *) die "usage: pr-state.sh observe [--hints F] [--runs F] [--unrelated NAME]... | decide [PREV] | annotations OWNER/REPO | runs OWNER/REPO" ;;
esac

#!/usr/bin/env bash
# エピック全体の状態を 1 画面で出す（読み取り専用。何も書かず、LLM も呼ばない）。
#   epic-status.sh <エピック番号>
# 子ごとに PR・ゲート・待っている相手（主・親・子・CI・なし）・理由を表で出し、末尾に `主が次にすること:` を出す。
# 子の一覧 = 状態の記録（epic-state.sh の置き場）と sub-issue（同じリポジトリのもの）の和集合。sub-issue が 0 件か
#   読めないときだけ、エピック本文の表の行・チェックリスト行の #N（owner/repo#N の別リポジトリの参照は除く）を足す。
# PR は本文で最初に現れる Closes|Fixes|Refs #N で子に結び付ける（open 優先、無ければ最新のマージ済み、無ければ最新の closed）。
# 単一リポジトリのエピックだけを扱う（エピックのリポジトリは親のワークツリーの origin から読む）。
# exit: 0 = 全員読めた / 1 = 引数の誤り・前提の欠け / 2 = 一部が不明
# 正本: openspec の dev-workflow-epic-status spec。
set -uo pipefail
DIR="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=plugins/dev-workflow/scripts/epic-state.sh
source "$DIR/epic-state.sh"

usage() { echo 'usage: epic-status.sh <epic number>' >&2; exit 1; }
[ "$#" -eq 1 ] || usage
epic="$1"
[[ "$epic" =~ ^[0-9]+$ ]] || usage
command -v gh >/dev/null 2>&1 || { echo "gh is required" >&2; exit 1; }
command -v jq >/dev/null 2>&1 || { echo "jq is required" >&2; exit 1; }
es_root_init || exit 1
repo="$(es_epic_repo)" || exit 1

PR_LIMIT=200
rc=0
declare -a failed=()

# --- 子の一覧 ---
# 読めない記録の番号とパスを同じ位置で持つ。macOS の bash 3.2 に連想配列は無く、番号を添字にすると先頭の 0 が八進数になる
declare -a unreadable_nums=() unreadable_paths=()
# 番号 $1 の読めない記録のパスを出す。無ければ 1
unreadable_path() {
  local i=0
  while [ "$i" -lt "${#unreadable_nums[@]}" ]; do
    [ "${unreadable_nums[$i]}" != "$1" ] || { printf '%s' "${unreadable_paths[$i]}"; return 0; }
    i=$((i + 1))
  done
  return 1
}
nums=""
dir="$ES_ROOT/$(es_name "$repo" "$epic")"
for f in "$dir"/*.json; do
  [ -f "$f" ] || continue
  if rec="$(es_read "$f")"; then
    n="$(printf '%s' "$rec" | jq -r --arg r "$(es_lower "$repo")" 'select((.repo | ascii_downcase) == $r) | .number')"
    [ -n "$n" ] && nums="$nums $n"
  else
    n="$(basename "$f" .json | sed -n 's/.*-\([0-9][0-9]*\)$/\1/p')"
    if [ -n "$n" ]; then
      nums="$nums $n"; unreadable_nums+=("$n"); unreadable_paths+=("$f")
      echo "unreadable state record: $f" >&2; rc=2
    fi
  fi
done
use_body=1
if sub_json="$(gh api "repos/$repo/issues/$epic/sub_issues" --paginate 2>/dev/null)" \
  && sub_total="$(printf '%s' "$sub_json" | jq -s '[.[][]?] | length' 2>/dev/null)" && [ -n "$sub_total" ]; then
  if [ "$sub_total" -gt 0 ]; then
    use_body=0
    nums="$nums $(printf '%s' "$sub_json" | jq -r --arg r "/repos/$(es_lower "$repo")" \
      '.[]? | select((.repository_url // "") | ascii_downcase | endswith($r)) | .number')"
  fi
else
  echo "could not read the sub-issues of #$epic (falling back to the epic body)" >&2; rc=2
fi
if [ "$use_body" = 1 ]; then
  if body_json="$(gh api "repos/$repo/issues/$epic" 2>/dev/null)" && [ -n "$body_json" ]; then
    body_nums="$(printf '%s' "$body_json" | jq -r '.body // ""' \
      | grep -E '^[[:space:]]*(\||- \[[ xX]\])' | grep -oE '(^|[^A-Za-z0-9._/-])#[0-9]+' | grep -oE '[0-9]+$')"
    nums="$nums $body_nums"
  else
    echo "could not read the epic body: #$epic (children from state records and sub-issues only)" >&2; rc=2
  fi
fi
children="$(for n in $nums; do [ "$n" = "$epic" ] || echo "$n"; done | sort -n | uniq)"
[ -n "$children" ] || { echo "no children found for #$epic"; echo '主が次にすること: なし'; exit "$rc"; }

# --- PR 一覧（1 回） ---
pr_ok=1
prs="$(gh pr list -R "$repo" --state all --limit "$PR_LIMIT" \
  --json number,state,body,labels,statusCheckRollup,headRefOid,updatedAt,url 2>/dev/null)" && [ -n "$prs" ] || { pr_ok=0; prs='[]'; }
if [ "$pr_ok" = 0 ]; then
  echo "could not list PRs; PR and gate are shown as 不明" >&2; rc=2
elif [ "$(printf '%s' "$prs" | jq 'length')" -ge "$PR_LIMIT" ]; then
  echo "PR list may be truncated at $PR_LIMIT; older PRs of long-running children can show as no PR" >&2
fi

# open の PR $1 の CI を ok / run / fail / unknown に分ける。全件で数えて失敗のときだけ run の一覧を読み、
# 新しい run に置き換えられた古い run の行を pr-state.sh と同じ規則で除く（判定は pr-state.sh に任せる）。
# 一覧を取れず、同じ名前のチェックが複数の run にあるときは新旧を決められないので unknown
ci_state() {
  local ci runs state
  ci="$(printf '%s' "$1" | jq -r '
    [.statusCheckRollup[]? |
      ((.conclusion // "") | tostring) as $c
      | (if $c != "" then $c else ((.state // .status // "") | tostring) end) | ascii_upcase
      | if IN("SUCCESS","NEUTRAL","SKIPPED") then "ok"
        elif IN("PENDING","EXPECTED","QUEUED","IN_PROGRESS","WAITING","REQUESTED","") then "run"
        else "fail" end] | if index("fail") then "fail" elif index("run") then "run" else "ok" end')"
  [ "$ci" = fail ] || { printf '%s' "$ci"; return; }
  if runs="$(printf '%s' "$1" | "$DIR/pr-state.sh" runs "$repo" 2>/dev/null)"; then
    # mergeable はここでは見ないので MERGEABLE に固定し、state をチェックと run だけで決めさせる
    state="$(printf '%s' "$1" | jq -c '.mergeable = "MERGEABLE"' \
      | "$DIR/pr-state.sh" observe --runs <(printf '%s' "$runs") | jq -r '.state')"
    case "$state" in
      ready) printf ok ;;
      wait) printf run ;;
      ci-fail) printf fail ;;
      *) printf unknown ;;
    esac
  elif printf '%s' "$1" | jq -e '[.statusCheckRollup[]?
      | {n: (.name // .context), r: ((.detailsUrl // .targetUrl // "") | tostring | (capture("/actions/runs/(?<id>[0-9]+)(/|$)") | .id) // null)}
      | select(.r != null)]
    | group_by(.n) | any(map(.r) | unique | length > 1)' >/dev/null 2>&1; then
    printf unknown
  else
    printf fail
  fi
}

# 子 N の PR を選ぶ（open 優先 → 最新のマージ済み → 最新の closed）。無ければ空
# マージ済みでも本文の最初の参照が Refs の PR（区切りの PR）は子の完了に数えない
pick_pr() {
  printf '%s' "$prs" | jq -c --argjson n "$1" '
    [ .[] | select((.body // "") | capture("(?i)(?:closes|fixes|refs)\\s+#(?<n>[0-9]+)")? | (.n | tonumber) == $n) ]
    | (map(select(.state == "OPEN")) | sort_by(.updatedAt) | last)
      // (map(select(.state == "MERGED")) | sort_by(.updatedAt) | last)
      // (map(select(.state == "CLOSED")) | sort_by(.updatedAt) | last) // empty'
}

declare -a rows=() owner_lines=()
for n in $children; do
  pr="" ; pr_txt="-"; gate="-"; who=""; why=""
  issue="" ; blockers=""
  if bad="$(unreadable_path "$n")"; then
    who="不明"; why="読めない記録: $bad"
    rows+=("#$n|-|-|$who|$why"); continue
  fi
  if ! issue="$(gh api "repos/$repo/issues/$n" 2>/dev/null)" || [ -z "$issue" ]; then
    failed+=("#$n"); rc=2
    rows+=("#$n|-|-|不明|issue を取得できない"); continue
  fi
  if ! blockers="$(gh api "repos/$repo/issues/$n/dependencies/blocked_by" 2>/dev/null)" || [ -z "$blockers" ]; then
    failed+=("#$n"); rc=2
    rows+=("#$n|-|-|不明|依存を取得できない"); continue
  fi
  istate="$(printf '%s' "$issue" | jq -r '.state // ""' | tr 'A-Z' 'a-z')"
  ilabels="$(printf '%s' "$issue" | jq -r '[.labels[]?.name] | join(",")')"
  open_blocker="$(printf '%s' "$blockers" | jq -r '[.[] | select((.state // "" | ascii_downcase) == "open") | .number] | first // empty')"
  [ "$pr_ok" = 1 ] && pr="$(pick_pr "$n")"
  pstate=""; plabels=""; pref=""; pnum=""
  if [ -n "$pr" ]; then
    pstate="$(printf '%s' "$pr" | jq -r '.state')"
    pnum="$(printf '%s' "$pr" | jq -r '.number')"
    # 本文で最初に現れる参照の語（closes / fixes / refs）。refs は区切りの PR で issue を閉じない
    pref="$(printf '%s' "$pr" | jq -r '(.body // "") | capture("(?i)(?<k>closes|fixes|refs)\\s+#[0-9]+")? | .k | ascii_downcase')"
    plabels="$(printf '%s' "$pr" | jq -r '[.labels[]?.name] | join(",")')"
    pr_txt="#$(printf '%s' "$pr" | jq -r '.number') $(printf '%s' "$pstate" | tr 'A-Z' 'a-z')"
    case ",$plabels," in
      *,agent-review:passed,*) gate="passed" ;;
      *,agent-review:failed,*) gate="failed" ;;
      *,agent-review:pending,*) gate="pending" ;;
    esac
  elif [ "$pr_ok" = 0 ]; then pr_txt="不明"; gate="不明"
  fi
  stop=""; stop_uuid=""; told_uuid=""
  f="$dir/$(es_name "$repo" "$n").json"
  if [ -f "$f" ]; then
    stop="$(es_get "$f" stop)"; stop_uuid="$(es_get "$f" stop_uuid)"; told_uuid="$(es_get "$f" told_uuid)"
  fi
  case "$ilabels,$plabels," in *needs-approval*) has_na=1 ;; *) has_na=0 ;; esac
  # 待ちの判定（上から最初に当たったもの）
  if [ "$istate" = closed ] || { [ "$pstate" = MERGED ] && [ "$pref" != refs ]; }; then who="なし"; why="完了"
  elif [ "$has_na" = 1 ]; then who="主"; why="needs-approval が付いている"
  elif [ "$stop" = stopped-seen ] && [ -n "$stop_uuid" ] && [ "$stop_uuid" = "$told_uuid" ]; then
    who="主"; why="止まりを主に伝え済み"
  elif [ "$stop" = stopped ] || [ "$stop" = stopped-seen ]; then
    if [ -n "$open_blocker" ]; then who="子"; why="依存先 #$open_blocker の完了待ち"
    else who="親"; why="止まりを親が受けて捌いている"; fi
  elif [ "$pr_ok" = 0 ]; then who="不明"; why="PR 一覧を取得できない"
  elif [ "$pstate" = OPEN ]; then
    ci="$(ci_state "$pr")"
    if [ "$ci" = unknown ]; then
      echo "could not check the workflow runs of #$pnum; CI is shown as undecided" >&2; rc=2
    fi
    if [ "$ci" = unknown ]; then who="CI"; why="チェックの run 一覧を取得できない"
    else case ",$plabels," in
      *,agent-review:passed,*)
        if [ "$ci" = ok ]; then
          who="親"
          case ",$plabels," in *,parent-merge-approved,*) why="自動マージの処理待ち" ;; *) why="マージ判断" ;; esac
        elif [ "$ci" = fail ]; then who="CI"; why="チェックが失敗している"
        else who="CI"; why="チェックが実行中"; fi ;;
      *)
        if [ "$ci" = fail ]; then who="CI"; why="チェックが失敗している"
        elif [ "$ci" = run ]; then who="CI"; why="チェックが実行中"
        elif [ "$gate" = failed ]; then who="子"; why="ゲート不合格・修正中"
        else who="子"; why="ゲート中"; fi ;;
    esac; fi
  elif [ -z "$pr" ] && [ -n "$open_blocker" ]; then who="子"; why="依存先 #$open_blocker の完了待ち"
  elif [ "$pstate" = MERGED ] && [ "$pref" = refs ]; then who="子"; why="区切りの PR #$pnum はマージ済み・残りを作業中"
  else who="子"; why="作業中"; fi
  rows+=("#$n|$pr_txt|$gate|$who|$why")
  [ "$who" = 主 ] && owner_lines+=("- #$n $why")
done

printf '%-8s %-14s %-8s %-6s %s\n' 子 PR ゲート 待ち 理由
for r in "${rows[@]}"; do
  IFS='|' read -r a b c d e <<<"$r"
  printf '%-8s %-14s %-8s %-6s %s\n' "$a" "$b" "$c" "$d" "$e"
done
if [ "${#owner_lines[@]}" -eq 0 ]; then
  echo '主が次にすること: なし'
else
  echo '主が次にすること:'
  printf '%s\n' "${owner_lines[@]}"
fi
[ "${#failed[@]}" -eq 0 ] || echo "could not read: ${failed[*]}" >&2
exit "$rc"

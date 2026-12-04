#!/usr/bin/env bash
# エピックの子が PR トークン上限で止まり、親が自分の権限の内と判断して続けさせるときの後処理を 1 コマンドにする。
#
#   epic-cap-raise.sh --repo <owner>/<repo> --epic <E> --child <N> --decider <文> [--pr <P>] [--stop-url <URL>]
#                     [--codex-home <dir>]... [--session-records <file>]
#
# 新上限は常にエピック E の権限（1 行目が `子の PR トークン権限: <値>` のコメントのうち、投稿者が OWNER・MEMBER・COLLABORATOR の最新の 1 件）。
# 既定の権限（token_thresholds.py の epic_child_token_cap）より広い値は、そのコメントの 2 行目が `主の発言:` で始まるときだけ天井にする。
# 値を指定する引数は持たない。(a)(b) の照らし（合計の見込み・止まった上限）は呼ぶ側の親が済ませてから呼ぶ。
# 主が権限を広げずに「続ける」とだけ答えた経路（新上限 ＝ 合計 ＋ 直前の上限）では使わない。
# 順に: 子 N へ 4 行コメント投稿 → pr-token-measure.sh --cap <権限> で再計測 → exit 0 のときだけ N（と P）から needs-approval を外す。
# exit: 0 = 完了 / 1 = 引数エラー・取得失敗 / 3 = 書かずに止まった（権限コメントが無い・数字でない・既定より広いのに主の発言の行が無い・すでに天井以上）→ 主に聞くか権限を先に直す
#       / それ以外 = 再計測の exit code（コメントは投稿済みでラベルは外さない）。
# 上限コメントが無い子と比べる既定の上限は token_thresholds.py（DEV_WORKFLOW_PR_TOKEN_CAP を含む）の解決に任せる。
# 正本: skills/develop/references/pr-token-budget.md「記録先がエピックの子のとき」。
set -uo pipefail

here="${BASH_SOURCE[0]%/*}"
repo=""; epic=""; child=""; decider=""; pr=""; stop_url=""; session_records=""
homes=()
bad=""
usage='usage: epic-cap-raise.sh --repo <owner>/<repo> --epic <E> --child <N> --decider <文> [--pr <P>] [--stop-url <URL>] [--codex-home <dir>]... [--session-records <file>]'
while [ $# -gt 0 ]; do
  case "$1" in
    --repo|--epic|--child|--decider|--pr|--stop-url|--codex-home|--session-records)
      if [ -z "${2-}" ]; then bad="$1 needs a value"; shift; continue; fi
      case "$1" in
        --repo) repo="$2" ;; --epic) epic="$2" ;; --child) child="$2" ;; --decider) decider="$2" ;;
        --pr) pr="$2" ;; --stop-url) stop_url="$2" ;; --session-records) session_records="$2" ;;
        --codex-home) homes+=("$2") ;;
      esac
      shift 2 ;;
    -h|--help) sed -n '2,15p' "$0"; exit 0 ;;
    *) bad="unknown arg: $1"; shift ;;
  esac
done
fail() { echo "epic-cap-raise: $1" >&2; exit 1; }
[ -z "$bad" ] || { echo "$usage" >&2; fail "$bad"; }
[ -n "$repo" ] && [ -n "$epic" ] && [ -n "$child" ] && [ -n "$decider" ] || { echo "$usage" >&2; fail "missing arguments (--decider is required)"; }
[[ "$epic" =~ ^[0-9]+$ && "$child" =~ ^[0-9]+$ ]] || fail "--epic and --child must be numbers"
[ -z "$pr" ] || [[ "$pr" =~ ^[0-9]+$ ]] || fail "--pr must be a number"
command -v jq >/dev/null 2>&1 || fail "jq is required"

stop() { echo "epic-cap-raise: $1" >&2; exit 3; }
fetch() { gh api "repos/${repo}/issues/$1/comments" --paginate --jq '.[] | {a: .author_association, u: .html_url, b: .body}'; }

epic_comments="$(fetch "$epic")" || fail "cannot read comments of #${epic}"
child_comments="$(fetch "$child")" || fail "cannot read comments of #${child}"

auth="$(printf '%s\n' "$epic_comments" | jq -r -s '
  [ .[] | select(.a == "OWNER" or .a == "MEMBER" or .a == "COLLABORATOR")
        | select(.b | split("\n")[0] | test("^子の PR トークン権限: ")) ] | last // empty
  | .u + "\t" + (if (.b | split("\n")[1] // "" | startswith("主の発言:")) then "1" else "0" end)
    + "\t" + (.b | split("\n")[0] | sub("^子の PR トークン権限: *"; "") | sub(" +$"; ""))')"
[ -n "$auth" ] || stop "エピック #${epic} に権限コメント（1 行目が「子の PR トークン権限: <値>」）が無い。先に権限コメントを投稿してから呼ぶ（書かずに止まった）"
auth_url="${auth%%$'\t'*}"; rest="${auth#*$'\t'}"; owner_said="${rest%%$'\t'*}"; ceiling="${rest#*$'\t'}"
[[ "$ceiling" =~ ^[0-9]+$ ]] || stop "権限の値が数字として読めない（${ceiling}）。権限コメントを直してから呼ぶ（書かずに止まった）"

# token_thresholds.py が解決した既定値（$1 は pr_token_cap か epic_child_token_cap）
threshold() {
  local v; v="$(python3 "${here}/token_thresholds.py" 2>/dev/null | jq -r ".thresholds.$1.value")" || return 1
  [[ "$v" =~ ^[0-9]+$ ]] || return 1
  printf '%s' "$v"
}
# 既定の権限より広い値は、主が広げた印（2 行目の `主の発言:`）があるときだけ天井にする（親の判断で広げた権限を使わない）
if [ "$owner_said" != 1 ]; then
  default_auth="$(threshold epic_child_token_cap)" || fail "cannot resolve the default epic child token authority"
  [ "$ceiling" -le "$default_auth" ] 2>/dev/null || stop "権限 ${ceiling} は既定の権限 ${default_auth} より広いのに、2 行目に「主の発言:」の行が無い。主が広げたなら親が「主の発言: <要旨>」の行つきで権限コメントを投稿し直してから呼ぶ（書かずに止まった）"
fi

current="$(printf '%s\n' "$child_comments" | jq -r -s '
  [ .[] | select(.b | split("\n")[0] | test("^PR トークン上限: *[0-9]+")) ] | last // empty
  | .b | split("\n")[0] | sub("^PR トークン上限: *"; "") | sub("[^0-9].*$"; "")')"
if [ -z "$current" ]; then
  current="$(threshold pr_token_cap)" || fail "cannot resolve the default PR token cap"
fi
[ "$current" -lt "$ceiling" ] || stop "子 #${child} の上限 ${current} はすでに権限 ${ceiling} 以上で、引き上げにならない。主に聞く（権限を広げるか、範囲外として閉じるか）（書かずに止まった）"

body="$(printf 'PR トークン上限: %s\n決めた人: %s\n権限: %s\n停止の記録: %s' "$ceiling" "$decider" "$auth_url" "${stop_url:-なし}")"
gh issue comment "$child" -R "$repo" --body "$body" >/dev/null || fail "cannot post the cap comment on #${child}"

args=(--repo "$repo" --cap "$ceiling")
for h in ${homes[@]+"${homes[@]}"}; do args+=(--codex-home "$h"); done
[ -z "$session_records" ] || args+=(--session-records "$session_records")
args+=("$child"); [ -z "$pr" ] || args+=("$pr")
"${here}/pr-token-measure.sh" "${args[@]}"
rc=$?
if [ "$rc" -ne 0 ]; then
  echo "epic-cap-raise: 再計測が exit ${rc}。上限コメントは投稿済みだが needs-approval は外さない" >&2
  exit "$rc"
fi

gh issue edit "$child" -R "$repo" --remove-label needs-approval >/dev/null 2>&1 \
  || echo "epic-cap-raise: #${child} から needs-approval を外せなかった（付いていないか権限不足。続行）" >&2
if [ -n "$pr" ]; then
  gh pr edit "$pr" -R "$repo" --remove-label needs-approval >/dev/null 2>&1 \
    || echo "epic-cap-raise: PR #${pr} から needs-approval を外せなかった（付いていないか権限不足。続行）" >&2
fi
exit 0

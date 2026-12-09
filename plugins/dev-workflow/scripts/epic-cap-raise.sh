#!/usr/bin/env bash
# エピックの子が PR トークン上限で止まり、親が主に聞かずに続けさせるときの後処理を 1 コマンドにする。
#
#   epic-cap-raise.sh --repo <owner>/<repo> --epic <E> --child <N> --decider <文> [--pr <P>] [--stop-url <URL>]
#                     [--codex-home <dir>]... [--session-records <file>]
#   epic-cap-raise.sh --repo <owner>/<repo> --epic <E> --child <N> --delegated <委任の記録の URL>
#                     [--estimate <合計の見込み> --raise-evidence <JSON>] [--decision <続ける|切り出す|主に上げる> --remaining <残りの工程> --reason <理由>]
#                     [--pr <P>] [--stop-url <URL>] [--codex-home <dir>]... [--session-records <file>]
#
# --delegated なし（親の権限の内）: 新上限は常にエピック E の権限（1 行目が `子の PR トークン権限: <値>` のコメントのうち、
# 投稿者が OWNER・MEMBER・COLLABORATOR の最新の 1 件）。既定の権限（token_thresholds.py の epic_child_token_cap）より広い値は、
# そのコメントの 2 行目が `主の発言:` で始まるときだけ天井にする。値を指定する引数は持たない。(a)(b) の照らしは呼ぶ側の親が済ませてから呼ぶ。
# 主が権限を広げずに「続ける」とだけ答えた経路（新上限 ＝ 合計 ＋ 直前の上限）では使わない。
# 順に: 子 N へ 4 行コメント投稿 → pr-token-measure.sh --cap <権限> で再計測 → exit 0 のときだけ N（と P）から needs-approval を外す。
#
# --delegated（主の委任: 禁止の一覧 の内）: 権限の天井を見ない。委任の記録は、エピックの投稿者が OWNER・MEMBER・COLLABORATOR の
# `主の委任:` で始まるコメントのうち最新の 1 件が `主の委任: 禁止の一覧` で、その URL が --delegated の値と同じときだけ有効。
# 何回目かは子の `委任:` の行を持つ `PR トークン上限:` のコメントの数 ＋ 1。
# 1 回目: --estimate と --raise-evidence が要る。2 回目以降: --decision・--remaining・--reason が要り、続けるなら前記 2 つも要る。
# 広げる呼び出し（1 回目と 2 回目以降の続ける）は、書く前に共有枠モード（usage_view.py。agent-model-guard.sh と同じ読み方）が
# depleted でも導出できなくもないことと、見込みが今の上限と今の合計（pr-token-measure.sh で測る）の大きいほうより大きいことを確かめる。
# --raise-evidence の項目は references/pr-token-delegated.md を参照。照合結果と初回見積もりに対する実績を検査する。
# 2 回目以降はエピックに `親の見積もり直し:` の 6 行を残し（広げる呼び出しは確かめが通ったときだけ）、続けるなら子へ 6 行の上限コメント
# （`委任:`・`見込み:`・`決めた時点の合計:` の行つき）→ --cap <見込み> で測り直し → exit 0 なら needs-approval を外す。
# 上限コメントの URL は stderr の `epic-cap-raise: 上限のコメント: <URL>` の行に出す。
#
# exit: 0 = 完了 / 1 = 引数エラー・取得失敗・今の合計を測れない（何も書かない）
#       / 3 = 書かずに止まった（権限コメントが無い・数字でない・既定より広いのに主の発言の行が無い・すでに天井以上、
#             委任が有効でない・depleted か導出できない・見込みが小さい）→ 主に聞くか権限を先に直す
#       / それ以外 = 再計測の exit code（コメントは投稿済みでラベルは外さない）。
# 上限コメントが無い子と比べる既定の上限は token_thresholds.py（DEV_WORKFLOW_PR_TOKEN_CAP を含む）の解決に任せる。
# 正本: skills/develop/references/pr-token-budget.md「記録先がエピックの子のとき」。
set -uo pipefail

here="${BASH_SOURCE[0]%/*}"
repo=""; epic=""; child=""; decider=""; pr=""; stop_url=""; session_records=""
delegated=""; estimate=""; decision=""; remaining=""; reason=""; raise_evidence=""
homes=()
bad=""
usage='usage: epic-cap-raise.sh --repo <owner>/<repo> --epic <E> --child <N> (--decider <文> | --delegated <URL> [--estimate <N> --raise-evidence <JSON>] [--decision <続ける|切り出す|主に上げる> --remaining <文> --reason <文>]) [--pr <P>] [--stop-url <URL>] [--codex-home <dir>]... [--session-records <file>]'
while [ $# -gt 0 ]; do
  case "$1" in
    --repo|--epic|--child|--decider|--pr|--stop-url|--codex-home|--session-records|--delegated|--estimate|--decision|--remaining|--reason|--raise-evidence)
      if [ -z "${2-}" ]; then bad="$1 needs a value"; shift; continue; fi
      case "$1" in
        --repo) repo="$2" ;; --epic) epic="$2" ;; --child) child="$2" ;; --decider) decider="$2" ;;
        --pr) pr="$2" ;; --stop-url) stop_url="$2" ;; --session-records) session_records="$2" ;;
        --codex-home) homes+=("$2") ;;
        --delegated) delegated="$2" ;; --estimate) estimate="$2" ;; --decision) decision="$2" ;;
        --remaining) remaining="$2" ;; --reason) reason="$2" ;;
        --raise-evidence) raise_evidence="$2" ;;
      esac
      shift 2 ;;
    -h|--help) sed -n '2,32p' "$0"; exit 0 ;;
    *) bad="unknown arg: $1"; shift ;;
  esac
done
fail() { echo "epic-cap-raise: $1" >&2; exit 1; }
[ -z "$bad" ] || { echo "$usage" >&2; fail "$bad"; }
[ -n "$repo" ] && [ -n "$epic" ] && [ -n "$child" ] || { echo "$usage" >&2; fail "missing arguments"; }
if [ -n "$delegated" ]; then
  # 委任で上げた上限の `決めた人:` は固定の文なので、渡された値が使われたと誤解されないよう受けない
  [ -z "$decider" ] || fail "--delegated does not take --decider (決めた人 is fixed)"
  [ -z "$estimate" ] || [[ "$estimate" =~ ^[0-9]+$ ]] || fail "--estimate must be a number"
  case "$decision" in ""|続ける|切り出す|主に上げる) ;; *) fail "--decision must be 続ける, 切り出す or 主に上げる" ;; esac
else
  [ -n "$decider" ] || { echo "$usage" >&2; fail "missing arguments (--decider is required)"; }
  [ -z "$estimate$decision$remaining$reason$raise_evidence" ] || fail "--estimate, --decision, --remaining, --reason and --raise-evidence need --delegated"
fi
[[ "$epic" =~ ^[0-9]+$ && "$child" =~ ^[0-9]+$ ]] || fail "--epic and --child must be numbers"
[ -z "$pr" ] || [[ "$pr" =~ ^[0-9]+$ ]] || fail "--pr must be a number"
command -v jq >/dev/null 2>&1 || fail "jq is required"

stop() { echo "epic-cap-raise: $1" >&2; exit 3; }
fetch() { gh api "repos/${repo}/issues/$1/comments" --paginate --jq '.[] | {a: .author_association, u: .html_url, b: .body}'; }

epic_comments="$(fetch "$epic")" || fail "cannot read comments of #${epic}"
child_comments="$(fetch "$child")" || fail "cannot read comments of #${child}"

# token_thresholds.py が解決した既定値（$1 は pr_token_cap か epic_child_token_cap）
threshold() {
  local v; v="$(python3 "${here}/token_thresholds.py" 2>/dev/null | jq -r ".thresholds.$1.value")" || return 1
  [[ "$v" =~ ^[0-9]+$ ]] || return 1
  printf '%s' "$v"
}
# 子の今の上限（最新の `PR トークン上限:` のコメントの値。無ければ既定の上限）
current_cap() {
  local v
  v="$(printf '%s\n' "$child_comments" | jq -r -s '
    [ .[] | select(.b | split("\n")[0] | test("^PR トークン上限: *[0-9]+")) ] | last // empty
    | .b | split("\n")[0] | sub("^PR トークン上限: *"; "") | sub("[^0-9].*$"; "")')"
  [ -n "$v" ] || v="$(threshold pr_token_cap)" || return 1
  printf '%s' "$v"
}
# 計測の引数（$1 は --cap の値）を margs に組む
measure_args() {
  margs=(--repo "$repo" --cap "$1")
  for h in ${homes[@]+"${homes[@]}"}; do margs+=(--codex-home "$h"); done
  [ -z "$session_records" ] || margs+=(--session-records "$session_records")
  margs+=("$child"); [ -z "$pr" ] || margs+=("$pr")
}
# 上限コメントを投稿し、測り直して、exit 0 ならラベルを外して終わる（$1 は新しい上限、$2 は本文）
post_cap_and_measure() {
  local url rc
  url="$(gh issue comment "$child" -R "$repo" --body "$2")" || fail "cannot post the cap comment on #${child}"
  [ -z "$url" ] || echo "epic-cap-raise: 上限のコメント: ${url}" >&2
  measure_args "$1"
  "${here}/pr-token-measure.sh" "${margs[@]}"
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
}
# 共有枠モード（agent-model-guard.sh と同じ読み方）。スクリプトと同じ場所の usage_view.py を読み込めない・例外を出すときは unknown
# （読み込めないときは明示の SHARED_BUDGET_MODE も読まない。正規化の式が usage_view.py にしか無いため）。usage データなしは ok。
shared_mode() {
  python3 - "${here}/usage_view.py" <<'PY' 2>/dev/null || echo unknown
import importlib.util, sys, time
try:
    spec = importlib.util.spec_from_file_location("usage_view", sys.argv[1])
    usage_view = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(usage_view)
    now = int(time.time())
    shared = usage_view.budget_mode_details({}, now)["shared"]
    if shared["source"] != usage_view.SOURCE_EXPLICIT:
        view = usage_view.build_view(now=now)
        shared = usage_view.budget_mode_details(view["accounts"].get(view["active"]) or {}, now)["shared"]
    print(shared["mode"])
except Exception:
    print("unknown")
PY
}

# 初回の計画と今回の照合は親が確認する。ここでは必須欄と数値を検査する。
check_raise_evidence() {
  python3 - "${here}/../references/pr-split-thresholds.json" "$total" 3<<<"$raise_evidence" <<'PYTHON'
import json
import re
import sys


def stop(message):
    sys.exit(f"epic-cap-raise: {message}（書かずに止まった）")


def filled(value):
    return isinstance(value, str) and bool(value.strip())


def valid_finding(finding):
    if not isinstance(finding, dict) or not filled(finding.get("original")):
        return False
    if "criterion" in finding or "violation" in finding:
        return filled(finding.get("criterion")) and filled(finding.get("violation"))
    url = finding.get("issue_url")
    return filled(finding.get("reason")) and filled(url) and bool(
        re.fullmatch(r"https://[^/\s]+/[^/\s]+/[^/\s]+/issues/[1-9][0-9]*", url)
    )


def sourced_value(metric, minimum):
    entry = evidence.get(metric)
    if isinstance(entry, dict) and filled(entry.get("source")):
        value = entry.get("value")
        if type(value) is int and value >= minimum:
            return value
    return None


try:
    with open(3, encoding="utf-8") as stream:
        evidence = json.load(stream)
except (OSError, ValueError):
    stop("照合結果を読めない。--raise-evidence に JSON を渡す")

findings = evidence.get("findings") if isinstance(evidence, dict) else None
if not isinstance(findings, list) or not all(map(valid_finding, findings)):
    stop("照合結果が無いか必須欄が空。指摘 0 件なら findings に空配列を渡す")

try:
    with open(sys.argv[1], encoding="utf-8") as config:
        multiplier = json.load(config)["delegated_estimate_multiplier"]
except (OSError, ValueError, KeyError, TypeError):
    stop("初回見積もりとの比較倍率を設定から読めない")
if type(multiplier) is not int or multiplier < 1:
    stop("初回見積もりとの比較倍率は正の整数が要る")

comparisons = (
    ("PR トークン", int(sys.argv[2]), sourced_value("initial_tokens", 1)),
    ("実装行数", sourced_value("actual_lines", 0), sourced_value("initial_lines", 1)),
)
compared = False
overruns = []
for label, actual, initial in comparisons:
    if actual is None or initial is None:
        print(f"epic-cap-raise: {label}は実績または初回見積もりの数値・出典が無く比較できない", file=sys.stderr)
        continue
    compared = True
    if actual > initial * multiplier:
        overruns.append(f"{label}の実績 {actual} が初回見積もり {initial} × {multiplier} を超えた")
if not compared:
    stop("初回見積もりとの比較根拠を確認するか主に上げる")
if overruns:
    stop("、".join(overruns) + "。分けるか主に上げる")
PYTHON
}

# 委任中（主の委任: 禁止の一覧）の引き上げ。権限の天井を見ない
if [ -n "$delegated" ]; then
  deleg="$(printf '%s\n' "$epic_comments" | jq -r -s '
    [ .[] | select(.a == "OWNER" or .a == "MEMBER" or .a == "COLLABORATOR")
          | select(.b | split("\n")[0] | startswith("主の委任:")) ] | last // empty
    | .u + "\t" + (.b | split("\n")[0] | sub(" +$"; ""))')"
  [ -n "$deleg" ] || stop "エピック #${epic} に主の委任の記録が無い。委任中の引き上げはしない。主に上げる（書かずに止まった）"
  deleg_kind="${deleg#*$'\t'}"; deleg_url="${deleg%%$'\t'*}"
  [ "$deleg_kind" = "主の委任: 禁止の一覧" ] \
    || stop "エピック #${epic} の最新の主の委任が「主の委任: 禁止の一覧」でない（${deleg_kind}）。主に上げる（書かずに止まった）"
  [ "$deleg_url" = "$delegated" ] \
    || stop "--delegated の URL が最新の委任の記録（${deleg_url}）と違う。主に上げる（書かずに止まった）"

  # 委任で上げた上限のコメント（`委任:` の行を持つ `PR トークン上限:`）の数と、最新のものの `見込み:`
  dcaps="$(printf '%s\n' "$child_comments" | jq -r -s '
    [ .[] | select(.b | split("\n")[0] | test("^PR トークン上限: *[0-9]+"))
          | select(.b | split("\n") | any(startswith("委任: "))) ]
    | (length | tostring) + "\t"
      + ((last // {b: ""}).b | split("\n") | map(select(startswith("見込み:"))) | (first // "") | sub("^見込み: *"; ""))')"
  n_deleg="${dcaps%%$'\t'*}"; prev_estimate="${dcaps#*$'\t'}"
  if [ "$n_deleg" -eq 0 ]; then
    # 見積もり直しの引数は 2 回目以降のつもりの呼び出しなので、数え方と食い違うときは広げない側に倒す
    [ -z "$decision$remaining$reason" ] \
      || fail "子 #${child} に委任で上げた上限はまだ無い（1 回目）。1 回目は --estimate と --raise-evidence を渡す（--decision・--remaining・--reason は 2 回目以降）"
    [ -n "$estimate" ] || fail "1 回目は --estimate（子の合計の見込み）が要る"
    widen=1
  else
    [ -n "$decision" ] && [ -n "$remaining" ] && [ -n "$reason" ] \
      || fail "子 #${child} は委任で上げた上限がある（$((n_deleg + 1)) 回目）。--decision・--remaining・--reason が要る"
    if [ "$decision" = 続ける ]; then
      [ -n "$estimate" ] || fail "続けるときは --estimate（親の見込み）が要る"
      widen=1
    else
      [ -z "$estimate" ] || fail "--estimate は続けるときだけ渡す"
      widen=0
    fi
  fi

  current="$(current_cap)" || fail "cannot resolve the default PR token cap"
  measure_args "$current"
  mout="$("${here}/pr-token-measure.sh" "${margs[@]}")"; mrc=$?
  [ "$mrc" -eq 0 ] || [ "$mrc" -eq 2 ] || fail "今の合計を測れない（pr-token-measure.sh exit ${mrc}）"
  total="$(jq -r '.total_tokens // empty' <<<"$mout" 2>/dev/null)"
  [[ "$total" =~ ^[0-9]+$ ]] || fail "今の合計を読めない"

  # 広げる呼び出しは、書く前にすべて確かめる（通らなければエピックにも子にも何も書かない）
  if [ "$widen" = 1 ]; then
    mode="$(shared_mode)"
    case "$mode" in
      depleted) stop "全モデル週次枠が depleted。委任中でも広げない。主に上げる（書かずに止まった）" ;;
      unknown) stop "共有枠モードを導出できない（usage_view.py を読み込めないか例外）。委任中でも広げない。主に上げる（書かずに止まった）" ;;
    esac
    check_raise_evidence || exit 3
    floor="$current"; [ "$total" -le "$floor" ] || floor="$total"
    [ "$estimate" -gt "$floor" ] \
      || stop "見込み ${estimate} が今の上限 ${current} と今の合計 ${total} の大きいほう以下で、引き上げにならない。主に上げる（書かずに止まった）"
  fi

  if [ "$n_deleg" -gt 0 ]; then
    rec="$(printf '親の見積もり直し: 子 #%s（%s 回目）\n前回の見込み: %s\n実績: %s\n残りの工程: %s\n判断: %s\n理由: %s' \
      "$child" "$((n_deleg + 1))" "${prev_estimate:-不明}" "$total" "$remaining" "$decision" "$reason")"
    gh issue comment "$epic" -R "$repo" --body "$rec" >/dev/null || fail "cannot post the re-estimate on #${epic}"
    [ "$widen" = 1 ] || exit 0
  fi

  body="$(printf 'PR トークン上限: %s\n決めた人: 親エピック #%s の判断（主の委任の内。主の承認ではない）\n委任: %s\n見込み: %s\n決めた時点の合計: %s\n停止の記録: %s' \
    "$estimate" "$epic" "$delegated" "$estimate" "$total" "${stop_url:-なし}")"
  post_cap_and_measure "$estimate" "$body"
fi


auth="$(printf '%s\n' "$epic_comments" | jq -r -s '
  [ .[] | select(.a == "OWNER" or .a == "MEMBER" or .a == "COLLABORATOR")
        | select(.b | split("\n")[0] | test("^子の PR トークン権限: ")) ] | last // empty
  | .u + "\t" + (if (.b | split("\n")[1] // "" | startswith("主の発言:")) then "1" else "0" end)
    + "\t" + (.b | split("\n")[0] | sub("^子の PR トークン権限: *"; "") | sub(" +$"; ""))')"
[ -n "$auth" ] || stop "エピック #${epic} に権限コメント（1 行目が「子の PR トークン権限: <値>」）が無い。先に権限コメントを投稿してから呼ぶ（書かずに止まった）"
auth_url="${auth%%$'\t'*}"; rest="${auth#*$'\t'}"; owner_said="${rest%%$'\t'*}"; ceiling="${rest#*$'\t'}"
[[ "$ceiling" =~ ^[0-9]+$ ]] || stop "権限の値が数字として読めない（${ceiling}）。権限コメントを直してから呼ぶ（書かずに止まった）"

# 既定の権限より広い値は、主が広げた印（2 行目の `主の発言:`）があるときだけ天井にする（親の判断で広げた権限を使わない）
if [ "$owner_said" != 1 ]; then
  default_auth="$(threshold epic_child_token_cap)" || fail "cannot resolve the default epic child token authority"
  [ "$ceiling" -le "$default_auth" ] 2>/dev/null || stop "権限 ${ceiling} は既定の権限 ${default_auth} より広いのに、2 行目に「主の発言:」の行が無い。主が広げたなら親が「主の発言: <要旨>」の行つきで権限コメントを投稿し直してから呼ぶ（書かずに止まった）"
fi

current="$(current_cap)" || fail "cannot resolve the default PR token cap"
[ "$current" -lt "$ceiling" ] || stop "子 #${child} の上限 ${current} はすでに権限 ${ceiling} 以上で、引き上げにならない。主に聞く（権限を広げるか、範囲外として閉じるか）（書かずに止まった）"

body="$(printf 'PR トークン上限: %s\n決めた人: %s\n権限: %s\n停止の記録: %s' "$ceiling" "$decider" "$auth_url" "${stop_url:-なし}")"
post_cap_and_measure "$ceiling" "$body"

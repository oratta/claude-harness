#!/usr/bin/env bats
#
# 子の禁止の一覧で token-cap が許されているときの PR トークン上限の引き上げ: epic-cap-raise.sh --delegated（値なし）。
# 1 回目は子の見込みで主に聞かずに広げ、2 回目以降は親の見積もり直しの記録をエピックに残し、
# 全モデル週次枠が depleted か導出できないときは広げない。子の一覧に token-cap があれば書かずに止まり、--delegated なしは今までどおり権限の天井で止まる。
# gh と pr-token-measure.sh はスタブにする。呼ばれた引数は $CALLS に追記され、投稿の本文は posted-<番号> に残る。
#
# 記録先: https://github.com/oratta/claude-harness/issues/2019

bats_require_minimum_version 1.5.0

setup() {
  PLUGIN_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  WORK="$(cd "$(mktemp -d)" && pwd -P)"
  SD="${WORK}/scripts"
  mkdir -p "$SD" "${WORK}/references" "${WORK}/bin"
  # 呼ばれるものを一緒に写す（導出できないケースはここから usage_view.py だけを除く）
  cp "${PLUGIN_DIR}/scripts/epic-cap-raise.sh" "${PLUGIN_DIR}/scripts/epic-denylist.sh" "${PLUGIN_DIR}/scripts/epic-state.sh" "$SD/" 2>/dev/null || true
  cp -R "${PLUGIN_DIR}/scripts/denylist-presets" "$SD/"
  export EPIC_STATE_ROOT="${WORK}/state"
  cp "${PLUGIN_DIR}/scripts/token_thresholds.py" "${PLUGIN_DIR}/scripts/usage_view.py" "$SD/"
  cp "${PLUGIN_DIR}/references/"{token-thresholds,pr-split-thresholds}.json "${WORK}/references/"
  SCRIPT="${SD}/epic-cap-raise.sh"
  export CALLS="${WORK}/calls" POSTED="${WORK}/posted" MCOUNT="${WORK}/mcount"
  : > "$CALLS"
  export EPIC_JSON="${WORK}/epic.jsonl" CHILD_JSON="${WORK}/child.jsonl"
  : > "$EPIC_JSON"; : > "$CHILD_JSON"
  export DEV_WORKFLOW_PR_TOKEN_CAP=30000000
  export SHARED_BUDGET_MODE=ok
  # 実機の usage データを読まない
  export USAGE_SNAPSHOT="${WORK}/none/snapshot" USAGE_SESSIONS_DIR="${WORK}/none/sessions" \
         CLAUDE_ACCOUNTS_FILE="${WORK}/none/accounts.json"
  export PM_TOTAL=31000000
  cat > "${WORK}/bin/gh" <<'SH'
#!/usr/bin/env bash
echo "gh $*" >> "$CALLS"
case "$1 $2" in
  "api repos/o/r/issues/9/comments") cat "$EPIC_JSON" ;;
  "api repos/o/r/issues/5/comments") cat "$CHILD_JSON" ;;
  "issue comment")
    n="$3"
    while [ $# -gt 0 ]; do [ "$1" = "--body" ] && printf '%s' "$2" > "${POSTED}-${n}"; shift; done
    echo "https://x/issues/${n}#issuecomment-1" ;;
  "issue edit"|"pr edit") exit 0 ;;
  *) echo "unexpected gh $*" >&2; exit 1 ;;
esac
SH
  # 1 回目の呼び出し（今の合計の計測）は上限超過の exit 2、2 回目（--cap での測り直し）は PM_EXIT
  cat > "${SD}/pr-token-measure.sh" <<'SH'
#!/usr/bin/env bash
echo "measure $*" >> "$CALLS"
c=$(( $(cat "$MCOUNT" 2>/dev/null || echo 0) + 1 )); echo "$c" > "$MCOUNT"
echo "{\"total_tokens\":${PM_TOTAL}}"
if [ "$c" -eq 1 ]; then exit "${PM_EXIT1:-2}"; fi
exit "${PM_EXIT:-0}"
SH
  chmod +x "${WORK}/bin/gh" "${SD}/pr-token-measure.sh"
  export PATH="${WORK}/bin:$PATH"
}

teardown() { rm -rf "$WORK"; }

DURL="https://x/issues/9#issuecomment-100"
# エピック o/r#9 の禁止の一覧を状態ディレクトリに直接置く（<プリセット名>。最新の `禁止の一覧` のコメントの URL は DURL）
denylist() {
  local d="${EPIC_STATE_ROOT}/o.r-9/denylist"
  mkdir -p "$d"
  grep -v '^#' "${PLUGIN_DIR}/scripts/denylist-presets/$1.txt" > "$d/epic.txt"
  echo "$1" > "$d/preset"; echo "$DURL" > "$d/comment-url"
}
# 子 #5 の一覧で token-cap が許されている（delegate）
deleg_ok() { denylist delegate; }
# 委任で上げた上限のコメント（子の記録先）
deleg_cap() { printf '{"a":"OWNER","u":"https://x/c","b":"PR トークン上限: %s\\n決めた人: 親エピック #9 の判断（禁止の一覧で token-cap が許された内。主の承認ではない）\\n委任: %s\\n見込み: %s\\n決めた時点の合計: 1\\n停止の記録: なし"}\n' "$1" "$DURL" "$1" >> "$CHILD_JSON"; }
child_cap() { printf '{"a":"OWNER","u":"https://x/c","b":"PR トークン上限: %s\\n決めた人: x"}\n' "$1" >> "$CHILD_JSON"; }
# 呼ぶたびに呼び出しの記録と投稿を空にする
run_d_raw() { : > "$CALLS"; rm -f "$MCOUNT" "${POSTED}"-*; run --separate-stderr "$SCRIPT" --repo o/r --epic 9 --child 5 --delegated "$@"; }
EVIDENCE='{"findings":[],"initial_tokens":{"value":25000000,"source":"https://github.com/o/r/issues/9#issuecomment-1 group A"},"initial_lines":{"value":100,"source":"https://github.com/o/r/issues/5 初回本文"},"actual_lines":{"value":200,"source":"PR #7 の差分 base...head"}}'
run_d() { run_d_raw --raise-evidence "$EVIDENCE" "$@"; }
# 何も書かない: 投稿・ラベル外しが無く、計測は今の合計の 1 回まで（--cap での測り直しが無い）
no_writes() { ! grep -qE '^(gh issue comment|gh issue edit|gh pr edit)' "$CALLS" && [ "$(grep -c '^measure' "$CALLS")" -le 1 ]; }
line() { sed -n "$2p" "${POSTED}-$1"; }

# --- 1 回目 ---

@test "first raise under the delegation: posts the 6-line cap from the child's estimate, re-measures and removes the label" {
  deleg_ok
  run_d --estimate 45000000 --stop-url https://x/stop --pr 7
  [ "$status" -eq 0 ]
  [ "$(line 5 1)" = "PR トークン上限: 45000000" ]
  [ "$(line 5 2)" = "決めた人: 親エピック #9 の判断（禁止の一覧で token-cap が許された内。主の承認ではない）" ]
  [ "$(line 5 3)" = "委任: ${DURL}" ]
  [ "$(line 5 4)" = "見込み: 45000000" ]
  [ "$(line 5 5)" = "決めた時点の合計: 31000000" ]
  [ "$(line 5 6)" = "停止の記録: https://x/stop" ]
  grep -q -- "measure --repo o/r --cap 45000000 5 7" "$CALLS"
  grep -q "gh issue edit 5 -R o/r --remove-label needs-approval" "$CALLS"
  grep -q "gh pr edit 7 -R o/r --remove-label needs-approval" "$CALLS"
  [ ! -f "${POSTED}-9" ]
  ! grep -q "子の PR トークン権限" "$CALLS" || return 1
}

@test "first raise ignores the parent's authority ceiling" {
  printf '{"a":"OWNER","u":"https://x/auth","b":"子の PR トークン権限: 40000000"}\n' >> "$EPIC_JSON"
  deleg_ok
  run_d --estimate 80000000
  [ "$status" -eq 0 ]
  [ "$(line 5 1)" = "PR トークン上限: 80000000" ]
}

@test "first raise without --estimate writes nothing and exits 1" {
  deleg_ok
  run_d
  [ "$status" -eq 1 ]
  no_writes
}

@test "--delegated with --decider writes nothing and exits 1" {
  deleg_ok
  run_d --estimate 45000000 --decider "親エピック #9 の判断"
  [ "$status" -eq 1 ]
  no_writes
}

@test "first raise with --decision, --remaining or --reason writes nothing and exits 1" {
  deleg_ok
  run_d --estimate 45000000 --decision 続ける --remaining x --reason y
  [ "$status" -eq 1 ]
  no_writes
  run_d --estimate 45000000 --reason y
  [ "$status" -eq 1 ]
  no_writes
}

@test "an estimate not above the larger of the current cap and the current total writes nothing and exits 3" {
  deleg_ok
  run_d --estimate 31000000
  [ "$status" -eq 3 ]
  no_writes
  PM_TOTAL=1 run_d --estimate 30000000
  [ "$status" -eq 3 ]
  no_writes
}

@test "a failing measurement of the current total writes nothing and exits 1" {
  deleg_ok
  PM_EXIT1=1 run_d --estimate 45000000
  [ "$status" -eq 1 ]
  no_writes
}

@test "a failing re-measure keeps the cap comment and the label and returns its exit code" {
  deleg_ok
  PM_EXIT=2 run_d --estimate 45000000
  [ "$status" -eq 2 ]
  [ -f "${POSTED}-5" ]
  ! grep -q "remove-label" "$CALLS" || return 1
}

# --- 2 回目以降 ---

@test "second stop, continue: records the re-estimate on the epic, then raises" {
  deleg_ok
  deleg_cap 45000000
  PM_TOTAL=46000000 run_d --decision 続ける --estimate 60000000 --remaining "レビューの 2 周目" --reason "前回の見込みの外れが小さい"
  [ "$status" -eq 0 ]
  [ "$(line 9 1)" = "親の見積もり直し: 子 #5（2 回目）" ]
  [ "$(line 9 2)" = "前回の見込み: 45000000" ]
  [ "$(line 9 3)" = "実績: 46000000" ]
  [ "$(line 9 4)" = "残りの工程: レビューの 2 周目" ]
  [ "$(line 9 5)" = "判断: 続ける" ]
  [ "$(line 9 6)" = "理由: 前回の見込みの外れが小さい" ]
  [ "$(line 5 1)" = "PR トークン上限: 60000000" ]
  [ "$(line 5 3)" = "委任: ${DURL}" ]
  # エピックの記録 → 子の上限 → 測り直しの順
  a="$(grep -n '^gh issue comment 9 ' "$CALLS" | cut -d: -f1)"
  b="$(grep -n '^gh issue comment 5 ' "$CALLS" | cut -d: -f1)"
  c="$(grep -n -- '--cap 60000000' "$CALLS" | cut -d: -f1)"
  [ -n "$a" ] && [ "$a" -lt "$b" ] && [ "$b" -lt "$c" ]
}

@test "the count k is the number of delegated cap comments plus one" {
  deleg_ok
  child_cap 99000000
  deleg_cap 45000000
  deleg_cap 60000000
  PM_TOTAL=61000000 run_d --decision 主に上げる --remaining x --reason y
  [ "$status" -eq 0 ]
  [ "$(line 9 1)" = "親の見積もり直し: 子 #5（3 回目）" ]
  [ "$(line 9 2)" = "前回の見込み: 60000000" ]
}

@test "second stop, split out or ask the owner: records only, does not raise" {
  deleg_ok
  deleg_cap 45000000
  PM_TOTAL=46000000 run_d_raw --decision 切り出す --remaining "残りの 2 項目" --reason "同じ指摘の直しが続く"
  [ "$status" -eq 0 ]
  [ "$(line 9 5)" = "判断: 切り出す" ]
  [ ! -f "${POSTED}-5" ]
  ! grep -q "remove-label" "$CALLS" || return 1
  [ "$(grep -c '^measure' "$CALLS")" -eq 1 ]
  PM_TOTAL=46000000 run_d_raw --decision 主に上げる --remaining x --reason y
  [ "$status" -eq 0 ]
  [ "$(line 9 5)" = "判断: 主に上げる" ]
  [ ! -f "${POSTED}-5" ]
}

@test "second stop with missing arguments writes nothing and exits 1" {
  deleg_ok
  deleg_cap 45000000
  run_d --decision 続ける --estimate 60000000 --remaining x
  [ "$status" -eq 1 ]; no_writes
  run_d --decision 続ける --remaining x --reason y
  [ "$status" -eq 1 ]; no_writes
  run_d --estimate 60000000
  [ "$status" -eq 1 ]; no_writes
  run_d --decision やめる --remaining x --reason y
  [ "$status" -eq 1 ]; no_writes
}

@test "second stop, continue with too small an estimate writes nothing on the epic or the child and exits 3" {
  deleg_ok
  deleg_cap 45000000
  PM_TOTAL=46000000 run_d --decision 続ける --estimate 46000000 --remaining x --reason y
  [ "$status" -eq 3 ]
  no_writes
}

# --- 共有枠モード ---

@test "depleted: the first raise and the second continue write nothing and exit 3" {
  deleg_ok
  SHARED_BUDGET_MODE=depleted run_d --estimate 45000000
  [ "$status" -eq 3 ]
  [[ "$stderr" == *depleted* ]] || return 1
  no_writes
  deleg_cap 45000000
  SHARED_BUDGET_MODE=depleted PM_TOTAL=46000000 run_d --decision 続ける --estimate 60000000 --remaining x --reason y
  [ "$status" -eq 3 ]
  no_writes
}

@test "depleted: split out still records" {
  deleg_ok
  deleg_cap 45000000
  SHARED_BUDGET_MODE=depleted PM_TOTAL=46000000 run_d_raw --decision 切り出す --remaining x --reason y
  [ "$status" -eq 0 ]
  [ "$(line 9 5)" = "判断: 切り出す" ]
}

@test "cannot derive the shared mode (usage_view.py missing): writes nothing and exits 3 even with an explicit ok" {
  rm -f "${SD}/usage_view.py"
  deleg_ok
  run_d --estimate 45000000
  [ "$status" -eq 3 ]
  no_writes
}

@test "no usage data reads as ok and raises" {
  unset SHARED_BUDGET_MODE
  deleg_ok
  run_d --estimate 45000000
  [ "$status" -eq 0 ]
  [ "$(line 5 1)" = "PR トークン上限: 45000000" ]
}

# --- 委任していないエピック ---

@test "--delegated with token-cap in the child's list, or without a list, writes nothing and exits 3" {
  denylist default
  run_d --estimate 45000000
  [ "$status" -eq 3 ]
  no_writes
  rm -rf "${EPIC_STATE_ROOT}"
  run_d --estimate 45000000
  [ "$status" -eq 3 ]
  no_writes
}

@test "--delegated with token-cap allowed for this child only raises and writes the latest denylist comment URL" {
  denylist default
  printf 'token-cap\t\n' > "${EPIC_STATE_ROOT}/o.r-9/denylist/o.r-5.allow"
  run_d --estimate 45000000
  [ "$status" -eq 0 ]
  [ "$(line 5 3)" = "委任: ${DURL}" ]
}

@test "--delegated does not take a value" {
  deleg_ok
  run --separate-stderr "$SCRIPT" --repo o/r --epic 9 --child 5 --delegated "$DURL" --estimate 45000000 --raise-evidence "$EVIDENCE"
  [ "$status" -eq 1 ]
  no_writes
}

@test "not delegated: without --delegated the authority ceiling still sends it to the owner" {
  printf '{"a":"OWNER","u":"https://x/auth","b":"子の PR トークン権限: 60000000"}\n' >> "$EPIC_JSON"
  child_cap 60000000
  run --separate-stderr "$SCRIPT" --repo o/r --epic 9 --child 5 --decider "親エピック #9 の判断"
  [ "$status" -eq 3 ]
  no_writes
  run --separate-stderr "$SCRIPT" --repo o/r --epic 9 --child 5 --decider "親エピック #9 の判断" --estimate 90000000
  [ "$status" -eq 1 ]
  no_writes
}

# --- 手順書 ---

@test "pr-token-budget.md: the delegated paragraph points to pr-token-delegated.md and keeps its scope" {
  f="${PLUGIN_DIR}/skills/develop/references/pr-token-budget.md"
  p="$(grep -F '**委任中の子**' "$f")"
  [ -n "$p" ]
  grep -qF 'references/pr-token-delegated.md' <<<"$p"
  grep -qF '(a)(b)' <<<"$p"
  s="$(grep -F '**委任中の引き上げの守備範囲**' "$f")"
  grep -F '①' <<<"$s" | grep -F '②' | grep -F '③' | grep -qF '④'
  grep -qF '2 回目以降を 1 回目として呼ぶ' <<<"$s"
}

@test "pr-token-delegated.md: the script checks, the count and the 6-line cap comment" {
  f="${PLUGIN_DIR}/skills/develop/references/pr-token-delegated.md"
  p="$(grep -F '**スクリプトの検査と数え方**' "$f")"
  [ -n "$p" ]
  grep -qF 'epic-cap-raise.sh --delegated' <<<"$p"
  grep -qF '親の見積もり直し:' <<<"$p"
  grep -qF '止まった回数とずれる' <<<"$p"
  grep -qF 'depleted' <<<"$p"
  grep -qxF '決めた人: 親エピック #<E> の判断（禁止の一覧で token-cap が許された内。主の承認ではない）' "$f"
  grep -qxF '委任: <最新の `禁止の一覧` のコメントの URL>' "$f"
}

@test "pr-token-delegated.md: the parent's delegated token cap procedure" {
  f="${PLUGIN_DIR}/skills/develop/references/pr-token-delegated.md"
  p="$(grep -F '**親の手順**' "$f")"
  [ -n "$p" ]
  grep -qF '続ける。新しい上限 <見込み>（禁止の一覧。<上限のコメントの URL>）' <<<"$p"
  grep -qF '範囲外として閉じる。残りは <新しい issue の URL> に切り出した' <<<"$p"
  grep -qF '親の判断: 子 #<N> 通した' <<<"$p"
  grep -qF 'check add-child' <<<"$p"
  grep -qF '1 回目と同じ返事' <<<"$p"
  grep -F 'exit 3' <<<"$p" | grep -qF '主に上げる'
}

@test "epic-stop.md, epic-delegation.md and epic-child-stop.md point to pr-token-delegated.md" {
  r="${PLUGIN_DIR}/skills/develop/references"
  grep -F '**一覧で許された PR トークン上限の子**' "$r/epic-stop.md" | grep -qF 'references/pr-token-delegated.md'
  ! grep -qF 'PR トークン上限の止まりは今の手順のまま' "$r/epic-delegation.md" || return 1
  grep -qF 'references/pr-token-delegated.md' "$r/epic-delegation.md"
  grep -F '続ける。新しい上限 <X>（禁止の一覧。<上限のコメントの URL>）' "$r/epic-child-stop.md" | grep -qF 'references/pr-token-delegated.md'
}

@test "pr-token-delegated.md: the child accepts the delegated raise reply" {
  f="${PLUGIN_DIR}/skills/develop/references/pr-token-delegated.md"
  p="$(grep -F '**子の受け方**' "$f")"
  [ -n "$p" ]
  grep -qF '続ける。新しい上限 <X>（禁止の一覧。<上限のコメントの URL>）' <<<"$p"
  grep -qF '`委任:` の行' <<<"$p"
  grep -qF '範囲外として閉じる' <<<"$p"
}

@test "epic-loop.md: the parent checks the scope and tells the child to split out" {
  f="${PLUGIN_DIR}/skills/develop/references/epic-loop.md"
  p="$(grep '^\*\*範囲の広がり\*\*' "$f")"
  [ -n "$p" ]
  grep -qF '（差分のコードは読まない）' <<<"$p"
  grep -qF '範囲外か判断できないとき（触るファイルに無いが受け入れ条件に要ると読めるファイルを含む）は指示しない' <<<"$p"
  grep -F '手順 8 を読む（その前に下の **範囲の広がり** を見る）' "$f" | grep -qF '依存待ちは'
  grep -qF "範囲外: <何が>（<根拠の URL>）。別 issue に切り出し、この PR は受け入れ条件の範囲に戻す" <<<"$p"
  grep -qF '範囲外の指示: 子 #<N> <何が>' <<<"$p"
  grep -qF 'gh pr view' <<<"$p"
  grep -qF '手順 8 は本文に `Closes`・`Fixes`・`Refs` の `#<子の番号>` を持つ開いた PR。手順 10 は wait の stderr の `split-merged <N> <PR の URL>` の PR（マージ済み）' <<<"$p"
  grep -qF '仕分け' <<<"$p"
  s="$(grep -F '**範囲外の判定の守備範囲**' "$f")"
  grep -F '①' <<<"$s" | grep -F '②' | grep -F '③' | grep -qF '④'
  grep -qF '1 行目が `仕分け` で始まらないゲートのコメント' <<<"$s"
}

@test "delegated raise requires explicit findings and all fields for each finding" {
  deleg_ok
  run_d_raw --estimate 60000000
  [ "$status" -eq 3 ]; no_writes
  for findings in null '""' '[{"original":"指摘","criterion":" ","violation":"壊れる"}]' '[{"original":"指摘","reason":"条件外","issue_url":""}]'; do
    EVIDENCE="$(jq --argjson findings "$findings" '.findings = $findings' <<<"$EVIDENCE")" run_d --estimate 60000000
    [ "$status" -eq 3 ]; no_writes
    [[ "$stderr" == *照合結果* ]] || return 1
  done
  EVIDENCE="$(jq '.findings = [
    {"original":"指摘 A","criterion":"条件 A","violation":"壊れる"},
    {"original":"指摘 B","reason":"条件外","issue_url":"https://github.com/o/r/issues/8"}
  ]' <<<"$EVIDENCE")" run_d --estimate 60000000
  [ "$status" -eq 0 ]
}

@test "first delegated raise rejects token overrun and accepts the exact multiple" {
  deleg_ok
  PM_TOTAL=50000001 run_d --estimate 60000000
  [ "$status" -eq 3 ]; no_writes
  [[ "$stderr" == *50000001*25000000*2* ]] || return 1
  PM_TOTAL=50000000 run_d --estimate 60000000
  [ "$status" -eq 0 ]
}

@test "second delegated continue rejects a line overrun before posting its decision" {
  deleg_ok
  deleg_cap 45000000
  EVIDENCE="$(jq '.actual_lines.value = 201' <<<"$EVIDENCE")" PM_TOTAL=46000000 run_d --decision 続ける --estimate 60000000 --remaining x --reason y
  [ "$status" -eq 3 ]; no_writes
  [[ "$stderr" == *201*100*2* ]] || return 1
}

@test "delegated raise compares whichever original estimate has sources" {
  deleg_ok
  EVIDENCE="$(jq 'del(.initial_tokens.source)' <<<"$EVIDENCE")" PM_TOTAL=50000001 run_d --estimate 60000000
  [ "$status" -eq 0 ]
  [[ "$stderr" == *PR\ トークン*比較できない* ]] || return 1
  EVIDENCE="$(jq 'del(.actual_lines.source)' <<<"$EVIDENCE")" run_d --estimate 60000000
  [ "$status" -eq 0 ]
  [[ "$stderr" == *実装行数*比較できない* ]] || return 1
  EVIDENCE="$(jq 'del(.initial_tokens.source, .initial_lines.source)' <<<"$EVIDENCE")" run_d --estimate 60000000
  [ "$status" -eq 3 ]; no_writes
  [[ "$stderr" == *初回*主に* ]] || return 1
}

@test "delegated raise uses the configured multiplier" {
  deleg_ok
  jq '.delegated_estimate_multiplier = 3' "${WORK}/references/pr-split-thresholds.json" > "${WORK}/thresholds.json"
  mv "${WORK}/thresholds.json" "${WORK}/references/pr-split-thresholds.json"
  PM_TOTAL=65000000 run_d --estimate 70000000
  [ "$status" -eq 0 ]
}

@test "parent files every out-of-scope finding before making the delegated raise decision" {
  f="${PLUGIN_DIR}/skills/develop/references/pr-token-delegated.md"
  p="$(grep -F '**引き上げ前の照合**' "$f")"
  grep -F '段 E' <<<"$p" | grep -F '別 issue' | grep -F 'issue URL' | grep -qF '続行可否'
  grep -qF -- '--raise-evidence' "$f"
  grep -F '主の決定を変更' "${PLUGIN_DIR}/skills/develop/references/epic-stop.md" | grep -qF '子 issue 本文'
}

@test "combined-conditions: report token overrun when shared mode is depleted" {
  deleg_ok
  SHARED_BUDGET_MODE=depleted PM_TOTAL=50000001 run_d --estimate 60000000
  [ "$status" -eq 3 ]
  no_writes
  [[ "$stderr" == *50000001*25000000*2*分け*主に* ]] || return 1
}

@test "combined-conditions: report line overrun on continue when shared mode is depleted" {
  deleg_ok
  deleg_cap 45000000
  SHARED_BUDGET_MODE=depleted EVIDENCE="$(jq '.actual_lines.value = 201' <<<"$EVIDENCE")" PM_TOTAL=46000000 run_d --decision 続ける --estimate 60000000 --remaining x --reason y
  [ "$status" -eq 3 ]
  no_writes
  [[ "$stderr" == *201*100*2*分け*主に* ]] || return 1
}

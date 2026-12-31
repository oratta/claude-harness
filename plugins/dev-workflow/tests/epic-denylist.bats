#!/usr/bin/env bats
# エピックごとの禁止の一覧（epic-denylist.sh）。親が状態ディレクトリに一覧を作り、子ごとのコピーを配り、
# 主の発言を受けて書き換え、子と G が check で確かめる。書き換えるたびにエピックに `禁止の一覧` のコメントを足す。
# gh はスタブにし、投稿の本文は posted-<番号> に、呼ばれた引数は $CALLS に残す。
# 後半は、エピックの外に残る聖域の個別の許し（主の直接の返事を直接の照合で確かめる形）の手順書の検査。
#
# 正本: specs/dev-workflow-epic-denylist.md。記録先: https://github.com/oratta/claude-harness/pull/2124

bats_require_minimum_version 1.5.0

setup() {
  PLUGIN_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  SCRIPT="$PLUGIN_DIR/scripts/epic-denylist.sh"
  T="$BATS_TEST_TMPDIR"
  export EPIC_STATE_ROOT="$T/state" CALLS="$T/calls" POSTED="$T/posted" GH_FAIL="$T/gh-fail"
  : > "$CALLS"
  mkdir -p "$T/bin" "$T/repo"
  cat > "$T/bin/gh" <<'SH'
#!/usr/bin/env bash
echo "gh $*" >> "$CALLS"
[ -f "$GH_FAIL" ] && exit 1
if [ "$1 $2" = "issue comment" ]; then
  n="$3"; c=0; [ -f "${POSTED}-count" ] && c="$(cat "${POSTED}-count")"; c=$((c + 1)); echo "$c" > "${POSTED}-count"
  while [ $# -gt 0 ]; do [ "$1" = "--body" ] && printf '%s' "$2" > "${POSTED}-${n}"; shift; done
  echo "https://github.com/o/r/issues/${n}#issuecomment-${c}"
fi
SH
  chmod +x "$T/bin/gh"
  export PATH="$T/bin:$PATH"
  unset EPIC_DENYLIST_FILE DEV_WORKFLOW_DENYLIST_PRESET_DIR
  DL="$EPIC_STATE_ROOT/o.r-9/denylist"
  # 緩める側（allow・preset）は主の発言を親のセッションの会話ログで探す（owner-reply-check.sh --locate）
  export OWNER_REPLY_PROJECTS_DIR="$T/projects"
  SID="0a1b2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d"
  mkdir -p "$OWNER_REPLY_PROJECTS_DIR/-Users-someone-repo"
  # 新しい方の発言（u1）を先の行に置く。行の順ではなく timestamp で選ぶことを確かめるため
  printf '%s\n' \
    '{"type":"user","isSidechain":false,"origin":{"kind":"human"},"uuid":"u1","timestamp":"2026-12-01T02:00:00.000Z","message":{"role":"user","content":"このエピックは任せる。進めて"}}' \
    '{"type":"user","isSidechain":false,"origin":{"kind":"human"},"uuid":"u0","timestamp":"2026-12-01T01:00:00.000Z","message":{"role":"user","content":"このエピックは任せる"}}' \
    > "$OWNER_REPLY_PROJECTS_DIR/-Users-someone-repo/$SID.jsonl"
  SAID=(--said "このエピックは任せる" --session "$SID")
}

dl() { (cd "$T/repo" && bash "$SCRIPT" "$@"); }

# 子 5 と 6 の状態の記録を置く（中身は読まない。ファイル名で子を見つける）
children() { mkdir -p "$EPIC_STATE_ROOT/o.r-9"; echo '{}' > "$EPIC_STATE_ROOT/o.r-9/o.r-5.json"; echo '{}' > "$EPIC_STATE_ROOT/o.r-9/o.r-6.json"; }

@test "init: creates the parent list from the default preset in the state directory, not in the repository" {
  run dl init --epic 9 --repo o/r
  [ "$status" -eq 0 ]
  [ -f "$DL/epic.txt" ]
  for i in production money external irreversible owner-only sanctuary pr-risk pr-merge review-narrow policy add-child; do
    awk -F'\t' -v k="$i" '$1 == k { f = 1 } END { exit !f }' "$DL/epic.txt"
  done
  [ "$(cat "$DL/preset")" = default ]
  [ -z "$(ls -A "$T/repo")" ]
  # 2 回目は作り直さない
  run dl init --epic 9 --repo o/r --preset delegate "${SAID[@]}"
  [ "$status" -eq 0 ]
  [[ "$output" == exists* ]] || return 1
  [ "$(cat "$DL/preset")" = default ]
}

@test "init: lines are <id> only and lines starting with # are not read" {
  export DEV_WORKFLOW_DENYLIST_PRESET_DIR="$T/presets"
  mkdir -p "$T/presets"
  printf '# preset-comment\npr-risk\npr-merge\n' > "$T/presets/default.txt"
  children
  dl init --epic 9 --repo o/r
  if grep -v '^#' "$DL/epic.txt" | grep -qv '^[a-z-]*$'; then return 1; fi
  # プリセットの # の行は親の一覧に写らない
  if grep -q 'preset-comment' "$DL/epic.txt"; then return 1; fi
  # 親の一覧の # の行は、子のコピーにもコメントの `親の一覧:` にも出ない
  printf '# parent-comment\n' >> "$DL/epic.txt"
  dl allow pr-merge --epic 9 --repo o/r "${SAID[@]}"
  grep -qx '親の一覧: pr-risk' "${POSTED}-9"
  grep -qxF pr-risk "$DL/o.r-5.txt"
  if grep -q 'parent-comment' "$DL/o.r-5.txt"; then return 1; fi
}

@test "preset delegate: the parent list becomes the seven items only and needs the owner's words" {
  dl init --epic 9 --repo o/r
  run dl preset delegate --epic 9 --repo o/r
  [ "$status" -eq 2 ]
  run dl preset delegate --epic 9 --repo o/r "${SAID[@]}"
  [ "$status" -eq 0 ]
  [ "$(grep -vc '^#' "$DL/epic.txt")" -eq 7 ]
  run dl check pr-risk --epic 9 --repo o/r
  [ "$status" -eq 0 ]
  run dl check money --epic 9 --repo o/r
  [ "$status" -eq 1 ]
  run dl preset nosuch --epic 9 --repo o/r "${SAID[@]}"
  [ "$status" -eq 2 ]
}

@test "init --preset other than default needs the owner's words; without them exit 2 and nothing is made" {
  run dl init --epic 9 --repo o/r --preset delegate
  [ "$status" -eq 2 ]
  [ ! -e "$DL/epic.txt" ]
  [ ! -e "${POSTED}-9" ]
  run dl init --epic 9 --repo o/r --preset delegate --said "言っていない" --session "$SID"
  [ "$status" -eq 2 ]
  [ ! -e "$DL/epic.txt" ]
  run dl init --epic 9 --repo o/r --preset delegate "${SAID[@]}"
  [ "$status" -eq 0 ]
  [ "$(grep -vc '^#' "$DL/epic.txt")" -eq 7 ]
  grep -qx "主の発言: セッション $SID / uuid u1 — このエピックは任せる" "${POSTED}-9"
}

@test "init --preset default and launch's first list need no owner's words" {
  run dl init --epic 9 --repo o/r --preset default
  [ "$status" -eq 0 ]
  grep -qx '主の発言: なし' "${POSTED}-9"
}

@test "allow: without --child removes the item from the parent list and every child copy" {
  children
  dl init --epic 9 --repo o/r
  [ -f "$DL/o.r-5.txt" ] && [ -f "$DL/o.r-6.txt" ]
  dl allow pr-merge --epic 9 --repo o/r "${SAID[@]}"
  run dl check pr-merge --epic 9 --repo o/r
  [ "$status" -eq 0 ]
  EPIC_DENYLIST_FILE="$DL/o.r-5.txt" run bash "$SCRIPT" check pr-merge
  [ "$status" -eq 0 ]
  EPIC_DENYLIST_FILE="$DL/o.r-6.txt" run bash "$SCRIPT" check pr-merge
  [ "$status" -eq 0 ]
}

@test "allow --child: only that child's copy loses the item, and a later preset keeps it" {
  children
  dl init --epic 9 --repo o/r
  dl allow pr-risk --epic 9 --repo o/r --child 5 "${SAID[@]}"
  EPIC_DENYLIST_FILE="$DL/o.r-5.txt" run bash "$SCRIPT" check pr-risk
  [ "$status" -eq 0 ]
  EPIC_DENYLIST_FILE="$DL/o.r-6.txt" run bash "$SCRIPT" check pr-risk
  [ "$status" -eq 1 ]
  run dl check pr-risk --epic 9 --repo o/r --child 5
  [ "$status" -eq 0 ]
  run dl check pr-risk --epic 9 --repo o/r
  [ "$status" -eq 1 ]
  # 親の一覧を書き換えても子ごとの許しは当て直される
  dl preset default --epic 9 --repo o/r "${SAID[@]}"
  EPIC_DENYLIST_FILE="$DL/o.r-5.txt" run bash "$SCRIPT" check pr-risk
  [ "$status" -eq 0 ]
}

@test "allow --target: the item stays and only check with the same target is allowed" {
  children
  dl init --epic 9 --repo o/r
  dl allow sanctuary --epic 9 --repo o/r --child 5 --target plugins/x/hooks.json "${SAID[@]}"
  EPIC_DENYLIST_FILE="$DL/o.r-5.txt" run bash "$SCRIPT" check sanctuary --target plugins/x/hooks.json
  [ "$status" -eq 0 ]
  EPIC_DENYLIST_FILE="$DL/o.r-5.txt" run bash "$SCRIPT" check sanctuary --target plugins/x/other.json
  [ "$status" -eq 1 ]
  EPIC_DENYLIST_FILE="$DL/o.r-5.txt" run bash "$SCRIPT" check sanctuary
  [ "$status" -eq 1 ]
  EPIC_DENYLIST_FILE="$DL/o.r-6.txt" run bash "$SCRIPT" check sanctuary --target plugins/x/hooks.json
  [ "$status" -eq 1 ]
}

@test "allow --target without --child: the parent and a child copy allow only the same target" {
  children
  dl init --epic 9 --repo o/r
  dl allow policy --epic 9 --repo o/r --target x "${SAID[@]}"
  run dl check policy --epic 9 --repo o/r --target x
  [ "$status" -eq 0 ]
  run dl check policy --epic 9 --repo o/r --target y
  [ "$status" -eq 1 ]
  run dl check policy --epic 9 --repo o/r
  [ "$status" -eq 1 ]
  EPIC_DENYLIST_FILE="$DL/o.r-5.txt" run bash "$SCRIPT" check policy --target x
  [ "$status" -eq 0 ]
  EPIC_DENYLIST_FILE="$DL/o.r-5.txt" run bash "$SCRIPT" check policy --target y
  [ "$status" -eq 1 ]
}

@test "allow sanctuary needs --child (exit 2, nothing written)" {
  dl init --epic 9 --repo o/r
  before="$(cat "$DL/epic.txt")"
  run dl allow sanctuary --epic 9 --repo o/r "${SAID[@]}"
  [ "$status" -eq 2 ]
  run dl allow sanctuary --epic 9 --repo o/r --target a.md "${SAID[@]}"
  [ "$status" -eq 2 ]
  [ "$(cat "$DL/epic.txt")" = "$before" ]
}

@test "allow and preset without --said or --session are refused with exit 2, nothing written" {
  dl init --epic 9 --repo o/r
  n="$(cat "$POSTED-count")"
  run dl allow pr-risk --epic 9 --repo o/r --said "このエピックは任せる"
  [ "$status" -eq 2 ]
  run dl allow pr-risk --epic 9 --repo o/r --session "$SID"
  [ "$status" -eq 2 ]
  run dl preset delegate --epic 9 --repo o/r --session "$SID"
  [ "$status" -eq 2 ]
  run dl check pr-risk --epic 9 --repo o/r
  [ "$status" -eq 1 ]
  [ "$(cat "$DL/preset")" = default ]
  [ "$(cat "$POSTED-count")" = "$n" ]
}

@test "allow, preset and --standing refuse words that owner-reply-check --locate does not find (MATCHES=0), exit 2" {
  dl init --epic 9 --repo o/r
  n="$(cat "$POSTED-count")"
  run dl allow policy --epic 9 --repo o/r --child 5 --said "上限を上げてよい" --session "$SID"
  [ "$status" -eq 2 ]
  [[ "$output" == *MATCHES=0* ]] || return 1
  run dl preset delegate --epic 9 --repo o/r --said "上限を上げてよい" --session "$SID"
  [ "$status" -eq 2 ]
  # 会話ログの無いセッション（確かめられない）も同じに断る
  run dl allow pr-risk --epic 9 --repo o/r --said "このエピックは任せる" --session "1a1b2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d"
  [ "$status" -eq 2 ]
  [ ! -e "$DL/o.r-5.allow" ]
  [ "$(cat "$DL/preset")" = default ]
  [ "$(cat "$POSTED-count")" = "$n" ]
  export DEV_WORKFLOW_DENYLIST_PRESET_DIR="$T/presets"
  run bash "$SCRIPT" allow add-child --standing --said "上限を上げてよい" --session "$SID"
  [ "$status" -eq 2 ]
  [ ! -e "$T/presets/default.txt" ]
}

@test "a found owner's words are written with the session and the newest matching uuid, and posted in full" {
  dl init --epic 9 --repo o/r
  dl allow pr-risk --epic 9 --repo o/r "${SAID[@]}"
  grep -qxF "主の発言: セッション $SID / uuid u1 — このエピックは任せる" "$POSTED-9"
}

@test "show without arguments: a child or G reads EPIC_DENYLIST_FILE and prints the list, the + lines and the comment URL" {
  children
  dl init --epic 9 --repo o/r
  dl allow sanctuary --epic 9 --repo o/r --child 5 --target plugins/x/hooks.json "${SAID[@]}"
  EPIC_DENYLIST_FILE="$DL/o.r-5.txt" run bash "$SCRIPT" show
  [ "$status" -eq 0 ]
  printf '%s\n' "$output" | grep -qx $'+sanctuary\tplugins/x/hooks.json'
  printf '%s\n' "$output" | grep -qx 'pr-risk'
  [[ "$output" == *"comment: https://github.com/o/r/issues/9#issuecomment-2"* ]] || return 1
  # 別の作業ツリー（origin が違う）からでも --epic を求めない
  EPIC_DENYLIST_FILE="$DL/o.r-6.txt" run bash -c 'cd / && bash "$0" show' "$SCRIPT"
  [ "$status" -eq 0 ]
  [[ "$output" != *"+sanctuary"* ]] || return 1
  [[ "$output" == *"comment: https://github.com/o/r/issues/9#issuecomment-2"* ]] || return 1
  # 控えが無ければ なし
  rm -f "$DL/comment-url"
  EPIC_DENYLIST_FILE="$DL/o.r-5.txt" run bash "$SCRIPT" show
  [ "$status" -eq 0 ]
  [[ "$output" == *"comment: なし"* ]] || return 1
  # EPIC_DENYLIST_FILE が無い・読めなければ exit 1
  run bash "$SCRIPT" show
  [ "$status" -eq 1 ]
  EPIC_DENYLIST_FILE="$T/none.txt" run bash "$SCRIPT" show
  [ "$status" -eq 1 ]
}

@test "show: a child with both a whole sanctuary allowance and a --target one keeps the +sanctuary line in its copy" {
  children
  dl init --epic 9 --repo o/r
  dl allow sanctuary --epic 9 --repo o/r --child 5 "${SAID[@]}"
  dl allow sanctuary --epic 9 --repo o/r --child 5 --target .claude/settings.json "${SAID[@]}"
  EPIC_DENYLIST_FILE="$DL/o.r-5.txt" run bash "$SCRIPT" show
  [ "$status" -eq 0 ]
  printf '%s\n' "$output" | grep -qx $'+sanctuary\t.claude/settings.json'
  if printf '%s\n' "$output" | grep -qx 'sanctuary'; then return 1; fi
  # 順番が逆でも同じ
  dl deny sanctuary --epic 9 --repo o/r --child 5
  dl allow sanctuary --epic 9 --repo o/r --child 6 --target .claude/settings.json "${SAID[@]}"
  dl allow sanctuary --epic 9 --repo o/r --child 6 "${SAID[@]}"
  EPIC_DENYLIST_FILE="$DL/o.r-6.txt" run bash "$SCRIPT" show
  printf '%s\n' "$output" | grep -qx $'+sanctuary\t.claude/settings.json'
  # 対象を限らない許しだけの子には + の行が無い（受け入れ条件の外のファイルの許しにならない）
  dl deny sanctuary --epic 9 --repo o/r --child 6
  dl allow sanctuary --epic 9 --repo o/r --child 6 "${SAID[@]}"
  EPIC_DENYLIST_FILE="$DL/o.r-6.txt" run bash "$SCRIPT" show
  [[ "$output" != *"+sanctuary"* ]] || return 1
}

@test "a child (EPIC_DENYLIST_FILE set) can only check and show; rewrites are refused with exit 2" {
  children
  dl init --epic 9 --repo o/r
  cp "$DL/epic.txt" "$T/before"
  n="$(cat "$POSTED-count")"
  export EPIC_DENYLIST_FILE="$DL/o.r-5.txt"
  run dl allow policy --epic 9 --repo o/r --child 5 "${SAID[@]}"
  [ "$status" -eq 2 ]
  run dl allow policy --epic 9 --repo o/r "${SAID[@]}"
  [ "$status" -eq 2 ]
  run dl preset delegate --epic 9 --repo o/r "${SAID[@]}"
  [ "$status" -eq 2 ]
  run dl deny pr-risk --epic 9 --repo o/r
  [ "$status" -eq 2 ]
  run dl init --epic 9 --repo o/r --preset delegate
  [ "$status" -eq 2 ]
  run dl copy --epic 9 --repo o/r --child 5
  [ "$status" -eq 2 ]
  run dl post --epic 9 --repo o/r
  [ "$status" -eq 2 ]
  DEV_WORKFLOW_DENYLIST_PRESET_DIR="$T/presets" run bash "$SCRIPT" allow add-child --standing "${SAID[@]}"
  [ "$status" -eq 2 ]
  [ ! -e "$T/presets" ]
  cmp -s "$DL/epic.txt" "$T/before"
  [ ! -e "$DL/o.r-5.allow" ]
  [ "$(cat "$POSTED-count")" = "$n" ]
  # 読むのはできる
  run dl check policy
  [ "$status" -eq 1 ]
  run dl show --epic 9 --repo o/r --child 5
  [ "$status" -eq 0 ]
}

@test "deny: without --child puts the item back and drops every child's allowance of it" {
  children
  dl init --epic 9 --repo o/r
  dl preset delegate --epic 9 --repo o/r "${SAID[@]}"
  dl allow sanctuary --epic 9 --repo o/r --child 5 "${SAID[@]}"
  dl allow pr-risk --epic 9 --repo o/r --child 5 "${SAID[@]}"
  run dl deny pr-risk --epic 9 --repo o/r
  [ "$status" -eq 0 ]
  run dl check pr-risk --epic 9 --repo o/r
  [ "$status" -eq 1 ]
  EPIC_DENYLIST_FILE="$DL/o.r-5.txt" run bash "$SCRIPT" check pr-risk
  [ "$status" -eq 1 ]
  EPIC_DENYLIST_FILE="$DL/o.r-5.txt" run bash "$SCRIPT" check sanctuary
  [ "$status" -eq 0 ]
  # --child はその子の許しだけ戻す
  dl deny sanctuary --epic 9 --repo o/r --child 5
  EPIC_DENYLIST_FILE="$DL/o.r-5.txt" run bash "$SCRIPT" check sanctuary
  [ "$status" -eq 1 ]
}

# 子 5 の check の終了コード（親の --child と子のコピーの両方が同じことも見る）
held() {
  local want="$1"; shift
  run dl check "$@" --epic 9 --repo o/r --child 5
  [ "$status" -eq "$want" ] || return 1
  EPIC_DENYLIST_FILE="$DL/o.r-5.txt" run bash "$SCRIPT" check "$@"
  [ "$status" -eq "$want" ] || return 1
}
other_allowed() { EPIC_DENYLIST_FILE="$DL/o.r-6.txt" run bash "$SCRIPT" check "$@"; [ "$status" -eq 0 ]; }

@test "deny --child: a held child does not get a later epic-wide allow or preset delegate" {
  children
  dl init --epic 9 --repo o/r
  dl deny pr-merge --epic 9 --repo o/r --child 5
  dl allow pr-merge --epic 9 --repo o/r "${SAID[@]}"
  held 1 pr-merge
  other_allowed pr-merge
  dl preset delegate --epic 9 --repo o/r "${SAID[@]}"
  held 1 pr-merge
  other_allowed pr-merge
}

@test "deny --child: holds an item already allowed for the whole epic (exit 0)" {
  children
  dl init --epic 9 --repo o/r
  dl allow pr-merge --epic 9 --repo o/r "${SAID[@]}"
  run dl deny pr-merge --epic 9 --repo o/r --child 5
  [ "$status" -eq 0 ]
  held 1 pr-merge
  other_allowed pr-merge
}

@test "deny --child: an epic-wide --target allowance does not reach the held child, in either order" {
  children
  dl init --epic 9 --repo o/r
  dl deny policy --epic 9 --repo o/r --child 5
  dl allow policy --epic 9 --repo o/r --target x "${SAID[@]}"
  held 1 policy --target x
  other_allowed policy --target x
  dl allow pr-risk --epic 9 --repo o/r --target y "${SAID[@]}"
  run dl deny pr-risk --epic 9 --repo o/r --child 5
  [ "$status" -eq 0 ]
  held 1 pr-risk --target y
  other_allowed pr-risk --target y
  if grep -q '^+' "$DL/o.r-5.txt"; then return 1; fi
}

@test "hold: only an allow naming the child releases it" {
  children
  dl init --epic 9 --repo o/r
  dl deny pr-merge --epic 9 --repo o/r --child 5
  # --target の許しは保留を解かず、同じ対象だけを通す
  dl allow pr-merge --epic 9 --repo o/r --child 5 --target x "${SAID[@]}"
  held 0 pr-merge --target x
  held 1 pr-merge
  # 親の一覧に戻してから全体で許しても保留は残る
  dl deny pr-merge --epic 9 --repo o/r
  dl allow pr-merge --epic 9 --repo o/r "${SAID[@]}"
  held 1 pr-merge
  dl allow pr-merge --epic 9 --repo o/r --child 5 "${SAID[@]}"
  held 0 pr-merge
  dl preset delegate --epic 9 --repo o/r "${SAID[@]}"
  held 0 pr-merge
}

@test "hold: the denylist comment lists held items per child" {
  children
  dl init --epic 9 --repo o/r
  dl deny pr-merge --epic 9 --repo o/r --child 5
  grep -qx '子ごとの保留:' "$POSTED-9"
  grep -qx -- '- 子 #5: pr-merge' "$POSTED-9"
}

@test "hold: an unreadable hold file is not treated as no hold" {
  children
  dl init --epic 9 --repo o/r
  dl deny pr-merge --epic 9 --repo o/r --child 5
  chmod 000 "$DL/o.r-5.deny"
  run dl preset delegate --epic 9 --repo o/r "${SAID[@]}"
  [ "$status" -ne 0 ]
  run dl check pr-merge --epic 9 --repo o/r --child 5
  [ "$status" -eq 1 ]
  run dl deny policy --epic 9 --repo o/r --child 5
  [ "$status" -ne 0 ]
  chmod 600 "$DL/o.r-5.deny"
  [ "$(cat "$DL/o.r-5.deny")" = pr-merge ]
  [ "$(cat "$DL/preset")" = default ]
}

@test "hold: a read failure after the readability check keeps the hold and the child copy" {
  children
  dl init --epic 9 --repo o/r
  dl deny pr-merge --epic 9 --repo o/r --child 5
  mkdir -p "$T/fail"
  # .deny を読むコマンドだけを失敗させる
  for c in cat awk; do
    printf '#!/bin/sh\nfor a in "$@"; do case "$a" in *.deny) exit 1 ;; esac; done\nexec %s "$@"\n' "$(command -v $c)" > "$T/fail/$c"
    chmod +x "$T/fail/$c"
  done
  before="$(cat "$DL/epic.txt" "$DL/preset" "$DL"/o.r-*.txt)"
  PATH="$T/fail:$PATH" run dl preset delegate --epic 9 --repo o/r "${SAID[@]}"
  [ "$status" -ne 0 ]
  [ "$(cat "$DL/epic.txt" "$DL/preset" "$DL"/o.r-*.txt)" = "$before" ]
  EPIC_DENYLIST_FILE="$DL/o.r-5.txt" run bash "$SCRIPT" check pr-merge
  [ "$status" -eq 1 ]
  PATH="$T/fail:$PATH" run dl check pr-merge --epic 9 --repo o/r --child 5
  [ "$status" -eq 1 ]
  PATH="$T/fail:$PATH" run dl deny policy --epic 9 --repo o/r --child 5
  [ "$status" -ne 0 ]
  [ "$(cat "$DL/o.r-5.deny")" = pr-merge ]
  PATH="$T/fail:$PATH" run dl allow pr-merge --epic 9 --repo o/r --child 5 "${SAID[@]}"
  [ "$status" -ne 0 ]
  [ "$(cat "$DL/o.r-5.deny")" = pr-merge ]
}

@test "check: a failure while reading the list is denied, not allowed" {
  children
  dl init --epic 9 --repo o/r
  mkdir -p "$T/fail"
  printf '#!/bin/sh\nfor a in "$@"; do case "$a" in */o.r-5.txt) exit 2 ;; esac; done\nexec %s "$@"\n' "$(command -v awk)" > "$T/fail/awk"
  chmod +x "$T/fail/awk"
  EPIC_DENYLIST_FILE="$DL/o.r-5.txt" PATH="$T/fail:$PATH" run bash "$SCRIPT" check pr-merge
  [ "$status" -eq 1 ]
}

@test "check: exit 0 allowed, 1 denied or no file or unset EPIC_DENYLIST_FILE, 2 unknown item" {
  dl init --epic 9 --repo o/r
  run bash "$SCRIPT" check pr-risk
  [ "$status" -eq 1 ]
  EPIC_DENYLIST_FILE="$T/none.txt" run bash "$SCRIPT" check pr-risk
  [ "$status" -eq 1 ]
  EPIC_DENYLIST_FILE="$DL/epic.txt" run bash "$SCRIPT" check pr-risk
  [ "$status" -eq 1 ]
  EPIC_DENYLIST_FILE="$DL/epic.txt" run bash "$SCRIPT" check nosuch
  [ "$status" -eq 2 ]
  run dl check pr-risk --epic 10 --repo o/r
  [ "$status" -eq 1 ]
  dl preset delegate --epic 9 --repo o/r "${SAID[@]}"
  EPIC_DENYLIST_FILE="$DL/epic.txt" run bash "$SCRIPT" check review-narrow
  [ "$status" -eq 0 ]
}

@test "comment: every rewrite adds a new denylist comment and show prints its URL" {
  children
  run dl init --epic 9 --repo o/r
  [ "$status" -eq 0 ]
  [ "$(head -1 "${POSTED}-9")" = "禁止の一覧" ]
  grep -qx 'プリセット: default' "${POSTED}-9"
  grep -qx '変更: init default' "${POSTED}-9"
  grep -qx '主の発言: なし' "${POSTED}-9"
  grep -qx '子ごとの許し: なし' "${POSTED}-9"
  grep -q '^親の一覧: production、money、' "${POSTED}-9"
  dl allow pr-risk --epic 9 --repo o/r --child 5 "${SAID[@]}"
  dl allow sanctuary --epic 9 --repo o/r --child 6 --target a/b.md "${SAID[@]}"
  grep -qx "主の発言: セッション $SID / uuid u1 — このエピックは任せる" "${POSTED}-9"
  grep -qx '変更: allow sanctuary --child #6 --target a/b.md' "${POSTED}-9"
  grep -qx '子ごとの許し:' "${POSTED}-9"
  grep -qx -- '- 子 #5: pr-risk' "${POSTED}-9"
  grep -qx -- '- 子 #6: sanctuary a/b.md' "${POSTED}-9"
  if grep -q '^エピック全体の対象を限った許し' "${POSTED}-9"; then return 1; fi
  # エピック全体の対象を限った許しは子ごとの許しと別の見出しで出す
  dl allow policy --epic 9 --repo o/r --target x "${SAID[@]}"
  grep -qx 'エピック全体の対象を限った許し:' "${POSTED}-9"
  grep -qx -- '- policy x' "${POSTED}-9"
  if grep -q -- '- エピック全体:' "${POSTED}-9"; then return 1; fi
  if sed -n '/^子ごとの許し:/,$p' "${POSTED}-9" | grep -qx -- '- policy x'; then return 1; fi
  [ "$(cat "${POSTED}-count")" -eq 4 ]
  run dl show --epic 9 --repo o/r
  [[ "$output" == *"comment: https://github.com/o/r/issues/9#issuecomment-4"* ]] || return 1
  dl deny pr-risk --epic 9 --repo o/r
  grep -qx '主の発言: なし' "${POSTED}-9"
}

@test "comment: a failed post keeps the files and exits 4, and post retries" {
  dl init --epic 9 --repo o/r
  touch "$GH_FAIL"
  run dl allow pr-merge --epic 9 --repo o/r "${SAID[@]}"
  [ "$status" -eq 4 ]
  run dl check pr-merge --epic 9 --repo o/r
  [ "$status" -eq 0 ]
  rm -f "$GH_FAIL"
  run dl post --epic 9 --repo o/r
  [ "$status" -eq 0 ]
  [ "$(head -1 "${POSTED}-9")" = "禁止の一覧" ]
}

@test "copy: writes one child's copy and prints its absolute path (used by epic-dispatch launch)" {
  dl init --epic 9 --repo o/r
  dl allow policy --epic 9 --repo o/r --child 7 "${SAID[@]}"
  run dl copy --epic 9 --repo o/r --child 7
  [ "$status" -eq 0 ]
  [ "$output" = "$DL/o.r-7.txt" ]
  EPIC_DENYLIST_FILE="$output" run bash "$SCRIPT" check policy
  [ "$status" -eq 0 ]
  run dl copy --epic 9 --repo o/r --child other/x#3
  [ "$output" = "$DL/other.x-3.txt" ]
}

@test "--standing: removes the item from the owner's preset override, read before the bundled preset" {
  export DEV_WORKFLOW_DENYLIST_PRESET_DIR="$T/presets"
  run bash "$SCRIPT" allow add-child --standing "${SAID[@]}"
  [ "$status" -eq 0 ]
  [ -f "$T/presets/default.txt" ]
  if awk -F'\t' '!/^#/ && $1 == "add-child" { f = 1 } END { exit !f }' "$T/presets/default.txt"; then return 1; fi
  grep -q "^# .* allow add-child — 主の発言: セッション $SID / uuid u1 — このエピックは任せる" "$T/presets/default.txt"
  dl init --epic 9 --repo o/r
  run dl check add-child --epic 9 --repo o/r
  [ "$status" -eq 0 ]
  run dl check policy --epic 9 --repo o/r
  [ "$status" -eq 1 ]
}

@test "--standing: refuses the seven items and pr-risk, pr-merge with exit 2" {
  export DEV_WORKFLOW_DENYLIST_PRESET_DIR="$T/presets"
  for i in production money external irreversible owner-only sanctuary grant pr-risk pr-merge; do
    run bash "$SCRIPT" allow "$i" --standing "${SAID[@]}"
    [ "$status" -eq 2 ]
  done
  [ ! -e "$T/presets/default.txt" ]
}

@test "--standing: unset, empty, or inside a git work tree exits 3 without writing" {
  run bash "$SCRIPT" allow policy --standing "${SAID[@]}"
  [ "$status" -eq 3 ]
  DEV_WORKFLOW_DENYLIST_PRESET_DIR="" run bash "$SCRIPT" allow policy --standing "${SAID[@]}"
  [ "$status" -eq 3 ]
  git init -q "$T/wt"
  DEV_WORKFLOW_DENYLIST_PRESET_DIR="$T/wt/presets" run bash "$SCRIPT" allow policy --standing "${SAID[@]}"
  [ "$status" -eq 3 ]
  [ ! -e "$T/wt/presets" ]
}

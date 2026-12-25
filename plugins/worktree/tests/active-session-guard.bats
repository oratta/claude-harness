#!/usr/bin/env bats
#
# Tests for issue #77 — active-session guard.
#
# Guards that a worktree with a live session under it is never auto-deleted,
# even when git says it is perfectly clean (merged / no dirty / no LLM/).
# Regression source: 2026-08-01, flatmate repo — a design-discussion worktree
# was classified 🟢 Safe and auto-deleted, and kill_devserver_under stopped the
# claude session running under it. Such sessions leave no commits and no LLM/,
# so neither the git diagnosis nor prohibition 2 could catch it.

load "$(dirname "$BATS_TEST_FILENAME")/helper.bash"

setup() {
  wt_setup_paths
}

teardown() {
  wt_kill_tracked_pids
}

# --- the absolute prohibition itself ---

@test "skill: wt-clean SKILL.md declares the active-signal absolute prohibition" {
  grep -q '稼働シグナル' "$WT_CLEAN_SKILL"
  # 禁則 3 は「プロセス / セッションログ / worktree ロック」の 3 シグナルを覆う
  grep -Eq '^3\. \*\*配下にプロセスが稼働中／当日のセッションログがある／worktree がロックされている場合は自動処理しない' "$WT_CLEAN_SKILL"
}

@test "skill: worktree lock is one of the active signals" {
  grep -q 'detect_worktree_lock' "$WT_CLEAN_SKILL"
  # ロックは ACTIVE_SIGNAL に合流し、Pass 1 の自動処理を止める
  grep -q 'WT_LOCKED=$(detect_worktree_lock' "$WT_CLEAN_SKILL"
  grep -q 'worktree ロック: \$WT_LOCKED' "$WT_CLEAN_SKILL"
}

@test "skill: lock is never auto-unlocked in Pass 1" {
  # 解除は Pass 2 でユーザーが削除を選んだ対象のみ
  grep -q 'Pass 1 での自動 unlock は禁止' "$WT_CLEAN_SKILL"
  # 解除失敗・状態不明なら remove に進まない
  grep -q 'unlock_if_locked "$WT" || exit 1' "$WT_CLEAN_SKILL"
}

@test "skill: wt-clean SKILL.md keeps the later prohibitions renumbered (branch name, LLM escrow)" {
  grep -Eq '^4\. \*\*削除判定は実ブランチ名で行う' "$WT_CLEAN_SKILL"
  grep -Eq '^5\. \*\*破壊操作の前に LLM 保全を済ませ' "$WT_CLEAN_SKILL"
  # 本文中の参照も 5 に揃っていること（LLM 保全を禁則 4 と呼ぶ古い参照が残っていない）
  grep -q '退避検証（禁則 5）' "$WT_CLEAN_SKILL"
  run grep -qE '退避検証（(絶対)?禁則 4' "$WT_CLEAN_SKILL"
  [ "$status" -ne 0 ]
}

@test "skill: process detection reuses the kill_devserver_under exclusion list" {
  # 除外リストが 2 箇所（kill 側と検出側）に同一で存在すること。
  # ずれると「kill されるのに 🟢 のまま自動削除される」穴が開く。
  local fn list first=""
  for fn in detect_active_procs_under kill_devserver_under; do
    list=$(awk -v fn="$fn() {" 'index($0, fn)==1,/^}$/' "$WT_CLEAN_SKILL" \
      | grep -E '^ +bash\|zsh\|' | sed 's/^ *//; s/).*//')
    [ -n "$list" ]
    [ -z "$first" ] || [ "$list" = "$first" ]
    first=$list
  done
}

@test "skill: detection is documented as non-destructive (no kill during diagnosis)" {
  # 診断中はプロセス停止もロック解除もファイル変更もしない
  grep -q 'プロセスの停止・ロック解除・ファイルの変更は一切行わない' "$WT_CLEAN_SKILL"
}

# --- classification: active signal blocks 🟢 ---

@test "skill: classification table requires no active signal for 🟢 Safe" {
  grep -q '稼働シグナルなし（`ACTIVE_SIGNAL` が空）' "$WT_CLEAN_SKILL"
}

@test "skill: classification table routes an active signal to 🟡 Recoverable" {
  grep -Eq '^\| 🟡 Recoverable \|.*稼働シグナルあり' "$WT_CLEAN_SKILL"
}

@test "skill: an active signal never downgrades 🔴 to 🟡" {
  grep -q '削除しない方向にのみ働く' "$WT_CLEAN_SKILL"
}

# --- Pass 1: active signal must be DEFERRED, never auto-processed ---

@test "skill: Pass 1 defers worktrees with an active signal" {
  grep -q '🟡 で稼働シグナルあり' "$WT_CLEAN_SKILL"
}

@test "skill: --keep reuse is blocked by an active signal too" {
  # 再利用化も元ブランチを消すため、作業中セッションには等しく破壊的。
  grep -q '`--keep` 指定時も同様' "$WT_CLEAN_SKILL"
}

@test "skill: Step B-🟢 states that active-signal targets never reach it" {
  awk '/^#### Step B-🟢/,/^#### Step B-🟡/' "$WT_CLEAN_SKILL" \
    | grep -q 'ACTIVE_SIGNAL.*非空の対象はここに来ない'
}

@test "skill: Step B-🟡 auto-delete excludes active-signal targets" {
  awk '/^#### Step B-🟡/,/^#### Step B Pass 2/' "$WT_CLEAN_SKILL" \
    | grep -q 'ACTIVE_SIGNAL.*非空の 🟡 はここに来ない'
}

# --- Pass 2: the detection result must be shown to the user ---

@test "skill: Pass 2 presentation shows the running PIDs and command names" {
  awk '/^#### Step B Pass 2/,/^### Step C/' "$WT_CLEAN_SKILL" \
    | grep -q '⚠️ 稼働中プロセスあり: '
}

@test "skill: Pass 2 presentation shows the recent session-log timestamp" {
  awk '/^#### Step B Pass 2/,/^### Step C/' "$WT_CLEAN_SKILL" \
    | grep -q '⚠️ 直近セッションログ: '
}

@test "skill: Pass 2 offers skip as the recommended choice for an active signal" {
  awk '/^#### Step B Pass 2/,/^### Step C/' "$WT_CLEAN_SKILL" \
    | grep -q 'スキップ（推奨）'
}

@test "skill: deleting an active-signal worktree requires the Pass 2 answer" {
  # 稼働シグナルありの削除は Pass 2 の分岐にのみ存在し、承認後に kill する
  grep -q '🟡 稼働シグナルあり→ユーザー承認で削除' "$WT_CLEAN_SKILL"
}

# --- report + verification checklist ---

@test "skill: Step C report keeps a line for active-signal holds" {
  grep -q '⚠️ 稼働シグナルで自動処理を保留' "$WT_CLEAN_SKILL"
}

# --- PID iteration must survive zsh (the Bash tool's actual shell) ---

@test "skill: PID loops use while-read, never 'for pid in \$pids'" {
  # zsh は未クォート変数を単語分割しないため、複数行の $pids が 1 要素に潰れる。
  # detect 側は「1件も検出されない」、kill 側は「存在しない PID 1 個に空振り」になり、
  # どちらも黙って無効化される（issue #39 のガードごと形骸化する）。
  # コード行のみを見る（禁止理由を説明するコメント行に自分で引っかからないよう行頭で絞る）
  run grep -Eq '^[[:space:]]*for pid in \$pids' "$WT_CLEAN_SKILL"
  [ "$status" -ne 0 ]
  local n
  n=$(grep -c 'while IFS= read -r pid' "$WT_CLEAN_SKILL")
  [ "$n" -ge 2 ]
}

# --- shell syntax + behaviour of the embedded helpers ---

wt_load_detect_helpers() {
  local snippet="${BATS_TEST_TMPDIR}/detect.sh"
  # 検出ヘルパは abs_path（Step -1 で定義）に依存する。SKILL.md は「Pass 1 のループに
  # 入る前にまとめて定義しておくこと」と指示しており実行時は揃っているが、
  # ここで抽出しないと abs_path 未定義で全ヘルパが「検査不能」を返してしまう。
  awk '/^abs_path\(\) \{/,/^}$/' "$WT_CLEAN_SKILL" >"$snippet"
  awk '/^proc_comm\(\) \{/,/^}$/' "$WT_CLEAN_SKILL" >>"$snippet"
  awk '/^proc_tree_top\(\) \{/,/^}$/' "$WT_CLEAN_SKILL" >>"$snippet"
  awk '/^worktree_has_recent_activity\(\) \{/,/^}$/' "$WT_CLEAN_SKILL" >>"$snippet"
  awk '/^detect_active_procs_under\(\) \{/,/^}$/' "$WT_CLEAN_SKILL" >>"$snippet"
  awk '/^detect_recent_session_log\(\) \{/,/^}$/' "$WT_CLEAN_SKILL" >>"$snippet"
  grep -q '^abs_path() {' "$snippet"
  [ -s "$snippet" ]
  echo "$snippet"
}

@test "skill: embedded helpers are syntactically valid under bash and zsh" {
  local snippet
  snippet="$(wt_load_detect_helpers)"
  bash -n "$snippet"
  # `command -v zsh && zsh -n` と書くと、zsh が無い環境（CI の ubuntu）では
  # 最後の文が非0を返しテスト自体が落ちる。if で包んで「無ければ bash だけ検査」にする。
  if command -v zsh >/dev/null 2>&1; then
    zsh -n "$snippet"
  fi
}

@test "skill: embedded kill_devserver_under is syntactically valid under bash and zsh" {
  local snippet="${BATS_TEST_TMPDIR}/kill.sh"
  awk '/^kill_devserver_under\(\) \{/,/^}$/' "$WT_CLEAN_SKILL" >"$snippet"
  [ -s "$snippet" ]
  bash -n "$snippet"
  if command -v zsh >/dev/null 2>&1; then
    zsh -n "$snippet"
  fi
}

@test "detect_active_procs_under: finds a live non-shell process under the path" {
  wt_require_process_listing
  command -v lsof >/dev/null 2>&1 || skip "lsof unavailable"
  local snippet dir pid out
  snippet="$(wt_load_detect_helpers)"
  dir="${BATS_TEST_TMPDIR}/live"
  mkdir -p "$dir"

  # cwd が $dir の非シェルプロセスを 1 個立てる（lsof +D は cwd も拾う）
  ( cd "$dir" && wt_close_inherited_fds && exec sleep 30 ) &
  pid=$!
  wt_track_pid "$pid"
  sleep 1

  out=$(bash -c ". '$snippet'; detect_active_procs_under '$dir'")
  kill "$pid" 2>/dev/null || true

  [[ "$out" == *"$pid"* ]] || return 1
  [[ "$out" == *"(sleep)"* ]] || return 1
}

@test "detect_active_procs_under: reports nothing for an idle path" {
  command -v lsof >/dev/null 2>&1 || skip "lsof unavailable"
  local snippet dir out
  snippet="$(wt_load_detect_helpers)"
  dir="${BATS_TEST_TMPDIR}/idle"
  mkdir -p "$dir"

  out=$(bash -c ". '$snippet'; detect_active_procs_under '$dir'")
  [ -z "$out" ]
}

@test "detect_active_procs_under: behaves identically under bash and zsh" {
  wt_require_process_listing
  command -v lsof >/dev/null 2>&1 || skip "lsof unavailable"
  command -v zsh >/dev/null 2>&1 || skip "zsh unavailable"
  local snippet dir pid out_bash out_zsh
  snippet="$(wt_load_detect_helpers)"
  dir="${BATS_TEST_TMPDIR}/bothshells"
  mkdir -p "$dir"

  # 2 プロセス立てる。zsh の単語分割差が出ると片方しか（または 1 件も）検出されない
  ( cd "$dir" && wt_close_inherited_fds && exec sleep 30 ) &
  pid=$!
  wt_track_pid "$pid"
  ( cd "$dir" && wt_close_inherited_fds && exec sleep 30 ) &
  pid2=$!
  wt_track_pid "$pid2"
  sleep 1

  out_bash=$(bash -c ". '$snippet'; detect_active_procs_under '$dir'")
  out_zsh=$(zsh -c ". '$snippet'; detect_active_procs_under '$dir'")
  # 自分が立てた 2 つだけを止める（`pkill -f "sleep 30"` はホスト上の他プロセスまで巻き込む）
  kill "$pid" "$pid2" 2>/dev/null || true

  [ "$out_bash" = "$out_zsh" ]
  # 2 件とも拾えていること（zsh で 1 件に潰れていない）
  [ "$(printf '%s' "$out_bash" | grep -c '(sleep)')" -eq 1 ]
  [[ "$out_bash" == *","* ]] || return 1
}

@test "detect_recent_session_log: finds a jsonl updated within 24h under either slug form" {
  local snippet dir fake_home slug out
  snippet="$(wt_load_detect_helpers)"
  dir="${BATS_TEST_TMPDIR}/repo.d/wt"
  mkdir -p "$dir"
  fake_home="${BATS_TEST_TMPDIR}/home"

  # `.` も `-` に置き換える形と、`.` を残す形のどちらの置き場でも見つかる
  for slug in "$(printf '%s' "$dir" | sed 's/[/ .]/-/g')" "$(printf '%s' "$dir" | sed 's/[/ ]/-/g')"; do
    rm -rf "${BATS_TEST_TMPDIR:?}/home"
    mkdir -p "$fake_home/.claude/projects/$slug"
    echo '{}' >"$fake_home/.claude/projects/$slug/session.jsonl"
    out=$(HOME="$fake_home" bash -c ". '$snippet'; detect_recent_session_log '$dir'")
    [[ "$out" == *"session.jsonl"* ]] || return 1
  done
}

@test "detect_recent_session_log: ignores logs older than 24h" {
  local snippet dir fake_home slug out
  snippet="$(wt_load_detect_helpers)"
  dir="${BATS_TEST_TMPDIR}/stale.d/wt"
  mkdir -p "$dir"
  fake_home="${BATS_TEST_TMPDIR}/home2"

  slug=$(printf '%s' "$dir" | sed 's/[/ ]/-/g' | sed 's/\./-/g')
  mkdir -p "$fake_home/.claude/projects/$slug"
  echo '{}' >"$fake_home/.claude/projects/$slug/old.jsonl"
  touch -t 202001010000 "$fake_home/.claude/projects/$slug/old.jsonl"

  out=$(HOME="$fake_home" bash -c ". '$snippet'; detect_recent_session_log '$dir'")
  [ -z "$out" ]
}

@test "detect_recent_session_log: reports nothing when no projects dir exists" {
  local snippet dir out
  snippet="$(wt_load_detect_helpers)"
  dir="${BATS_TEST_TMPDIR}/nolog"
  mkdir -p "$dir"

  out=$(HOME="${BATS_TEST_TMPDIR}/empty-home" bash -c ". '$snippet'; detect_recent_session_log '$dir'")
  [ -z "$out" ]
}

# Claude Code は slug を作るとき `_` も `-` に置き換える（#1835）。
# $1: detect に渡すパス / $2: ログの置き場の slug の元にするパス
wt_assert_underscore_slug_detected() {
  local target="$1" base="$2" snippet fake_home slug sh out
  snippet="$(wt_load_detect_helpers)"
  fake_home="${BATS_TEST_TMPDIR}/home-underscore"
  slug=$(printf '%s' "$base" | sed 's/[/ ._]/-/g')
  mkdir -p "$fake_home/.claude/projects/$slug"
  echo '{}' >"$fake_home/.claude/projects/$slug/underscore.jsonl"

  for sh in bash zsh; do
    command -v "$sh" >/dev/null 2>&1 || continue
    out=$(HOME="$fake_home" "$sh" -c ". '$snippet'; detect_recent_session_log '$target'") || return 1
    [[ "$out" == *"underscore.jsonl"* ]] || { echo "$sh: not detected: [$out]"; return 1; }
  done
}

@test "detect_recent_session_log: finds the log of a physical path containing _ under bash and zsh" {
  mkdir -p "${BATS_TEST_TMPDIR}/00_IndieDev/repo/.claude/worktrees/issue-123"
  local dir
  dir="$(cd "${BATS_TEST_TMPDIR}/00_IndieDev/repo/.claude/worktrees/issue-123" && pwd -P)"
  wt_assert_underscore_slug_detected "$dir" "$dir"
}

@test "detect_recent_session_log: finds the log of a logical (symlinked) path containing _ under bash and zsh" {
  mkdir -p "${BATS_TEST_TMPDIR}/physical/wt"
  ln -s "${BATS_TEST_TMPDIR}/physical" "${BATS_TEST_TMPDIR}/link_name"
  local link="${BATS_TEST_TMPDIR}/link_name/wt"
  wt_assert_underscore_slug_detected "$link" "$link"
}

@test "detect_active_procs_under: an unresolvable path is an active signal, not an idle one" {
  local snippet out
  snippet="$(wt_load_detect_helpers)"
  out=$(bash -c ". '$snippet'; abs_path() { return 1; }; lsof() { :; }; detect_active_procs_under /x")
  [ -n "$out" ]
  # 対照: 解決できて配下に何も居なければ空
  out=$(bash -c ". '$snippet'; lsof() { :; }; detect_active_procs_under '$BATS_TEST_TMPDIR'")
  [ -z "$out" ]
}

@test "detect_active_procs_under: the diagnosis leaves the process it finds running" {
  local snippet dir pid out
  snippet="$(wt_load_detect_helpers)"
  dir="${BATS_TEST_TMPDIR}/diagnose"
  mkdir -p "$dir"
  ( cd "$dir" && wt_close_inherited_fds && exec sleep 30 ) &
  pid=$!
  wt_track_pid "$pid"
  out=$(bash -c ". '$snippet'
    lsof() { printf 'COMMAND PID\nnode $pid\n'; }
    ps() { case \"\$2\" in comm=) echo node ;; *) return 1 ;; esac; }
    detect_active_procs_under '$dir'")
  [ "$out" = "$pid(node)" ]
  sleep 1
  kill -0 "$pid"
}

# ログの置き場があるのに読めないときは「ログなし」に数えない（#2318）。
# $1: 権限を変える場所（slug = ログの置き場 / projects = ~/.claude/projects / claude = ~/.claude）
# $2: mode
wt_assert_unreadable_log_dir_is_active() {
  local where="$1" mode="$2" snippet dir fake_home slug locked sh out failed=0
  [ "$(id -u)" -ne 0 ] || skip "root は権限に関係なく読めるため"
  snippet="$(wt_load_detect_helpers)"
  dir="${BATS_TEST_TMPDIR}/unreadable-wt"
  mkdir -p "$dir"
  fake_home="${BATS_TEST_TMPDIR}/home-$where-$mode"
  slug=$(printf '%s' "$dir" | sed 's/[/ ._]/-/g')
  mkdir -p "$fake_home/.claude/projects/$slug"
  echo '{}' >"$fake_home/.claude/projects/$slug/session.jsonl"
  case "$where" in
    slug) locked="$fake_home/.claude/projects/$slug" ;;
    projects) locked="$fake_home/.claude/projects" ;;
    claude) locked="$fake_home/.claude" ;;
  esac

  chmod "$mode" "$locked"
  for sh in bash zsh; do
    command -v "$sh" >/dev/null 2>&1 || continue
    out=$(HOME="$fake_home" "$sh" -c ". '$snippet'; detect_recent_session_log '$dir'") || failed=1
    [[ "$out" == *"検査不能"* ]] || { echo "$sh $where $mode: [$out]"; failed=1; }
  done
  # 一時フォルダを消せるように、判定の前に権限を戻す
  chmod 700 "$locked"
  [ "$failed" -eq 0 ]
}

@test "detect_recent_session_log: an unreadable log dir (000) counts as uninspectable" {
  wt_assert_unreadable_log_dir_is_active slug 000
}

@test "detect_recent_session_log: a log dir without read permission (300) counts as uninspectable" {
  wt_assert_unreadable_log_dir_is_active slug 300
}

@test "detect_recent_session_log: a log dir without search permission (600) counts as uninspectable" {
  wt_assert_unreadable_log_dir_is_active slug 600
}

@test "detect_recent_session_log: an unreadable projects dir (000) counts as uninspectable" {
  wt_assert_unreadable_log_dir_is_active projects 000
}

@test "detect_recent_session_log: a projects dir without search permission (600) counts as uninspectable" {
  wt_assert_unreadable_log_dir_is_active projects 600
}

@test "detect_recent_session_log: an unsearchable ~/.claude counts as uninspectable" {
  wt_assert_unreadable_log_dir_is_active claude 000
}

@test "detect_recent_session_log: reports nothing when the log dir for the worktree does not exist" {
  local snippet dir fake_home sh out
  snippet="$(wt_load_detect_helpers)"
  dir="${BATS_TEST_TMPDIR}/noslot"
  mkdir -p "$dir"
  fake_home="${BATS_TEST_TMPDIR}/home-noslot"
  mkdir -p "$fake_home/.claude/projects"

  for sh in bash zsh; do
    command -v "$sh" >/dev/null 2>&1 || continue
    out=$(HOME="$fake_home" "$sh" -c ". '$snippet'; detect_recent_session_log '$dir'")
    [ -z "$out" ] || { echo "$sh: [$out]"; return 1; }
  done
}

@test "detect_recent_session_log: a symlinked projects dir whose target cannot be searched counts as uninspectable" {
  [ "$(id -u)" -ne 0 ] || skip "root は権限に関係なく読めるため"
  local snippet dir fake_home slug sh out failed=0
  snippet="$(wt_load_detect_helpers)"
  dir="${BATS_TEST_TMPDIR}/linked-wt"
  mkdir -p "$dir"
  fake_home="${BATS_TEST_TMPDIR}/home-linked"
  slug=$(printf '%s' "$dir" | sed 's/[/ ._]/-/g')
  mkdir -p "$fake_home/.claude" "${BATS_TEST_TMPDIR}/store/projects/$slug"
  echo '{}' >"${BATS_TEST_TMPDIR}/store/projects/$slug/session.jsonl"
  ln -s "${BATS_TEST_TMPDIR}/store/projects" "$fake_home/.claude/projects"

  chmod 600 "${BATS_TEST_TMPDIR}/store"
  for sh in bash zsh; do
    command -v "$sh" >/dev/null 2>&1 || continue
    out=$(HOME="$fake_home" "$sh" -c ". '$snippet'; detect_recent_session_log '$dir'") || failed=1
    [[ "$out" == *"検査不能"* ]] || { echo "$sh: [$out]"; failed=1; }
  done
  chmod 700 "${BATS_TEST_TMPDIR}/store"
  [ "$failed" -eq 0 ]
}

#!/usr/bin/env bats
# epic-launch-tmux.sh（tmux の起動部品）の各サブコマンドの stdout・exit code・呼び出しを、
# tmux / git / orca / sleep を PATH 上のスタブにして確かめる。
#
# スタブは自分の名前と引数（printf '%q'）を共通のログ（${STUB_LOG}）に 1 行ずつ追記する。
# 返り値は $STUB_CFG の設定ファイルで切り替える:
#   tmux: new_window_out（既定 %5）/ new_window_exit / send_exit / screen（capture-pane の出力。既定は入力待ちの表示）
#         / pane_cmd（display-message の出力。既定 node）/ panes（list-panes の出力。1 行 <ペイン ID>TAB<パス>TAB<コマンド>）
#         / list_exit / kill_stuck（あれば kill-pane が panes を減らさない）/ kill_exit
#         / deliver_after（この回数目の C-m で log_line を log_path に書く）/ rows_left（入力欄の残りの行数。C-u の回数だけ減る）/ shift（あれば 2 回に 1 回、画面が 1 行ずれて状態行が増える）/ tick（あれば capture-pane のたびに変わる履歴の行を先頭に足す）/ screen_cleared（C-u のあとの capture-pane の出力）
#   git : common_<パスの / を _ にしたもの>（rev-parse --git-common-dir の出力。既定は <パス>/.git）/ common_exit
#         / show_ref_exit（既定 1 = ブランチ無し）/ wtadd_exit / wtrm_exit
#   orca: 呼ばれたら失敗する（tmux の部品は orca を呼ばない）
# ヘルパーを通さない直接呼び出しには、setup がテスト自身の PATH の先頭に置く git / tmux / orca の守りのスタブ（exit 99）が当たる。
# 会話ログは $CLAUDE_PROJECTS_DIR の下に置く。スクリプトは PATH="<スタブ置き場>:/usr/bin:/bin" で走らせる（jq は実物）。
#
# spec: dev-workflow-epic-state（tmux の部品は子を独立した Claude Code のセッションとして tmux のウィンドウに起動する）

setup() {
  PLUGIN_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  SCRIPT="${PLUGIN_DIR}/scripts/epic-launch-tmux.sh"
  STUB_BIN="${BATS_TEST_TMPDIR}/bin"
  export STUB_CFG="${BATS_TEST_TMPDIR}/cfg"
  export STUB_LOG="${BATS_TEST_TMPDIR}/calls.log"
  export CLAUDE_PROJECTS_DIR="${BATS_TEST_TMPDIR}/projects"
  mkdir -p "$STUB_BIN" "$STUB_CFG" "$CLAUDE_PROJECTS_DIR"
  : > "$STUB_LOG"
  export TMUX=/tmp/tmux-stub,1,0
  export EPIC_DISPATCH_READY_TIMEOUT_MS=3000 EPIC_DISPATCH_SUBMIT_WAIT=2 EPIC_DISPATCH_REAP_CLOSE_RETRY_WAIT=1
  WT="${BATS_TEST_TMPDIR}/repo/.claude/worktrees/issue-5"
  mkdir -p "$WT"
  make_stub tmux; make_stub git; make_stub orca; make_stub sleep
  # tm / tm_no_tmux は PATH を作り直すのでこの守りは見えない。通さずに $SCRIPT を直接呼んだテストを、実物に届かせない
  GUARD_BIN="${BATS_TEST_TMPDIR}/guard-bin"
  mkdir -p "$GUARD_BIN"
  guard_stub orca; guard_stub git; guard_stub tmux
  export PATH="$GUARD_BIN:$PATH"
}

# 呼ばれたら必ず失敗（exit 99）し、呼び出しを ${STUB_LOG} に残すスタブを $GUARD_BIN に置く
guard_stub() {
  local name="$1"
  {
    echo '#!/bin/bash'
    echo "{ printf '%s' '$name'; printf ' %q' \"\$@\"; echo; } >> \"\$STUB_LOG\""
    echo "echo \"$name: guard stub (unstubbed call)\" >&2"
    echo 'exit 99'
  } > "$GUARD_BIN/$name"
  chmod +x "$GUARD_BIN/$name"
}

make_stub() {
  local name="$1" body
  case "$name" in
    tmux) body='
case "$1" in
  new-window)
    cat "$STUB_CFG/new_window_out" 2>/dev/null || echo %5
    exit "$(cat "$STUB_CFG/new_window_exit" 2>/dev/null || echo 0)" ;;
  send-keys)
    case "${*: -1}" in
      C-u) touch "$STUB_CFG/cleared"
           if [ -e "$STUB_CFG/rows_left" ]; then
             r=$(( $(cat "$STUB_CFG/rows_left") - ${5:-1} )); [ "$r" -gt 0 ] || r=0; echo "$r" > "$STUB_CFG/rows_left"
             if [ "$r" -gt 0 ]; then
               printf "%s\n" "─── ↑ $r more ───" "  行 $r" "────────" "  ⏸ manual mode on" > "$STUB_CFG/screen_cleared"
             else
               printf "%s\n" "────────" "❯ " "────────" "  ⏸ manual mode on" > "$STUB_CFG/screen_cleared"
             fi
           fi ;;
      C-m) if [ -e "$STUB_CFG/deliver_after" ]; then
             e="$(cat "$STUB_CFG/enters" 2>/dev/null || echo 0)"; e=$((e + 1)); echo "$e" > "$STUB_CFG/enters"
             [ "$e" -ne "$(cat "$STUB_CFG/deliver_after")" ] || cat "$STUB_CFG/log_line" > "$(cat "$STUB_CFG/log_path")"
           fi ;;
    esac
    if [ -e "$STUB_CFG/stuck_codex_input" ]; then
      case "${4-}" in
        -l) if [ "${6-}" != cdx ]; then
              printf "%s" "$6" > "$STUB_CFG/pending"
              if [ "${CODEX_PROCESS_CASE:-}" = changed ]; then touch "$STUB_CFG/identity-changed"; fi
            fi ;;
        C-m) if [ -e "$STUB_CFG/pending" ]; then
               if [ -e "$STUB_CFG/first_enter" ]; then
                 bash "$STUB_CFG/codex-input" "$(cat "$STUB_CFG/pending")"
               else
                 touch "$STUB_CFG/first_enter"
               fi
             fi ;;
      esac
    fi
    if [ "${4-}" = "-l" ] && [ -e "$STUB_CFG/record_codex_input" ] && [ "${6-}" != cdx ]; then
      bash "$STUB_CFG/codex-input" "${CODEX_RECORDED_INPUT:-$6}"
      if [ "${CODEX_PROCESS_CASE:-}" = changed ]; then touch "$STUB_CFG/identity-changed"; fi
    fi
    exit "$(cat "$STUB_CFG/send_exit" 2>/dev/null || echo 0)" ;;
  capture-pane)
    [ ! -e "$STUB_CFG/capture_exit" ] || exit "$(cat "$STUB_CFG/capture_exit")"
    n="$(cat "$STUB_CFG/captures" 2>/dev/null || echo 0)"; n=$((n + 1)); echo "$n" > "$STUB_CFG/captures"
    [ ! -e "$STUB_CFG/tick" ] || echo "● 履歴の行 $n"
    if [ -e "$STUB_CFG/shift" ] && [ $((n % 2)) -eq 0 ]; then sed 1d "$STUB_CFG/screen2"; echo "  1 shell"; exit 0; fi
    if [ -e "$STUB_CFG/cleared" ] && [ -e "$STUB_CFG/screen_cleared" ]; then cat "$STUB_CFG/screen_cleared"
    elif [ -e "$STUB_CFG/first_enter" ]; then
      if [ -e "$STUB_CFG/delay_retained" ]; then mv "$STUB_CFG/delay_retained" "$STUB_CFG/delayed"; cat "$STUB_CFG/screen";
      else cat "$STUB_CFG/screen2"; fi
    elif [ -e "$STUB_CFG/switch_at" ] && [ "$n" -ge "$(cat "$STUB_CFG/switch_at")" ]; then cat "$STUB_CFG/screen2"
    elif [ -e "$STUB_CFG/screen" ]; then cat "$STUB_CFG/screen"; else echo "  ? for shortcuts"; fi ;;
  display-message)
    if [[ "${*: -1}" == *pane_pid* ]]; then
      case "${CODEX_PROCESS_CASE:-}" in
        unknown) exit 1 ;;
        changed) if [ -e "$STUB_CFG/identity-changed" ]; then echo "4600 /dev/ttys002"; exit 0; fi ;;
      esac
      echo "4000 /dev/ttys001"
    else
      cat "$STUB_CFG/pane_cmd" 2>/dev/null || echo node
    fi ;;
  list-panes)
    cat "$STUB_CFG/panes" 2>/dev/null
    exit "$(cat "$STUB_CFG/list_exit" 2>/dev/null || echo 0)" ;;
  kill-pane)
    if [ ! -e "$STUB_CFG/kill_stuck" ] && [ -e "$STUB_CFG/panes" ]; then
      grep -v "^$3" "$STUB_CFG/panes" > "$STUB_CFG/panes.tmp"; mv "$STUB_CFG/panes.tmp" "$STUB_CFG/panes"
    fi
    exit "$(cat "$STUB_CFG/kill_exit" 2>/dev/null || echo 0)" ;;
esac
exit 0' ;;
    git) body='
[ "$1" = "-C" ] || exit 0
cpath="$2"; shift 2
case "$1 ${2-}" in
  "rev-parse --path-format=absolute")
    [ -e "$STUB_CFG/common_exit" ] && exit "$(cat "$STUB_CFG/common_exit")"
    f="$STUB_CFG/common_$(printf "%s" "$cpath" | tr / _)"
    if [ -e "$f" ]; then cat "$f"; else echo "$cpath/.git"; fi ;;
  "show-ref --verify") exit "$(cat "$STUB_CFG/show_ref_exit" 2>/dev/null || echo 1)" ;;
  "worktree add") exit "$(cat "$STUB_CFG/wtadd_exit" 2>/dev/null || echo 0)" ;;
  "worktree remove") exit "$(cat "$STUB_CFG/wtrm_exit" 2>/dev/null || echo 0)" ;;
esac
exit 0' ;;
    orca) body='exit 99' ;;
    sleep) body='exit 0' ;;
  esac
  {
    echo '#!/bin/bash'
    echo "{ printf '%s' '$name'; printf ' %q' \"\$@\"; echo; } >> \"\$STUB_LOG\""
    echo "$body"
  } > "$STUB_BIN/$name"
  chmod +x "$STUB_BIN/$name"
}

# stdout だけを $output に取る（stderr は別ファイル）
tm() { PATH="$STUB_BIN:/usr/bin:/bin" bash "$SCRIPT" "$@" 2>"$BATS_TEST_TMPDIR/stderr"; }

# tmux の無い PATH（スタブ置き場だけ）で、bash を絶対パスで呼ぶ。stderr は tm と同じく別ファイルに分ける
tm_no_tmux() { PATH="$STUB_BIN" "$BASH" "$SCRIPT" "$@" 2>"$BATS_TEST_TMPDIR/stderr"; }

calls() { LC_ALL=C grep -c -- "$1" "$STUB_LOG" || true; }

# 子のワークツリーの会話ログに user の行を 1 つ置く（<timestamp> <本文>）
put_log() {
  local key d
  key="$(printf '%s' "$WT" | sed 's/[^A-Za-z0-9]/-/g')"
  d="$CLAUDE_PROJECTS_DIR/$key"
  mkdir -p "$d"
  # 本文は標準入力で渡す（Linux は引数 1 つが 128KB までなので、長い本文を --arg で渡すと jq を起動できない）
  printf '%s' "$2" | jq -Rsc --arg t "$1" '{type: "user", timestamp: $t, message: {role: "user", content: .}}' >> "$d/s.jsonl"
}

# 子のワークツリーのペインを置く（<ペイン ID> <コマンド>）
put_pane() { printf '%s\t%s\t%s\n' "$1" "${3-$WT}" "$2" >> "$STUB_CFG/panes"; }

@test "a direct call that bypasses tm() reaches only the guard stubs, never the real git tmux orca" {
  # 先に解決先を確かめる（守りが外れていたら、実物を 1 つも呼ばずにここで落ちる）
  local name
  for name in git tmux orca; do
    [ "$(command -v "$name")" = "${BATS_TEST_TMPDIR}/guard-bin/$name" ]
  done
  run bash "$SCRIPT" create "${BATS_TEST_TMPDIR}/no-clone" '' 5 main /work/parent
  [ "$status" -ne 0 ]
  [ "$(calls '^git ')" -ge 1 ]
  for name in git tmux orca; do
    run bash -c '"$1" --guard-probe' _ "$name"
    [ "$status" -eq 99 ]
    [ "$output" = "$name: guard stub (unstubbed call)" ]
    [ "$(calls "^$name --guard-probe\$")" -eq 1 ]
  done
}

@test "unknown subcommand prints usage to stderr and exits 2" {
  run tm nosuch
  [ "$status" -eq 2 ]
  [ -z "$output" ]
  grep -q usage "$BATS_TEST_TMPDIR/stderr"
}

@test "wrong argument count exits 2" {
  run tm create a b c
  [ "$status" -eq 2 ]
  run tm available extra
  [ "$status" -eq 2 ]
}

@test "available: exits 0 inside tmux and 1 with the reason when TMUX is empty" {
  run tm available
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  TMUX="" run tm available
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  grep -q 'tmux is not available (run inside a tmux session)' "$BATS_TEST_TMPDIR/stderr"
}

@test "available: exits 1 when tmux is not on PATH" {
  # tmux が /usr/bin にある機械（CI の Ubuntu）でも本物が見つからないよう、PATH はスタブ置き場だけにする（bash は絶対パスで呼ぶ）
  rm "$STUB_BIN/tmux"
  run tm_no_tmux available
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  grep -q 'tmux is not available' "$BATS_TEST_TMPDIR/stderr"
}

@test "here: prints the empty-id line inside tmux and exits 1 outside" {
  run tm here
  [ "$status" -eq 0 ]
  [ "$output" = '{"repo_id":"","worktree_id":""}' ]
  TMUX="" run tm here
  [ "$status" -eq 1 ]
}

@test "prepare list repos mirror print nothing and exit 0; unregistered prints ok" {
  run tm prepare /work/parent 1122
  [ "$status" -eq 0 ]; [ -z "$output" ]
  run tm list
  [ "$status" -eq 0 ]; [ -z "$output" ]
  run tm repos
  [ "$status" -eq 0 ]; [ -z "$output" ]
  run tm mirror current done /rec.json
  [ "$status" -eq 0 ]; [ -z "$output" ]
  run tm unregistered /other/clone
  [ "$status" -eq 0 ]; [ "$output" = ok ]
}

@test "create: empty clone builds in the repository of the parent worktree and prints path and branch" {
  echo /repo/.git > "$STUB_CFG/common__work_parent"
  run tm create '' '' 5 main /work/parent
  [ "$status" -eq 0 ]
  [ "$(printf '%s' "$output" | jq -r .path)" = /repo/.claude/worktrees/issue-5 ]
  [ "$(printf '%s' "$output" | jq -r .branch)" = worktree-issue-5 ]
  [ "$(calls "^git -C /repo worktree add -b worktree-issue-5 /repo/.claude/worktrees/issue-5 origin/main")" -eq 1 ]
}

@test "create: another repository child is built from clone with an empty repo_id and never in the parent repository" {
  run tm create /other/clone '' 5 main /work/parent
  [ "$status" -eq 0 ]
  [ "$(printf '%s' "$output" | jq -r .path)" = /other/clone/.claude/worktrees/issue-5 ]
  [ "$(calls '^git -C /other/clone worktree add -b worktree-issue-5 /other/clone/.claude/worktrees/issue-5 origin/main')" -eq 1 ]
  [ "$(calls '/work/parent worktree add')" -eq 0 ]
}

@test "create: an existing branch of the same name is not overwritten (exit 1)" {
  echo 0 > "$STUB_CFG/show_ref_exit"
  run tm create /other/clone '' 5 main /work/parent
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  [ "$(calls 'worktree add')" -eq 0 ]
}

@test "create: an existing worktree path of the same name is not overwritten (exit 1)" {
  d="$BATS_TEST_TMPDIR/clone"
  mkdir -p "$d/.claude/worktrees/issue-5"
  run tm create "$d" '' 5 main /work/parent
  [ "$status" -eq 1 ]
  [ "$(calls 'worktree add')" -eq 0 ]
}

@test "create: git worktree add failure exits 1" {
  echo 1 > "$STUB_CFG/wtadd_exit"
  run tm create /other/clone '' 5 main /work/parent
  [ "$status" -eq 1 ]
  [ -z "$output" ]
}

@test "start: opens a shell without a command, types with send-keys -l, and prints started when the log shows the prompt" {
  put_log 2999-01-01T00:00:00.000Z '/develop #5 の指示'
  run tm start "$WT" 'cld --model opus' '/develop #5 の指示' 5
  [ "$status" -eq 0 ]
  [ "$output" = 'started %5' ]
  [ "$(grep -F 'tmux new-window' "$STUB_LOG")" = "tmux new-window -d -P -F \\#\\{pane_id\\} -c $WT" ]
  [ "$(calls 'tmux send-keys -t %5 -l -- cld\\ --model\\ opus')" -eq 1 ]
  [ "$(calls 'tmux send-keys -t %5 -l -- .*develop')" -eq 1 ]
  [ "$(calls 'tmux send-keys -t %5 C-m')" -eq 2 ]
  [ "$(calls '^orca')" -eq 0 ]
}

@test "start: with CLAUDE_PROJECTS_DIR unset the log is read from CLAUDE_CONFIG_DIR/projects" {
  unset CLAUDE_PROJECTS_DIR
  export CLAUDE_CONFIG_DIR="${BATS_TEST_TMPDIR}/cfgdir"
  export HOME="${BATS_TEST_TMPDIR}/home"
  mkdir -p "$HOME"
  CLAUDE_PROJECTS_DIR="${CLAUDE_CONFIG_DIR}/projects" put_log 2999-01-01T00:00:00.000Z '/develop #5 の指示'
  run tm start "$WT" 'cld --model opus' '/develop #5 の指示' 5
  [ "$status" -eq 0 ]
  [ "$output" = 'started %5' ]
}

# 入力欄に送った文が残っている画面（<最後の行の前に足す行>）
screen_with_input() {
  printf '%s\n' '────────' '❯ /develop #5 の指示' '────────' '  ⏸ plan mode on (shift+tab to cycle)' > "$STUB_CFG/screen"
  [ -z "${1-}" ] || printf '%s\n' "$1" >> "$STUB_CFG/screen"
}

# 実機（Claude Code 2.1.332・既定のモード）で、入力欄に文が残ったときの画面: 最下部に入力待ちの印（? for shortcuts・
# shift+tab to cycle）が出ない。tests の証拠は #1829 のコメントの capture-pane の抜粋
screen_default_mode_with_input() {
  printf '%s\n' '────────' '❯ /develop #5 の指示' '────────' '  .../issue-5 Opus oratta/issue-5' '  ⏸ manual mode on' > "$STUB_CFG/screen"
}

@test "start: only Enter is resent every 4 seconds while the prompt stays in the input line" {
  screen_with_input
  EPIC_DISPATCH_SUBMIT_WAIT=5 run tm start "$WT" 'cld' '/develop #5 の指示' 5
  [ "$status" -eq 1 ]
  [ "$output" = 'failed send %5' ]
  [ "$(calls 'tmux send-keys -t %5 C-m')" -eq 3 ]
  [ "$(calls 'tmux send-keys -t %5 -l -- .*develop')" -eq 1 ]
}

@test "start: Enter is resent on a default-mode screen with no ready mark when the prompt stays in the input line" {
  # 起動の入力待ちの確認（最初の screen）では印があり、文を打ったあとの画面（screen2）では印が消える
  printf '%s\n' '────────' '❯' '────────' '  ⏸ manual mode on' > "$STUB_CFG/screen"
  printf '%s\n' '────────' '❯ /develop #5 の指示' '────────' '  .../issue-5 Opus oratta/issue-5' > "$STUB_CFG/screen2"
  echo 3 > "$STUB_CFG/switch_at"
  EPIC_DISPATCH_SUBMIT_WAIT=5 run tm start "$WT" 'cld' '/develop #5 の指示' 5
  [ "$status" -eq 1 ]
  [ "$output" = 'failed send %5' ]
  [ "$(calls 'tmux send-keys -t %5 C-m')" -eq 3 ]
  [ "$(calls 'tmux send-keys -t %5 -l -- .*develop')" -eq 1 ]
}

@test "start: a manual-mode footer alone counts as the input prompt" {
  screen_default_mode_with_input
  EPIC_DISPATCH_SUBMIT_WAIT=5 run tm start "$WT" 'cld' '/develop #5 の指示' 5
  [ "$output" = 'failed send %5' ]
  [ "$(calls 'tmux send-keys -t %5 C-m')" -eq 3 ]
}

@test "start: the prompt text only in the history above the input frame is not resent" {
  printf '%s\n' '● /develop #5 の指示 を受け取りました' '────────' '❯' '────────' '  ⏸ manual mode on' > "$STUB_CFG/screen"
  EPIC_DISPATCH_SUBMIT_WAIT=5 run tm start "$WT" 'cld' '/develop #5 の指示' 5
  [ "$output" = 'failed send %5' ]
  [ "$(calls 'tmux send-keys -t %5 C-m')" -eq 2 ]
}

# 入力欄が空で、確認画面も出ていない画面
screen_empty_input() {
  printf '%s\n' '────────' '❯ ' '────────' '  ⏸ manual mode on' > "$STUB_CFG/${1-screen}"
}

# 依頼を打ったあとの画面で、ターンが動いている（入力欄は空）
screen_turn_running() {
  screen_empty_input
  printf '%s\n' '✻ Thinking…' '────────' '❯ ' '────────' '  ⏵⏵ auto mode on (shift+tab to cycle) · esc to interrupt' > "$STUB_CFG/screen2"
  echo 3 > "$STUB_CFG/switch_at"
}

@test "start: failed send keeps the pane when the screen shows a running turn" {
  screen_turn_running
  run tm start "$WT" 'cld' '/develop #5 の指示' 5
  [ "$status" -eq 1 ]
  [ "$output" = 'failed send %5' ]
  [ "$(calls 'tmux kill-pane')" -eq 0 ]
  grep -qF 'the pane and the worktree are still there' "$BATS_TEST_TMPDIR/stderr"
  c="$(err_line 'tmux capture-pane -p -t %5')"; r="$(err_line 'resend:')"
  [ "$c" -lt "$r" ]
}

@test "start: failed send with the prompt left in the input line closes the pane and says how to start again" {
  screen_default_mode_with_input
  run tm start "$WT" 'cld' '/develop #5 の指示' 5
  [ "$status" -eq 1 ]
  [ "$output" = 'failed send %5' ]
  [ "$(calls 'tmux kill-pane -t %5')" -eq 1 ]
  grep -qF 'was closed' "$BATS_TEST_TMPDIR/stderr"
  [ -z "$(err_line 'the pane and the worktree are still there')" ]
  c="$(err_line 'tmux list-panes -a')"
  r="$(grep -n '^resend: bash ' "$BATS_TEST_TMPDIR/stderr" | cut -d: -f1)"
  [ -n "$c" ]
  [ -n "$r" ]
  [ "$c" -lt "$r" ]
  grep -qF "deliver '$WT' 0" "$BATS_TEST_TMPDIR/stderr"
}

@test "start: words of the prompt itself are not read as an empty input line or a running turn" {
  screen_empty_input
  printf '%s\n' '────────' '❯ explain what esc to interrupt means next to ❯' '────────' '  ⏸ manual mode on' > "$STUB_CFG/screen2"
  echo 3 > "$STUB_CFG/switch_at"
  run tm start "$WT" 'cld' 'explain what esc to interrupt means next to ❯' 5
  [ "$output" = 'failed send %5' ]
  [ "$(calls 'tmux kill-pane -t %5')" -eq 1 ]
}

@test "start: a tall prompt whose end has a no-break space and a full-width space is still recognized" {
  screen_empty_input
  printf '%s\n' '  失敗したら finish 11 failed 理由 を呼ぶ。' $'  最後の\xc2\xa0文　は ここで終わる' '────────' '  ⏸ manual mode on' > "$STUB_CFG/screen2"
  echo 3 > "$STUB_CFG/switch_at"
  local text; text="$LONG_PROMPT"$'最後の\xc2\xa0文　は ここで終わる'
  deliver_after 3 "$text"
  EPIC_DISPATCH_SUBMIT_WAIT=12 run tm start "$WT" 'cld' "$text" 5
  [ "$output" = 'started %5' ]
}

@test "start: failed send closes the pane when the input line looks empty but no turn is running" {
  screen_empty_input
  run tm start "$WT" 'cld' '/develop #5 の指示' 5
  [ "$output" = 'failed send %5' ]
  [ "$(calls 'tmux kill-pane -t %5')" -eq 1 ]
}

@test "start: failed send closes the pane when a dialog hides the input line" {
  screen_with_input
  { cat "$STUB_CFG/screen"; printf '%s\n' '  Do you want to proceed?' '  ❯ 1. Yes' '  Esc to cancel'; } > "$STUB_CFG/screen2"
  echo 3 > "$STUB_CFG/switch_at"
  run tm start "$WT" 'cld' '/develop #5 の指示' 5
  [ "$output" = 'failed send %5' ]
  [ "$(calls 'tmux kill-pane -t %5')" -eq 1 ]
  [ "$(calls 'C-u')" -eq 0 ]
}

@test "start: when the pane cannot be closed the message says it remains with the prompt" {
  screen_default_mode_with_input
  echo 1 > "$STUB_CFG/kill_exit"
  run tm start "$WT" 'cld' '/develop #5 の指示' 5
  [ "$output" = 'failed send %5' ]
  grep -qF 'could not close pane %5' "$BATS_TEST_TMPDIR/stderr"
  [ -z "$(err_line 'was closed')" ]
}

# 画面の高さを超える依頼（24 行のペイン）。先頭は画面に出ず、末尾だけが下の罫線のすぐ上に見える。
# 実機の見え方は 2 通り: 上の罫線が画面の外に出る（2.1.354。#2099）/「─── ↑ N more ───」になる（2.1.356）
LONG_PROMPT="reduce-issues を読んで実行する。$(for i in $(seq 1 25); do printf '手順%sでは記録を確かめ check と finish を使う。' "$i"; done)失敗したら finish 11 failed 理由 を呼ぶ。"
screen_long_input() {
  screen_empty_input
  {
    [ -z "${1-}" ] || printf '%s\n' '● 前の出力' "$1"
    for i in $(seq 7 25); do printf '  手順%sでは記録を確かめ check\n  と finish を使う。\n' "$i"; done | tail -n 20
    printf '%s\n' '  失敗したら finish 11 failed' '  理由 を呼ぶ。' '────────' '  ⏵⏵ auto mode on (shift+tab to cycle)'
  } > "$STUB_CFG/screen2"
  echo 3 > "$STUB_CFG/switch_at"
}

# n 回目の C-m（1 回目は起動コマンド）で、依頼が会話ログに現れる
deliver_after() {
  local d; d="$CLAUDE_PROJECTS_DIR/$(printf '%s' "$WT" | sed 's/[^A-Za-z0-9]/-/g')"
  mkdir -p "$d"
  echo "$1" > "$STUB_CFG/deliver_after"; echo "$d/s.jsonl" > "$STUB_CFG/log_path"
  jq -cn --arg c "$2" '{type: "user", timestamp: "2999-01-01T00:00:00.000Z", message: {content: $c}}' > "$STUB_CFG/log_line"
}

@test "start: a prompt taller than the screen gets Enter again until it arrives (top border off the screen)" {
  screen_long_input
  deliver_after 4 "$LONG_PROMPT"
  EPIC_DISPATCH_SUBMIT_WAIT=12 run tm start "$WT" 'cld' "$LONG_PROMPT" 5
  [ "$status" -eq 0 ]
  [ "$output" = 'started %5' ]
  [ "$(calls 'tmux send-keys -t %5 C-m')" -eq 4 ]
  [ "$(calls 'tmux send-keys -t %5 -l -- ')" -eq 2 ]
  [ "$(calls 'tmux kill-pane')" -eq 0 ]
}

@test "start: a prompt taller than the screen gets Enter again until it arrives (top border shows N more)" {
  screen_long_input '─── ↑ 44 more ──────'
  deliver_after 4 "$LONG_PROMPT"
  EPIC_DISPATCH_SUBMIT_WAIT=12 run tm start "$WT" 'cld' "$LONG_PROMPT" 5
  [ "$status" -eq 0 ]
  [ "$output" = 'started %5' ]
  [ "$(calls 'tmux send-keys -t %5 C-m')" -eq 4 ]
}

@test "start: Enter is still added when the prompt shows up only after the first check (Claude Code was stalled)" {
  screen_long_input
  echo 4 > "$STUB_CFG/switch_at"   # 1 回目の確認（3 回目の capture-pane）では、打つ前の空の入力欄のまま
  deliver_after 3 "$LONG_PROMPT"
  EPIC_DISPATCH_SUBMIT_WAIT=12 run tm start "$WT" 'cld' "$LONG_PROMPT" 5
  [ "$status" -eq 0 ]
  [ "$output" = 'started %5' ]
  [ "$(calls 'tmux send-keys -t %5 C-m')" -eq 3 ]
}

@test "start: a tall prompt that never arrives closes the pane" {
  screen_long_input
  run tm start "$WT" 'cld' "$LONG_PROMPT" 5
  [ "$status" -eq 1 ]
  [ "$output" = 'failed send %5' ]
  [ "$(calls 'tmux kill-pane -t %5')" -eq 1 ]
}

@test "start: the end of the prompt only in the history above an empty input line is not resent" {
  screen_long_input
  printf '%s\n' '  失敗したら finish 11 failed 理由 を呼ぶ。' '────────' '❯ ' '────────' '  ⏸ manual mode on' > "$STUB_CFG/screen2"
  EPIC_DISPATCH_SUBMIT_WAIT=5 run tm start "$WT" 'cld' "$LONG_PROMPT" 5
  [ "$output" = 'failed send %5' ]
  [ "$(calls 'tmux send-keys -t %5 C-m')" -eq 2 ]
}

@test "start: conversation logs untouched for over an hour are not read" {
  put_log 2999-01-01T00:00:00.000Z '/develop #5 の指示'
  touch -t 202001010000 "$CLAUDE_PROJECTS_DIR"/*/s.jsonl
  screen_empty_input
  run tm start "$WT" 'cld' '/develop #5 の指示' 5
  [ "$output" = 'failed send %5' ]
}

@test "deliver: failed send empties the input line with C-u and keeps the pane" {
  put_pane %8 node
  screen_default_mode_with_input
  screen_empty_input screen_cleared
  run tm deliver "$WT" 0 '/develop #5 の指示' 'cld' '/develop #5'
  [ "$status" -eq 1 ]
  [ "$output" = 'failed send' ]
  [ "$(calls 'tmux send-keys -t %8 .*C-u')" -eq 1 ]
  [ "$(calls 'C-c')" -eq 0 ]
  [ "$(calls 'Escape')" -eq 0 ]
  [ "$(calls 'tmux kill-pane')" -eq 0 ]
  grep -qF 'the pane and the worktree are still there' "$BATS_TEST_TMPDIR/stderr"
}

@test "deliver: a draft with the same beginning is not erased when nothing was typed" {
  put_pane %8 node
  # 候補を選んだ直後（2 回目の capture-pane）に、別の下書きと作業中の印が現れ、文を打つ前にやめる
  screen_empty_input
  printf '%s\n' '────────' '❯ /develop #5 の指示' '────────' '  ⏸ manual mode on · esc to interrupt' > "$STUB_CFG/screen2"
  echo 2 > "$STUB_CFG/switch_at"
  run tm deliver "$WT" 0 '/develop #5 の指示' 'cld' '/develop #5'
  [ "$output" = 'failed send' ]
  [ "$(calls 'tmux send-keys -t %8 -l')" -eq 0 ]
  [ "$(calls 'C-u')" -eq 0 ]
  [ -n "$(err_line 'nothing was typed into pane %8')" ]
}

@test "deliver: an input line of more than 500 rows is emptied to the end" {
  put_pane %8 node
  local text; text="$(for i in $(seq 1 620); do echo "行 $i"; done)"
  screen_empty_input
  printf '%s\n' '─── ↑ 614 more ───' $'  行 615\n  行 616\n  行 617\n  行 618\n  行 619\n  行 620' '────────' '  ⏸ manual mode on' > "$STUB_CFG/screen2"
  echo 3 > "$STUB_CFG/switch_at"
  echo 620 > "$STUB_CFG/rows_left"
  run tm deliver "$WT" 0 "$text" 'cld' '/develop #5'
  [ "$output" = 'failed send' ]
  [ "$(cat "$STUB_CFG/rows_left")" -eq 0 ]
  [ -z "$(err_line 'could not empty')" ]
}

@test "deliver: emptying the input line stops when the screen no longer changes" {
  put_pane %8 node
  screen_default_mode_with_input
  run tm deliver "$WT" 0 '/develop #5 の指示' 'cld' '/develop #5'
  [ "$output" = 'failed send' ]
  [ "$(calls 'C-u')" -le 6 ]
  [ -n "$(err_line 'could not empty')" ]
}

@test "deliver: emptying stops when only the history above the input line keeps changing" {
  put_pane %8 node
  screen_default_mode_with_input
  touch "$STUB_CFG/tick"
  run tm deliver "$WT" 0 '/develop #5 の指示' 'cld' '/develop #5'
  [ "$output" = 'failed send' ]
  [ "$(calls 'C-u')" -le 6 ]
  [ -n "$(err_line 'could not empty')" ]
}

@test "deliver: C-u is never sent to another draft that replaced the text before or during the emptying" {
  put_pane %8 node
  local text='今回の依頼の文をここに書いてあり、二十文字を超える長さがある'
  screen_empty_input
  printf '%s\n' '────────' "❯ ${text}と続く別の下書き" '────────' '  ⏸ manual mode on' > "$STUB_CFG/screen2"
  echo 3 > "$STUB_CFG/switch_at"
  run tm deliver "$WT" 0 "$text" 'cld' '/develop #5'
  [ "$output" = 'failed send' ]
  [ "$(calls 'C-u')" -eq 0 ]
  [ -n "$(err_line 'could not empty')" ]
  # 1 回目の C-u のあとに、別の下書きに替わる
  rm "$STUB_CFG/captures"
  printf '%s\n' '────────' "❯ $text" '────────' '  ⏸ manual mode on' > "$STUB_CFG/screen2"
  printf '%s\n' '────────' '❯ 全く別の下書き' '────────' '  ⏸ manual mode on' > "$STUB_CFG/screen_cleared"
  run tm deliver "$WT" 0 "$text" 'cld' '/develop #5'
  [ "$output" = 'failed send' ]
  [ "$(calls 'C-u')" -eq 1 ]
}

@test "deliver: emptying stops when only the visible part of the input moves (top border off the screen)" {
  put_pane %8 node
  screen_empty_input
  printf '%s\n' '  手順 1 を確かめる' '  手順 2 を確かめる' '  手順 3 を確かめる' '  手順 4 を確かめる' '────────' '  ⏸ manual mode on' > "$STUB_CFG/screen2"
  echo 3 > "$STUB_CFG/switch_at"
  run tm deliver "$WT" 0 "$(printf '手順 %s を確かめる\n' 0 1 2 3 4)" 'cld' '/develop #5'
  [ "$output" = 'failed send' ]
  [ "$(calls 'C-u')" -eq 5 ]
  rm "$STUB_CFG/captures" "$STUB_CFG/cleared"; : > "$STUB_LOG"
  # 送ったあとの画面だけをずらす（入力待ちの確認の 2 枚は、ずれても入力待ちのまま）
  { echo '  手順 0 を確かめる'; cat "$STUB_CFG/screen2"; } > "$STUB_CFG/x"; mv "$STUB_CFG/x" "$STUB_CFG/screen2"
  touch "$STUB_CFG/shift"
  run tm deliver "$WT" 0 "$(printf '手順 %s を確かめる\n' 0 1 2 3 4)" 'cld' '/develop #5'
  [ "$output" = 'failed send' ]
  [ "$(calls 'C-u')" -ge 1 ]
  [ "$(calls 'C-u')" -le 6 ]
}

@test "start: a record right after a log without a final newline is still found" {
  local d first last; d="$CLAUDE_PROJECTS_DIR/$(printf '%s' "$WT" | sed 's/[^A-Za-z0-9]/-/g')"
  mkdir -p "$d"
  touch "$d/a.jsonl" "$d/b.jsonl"
  # find が返す順は環境で変わるので、先に返るほうを書きかけのログ、後に返るほうを届いた記録にする
  first="$(find "$d/" -maxdepth 1 -name '*.jsonl' | head -1)"
  last="$(find "$d/" -maxdepth 1 -name '*.jsonl' | tail -1)"
  [ "$first" != "$last" ]
  printf '{"type":"assistant"}' > "$first"
  jq -cn '{type: "user", timestamp: "2999-01-01T00:00:00.000Z", message: {content: "/develop #5 の指示"}}' > "$last"
  run tm start "$WT" 'cld' '/develop #5 の指示' 5
  [ "$output" = 'started %5' ]
}

@test "start: a long multi-line prompt in a large log counts as arrived" {
  local text; text="$(for i in $(seq 1 6000); do echo "手順 $i を確かめる"; done)"
  put_log 2999-01-01T00:00:00.000Z "$text"
  put_log 2999-01-01T00:00:01.000Z 'あとに続く別の行'
  echo '{"type":"user","timesta' >> "$(echo "$CLAUDE_PROJECTS_DIR"/*/s.jsonl)"
  run tm start "$WT" 'cld' "$(printf '%s' "$text" | head -n 100)" 5
  [ "$status" -eq 0 ]
  [ "$output" = 'started %5' ]
  [ "$(calls 'tmux kill-pane')" -eq 0 ]
}

# 1 枚の画面から決まる入力欄の状態（<期待する「状態 一致」> <送った文> <画面の行>...）。部品の関数だけを取り出して呼ぶ
expect_state() {
  local want="$1" text="$2"; shift 2
  printf '%s\n' "$@" > "$STUB_CFG/screen"
  read_input_state %5 "$text"
  [ "$INPUT_STATE $INPUT_MATCH" = "$want" ] || { echo "want: $want / got: $INPUT_STATE $INPUT_MATCH"; printf '%s\n' "$@"; return 1; }
}

@test "input state: frame, text, status and history are told apart in every combination" {
  eval "$(sed -n '/^DIALOG_PATTERN=/p; /^SCREEN_TAIL_LINES=/p; /^read_input_state() {/,/^}/p' "$SCRIPT")"
  PATH="$STUB_BIN:$PATH"
  local R='────────' S='  ⏵⏵ auto mode on (shift+tab to cycle)' RUN='  ⏵⏵ auto mode on · esc to interrupt'
  local M='─── ↑ 44 more ───' T='これは画面の高さを超える長い依頼の文で、最後は理由を書いて呼ぶ。'
  # 枠の境界: 通常・折り畳み・上端が画面の外・下の罫線なし・撮れない
  expect_state 'held whole' "$T" "$R" "❯ $T" "$R" "$S"
  expect_state 'held whole' "$T" "$M" '  画面の高さを超える長い依頼の文で、' '  最後は理由を書いて呼ぶ。' "$R" "$S"
  expect_state 'held whole' "$T" '  画面の高さを超える長い依頼の文で、' '  最後は理由を書いて呼ぶ。' "$R" "$S"
  expect_state 'other no' "$T" "❯ $T" "$S"
  expect_state 'other no' "$T" ''
  # 空欄と実行中の印
  expect_state 'empty no' "$T" "$R" '❯ ' "$R" "$S"
  expect_state 'running no' "$T" "$R" '❯ ' "$R" "$RUN"
  # 本文の中の罫線（途中・末尾）・折り畳み表示・「❯」・実行中の印・確認画面の文言
  expect_state 'held whole' $'一行目\n────────\n❯' "$R" '❯ 一行目' '  ────────' '  ❯' "$R" "$RUN"
  expect_state 'held whole' "$T"$'\n────────────────────────' "$M" '  理由を書いて呼ぶ。' '  ────────────────────────' "$R" "$S"
  expect_state 'held whole' "一行目 $M 終わり" "$R" '❯ 一行目' "  $M" '  終わり' "$R" "$S"
  expect_state 'held whole' 'explain esc to interrupt ❯' "$R" '❯ explain esc to interrupt ❯' "$R" "$S"
  expect_state 'held whole' 'Press Esc to cancel. Do you want to go? 1. Yes' "$R" '❯ Press Esc to cancel. Do you want to' '  go?' '  1. Yes' "$R" "$S"
  # 履歴だけにある同じ言葉
  expect_state 'empty no' "$T" "● $T" '● Do you want to proceed?' '  Esc to cancel' "$R" '❯ ' "$R" "$S"
  expect_state 'empty no' "$T" '● esc to interrupt' "$R" "$R" '❯ ' "$R" "$S"
  # 実際の確認画面: 入力欄の代わりに出る・入力欄の下に重なる
  expect_state 'dialog no' "$T" "$R" ' Do you want to proceed?' ' ❯ 1. Yes' '   2. No' ' Esc to cancel · Tab to amend'
  expect_state 'dialog whole' "$T" "$R" "❯ $T" "$R" '  Do you want to proceed?' '  ❯ 1. Yes' '  Esc to cancel'
  # 入力の中身: 先頭だけ残る・途中まで消えた・同じ先頭の別文・同じ末尾の別文・別の文
  expect_state 'held part' "$T" "$R" '❯ これは画面の高さを超える長い依頼の文で、' "$R" "$S"
  expect_state 'other part' "$T" "$R" '❯ これは画面の' "$R" "$S"
  expect_state 'other part' "$T" "$M" '  画面の高さを超える長い' "$R" "$S"
  expect_state 'held no' "$T" "$R" '❯ これは画面の高さを超える長い依頼の文で、続きが違う' "$R" "$S"
  expect_state 'held no' "$T" "$R" '❯ 書き出しが違うが長い依頼の文で、最後は理由を書いて呼ぶ。' "$R" "$S"
  expect_state 'other no' "$T" "$R" '❯ 別の下書き' "$R" "$S"
  # 空白の位置だけが違う別の文。行の境目の空白とタブの幅は、折り返しと表示の都合なので同じと見る
  expect_state 'held no' 'Review then ote' "$R" '❯ Review the note' "$R" "$S"
  expect_state 'held no' 'a  b' "$R" '❯ a b' "$R" "$S"
  expect_state 'held whole' $'first second\n  third\tend' "$R" '❯ first' '  second' '    third    end' "$R" "$S"
}

@test "deliver: failed send types no key when the input line does not hold the text or a dialog is open" {
  put_pane %8 node
  screen_empty_input
  run tm deliver "$WT" 0 '/develop #5 の指示' 'cld' '/develop #5'
  [ "$output" = 'failed send' ]
  [ "$(calls 'C-u')" -eq 0 ]
  rm "$STUB_CFG/captures"
  screen_with_input
  { cat "$STUB_CFG/screen"; printf '%s\n' '  Do you want to proceed?' '  Esc to cancel'; } > "$STUB_CFG/screen2"
  echo 3 > "$STUB_CFG/switch_at"
  run tm deliver "$WT" 0 '/develop #5 の指示' 'cld' '/develop #5'
  [ "$output" = 'failed send' ]
  [ "$(calls 'C-u')" -eq 0 ]
}

@test "deliver: failed send prints bare failed send and says the pane and the worktree remain" {
  put_pane %8 node
  screen_default_mode_with_input
  run tm deliver "$WT" 0 '/develop #5 の指示' 'cld' '/develop #5'
  [ "$status" -eq 1 ]
  [ "$output" = 'failed send' ]
  grep -qF 'the pane and the worktree are still there' "$BATS_TEST_TMPDIR/stderr"
}

@test "start: no Enter is resent when the screen shows a permission or trust dialog" {
  printf '%s\n' '❯ /develop #5 の指示' '  Do you want to proceed?' '  ❯ 1. Yes' '    2. No' '  Esc to cancel' '  ⏸ plan mode on (shift+tab to cycle)' > "$STUB_CFG/screen"
  EPIC_DISPATCH_SUBMIT_WAIT=5 run tm start "$WT" 'cld' '/develop #5 の指示' 5
  [ "$status" -eq 1 ]
  [ "$output" = 'failed ready %5' ]
  [ "$(calls 'tmux send-keys -t %5 -l -- .*develop')" -eq 0 ]
}

@test "start: a dialog that appears after typing stops the resending" {
  screen_with_input
  # capture-pane の 4 回目（2 回目の重ね送りの判定。判定 1 回につき撮影は 1 回）から、文の残る入力欄に確認画面が重なる
  { cat "$STUB_CFG/screen"; printf '%s\n' '  Do you want to proceed?' '  ❯ 1. Yes' '  Esc to cancel'; } > "$STUB_CFG/screen2"
  echo 4 > "$STUB_CFG/switch_at"
  EPIC_DISPATCH_SUBMIT_WAIT=9 run tm start "$WT" 'cld' '/develop #5 の指示' 5
  [ "$status" -eq 1 ]
  [ "$output" = 'failed send %5' ]
  # 撮影は、入力待ちの確認 2 回・重ね送りの判定 2 回・後始末 1 回だけ（1 回の判定を 2 枚の撮影に分けない）
  [ "$(calls 'tmux capture-pane')" -eq 5 ]
  [ "$(calls 'tmux send-keys -t %5 C-m')" -eq 3 ]
}

@test "start: no Enter is resent once the prompt is gone from the input line" {
  printf '%s\n' '  ⏸ plan mode on (shift+tab to cycle)' > "$STUB_CFG/screen"
  EPIC_DISPATCH_SUBMIT_WAIT=5 run tm start "$WT" 'cld' '/develop #5 の指示' 5
  [ "$status" -eq 1 ]
  [ "$output" = 'failed send %5' ]
  [ "$(calls 'tmux send-keys -t %5 C-m')" -eq 2 ]
}

@test "start: a ready mark only in the upper part of the screen does not count as the input prompt" {
  { echo '  ? for shortcuts'; for i in $(seq 1 20); do echo "output line $i"; done; } > "$STUB_CFG/screen"
  run tm start "$WT" 'cld' '/develop #5 の指示' 5
  [ "$status" -eq 1 ]
  [ "$output" = 'failed ready %5' ]
  [ "$(calls 'tmux send-keys -t %5 -l -- .*develop')" -eq 0 ]
}

@test "start: failed send when no user line follows" {
  run tm start "$WT" 'cld' '/develop #5 の指示' 5
  [ "$status" -eq 1 ]
  [ "$output" = 'failed send %5' ]
}

@test "start: an old user line or a line with a different body is not counted as the submission" {
  put_log 2000-01-01T00:00:00.000Z '/develop #5 の指示'
  put_log 2999-01-01T00:00:00.000Z '別のセッションが入力した全く違う文'
  run tm start "$WT" 'cld' '/develop #5 の指示' 5
  [ "$status" -eq 1 ]
  [ "$output" = 'failed send %5' ]
}

@test "start: a slash command expanded in the log is matched by the first 40 characters of its arguments" {
  put_log 2999-01-01T00:00:00.000Z $'<command-message>dev-workflow:develop</command-message>\n<command-name>/dev-workflow:develop</command-name>\n<command-args>#5 （エピック #1 の子。親ワークツリー /tmp/p から tmux で起動）</command-args>'
  run tm start "$WT" 'cld' '/develop #5 （エピック #1 の子。親ワークツリー /tmp/p から tmux で起動）' 5
  [ "$status" -eq 0 ]
  [ "$output" = 'started %5' ]
}

@test "start: only the first 40 characters are compared" {
  long='0123456789012345678901234567890123456789ABCDEFG'
  put_log 2999-01-01T00:00:00.000Z '0123456789012345678901234567890123456789'
  run tm start "$WT" 'cld' "$long" 5
  [ "$status" -eq 0 ]
  [ "$output" = 'started %5' ]
}

@test "start: failed ready without sending when the input prompt never shows" {
  echo "loading..." > "$STUB_CFG/screen"
  run tm start "$WT" 'cld' '/develop #5' 5
  [ "$status" -eq 1 ]
  [ "$output" = 'failed ready %5' ]
  [ "$(calls 'send-keys -t %5 -l -- /develop')" -eq 0 ]
}

@test "start: a status-line screen with the mode hint also counts as the input prompt" {
  printf '%s\n' '  ⏸ plan mode on (shift+tab to cycle) · ← 2 agents' > "$STUB_CFG/screen"
  put_log 2999-01-01T00:00:00.000Z '/develop #5'
  run tm start "$WT" 'cld' '/develop #5' 5
  [ "$status" -eq 0 ]
  [ "$output" = 'started %5' ]
}

# bypass 付きの子で、状態行に shell や agents の表示が付くと (shift+tab to cycle) が出ない
@test "start: a bypass footer without the mode hint counts as the input prompt" {
  printf '%s\n' '  ⏵⏵ bypass permissions on · 1 shell · ← 3 agents' > "$STUB_CFG/screen"
  put_log 2999-01-01T00:00:00.000Z '/develop #5'
  run tm start "$WT" 'cld' '/develop #5' 5
  [ "$status" -eq 0 ]
  [ "$output" = 'started %5' ]
  [ "$(calls 'tmux send-keys -t %5 -l -- .*develop')" -eq 1 ]
}

@test "start: no prompt is typed when a bypass footer comes with a dialog" {
  printf '%s\n' '  Do you want to proceed?' '  ❯ 1. Yes' '    2. No' '  Esc to cancel' '  ⏵⏵ bypass permissions on · 1 shell · ← 3 agents' > "$STUB_CFG/screen"
  run tm start "$WT" 'cld' '/develop #5' 5
  [ "$status" -eq 1 ]
  [ "$output" = 'failed ready %5' ]
  [ "$(calls 'tmux send-keys -t %5 -l -- .*develop')" -eq 0 ]
}

@test "start: nothing is typed or confirmed when a bypass footer comes with a selection screen" {
  printf '%s\n' '  Which one?' '  ❯ first' '    second' '  Enter to select · ↑/↓ to navigate' '  ⏵⏵ bypass permissions on · 1 shell · ← 3 agents' > "$STUB_CFG/screen"
  run tm start "$WT" 'cld' '/develop #5 の指示' 5
  [ "$status" -eq 1 ]
  [ "$output" = 'failed ready %5' ]
  [ "$(calls 'tmux send-keys -t %5 -l -- .*develop')" -eq 0 ]
  [ "$(calls 'tmux send-keys -t %5 C-m')" -eq 1 ]
}

@test "deliver: nothing is sent to a bypass pane that is still working" {
  put_pane %8 node
  printf '%s\n' '────────' '❯' '────────' '  ⏵⏵ bypass permissions on · 1 shell · Esc to interrupt' > "$STUB_CFG/screen"
  run tm deliver "$WT" 0 '/develop #5 の指示' 'cld' '/develop #5'
  [ "$status" -eq 1 ]
  [ "$(calls 'tmux send-keys -t %8')" -eq 0 ]
}

@test "start: the bypass words in the middle of a line do not count as the input prompt" {
  printf '%s\n' '  状態行は ⏵⏵ bypass permissions on になる' > "$STUB_CFG/screen"
  run tm start "$WT" 'cld' '/develop #5' 5
  [ "$status" -eq 1 ]
  [ "$output" = 'failed ready %5' ]
  [ "$(calls 'tmux send-keys -t %5 -l -- .*develop')" -eq 0 ]
}

@test "start: failed ready without sending while the shell is still in front" {
  echo zsh > "$STUB_CFG/pane_cmd"
  run tm start "$WT" 'cld' '/develop #5' 5
  [ "$status" -eq 1 ]
  [ "$output" = 'failed ready %5' ]
  [ "$(calls 'send-keys -t %5 -l -- /develop')" -eq 0 ]
}

@test "start: failed terminal with an empty pane id when new-window fails" {
  echo 1 > "$STUB_CFG/new_window_exit"
  run tm start "$WT" 'cld' '/develop #5' 5
  [ "$status" -eq 1 ]
  [ "$output" = 'failed terminal' ]
}

@test "start: failed terminal with the pane id when the start command cannot be typed" {
  echo 1 > "$STUB_CFG/send_exit"
  run tm start "$WT" 'cld' '/develop #5' 5
  [ "$status" -eq 1 ]
  [ "$output" = 'failed terminal %5' ]
}

@test "deliver: never sends to a shell-only pane (failed ambiguous-terminal)" {
  put_pane %7 zsh
  run tm deliver "$WT" 0 'こんにちは' 'cld' '/develop #5'
  [ "$status" -eq 1 ]
  [ "$output" = 'failed ambiguous-terminal' ]
  [ "$(calls 'send-keys')" -eq 0 ]
  [ "$(calls 'kill-pane')" -eq 0 ]
}

@test "deliver: sends to the single Claude Code pane and prints sent" {
  put_pane %7 zsh
  put_pane %8 node
  put_log 2999-01-01T00:00:00.000Z 'こんにちは'
  run tm deliver "$WT" 0 'こんにちは' 'cld' '/develop #5'
  [ "$status" -eq 0 ]
  [ "$output" = sent ]
  [ "$(calls 'send-keys -t %8 -l -- ')" -eq 1 ]
  [ "$(calls 'send-keys -t %7')" -eq 0 ]
}

@test "deliver: two Claude Code panes fail with ambiguous-terminal and nothing is sent" {
  put_pane %7 node
  put_pane %8 node
  run tm deliver "$WT" 0 'こんにちは' 'cld' '/develop #5'
  [ "$status" -eq 1 ]
  [ "$output" = 'failed ambiguous-terminal' ]
  [ "$(calls 'send-keys')" -eq 0 ]
}

@test "deliver: failed send when the log never shows the text" {
  put_pane %8 node
  run tm deliver "$WT" 0 'こんにちは' 'cld' '/develop #5'
  [ "$status" -eq 1 ]
  [ "$output" = 'failed send' ]
}

@test "deliver: no pane relaunches and prints relaunched with the pane id" {
  put_log 2999-01-01T00:00:00.000Z '/develop #5 again'
  run tm deliver "$WT" 0 'こんにちは' 'cld' '/develop #5 again'
  [ "$status" -eq 0 ]
  [ "$output" = 'relaunched %5' ]
  [ "$(calls 'send-keys -t %5 -l -- cld')" -eq 1 ]
  [ "$(calls 'kill-pane')" -eq 0 ]
}

@test "deliver: relaunch 1 kills the existing pane then starts again" {
  put_pane %8 node
  put_log 2999-01-01T00:00:00.000Z '/develop #5 again'
  run tm deliver "$WT" 1 'こんにちは' 'cld' '/develop #5 again'
  [ "$status" -eq 0 ]
  [ "$output" = 'relaunched %5' ]
  [ "$(calls 'kill-pane -t %8')" -eq 1 ]
}

@test "deliver: failed terminal-list when list-panes fails" {
  echo 1 > "$STUB_CFG/list_exit"
  run tm deliver "$WT" 0 'こんにちは' 'cld' '/develop #5'
  [ "$status" -eq 1 ]
  [ "$output" = 'failed terminal-list' ]
}

@test "deliver: failed close when the pane cannot be closed on relaunch" {
  put_pane %8 node
  touch "$STUB_CFG/kill_stuck"
  run tm deliver "$WT" 1 'こんにちは' 'cld' '/develop #5'
  [ "$status" -eq 1 ]
  [ "$output" = 'failed close' ]
}

@test "close: kills only the panes of the child worktree" {
  put_pane %7 node
  put_pane %9 zsh /somewhere/else
  run tm close "$WT" 5
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ "$(calls 'kill-pane -t %7')" -eq 1 ]
  [ "$(calls 'kill-pane -t %9')" -eq 0 ]
}

@test "close: succeeds when there is no pane" {
  run tm close "$WT" 5
  [ "$status" -eq 0 ]
  [ "$(calls 'kill-pane')" -eq 0 ]
}

@test "close: exits 1 when the pane survives one retry (retried once)" {
  put_pane %7 node
  touch "$STUB_CFG/kill_stuck"
  run tm close "$WT" 5
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  [ "$(calls 'kill-pane -t %7')" -eq 2 ]
  grep -q 'was incomplete for #5' "$BATS_TEST_TMPDIR/stderr"
}

@test "remove: runs git worktree remove without --force in the repository that owns the worktree" {
  echo /other/clone/.git > "$STUB_CFG/common_$(printf '%s' "$WT" | tr / _)"
  run tm remove "$WT"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ "$(calls "^git -C /other/clone worktree remove $WT\$")" -eq 1 ]
  [ "$(calls 'force')" -eq 0 ]
}

@test "remove: prints rm-failed and exits 1 when git fails" {
  echo 1 > "$STUB_CFG/wtrm_exit"
  run tm remove "$WT"
  [ "$status" -eq 1 ]
  [ "$output" = rm-failed ]
}

@test "remove: prints rm-failed and exits 1 when the repository cannot be found" {
  echo 1 > "$STUB_CFG/common_exit"
  run tm remove "$WT"
  [ "$status" -eq 1 ]
  [ "$output" = rm-failed ]
  [ "$(calls 'worktree remove')" -eq 0 ]
}

@test "no subcommand calls orca" {
  put_pane %7 node
  put_log 2999-01-01T00:00:00.000Z 'x'
  tm available; tm here; tm prepare /p 1; tm list; tm repos; tm unregistered /c
  tm create /c '' 5 main /p; tm start "$WT" cld x 5; tm deliver "$WT" 0 x cld x
  tm close "$WT" 5; tm remove "$WT"; tm mirror current done /r
  [ "$(calls '^orca')" -eq 0 ]
}

# 失敗時の stderr の案内（共通手順 6 が参照する作り直し・送り直しのコマンド）。
# 確認のコマンドが先、やり直しのコマンドが後の順であること（二重起動・二重送信を避けるため）

# stderr の中で固定文字列の最初に現れる行番号
err_line() { grep -nF -- "$1" "$BATS_TEST_TMPDIR/stderr" | head -1 | cut -d: -f1; }

@test "start: failed send prints check first (capture-pane) then the deliver command that resends" {
  screen_turn_running
  run tm start "$WT" 'cld' '/develop #5 の指示' 5
  [ "$status" -eq 1 ]
  [ "$output" = 'failed send %5' ]
  c="$(err_line 'tmux capture-pane -p -t %5')"
  r="$(err_line 'resend:')"
  [ -n "$c" ] && [ -n "$r" ] && [ "$c" -lt "$r" ]
  grep -qF "deliver '$WT' 0" "$BATS_TEST_TMPDIR/stderr"
  grep -qF "'/develop #5 の指示'" "$BATS_TEST_TMPDIR/stderr"
}

@test "start: failed ready prints the pane check, then the close of the stuck pane, then the start command that recreates" {
  echo "  \$ " > "$STUB_CFG/screen"
  echo zsh > "$STUB_CFG/pane_cmd"
  run tm start "$WT" 'cld' '/develop #5 の指示' 5
  [ "$output" = 'failed ready %5' ]
  c="$(err_line 'tmux list-panes -a')"
  k="$(err_line 'tmux kill-pane -t %5')"
  r="$(err_line 'create:')"
  [ -n "$c" ] && [ -n "$k" ] && [ -n "$r" ]
  [ "$c" -lt "$k" ] && [ "$k" -lt "$r" ]
  grep -qF "start '$WT'" "$BATS_TEST_TMPDIR/stderr"
  grep -q 'launch skips\|skipped' "$BATS_TEST_TMPDIR/stderr"
}

@test "start: failed terminal (new-window fails) prints the check then the start command that recreates" {
  echo 1 > "$STUB_CFG/new_window_exit"
  run tm start "$WT" 'cld' '/develop #5 の指示' 5
  [ "$output" = 'failed terminal' ]
  c="$(err_line 'tmux list-panes -a')"
  r="$(err_line 'create:')"
  [ -n "$c" ] && [ -n "$r" ] && [ "$c" -lt "$r" ]
  grep -qF "start '$WT'" "$BATS_TEST_TMPDIR/stderr"
  [ -z "$(err_line 'tmux kill-pane')" ]
}

@test "deliver: failed send prints check first then the deliver command" {
  put_pane %8 node
  run tm deliver "$WT" 0 'こんにちは' 'cld' '/develop #5'
  [ "$output" = 'failed send' ]
  c="$(err_line 'tmux capture-pane -p -t %8')"
  r="$(err_line 'resend:')"
  [ -n "$c" ] && [ -n "$r" ] && [ "$c" -lt "$r" ]
  grep -qF "deliver '$WT' 0" "$BATS_TEST_TMPDIR/stderr"
  grep -qF "こんにちは" "$BATS_TEST_TMPDIR/stderr"
}

@test "keepalive tmux: idle Claude screen under bash sends literal text and Enter once" {
  put_pane %5 bash
  printf '· 1 shell still running\n────────────────\n❯ \n────────────────\n? for shortcuts\n' > "$STUB_CFG/screen"
  put_log 2999-01-01T00:00:00Z reserved
  run tm keepalive "$WT" reserved
  [ "$status" -eq 0 ]; [ "$output" = sent ]
  [ "$(calls '^tmux send-keys ')" -eq 2 ]
  [ "$(calls '^tmux capture-pane -p -e ')" -eq 2 ]
  [ "$(calls '^tmux new-window\|^tmux kill-pane\|^git ')" -eq 0 ]
}

@test "keepalive tmux: dim suggestion is empty but human input, spinner and dialogs block" {
  put_pane %5 bash
  put_log 2999-01-01T00:00:00Z reserved
  printf '────────────────\n❯ \033[2msuggestion\033[0m\n────────────────\n? for shortcuts\n' > "$STUB_CFG/screen"
  run tm keepalive "$WT" reserved
  [ "$status" -eq 0 ]; [ "$output" = sent ]
  for reason in input-not-empty busy dialog unknown-state; do
    case "$reason" in
      input-not-empty) printf '────────────────\n❯ human\n────────────────\n? for shortcuts\n' > "$STUB_CFG/screen" ;;
      busy) printf '✢ Working… (1s · thinking)\n────────────────\n❯ \n────────────────\n? for shortcuts\n' > "$STUB_CFG/screen" ;;
      dialog) printf 'Do you want to proceed?\n────────────────\n❯ \n────────────────\n? for shortcuts\n' > "$STUB_CFG/screen" ;;
      unknown-state) echo 'shell $' > "$STUB_CFG/screen" ;;
    esac
    run tm keepalive "$WT" reserved
    [ "$status" -eq 0 ]; [ "$output" = "skipped $reason" ]
  done
  [ "$(calls '^tmux send-keys ')" -eq 2 ]
}

@test "keepalive tmux: continuation input sends neither text nor Enter" {
  put_pane %5 bash
  printf '────────────────\n❯\n  許容する。次の確認を待ってください\n────────────────\n? for shortcuts\n' > "$STUB_CFG/screen"
  run tm keepalive "$WT" reserved
  [ "$status" -eq 0 ]; [ "$output" = 'skipped input-not-empty' ]
  [ "$(calls '^tmux send-keys ')" -eq 0 ]
}

@test "keepalive tmux: shell below stale Claude footer sends neither text nor Enter" {
  put_pane %5 bash
  printf '────────────────\n❯\n────────────────\n? for shortcuts\nuser@host work %%\n' > "$STUB_CFG/screen"
  run tm keepalive "$WT" reserved
  [ "$status" -eq 0 ]; [ "$output" = 'skipped unknown-state' ]
  [ "$(calls '^tmux send-keys ')" -eq 0 ]
}

@test "keepalive tmux: footer must follow the current input" {
  put_pane %5 node
  printf '────────────────\n? for shortcuts\n────────────────\n❯\n' > "$STUB_CFG/screen"
  run tm keepalive "$WT" reserved
  [ "$status" -eq 0 ]; [ "$output" = 'skipped unknown-state' ]
  [ "$(calls '^tmux send-keys ')" -eq 0 ]
}

@test "keepalive tmux: wrapped dim suggestion is empty but normal continuation blocks" {
  put_pane %5 node
  put_log 2999-01-01T00:00:00Z reserved
  printf '────────────────\n❯ \033[2msuggestion\n  continued\033[22m\n────────────────\n? for shortcuts\n' > "$STUB_CFG/screen"
  run tm keepalive "$WT" reserved
  [ "$status" -eq 0 ]; [ "$output" = sent ]
  printf '────────────────\n❯ \033[2msuggestion\033[0m\n  human\n────────────────\n? for shortcuts\n' > "$STUB_CFG/screen"
  run tm keepalive "$WT" reserved
  [ "$status" -eq 0 ]; [ "$output" = 'skipped input-not-empty' ]
  [ "$(calls '^tmux send-keys ')" -eq 2 ]
}

@test "keepalive tmux: reobservation and failure contracts never launch or erase" {
  run tm keepalive "$WT" reserved
  [ "$status" -eq 0 ]; [ "$output" = 'skipped no-terminal' ]
  put_pane %5 bash; put_pane %6 node
  printf '────────────────\n❯ \n────────────────\n? for shortcuts\n' > "$STUB_CFG/screen"
  run tm keepalive "$WT" reserved
  [ "$status" -eq 0 ]; [ "$output" = 'skipped ambiguous-terminal' ]
  printf '%%5\t%s\tbash\n' "$WT" > "$STUB_CFG/panes"
  printf '────────────────\n❯ \n────────────────\n? for shortcuts\n' > "$STUB_CFG/screen"
  printf '────────────────\n❯ human\n────────────────\n? for shortcuts\n' > "$STUB_CFG/screen2"
  echo 2 > "$STUB_CFG/switch_at"
  run tm keepalive "$WT" reserved
  [ "$status" -eq 0 ]; [ "$output" = 'skipped input-not-empty' ]
  echo 1 > "$STUB_CFG/capture_exit"
  run tm keepalive "$WT" reserved
  [ "$status" -eq 1 ]; [ "$output" = 'failed observe' ]
  echo 1 > "$STUB_CFG/list_exit"
  run tm keepalive "$WT" reserved
  [ "$status" -eq 1 ]; [ "$output" = 'failed terminal-list' ]
  run tm keepalive only-one
  [ "$status" -eq 2 ]; [ -z "$output" ]
  [ "$(calls '^tmux send-keys\|^tmux new-window\|^tmux kill-pane\|^git ')" -eq 0 ]
}

@test "keepalive tmux: missing arrival fails without Enter retry" {
  put_pane %5 node
  printf '────────────────\n❯ \n────────────────\n? for shortcuts\n' > "$STUB_CFG/screen"
  run tm keepalive "$WT" reserved
  [ "$status" -eq 1 ]; [ "$output" = 'failed send' ]
  [ "$(calls '^tmux send-keys ')" -eq 2 ]
}

@test "keepalive launch: tmux start and relaunch disable prompt suggestions" {
  put_log 2999-01-01T00:00:00Z prompt
  run tm start "$WT" 'cld --model sonnet' prompt 5
  [ "$status" -eq 0 ]
  [ "$(calls '^tmux send-keys .*prompt-suggestions.*false')" -eq 1 ]
  run tm deliver "$WT" 1 text claude prompt
  [ "$status" -eq 0 ]
  [ "$(calls '^tmux send-keys .*prompt-suggestions.*false')" -eq 2 ]
}

@test "keepalive tmux: picks one Claude screen among shell panes and rejects malformed lists" {
  put_pane %5 bash; put_pane %6 bash
  # The stub returns a shell screen for %6, and Claude for %5.
  cat > "$STUB_BIN/tmux" <<'STUB'
#!/bin/bash
{ printf tmux; printf ' %q' "$@"; echo; } >> "$STUB_LOG"
case "$1" in
 list-panes) cat "$STUB_CFG/panes" ;;
 capture-pane) if [ "$5" = %6 ]; then echo 'shell $'; else printf '────────────────\n❯ \n────────────────\n? for shortcuts\n'; fi ;;
 send-keys) exit 0 ;;
esac
STUB
  put_log 2999-01-01T00:00:00Z reserved
  run tm keepalive "$WT" reserved
  [ "$status" -eq 0 ]; [ "$output" = sent ]
  echo broken > "$STUB_CFG/panes"
  run tm keepalive "$WT" reserved
  [ "$status" -eq 1 ]; [ "$output" = 'failed terminal-list' ]
}

# F2: closed classification from the decider; exercise observation and send together.
keepalive_matrix_tmux() {
  python3 - tmux "$1" > "$BATS_TEST_TMPDIR/matrix.jsonl" <<'PYCODE'
import itertools, json, sys
mode, group = sys.argv[1:]
b = "────────────────"
f = "? for shortcuts"
def box(body="❯", footer=f): return b+"\n"+body+"\n"+b+"\n"+footer
cases = []
def add(g, name, screen, expected, **kw):
    if g == group: cases.append(dict(name=name, screen=screen, expected=expected, **kw))
ready = box()
add("structure", "unique", ready, "sent")
for footer in ("(shift+tab to cycle)", "manual mode on"):
    add("structure", footer, box(footer=footer), "sent")
add("structure", "blank-lines", box("❯\n\n   "), "sent")
for name, screen in [("missing-upper", "❯\n"+b+"\n"+f), ("missing-lower", b+"\n❯\n"+f), ("missing-footer", b+"\n❯\n"+b), ("missing-prompt", box("")), ("reversed", f+"\n"+b+"\n❯"), ("multiple-regions", ready+"\n"+ready), ("multiple-openers", box("❯ human\n"+b+"\n❯")), ("stale-shell", ready+"\nuser@host %"), ("stale-output", ready+"\nother output")]:
    add("structure", name, screen, "skipped unknown-state")
for name, body in [("normal", "❯ human"), ("leading-newline-F1", "❯\n\n  human"), ("wrapped", "❯ human\n  continued"), ("multiline", "❯ one\n two\n three"), ("F2", "❯ この表示について確認したい\n  ❯")]:
    add("content", name, box(body), "skipped input-not-empty")
# Every nonempty subset, alone and repeated, is literal input. Borders and
# footer-like lines in the body must never discard the earlier input.
for size in range(1, 4):
    for parts in itertools.combinations(["  ❯", b, f], size):
        for count in (1, 2):
            body = "❯\n" + "\n".join(parts * count)
            # A body border immediately followed by another prompt creates a
            # second possible opener. The decider requires unknown-state here.
            ambiguous = any(a == b and c.strip() == "❯"
                            for a, c in zip(body.splitlines(), body.splitlines()[1:]))
            add("content", repr((parts, count)), box(body),
                "skipped unknown-state" if ambiguous else "skipped input-not-empty")
add("content", "embedded-full-frame", box("❯ human\n"+box()), "skipped unknown-state")
add("observation", "short", ready, "sent")
for n in (8, 9, 20):
    # Four UI rows + n background rows: exactly 12, 13 and more nonblank rows.
    add("observation", "background-"+str(n), "history\n"*n+ready, "sent")
    add("observation", "hidden-input-"+str(n), box("❯ human\n"+"\n"*20+"  ❯\n"*n), "skipped input-not-empty")
    for marker, result in [("✽ Working… (1s · thinking)", "busy"), ("Enter to select", "dialog")]:
        add("observation", marker+str(n), marker+"\n"+"history\n"*n+ready, "skipped "+result)
add("observation", "offscreen-opener", "  ❯\n"*13+b+"\n"+f, "skipped unknown-state")
for name, body in [("dim-only", "❯ \x1b[2msuggestion\x1b[0m"), ("dim-wrapped", "❯ \x1b[2msuggestion\n continued\x1b[22m")]:
    add("decoration", name, box(body), "sent" if mode == "tmux" else "skipped input-not-empty")
for name, body in [("mixed", "❯ human \x1b[2msuggestion\x1b[0m"), ("reset-next-line", "❯ \x1b[2msuggestion\n\x1b[0mhuman"), ("reset-before-wrap", "❯ \x1b[2msuggestion\x1b[22m\n human")]:
    add("decoration", name, box(body), "skipped input-not-empty")
add("foreground", "idle", ready, "sent")
add("foreground", "background-shell", "· 1 shell still running\n"+ready, "sent")
for marker, result in [("✽ Working… (1s · thinking)", "busy"), ("esc to interrupt", "busy"), ("Enter to select", "dialog"), ("Esc to cancel", "dialog"), ("Do you want to proceed?", "dialog"), ("Do you want to trust this folder?", "dialog")]:
    add("foreground", marker, marker+"\n"+ready, "skipped "+result)
add("foreground", "unknown", "unrecognized UI", "skipped unknown-state")
for name, after, result in [("input", box("❯ human"), "input-not-empty"), ("busy", "esc to interrupt\n"+ready, "busy"), ("dialog", "Enter to confirm\n"+ready, "dialog"), ("ambiguous", ready+"\n"+ready, "unknown-state")]:
    add("connection", name, ready, "skipped "+result, after=after)
if mode == "orca":
    add("draft", "empty", ready, "sent", draft="")
    add("draft", "absent", ready, "sent", omit_draft=True)
    add("draft", "nonempty-vs-empty-tail", ready, "skipped input-not-empty", draft="human")
    add("draft", "nonempty-suggestion", box("❯ \x1b[2msuggestion\x1b[0m"), "skipped input-not-empty", draft="suggestion")
    add("draft", "empty-vs-input-tail", box("❯ human"), "skipped input-not-empty", draft="")
    for d in (None, False, [], {}): add("draft", repr(d), ready, "failed observe", draft=d)
    for malformed in ({}, {"result": []}, {"result": {"source":"screen", "tail":[False]}}, {"result": {"source":"screen"}}):
        add("draft", repr(malformed), ready, "failed observe", observation=malformed)
    add("draft", "not-screen", ready, "skipped unknown-state", observation={"result":{"source":"log", "tail":[]}})
for c in cases: print(json.dumps(c, ensure_ascii=False))
PYCODE
  while IFS= read -r row; do
    name="$(printf '%s' "$row" | jq -r '.name')"
    expected="$(printf '%s' "$row" | jq -r '.expected')"
    : > "$STUB_LOG"
    echo 0 > "$STUB_CFG/captures"
    printf '%s' "$row" | jq -r '.screen' > "$STUB_CFG/screen"
    printf '%s' "$row" | jq -r '.after // .screen' > "$STUB_CFG/screen2"
    echo 2 > "$STUB_CFG/switch_at"
    run tm keepalive "$WT" reserved
    echo "$name: actual=$output expected=$expected" >&3
    [ "$output" = "$expected" ]
    if [[ "$expected" == failed* ]]; then [ "$status" -eq 1 ]; else [ "$status" -eq 0 ]; fi
    if [ "$expected" = sent ]; then
    [ "$(calls '^tmux send-keys ')" -eq 2 ]
    else
    [ "$(calls '^tmux send-keys ')" -eq 0 ]
    fi
  done < "$BATS_TEST_TMPDIR/matrix.jsonl"
}

@test "keepalive tmux: F2 matrix structure" {
  put_pane %5 bash
  put_log 2999-01-01T00:00:00Z reserved
  keepalive_matrix_tmux structure
}

@test "keepalive tmux: F2 matrix content" {
  put_pane %5 bash
  put_log 2999-01-01T00:00:00Z reserved
  keepalive_matrix_tmux content
}

@test "keepalive tmux: F2 matrix observation" {
  put_pane %5 bash
  put_log 2999-01-01T00:00:00Z reserved
  keepalive_matrix_tmux observation
}

@test "keepalive tmux: F2 matrix decoration" {
  put_pane %5 bash
  put_log 2999-01-01T00:00:00Z reserved
  keepalive_matrix_tmux decoration
}

@test "keepalive tmux: F2 matrix foreground" {
  put_pane %5 bash
  put_log 2999-01-01T00:00:00Z reserved
  keepalive_matrix_tmux foreground
}

@test "keepalive tmux: F2 matrix connection" {
  put_pane %5 bash
  put_log 2999-01-01T00:00:00Z reserved
  keepalive_matrix_tmux connection
}

codex_pane() {
  export EPIC_DISPATCH_CHILD_CLI=codex
  source "$PLUGIN_DIR/tests/fixtures/epic-codex-launch.bash"
  codex_launch_fixture "$(cd "$WT" && pwd -P)"
  put_pane %5 codex
  echo codex > "$STUB_CFG/pane_cmd"
  printf '› \033[2mAsk Codex to do anything\033[0m\n  GPT-6.2-Sol default · /work\n  ← for agents · ? for shortcuts\n' > "$STUB_CFG/screen"
}

@test "Codex home: versioned logs DB alone identifies the fresh pane and agrees with its new rollout" {
  codex_pane
  export CODEX_FIXTURE_DB=logs_2.sqlite EPIC_CODEX_HOME="$CODEX_FIXTURE_HOME"
  touch "$STUB_CFG/record_codex_input"
  run tm start "$WT" cdx 'fixture prompt' child
  [ "$status" -eq 0 ]; [ "$output" = 'started %5' ]
  [ "$(calls 'send-keys.*fixture.*prompt')" -eq 1 ]
  [ "$(calls '^tmux send-keys.*C-m$')" -eq 2 ]
}

@test "Codex home: missing, conflicting, or mismatched observations prevent text and Enter" {
  codex_pane
  local other="$BATS_TEST_TMPDIR/other-home"
  local -a rollout
  local attempt="$BATS_TEST_TMPDIR/attempt"
  mkdir -p "$attempt"
  jq -cn --arg home "$CODEX_FIXTURE_HOME" '{home:$home}' > "$attempt/selection.json"
  : > "$STUB_CFG/home-paths"
  EPIC_CODEX_ATTEMPT="$attempt" run tm deliver "$WT" 0 reply cdx launch
  [ "$status" -eq 1 ]; [ "$output" = 'failed send' ]
  printf 'n%s/logs_2.sqlite\n' "$other" > "$STUB_CFG/home-paths"
  EPIC_CODEX_ATTEMPT="$attempt" run tm deliver "$WT" 0 reply cdx launch
  [ "$status" -eq 1 ]; [ "$output" = 'failed send' ]
  printf 'n%s/state_5.sqlite\nn%s/logs_2.sqlite\n' "$CODEX_FIXTURE_HOME" "$other" > "$STUB_CFG/home-paths"
  EPIC_CODEX_ATTEMPT="$attempt" run tm deliver "$WT" 0 reply cdx launch
  [ "$status" -eq 1 ]; [ "$output" = 'failed send' ]
  bash "$STUB_CFG/codex-input" startup
  rollout=("$CODEX_FIXTURE_HOME"/sessions/rollout-*.jsonl)
  printf 'n%s\nn%s/logs_2.sqlite\n' "${rollout[0]}" "$other" > "$STUB_CFG/home-paths"
  EPIC_CODEX_HOME="$CODEX_FIXTURE_HOME" EPIC_CODEX_THREAD=12345678-1234-1234-1234-123456789abc \
    run tm deliver "$WT" 0 reply cdx launch
  [ "$status" -eq 1 ]; [ "$output" = 'failed send' ]
  printf 'n%s\n' "${rollout[0]}" > "$STUB_CFG/home-paths"
  EPIC_CODEX_HOME="$other" EPIC_CODEX_THREAD=12345678-1234-1234-1234-123456789abc \
    run tm deliver "$WT" 0 reply cdx launch
  [ "$status" -eq 1 ]; [ "$output" = 'failed send' ]
  [ "$(calls '^tmux send-keys')" -eq 0 ]
  [ ! -e "$attempt/delivery.json" ]
}

@test "Codex home: a conflicting DB after send prevents recovery Enter and delivery" {
  codex_pane
  stuck_codex_screen reply
  local attempt="$BATS_TEST_TMPDIR/attempt"
  mkdir -p "$attempt"
  jq -cn --arg home "$CODEX_FIXTURE_HOME" '{home:$home}' > "$attempt/selection.json"
  touch "$STUB_CFG/record_codex_input"
  printf 'n%s/other-home/logs_2.sqlite\n' "$BATS_TEST_TMPDIR" > "$STUB_CFG/home-paths-after-send"
  for outcome in retained submitted; do
    : > "$STUB_LOG"
    if [ "$outcome" = retained ]; then
      mv "$STUB_CFG/record_codex_input" "$STUB_CFG/disabled"
    else
      mv "$STUB_CFG/disabled" "$STUB_CFG/record_codex_input"
      mv "$STUB_CFG/first_enter" "$STUB_CFG/previous_enter"
    fi
    EPIC_CODEX_ATTEMPT="$attempt" run tm deliver "$WT" 0 reply cdx launch
    [ "$status" -eq 1 ]; [ "$output" = 'failed send' ]
    [ "$(calls '^tmux send-keys.*C-m$')" -eq 1 ]
    [ ! -e "$attempt/delivery.json" ]
  done
}

@test "Codex pane: starts without Claude flags but requires a rollout input" {
  codex_pane
  put_log "2099-01-01T00:00:00Z" 'fixture prompt'
  run tm start "$WT" cdx 'fixture prompt' child
  [ "$status" -eq 1 ]
  [ "$output" = 'failed send %5' ]
  grep -qF 'resend: EPIC_DISPATCH_CHILD_CLI=codex bash ' "$BATS_TEST_TMPDIR/stderr"
  [ "$(calls 'send-keys.*cdx')" -eq 1 ]
  ! grep -q -- '--prompt-suggestions' "$STUB_LOG" || return 1
  [ "$(calls 'send-keys.*fixture')" -eq 1 ]
}

@test "Codex pane: readiness failure names Codex and preserves its CLI in the retry command" {
  codex_pane
  echo 'unrecognized prompt' > "$STUB_CFG/screen"
  run tm start "$WT" cdx 'fixture prompt' child
  [ "$status" -eq 1 ]
  [ "$output" = 'failed ready %5' ]
  grep -qF 'Codex did not reach an input prompt in pane %5 within ' "$BATS_TEST_TMPDIR/stderr"
  grep -qF 'create: EPIC_DISPATCH_CHILD_CLI=codex bash ' "$BATS_TEST_TMPDIR/stderr"
}

@test "Codex pane: keepalive declines unknown, shell, selection and draft screens" {
  codex_pane
  for screen in shell unknown selection draft busy; do
    case "$screen" in
      shell) printf '%%5\t%s\tzsh\n' "$WT" > "$STUB_CFG/panes" ;;
      unknown) put_pane %5 codex; echo 'unrecognized prompt' > "$STUB_CFG/screen" ;;
      selection) printf 'Choose how you want to use Codex.\n  Press enter to continue\n' > "$STUB_CFG/screen" ;;
      draft) printf '› my unfinished input\n  GPT-6.2-Sol default · /work\n  ← for agents · ? for shortcuts\n' > "$STUB_CFG/screen" ;;
      busy) printf '• Working (2s • esc to interrupt)\n›\n  GPT-6.2-Sol default · /work\n  ← for agents · ? for shortcuts\n' > "$STUB_CFG/screen" ;;
    esac
    run tm keepalive "$WT" reserved
    [ "$status" -eq 0 ]
    [[ "$output" = skipped\ * ]] || return 1
  done
  [ "$(calls '^tmux send-keys')" -eq 0 ]
}

@test "Codex pane: historical dialog and busy words do not block a ready composer" {
  codex_pane
  touch "$STUB_CFG/record_codex_input"
  {
    printf 'Earlier: Trust this folder?\nEarlier: esc to interrupt\n\n'
    codex_wrapped_screen
  } > "$STUB_CFG/screen"
  run tm keepalive "$WT" reserved
  [ "$status" -eq 0 ]
  [ "$output" = sent ]
}

@test "Codex composer: Orca draft and retained screen must both match" {
  local draft expected output_reason
  for draft in 'fixture prompt' 'different prompt'; do
    output_reason='skipped input-not-empty'
    if [ "$draft" = 'fixture prompt' ]; then output_reason=retained; fi
    jq -cn --arg draft "$draft" '{result:{terminal:{source:"screen",draft:$draft,
      tail:["› fixture prompt","  GPT-6.2-Sol default · /work","  ← for agents · ? for shortcuts"]}}}' \
      > "$BATS_TEST_TMPDIR/orca-screen"
    expected='fixture prompt'
    run python3 -B -c 'import runpy, sys
screen = runpy.run_path(sys.argv[1])["screen_reason"]
print(screen("orca", sys.stdin.read(), sys.argv[2]))' \
      "$PLUGIN_DIR/scripts/epic-launch-codex.py" "$expected" < "$BATS_TEST_TMPDIR/orca-screen"
    [ "$status" -eq 0 ]; [ "$output" = "$output_reason" ]
    run python3 -B "$PLUGIN_DIR/scripts/epic-launch-codex.py" orca < "$BATS_TEST_TMPDIR/orca-screen"
    [ "$status" -eq 0 ]; [ "$output" = 'skipped input-not-empty' ]
  done
}

@test "Codex pane: confirms launch, reply and keepalive from new rollout inputs and closes the pane" {
  codex_pane
  codex_wrapped_screen > "$STUB_CFG/screen"
  touch "$STUB_CFG/record_codex_input"
  export CODEX_PROCESS_CASE=coexist
  run tm start "$WT" cdx '$develop #5' child
  [ "$status" -eq 0 ]
  [ "$output" = 'started %5' ]
  codex_wrapped_screen titled > "$STUB_CFG/screen"
  run tm deliver "$WT" 0 reply cdx launch
  [ "$status" -eq 0 ]
  [ "$output" = sent ]
  run tm keepalive "$WT" reserved
  [ "$status" -eq 0 ]
  [ "$output" = sent ]
  run tm close "$WT" child
  [ "$status" -eq 0 ]
  [ "$(calls '^tmux kill-pane')" -eq 1 ]
}

@test "Codex pane: wrapped status refuses non-ready screens and rechecks before startup send" {
  codex_pane
  local entry screen reason
  for entry in 'typed input-not-empty' 'trust dialog' 'busy busy' 'history unknown-state' 'unknown unknown-state' 'missing-footer unknown-state'; do
    read -r screen reason <<< "$entry"
    codex_wrapped_screen "$screen" > "$STUB_CFG/screen"
    run tm keepalive "$WT" reserved
    [ "$status" -eq 0 ]
    [ "$output" = "skipped $reason" ]
  done
  [ "$(calls '^tmux send-keys')" -eq 0 ]
  codex_wrapped_screen > "$STUB_CFG/screen"
  codex_wrapped_screen typed > "$STUB_CFG/screen2"
  echo 0 > "$STUB_CFG/captures"
  echo 3 > "$STUB_CFG/switch_at"
  run tm start "$WT" cdx 'fixture prompt' child
  [ "$status" -eq 1 ]
  [ "$output" = 'failed send %5' ]
  [ "$(calls '^tmux send-keys')" -eq 2 ]
}

@test "Codex pane: failed send for an attempt only offers an existing-pane resend" {
  codex_pane
  local script="$BATS_TEST_TMPDIR/attempt/launch.sh" diagnostic="$BATS_TEST_TMPDIR/stderr"
  EPIC_CODEX_ATTEMPT="${script%/*}" run tm start "$WT" "bash '$script'" 'fixture prompt' child
  [ "$status" -eq 1 ]
  [ "$output" = 'failed send %5' ]
  awk '/tmux capture-pane -p -t/ {check=NR}
       /^resend: .* deliver .* 0 / {resend=NR; if (/launch[.]sh/) exit 1}
       END {if (!(check && check < resend)) exit 1}' "$diagnostic"
}

stuck_codex_screen() {
  codex_wrapped_screen "${2:-titled}" | sed '1d' > "$STUB_CFG/status_rows"
  { printf '› %s\n' "$1"; cat "$STUB_CFG/status_rows"; } > "$STUB_CFG/screen2"
  touch "$STUB_CFG/stuck_codex_input"
}

@test "Codex pane: adds only Enter to retained startup, including wrapped input" {
  codex_pane
  stuck_codex_screen 'fixture prompt' # The recovery capture joins soft-wrapped rows.
  run tm start "$WT" cdx 'fixture prompt' child
  [ "$status" -eq 0 ]; [ "$output" = 'started %5' ]
  [ "$(calls 'send-keys.*fixture.*prompt')" -eq 1 ]
  [ "$(calls '^tmux send-keys.*C-m$')" -eq 3 ]
  [ "$(calls '^tmux capture-pane -p -e -J ')" -ge 1 ]
  jq -es '[.[] | select(.payload.item.type == "UserMessage")] | length == 1' "$CODEX_FIXTURE_HOME"/sessions/*.jsonl
}

@test "Codex pane: adds one Enter below an unindented wrapped title" {
  codex_pane
  stuck_codex_screen reply titled-unindented
  run tm deliver "$WT" 0 reply cdx launch
  [ "$status" -eq 0 ]; [ "$output" = sent ]
  [ "$(calls 'send-keys.*reply')" -eq 1 ]
  [ "$(calls '^tmux send-keys.*C-m$')" -eq 2 ]
  jq -es '[.[] | select(.payload.item.type == "UserMessage")] | length == 1' "$CODEX_FIXTURE_HOME"/sessions/*.jsonl
}

@test "Codex pane: refuses extra Enter for different trailing whitespace or line breaks" {
  codex_pane
  for current in 'reply continued ' $'reply\n  continued'; do
    stuck_codex_screen "$current"
    run tm deliver "$WT" 0 'reply continued' cdx launch
    [ "$status" -eq 1 ]; [ "$output" = 'failed send' ]
    mv "$STUB_CFG/first_enter" "$STUB_CFG/previous_enter"
  done
  [ "$(calls '^tmux send-keys.*C-m$')" -eq 2 ]
}

@test "Codex pane: unstyled placeholder and warning-only idle screen do not authorize a send" {
  codex_pane
  for footer in '← for agents · ? for shortcuts' '⚠ 2 warnings · f2 to view'; do
    printf '› Ask Codex to do anything\n  GPT-6.2-Sol default · /work\n  %s\n' "$footer" > "$STUB_CFG/screen"
    run tm keepalive "$WT" reserved
    [ "$status" -eq 0 ]; [[ "$output" = skipped\ * ]]
  done
  [ "$(calls '^tmux send-keys')" -eq 0 ]
}

@test "Codex pane: delayed retained reply has a warning-only footer" {
  codex_pane
  stuck_codex_screen 'reply continued'
  sed '$d' "$STUB_CFG/screen2" > "$STUB_CFG/retained"
  printf '  ⚠ 2 warnings · f2 to view\n' >> "$STUB_CFG/retained"
  mv "$STUB_CFG/retained" "$STUB_CFG/screen2"
  touch "$STUB_CFG/delay_retained"
  run tm deliver "$WT" 0 'reply continued' cdx launch
  [ "$status" -eq 0 ]; [ "$output" = sent ]
  [ "$(calls 'send-keys.*reply.*continued')" -eq 1 ]
  [ "$(calls '^tmux send-keys.*C-m$')" -eq 2 ]
}

@test "Codex pane: retained reply is submitted but keepalive never adds Enter" {
  codex_pane
  stuck_codex_screen reply
  run tm deliver "$WT" 0 reply cdx launch
  [ "$status" -eq 0 ]; [ "$output" = sent ]
  [ "$(calls 'send-keys.*reply')" -eq 1 ]
  [ "$(calls '^tmux send-keys.*C-m$')" -eq 2 ]
  mv "$STUB_CFG/first_enter" "$STUB_CFG/reply_enter"
  echo 0 > "$STUB_CFG/captures"
  stuck_codex_screen reserved
  run tm keepalive "$WT" reserved
  [ "$status" -eq 1 ]; [ "$output" = 'failed send' ]
  [ "$(calls '^tmux send-keys.*C-m$')" -eq 3 ]
}

@test "Codex pane: relaunch submits retained input in the new pane once" {
  codex_pane
  : > "$STUB_CFG/panes"
  stuck_codex_screen launch
  run tm deliver "$WT" 1 reply cdx launch
  [ "$status" -eq 0 ]; [ "$output" = 'relaunched %5' ]
  [ "$(calls 'send-keys.*launch')" -eq 1 ]
  [ "$(calls '^tmux send-keys.*C-m$')" -eq 3 ]
  jq -es '[.[] | select(.payload.item.type == "UserMessage")] | length == 1' "$CODEX_FIXTURE_HOME"/sessions/*.jsonl
}

@test "Codex pane: refuses additional Enter after screen, process, or turn changes" {
  codex_pane
  local variant
  for variant in changed-input history dialog busy unknown changed-process other-turn started; do
    : > "$STUB_LOG"
    echo 0 > "$STUB_CFG/captures"
    stuck_codex_screen reply
    case "$variant" in
      changed-input) stuck_codex_screen 'reply edited' ;;
      history) stuck_codex_screen $'reply\n\n• previous response\n\n›' ;;
      dialog) printf 'Press enter to confirm\n' >> "$STUB_CFG/screen2" ;;
      busy) printf '• Working (esc to interrupt)\n' >> "$STUB_CFG/screen2" ;;
      unknown) echo '› reply' > "$STUB_CFG/screen2" ;;
      changed-process) export CODEX_PROCESS_CASE=changed ;;
      other-turn) touch "$STUB_CFG/record_codex_input"; export CODEX_RECORDED_INPUT='other input' ;;
      started) touch "$STUB_CFG/record_codex_input" ;;
    esac
    run tm deliver "$WT" 0 reply cdx launch
    if [ "$variant" = started ]; then [ "$status" -eq 0 ]; else [ "$status" -eq 1 ]; fi
    [ "$(calls '^tmux send-keys.*C-m$')" -eq 1 ]
    if [ -e "$STUB_CFG/first_enter" ]; then mv "$STUB_CFG/first_enter" "$STUB_CFG/enter-$variant"; fi
    unset CODEX_PROCESS_CASE CODEX_RECORDED_INPUT
  done
}

@test "Codex pane: titled screens and terminal-owned processes authorize input" {
  codex_pane
  touch "$STUB_CFG/record_codex_input"
  export CODEX_PROCESS_CASE=coexist
  for screen in titled-single titled titled-long titled-unindented; do
    codex_wrapped_screen "$screen" > "$STUB_CFG/screen"
    run tm keepalive "$WT" reserved
    [ "$status" -eq 0 ]; [ "$output" = sent ]
  done
  [ "$(calls '^tmux send-keys')" -eq 8 ]
  for CODEX_PROCESS_CASE in unknown multiple; do
    run tm keepalive "$WT" reserved
    [ "$status" -eq 1 ]; [ "$output" = 'failed send' ]
  done
  [ "$(calls '^tmux send-keys')" -eq 8 ]
  CODEX_PROCESS_CASE=changed run tm deliver "$WT" 0 reply cdx launch
  [ "$status" -eq 1 ]; [ "$output" = 'failed send' ]
  [ "$(calls '^tmux send-keys')" -eq 10 ]
}

@test "Codex pane: expired keepalive deadline after terminal observation prevents typing" {
  codex_pane
  touch "$STUB_CFG/record_codex_input"
  export EPIC_CODEX_KEEPALIVE_DEADLINE=1
  run tm keepalive "$WT" reserved
  [ "$status" -eq 0 ]; [ "$output" = 'skipped out-of-window' ]
  [ "$(calls '^tmux capture-pane ')" -ge 1 ]
  [ "$(calls '^tmux send-keys')" -eq 0 ]
}

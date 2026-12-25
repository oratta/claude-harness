#!/usr/bin/env bats
#
# Tests for change session-devserver-cleanup (issue #470).
# spec: session-devserver-cleanup.
#
#   SessionStart -> scripts/session-proc-mark.sh   (目印を CLAUDE_ENV_FILE に追記し、掃除を切り離して起動)
#   SessionEnd   -> scripts/session-proc-end.sh    (目印を計算し、後始末を切り離して起動)
#   PostToolUse  -> scripts/session-proc-mark.sh   (Bash。裏に回った呼び出しのシェルの子孫を記録)
#   SubagentStop -> scripts/session-proc-end.sh    (そのサブエージェントの記録のうちシェルが終わったものを止める)
#   本体         -> scripts/session-proc-reaper.sh (--session-end <mark> / --sweep)
#
# 判定の分岐は SESSION_REAPER_PS_FIXTURE_DIR の固定 ps 出力で確かめる。固定出力を
# 使うとき reaper は信号を送らず DRY 行をログに書くだけなので、固定出力に書いた PID が
# 手元で別のプロセスに当たっても止めない。
#
# 実プロセスのテストは、このテストが起動したプロセス（偽の持ち主・python3）だけを
# 対象にする。目印の値は偽の持ち主の PID と開始時刻なので、他のセッションや他の
# プロジェクトのプロセスは目印が一致せず対象に入らない。掃除（--sweep）は実プロセスでは
# 走らせない（手元の他の目印付きプロセスを巻き込むため）。

load "$(dirname "$BATS_TEST_FILENAME")/helper.bash"

M="100.FriSep251011182026"
OTHER="999.ThuSep241000002026"

setup() {
  wt_setup_paths
  REAPER="${PLUGIN_DIR}/scripts/session-proc-reaper.sh"
  MARK_SH="${PLUGIN_DIR}/scripts/session-proc-mark.sh"
  END_SH="${PLUGIN_DIR}/scripts/session-proc-end.sh"
  LOGDIR="${BATS_TEST_TMPDIR}/logs"
  LOG="${LOGDIR}/session-devserver-cleanup.log"
  FIX="${BATS_TEST_TMPDIR}/fixture"
  export REAPER MARK_SH END_SH LOGDIR LOG FIX
  export SESSION_REAPER_LOG_DIR="$LOGDIR"
  unset CLAUDE_SESSION_PROC_MARK SESSION_REAPER_PS_FIXTURE_DIR SESSION_REAPER_HOOK_PID
}

teardown() {
  # 切り離した後始末・掃除（setsid 済みで bats のプロセスグループの外）を、このテストの
  # 目印・ログディレクトリで絞って回収する。
  if [ -n "${REAL_MARK:-}" ]; then
    local p
    for p in $(pgrep -f "session-proc-reaper.sh --session-end ${REAL_MARK}" 2>/dev/null); do
      kill -KILL "$p" 2>/dev/null || true
    done
  fi
  wt_kill_tracked_pids
}

# 固定の ps 出力を作る（pid ppid command+env / pid comm / pid lstart）。
make_fixture() {
  mkdir -p "$FIX"
  cat >"$FIX/ps-env.txt" <<EOF
  100     1 /Users/x/.local/bin/claude HOME=/Users/x PATH=/bin
  200   100 node server.js CLAUDE_SESSION_PROC_MARK=${M} PATH=/bin
  201   200 /bin/sh -c esbuild --service
  202   201 esbuild --service CLAUDE_SESSION_PROC_MARK=${M} PATH=/bin
  203   201 /bin/sleep 30
  210   200 node empty.js CLAUDE_SESSION_PROC_MARK= PATH=/bin
  211   210 /bin/sh
  220   100 node other.js CLAUDE_SESSION_PROC_MARK=${OTHER} PATH=/bin
  221   220 /bin/sleep 30
  230     1 /bin/sleep 30
  240     1 python3 -m http.server 4021 HOME=/Users/x PATH=/bin
  250   200 /bin/sh -c FOO=1 cmd
  251   250 /bin/sleep 1
  300   200 bash session-proc-reaper.sh CLAUDE_SESSION_PROC_MARK=${M} PATH=/bin
  301   300 /bin/sh
  690   100 /bin/sh -c hook
  700   690 bash session-proc-end.sh PATH=/bin
  810     1 node /usr/local/lib/node_modules/@anthropic-ai/claude-code/cli.js PATH=/bin
  820   810 /bin/sh -c hook
  900     1 bash lonely.sh PATH=/bin
EOF
  cat >"$FIX/ps-comm.txt" <<'EOF'
  100 S /Users/x/.local/bin/claude
  200 S node
  201 S /bin/sh
  202 S esbuild
  203 S /bin/sleep
  210 S node
  211 S /bin/sh
  220 S node
  221 S /bin/sleep
  230 S /bin/sleep
  240 S /opt/homebrew/bin/python3
  250 S /bin/sh
  251 S /bin/sleep
  300 S bash
  301 S /bin/sh
  690 S /bin/sh
  700 S bash
  810 S node
  820 S /bin/sh
  900 S bash
EOF
  cat >"$FIX/lstart.txt" <<'EOF'
  100 Fri Sep 25 10:11:18 2026
  810 Wed Sep 23 09:00:00 2026
EOF
}

# reaper を source して関数を呼ぶ（main は走らない）。
reaper_fn() {
  bash -c '. "$REAPER"; "$@"' _ "$@"
}

wait_for_log() { # <pattern> <seconds>
  local i=0
  while [ "$i" -lt "$(( $2 * 5 ))" ]; do
    grep -q -- "$1" "$LOG" 2>/dev/null && return 0
    sleep 0.2
    i=$((i + 1))
  done
  return 1
}

# ---------------------------------------------------------------------------
# 1.1 止める対象の判定（固定 ps 出力）
# ---------------------------------------------------------------------------

@test "select: marked roots, unreadable descendants only, cut at readable-unmarked, self excluded" {
  make_fixture
  export SESSION_REAPER_PS_FIXTURE_DIR="$FIX"
  run reaper_fn srp_select_targets "$M" "300"
  echo "$output"
  [ "$status" -eq 0 ]
  pids=$(printf '%s\n' "$output" | awk '{print $1}' | sort -n | tr '\n' ' ')
  # 200: 目印あり / 201: 読めない子孫 / 202: 目印あり（読めない 201 の子）/ 203: 読めない子孫
  [ "$pids" = "200 201 202 203 " ]
}

@test "select: kind column distinguishes marked roots from unreadable descendants" {
  make_fixture
  export SESSION_REAPER_PS_FIXTURE_DIR="$FIX"
  run reaper_fn srp_select_targets "$M" "300"
  printf '%s\n' "$output" | grep -Eq '^200 mark 100 node$'
  printf '%s\n' "$output" | grep -Eq '^201 desc 200 /bin/sh$'
  printf '%s\n' "$output" | grep -Eq '^202 mark 201 esbuild$'
}

@test "select: empty mark cuts the subtree (node with empty mark and its /bin/sh stay)" {
  make_fixture
  export SESSION_REAPER_PS_FIXTURE_DIR="$FIX"
  run reaper_fn srp_select_targets "$M" ""
  run grep -Eq '^(210|211) ' <<<"$output"
  [ "$status" -ne 0 ]
}

@test "select: NAME= word in argv makes a platform binary readable, which cuts the search" {
  make_fixture
  export SESSION_REAPER_PS_FIXTURE_DIR="$FIX"
  run reaper_fn srp_select_targets "$M" ""
  run grep -Eq '^(250|251) ' <<<"$output"
  [ "$status" -ne 0 ]
}

@test "select: other mark, unmarked, and unreadable non-descendants are not selected" {
  make_fixture
  export SESSION_REAPER_PS_FIXTURE_DIR="$FIX"
  run reaper_fn srp_select_targets "$M" ""
  run grep -Eq '^(100|220|221|230|240) ' <<<"$output"
  [ "$status" -ne 0 ]
}

@test "select: without exclusion the self process is selected (exclusion is what keeps it out)" {
  make_fixture
  export SESSION_REAPER_PS_FIXTURE_DIR="$FIX"
  run reaper_fn srp_select_targets "$M" ""
  printf '%s\n' "$output" | grep -Eq '^300 mark '
  printf '%s\n' "$output" | grep -Eq '^301 desc '
  run reaper_fn srp_select_targets "$M" "300"
  run grep -Eq '^(300|301) ' <<<"$output"
  [ "$status" -ne 0 ]
}

@test "readable: defined as having at least one NAME= word (decided inside srp_select_targets)" {
  mkdir -p "$FIX"
  cat >"$FIX/ps-env.txt" <<EOF
  400     1 node root.js CLAUDE_SESSION_PROC_MARK=${M} PATH=/bin
  401   400 /bin/sh -c esbuild --service
  402   400 node server.js PATH=/bin
  403   400 /bin/sh -c FOO=1 cmd
  404   400 tool 1=2 a.b=c
EOF
  cat >"$FIX/ps-comm.txt" <<'EOF'
  400 node
  401 /bin/sh
  402 node
  403 /bin/sh
  404 tool
EOF
  export SESSION_REAPER_PS_FIXTURE_DIR="$FIX"
  run reaper_fn srp_select_targets "$M" ""
  [ "$status" -eq 0 ]
  # 401: NAME= の語なし -> 読めない -> 対象 / 402: PATH=/bin -> 読める -> 外れる
  # 403: FOO=1 -> 読める -> 外れる / 404: 1=2 と a.b=c は NAME= の形ではない -> 読めない -> 対象
  pids=$(printf '%s\n' "$output" | awk '{print $1}' | sort -n | tr '\n' ' ')
  [ "$pids" = "400 401 404 " ]
}

@test "select: zombie (stat=Z) descendants are not selected, same-shape stat=S rows are" {
  mkdir -p "$FIX"
  cat >"$FIX/ps-env.txt" <<EOF
  500     1 node root.js CLAUDE_SESSION_PROC_MARK=${M} PATH=/bin
  501   500 /bin/sh -c a
  502   500 /bin/sh -c a
  503   500 /bin/sh -c a
EOF
  cat >"$FIX/ps-comm.txt" <<'EOF'
  500 S node
  501 S /bin/sh
  502 Z /bin/sh
  503 Z+ (sh with space)
EOF
  export SESSION_REAPER_PS_FIXTURE_DIR="$FIX"
  run reaper_fn srp_select_targets "$M" ""
  [ "$status" -eq 0 ]
  pids=$(printf '%s\n' "$output" | awk '{print $1}' | sort -n | tr '\n' ' ')
  [ "$pids" = "500 501 " ]
}

@test "select: comm with spaces is kept whole after the stat column" {
  mkdir -p "$FIX"
  printf '  600     1 node root.js CLAUDE_SESSION_PROC_MARK=%s PATH=/bin\n  601   600 /bin/sh -c a\n' "$M" >"$FIX/ps-env.txt"
  printf '  600 Ss node\n  601 S+ /Applications/My App/helper\n' >"$FIX/ps-comm.txt"
  export SESSION_REAPER_PS_FIXTURE_DIR="$FIX"
  run reaper_fn srp_select_targets "$M" ""
  printf '%s\n' "$output" | grep -Fxq '601 desc 600 /Applications/My App/helper'
}

@test "sweep (fixture): zombie pid never appears in the log" {
  mkdir -p "$FIX"
  printf '  500     1 node root.js CLAUDE_SESSION_PROC_MARK=%s PATH=/bin\n  501   500 /bin/sh -c a\n  502   500 /bin/sh -c a\n' "$OTHER" >"$FIX/ps-env.txt"
  printf '  500 S node\n  501 S /bin/sh\n  502 Z /bin/sh\n' >"$FIX/ps-comm.txt"
  printf '  100 Fri Sep 25 10:11:18 2026\n' >"$FIX/lstart.txt"
  run env SESSION_REAPER_PS_FIXTURE_DIR="$FIX" "$REAPER" --sweep
  [ "$status" -eq 0 ]
  grep -Eq "DRY pid=501 " "$LOG"
  run grep -E "pid=502( |$)" "$LOG"
  [ "$status" -ne 0 ]
}

@test "ps: live listing is limited to the current user's processes (-U uid) with -E" {
  grep -Eq 'ps -U "\$\(id -u\)" -ww -E -o pid=,ppid=,command=' "$REAPER"
  grep -Eq 'ps -U "\$\(id -u\)" -o pid=,stat=,comm=' "$REAPER"
}

# ---------------------------------------------------------------------------
# 1.2 持ち主の Claude Code の見つけ方と start_token
# ---------------------------------------------------------------------------

@test "owner: walks parents to the native claude binary" {
  make_fixture
  export SESSION_REAPER_PS_FIXTURE_DIR="$FIX"
  run reaper_fn srp_find_owner 700
  [ "$status" -eq 0 ]
  [ "$output" = "100" ]
}

@test "owner: accepts node running @anthropic-ai/claude-code" {
  make_fixture
  export SESSION_REAPER_PS_FIXTURE_DIR="$FIX"
  run reaper_fn srp_find_owner 820
  [ "$status" -eq 0 ]
  [ "$output" = "810" ]
}

@test "owner: returns failure when no claude ancestor exists" {
  make_fixture
  export SESSION_REAPER_PS_FIXTURE_DIR="$FIX"
  run reaper_fn srp_find_owner 900
  [ "$status" -ne 0 ]
  [ -z "$output" ]
}

@test "mark: value is <pid>.<lstart without non-alphanumerics>" {
  make_fixture
  export SESSION_REAPER_PS_FIXTURE_DIR="$FIX"
  run reaper_fn srp_mark_for 100
  [ "$status" -eq 0 ]
  [ "$output" = "$M" ]
}

@test "start_token: identical under LC_TIME=ja_JP.UTF-8 and LC_ALL=C (live ps)" {
  wt_require_process_listing
  local ja c
  ja=$(LANG=ja_JP.UTF-8 LC_TIME=ja_JP.UTF-8 bash -c '. "$REAPER"; srp_start_token '"$$")
  c=$(LC_ALL=C bash -c '. "$REAPER"; srp_start_token '"$$")
  echo "ja=$ja c=$c"
  [ -n "$c" ]
  [ "$ja" = "$c" ]
  # 英語の曜日で始まる（LC_ALL=C の書式）
  printf '%s' "$c" | grep -Eq '^(Mon|Tue|Wed|Thu|Fri|Sat|Sun)[A-Z][a-z]{2}[0-9]+$'
}

@test "start_token: identical under TZ=JST-9 and TZ=UTC for the same process (live ps)" {
  wt_require_process_listing
  local jst utc
  jst=$(TZ=JST-9 bash -c '. "$REAPER"; srp_start_token '"$$")
  utc=$(TZ=UTC bash -c '. "$REAPER"; srp_start_token '"$$")
  echo "jst=$jst utc=$utc"
  [ -n "$utc" ]
  [ "$jst" = "$utc" ]
}

@test "start_token: empty for a pid that does not exist" {
  wt_require_process_listing
  run reaper_fn srp_start_token 999999
  [ -z "$output" ]
}

@test "reaper: sourcing does not run main" {
  run bash -c '. "$REAPER"; echo sourced-ok'
  [ "$status" -eq 0 ]
  [ "$output" = "sourced-ok" ]
  [ ! -e "$LOG" ]
}

# ---------------------------------------------------------------------------
# 1.3 目印付け（session-proc-mark.sh）
# ---------------------------------------------------------------------------

fresh_stamp() {
  mkdir -p "$LOGDIR"
  touch "$LOGDIR/session-devserver-cleanup.sweep-stamp"
}

@test "mark.sh: appends one export line to CLAUDE_ENV_FILE and keeps existing content" {
  make_fixture
  fresh_stamp
  local envf="${BATS_TEST_TMPDIR}/env"
  printf 'export FOO=1\n' >"$envf"
  run env SESSION_REAPER_PS_FIXTURE_DIR="$FIX" SESSION_REAPER_HOOK_PID=700 \
    CLAUDE_ENV_FILE="$envf" "$MARK_SH" </dev/null
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ "$(sed -n 1p "$envf")" = "export FOO=1" ]
  [ "$(sed -n 2p "$envf")" = "export CLAUDE_SESSION_PROC_MARK=${M}" ]
  [ "$(wc -l <"$envf" | tr -d ' ')" = "2" ]
}

@test "mark.sh: exported line reaches child processes of a shell that sources the file" {
  make_fixture
  fresh_stamp
  local envf="${BATS_TEST_TMPDIR}/env"
  : >"$envf"
  env SESSION_REAPER_PS_FIXTURE_DIR="$FIX" SESSION_REAPER_HOOK_PID=700 \
    CLAUDE_ENV_FILE="$envf" "$MARK_SH" </dev/null
  run bash -c ". '$envf'; sh -c 'printf %s \"\$CLAUDE_SESSION_PROC_MARK\"'"
  [ "$output" = "$M" ]
}

@test "mark.sh: CLAUDE_ENV_FILE unset -> no output, exit 0" {
  make_fixture
  fresh_stamp
  run env -u CLAUDE_ENV_FILE SESSION_REAPER_PS_FIXTURE_DIR="$FIX" SESSION_REAPER_HOOK_PID=700 \
    "$MARK_SH" </dev/null
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "mark.sh: owner not found -> env file untouched, logged, exit 0" {
  make_fixture
  fresh_stamp
  local envf="${BATS_TEST_TMPDIR}/env"
  printf 'export FOO=1\n' >"$envf"
  run env SESSION_REAPER_PS_FIXTURE_DIR="$FIX" SESSION_REAPER_HOOK_PID=900 \
    CLAUDE_ENV_FILE="$envf" "$MARK_SH" </dev/null
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ "$(cat "$envf")" = "export FOO=1" ]
  grep -q 'no-owner .*trigger=session-start' "$LOG"
}

@test "mark.sh: unwritable CLAUDE_ENV_FILE -> no output, exit 0" {
  make_fixture
  fresh_stamp
  run env SESSION_REAPER_PS_FIXTURE_DIR="$FIX" SESSION_REAPER_HOOK_PID=700 \
    CLAUDE_ENV_FILE="${BATS_TEST_TMPDIR}/no/such/dir/env" "$MARK_SH" </dev/null
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

# ---------------------------------------------------------------------------
# 1.6 掃除の間隔（スタンプファイルはログと同じディレクトリ）
# ---------------------------------------------------------------------------

@test "sweep interval: no stamp -> stamp is created next to the log and the sweep runs" {
  make_fixture
  run env SESSION_REAPER_PS_FIXTURE_DIR="$FIX" SESSION_REAPER_HOOK_PID=700 \
    SESSION_REAPER_SWEEP_INTERVAL_SECS=600 "$MARK_SH" </dev/null
  [ "$status" -eq 0 ]
  [ -f "$LOGDIR/session-devserver-cleanup.sweep-stamp" ]
  wait_for_log 'trigger=sweep' 10
}

@test "sweep interval: fresh stamp -> the sweep does not run" {
  make_fixture
  fresh_stamp
  run env SESSION_REAPER_PS_FIXTURE_DIR="$FIX" SESSION_REAPER_HOOK_PID=700 \
    SESSION_REAPER_SWEEP_INTERVAL_SECS=600 "$MARK_SH" </dev/null
  [ "$status" -eq 0 ]
  sleep 1
  run grep -q 'trigger=sweep' "$LOG"
  [ "$status" -ne 0 ]
}

@test "sweep interval: stamp older than the interval -> the sweep runs" {
  make_fixture
  fresh_stamp
  touch -t 202001010000 "$LOGDIR/session-devserver-cleanup.sweep-stamp"
  run env SESSION_REAPER_PS_FIXTURE_DIR="$FIX" SESSION_REAPER_HOOK_PID=700 \
    SESSION_REAPER_SWEEP_INTERVAL_SECS=600 "$MARK_SH" </dev/null
  [ "$status" -eq 0 ]
  wait_for_log 'trigger=sweep' 10
}

@test "sweep: targets only marks whose owner is gone (live owner's processes are kept)" {
  make_fixture
  run env SESSION_REAPER_PS_FIXTURE_DIR="$FIX" "$REAPER" --sweep
  [ "$status" -eq 0 ]
  cat "$LOG"
  # OTHER の持ち主 999 は存在しない -> 220（目印あり）と 221（読めない子孫）
  grep -Eq "DRY pid=220 comm=node mark=${OTHER} trigger=sweep" "$LOG"
  grep -Eq "DRY pid=221 comm=sleep mark=${OTHER} trigger=sweep" "$LOG"
  # M の持ち主 100 は同じ開始時刻で生きている -> 対象外
  run grep -Eq "mark=${M}" "$LOG"
  [ "$status" -ne 0 ]
}

@test "sweep: owner pid reused with a different start time counts as gone" {
  make_fixture
  printf '  100 Sat Sep 26 08:00:00 2026\n' >"$FIX/lstart.txt"
  run env SESSION_REAPER_PS_FIXTURE_DIR="$FIX" "$REAPER" --sweep
  [ "$status" -eq 0 ]
  grep -Eq "DRY pid=200 comm=node mark=${M} trigger=sweep" "$LOG"
}

@test "sweep: nothing to stop still leaves one 'none' line" {
  mkdir -p "$FIX"
  printf '  100     1 /Users/x/.local/bin/claude HOME=/x\n' >"$FIX/ps-env.txt"
  printf '  100 S claude\n' >"$FIX/ps-comm.txt"
  printf '  100 Fri Sep 25 10:11:18 2026\n' >"$FIX/lstart.txt"
  run env SESSION_REAPER_PS_FIXTURE_DIR="$FIX" "$REAPER" --sweep
  [ "$status" -eq 0 ]
  grep -Eq ' none .*trigger=sweep' "$LOG"
}

@test "sweep: empty ps comm list -> 'none' with reason=ps-comm-empty (not read env list as comm)" {
  make_fixture
  : >"$FIX/ps-comm.txt"
  printf '  100 Sat Sep 26 08:00:00 2026\n' >"$FIX/lstart.txt"
  run env SESSION_REAPER_PS_FIXTURE_DIR="$FIX" "$REAPER" --sweep
  [ "$status" -eq 0 ]
  grep -Eq 'none .*reason=ps-comm-empty' "$LOG"
}

@test "session-end (fixture): owner alive after the wait -> nothing stopped, 'none' logged" {
  make_fixture
  run env SESSION_REAPER_PS_FIXTURE_DIR="$FIX" SESSION_REAPER_OWNER_WAIT_SECS=0 \
    "$REAPER" --session-end "$M"
  [ "$status" -eq 0 ]
  grep -Eq " none mark=${M} trigger=session-end reason=owner-alive" "$LOG"
  run grep -q 'DRY' "$LOG"
  [ "$status" -ne 0 ]
}

@test "session-end: malformed mark is refused without stopping anything" {
  make_fixture
  run env SESSION_REAPER_PS_FIXTURE_DIR="$FIX" "$REAPER" --session-end "bad mark"
  [ "$status" -ne 0 ]
  run grep -q 'DRY' "$LOG"
  [ "$status" -ne 0 ]
}

@test "log: rotates to one .1 generation above 1MB" {
  mkdir -p "$LOGDIR"
  head -c 1100000 /dev/zero | tr '\0' 'x' >"$LOG"
  run reaper_fn srp_log "none mark=- trigger=sweep"
  [ -f "$LOG.1" ]
  [ "$(wc -l <"$LOG" | tr -d ' ')" = "1" ]
}

@test "log: directory falls back to ~/.claude/logs when CLAUDE_PLUGIN_DATA is unset" {
  run env -u SESSION_REAPER_LOG_DIR -u CLAUDE_PLUGIN_DATA HOME=/nonexistent-home \
    bash -c '. "$REAPER"; srp_log_dir'
  [ "$output" = "/nonexistent-home/.claude/logs" ]
  run env -u SESSION_REAPER_LOG_DIR CLAUDE_PLUGIN_DATA=/pd bash -c '. "$REAPER"; srp_log_dir'
  [ "$output" = "/pd" ]
}

# ---------------------------------------------------------------------------
# 1.4 / 1.5 実プロセス（このテストが起動したものだけが対象）
# ---------------------------------------------------------------------------

# 偽の持ち主を起動する。macOS の ps -o comm= は argv[0] を返すので、exec -a で comm を claude にする
# （/bin/sleep を claude の名前で複製すると署名の検査で即 KILL される）。Linux の comm は argv[0] ではなく
# 実行したファイル名なので、/bin/sleep を claude という名前で複製して起動する。
start_fake_owner() {
  if [ "$(uname -s)" = Darwin ]; then
    ( wt_close_inherited_fds && exec -a "${BATS_TEST_TMPDIR}/bin/claude" /bin/sleep 300 ) &
  else
    mkdir -p "${BATS_TEST_TMPDIR}/bin"
    cp /bin/sleep "${BATS_TEST_TMPDIR}/bin/claude"
    ( wt_close_inherited_fds && exec "${BATS_TEST_TMPDIR}/bin/claude" 300 ) &
  fi
  OWNER_PID=$!
  wt_track_pid "$OWNER_PID"
  sleep 0.3
  REAL_MARK="${OWNER_PID}.$(bash -c '. "$REAPER"; srp_start_token '"$OWNER_PID")"
  export OWNER_PID REAL_MARK
}

# python3 を目印の値 $1 で起動し PID を $2 の名前の変数に入れる。$3 が ignore なら TERM を無視する。
start_py() { # <mark-value> <varname> [ignore]
  local code='import time; time.sleep(300)'
  [ "${3:-}" = ignore ] && code='import signal, time; signal.signal(signal.SIGTERM, signal.SIG_IGN); time.sleep(300)'
  ( wt_close_inherited_fds && CLAUDE_SESSION_PROC_MARK="$1" exec python3 -c "$code" ) &
  local pid=$!
  wt_track_pid "$pid"
  eval "$2=$pid"
}

# python3 の環境変数が ps -E で読めるまで待つ。読めない環境なら skip。
require_env_visible() { # <pid>
  local i=0
  while [ "$i" -lt 25 ]; do
    if ps -ww -E -o command= -p "$1" 2>/dev/null | grep -q 'CLAUDE_SESSION_PROC_MARK='; then
      return 0
    fi
    sleep 0.2
    i=$((i + 1))
  done
  skip "environment of python3 is not readable via ps -E"
}

alive() { kill -0 "$1" 2>/dev/null; }

@test "real: owner still alive -> session-end stops nothing" {
  wt_require_process_listing
  command -v python3 >/dev/null 2>&1 || skip "python3 unavailable"
  start_fake_owner
  start_py "$REAL_MARK" P1
  require_env_visible "$P1"
  run env SESSION_REAPER_OWNER_WAIT_SECS=1 "$REAPER" --session-end "$REAL_MARK"
  [ "$status" -eq 0 ]
  alive "$P1"
  grep -Eq " none mark=${REAL_MARK} trigger=session-end reason=owner-alive" "$LOG"
}

@test "real: after owner exits, marked python3 stops, empty-mark python3 stays, TERM-ignoring one is KILLed, all logged" {
  wt_require_process_listing
  command -v python3 >/dev/null 2>&1 || skip "python3 unavailable"
  start_fake_owner
  start_py "$REAL_MARK" P1
  start_py "" P2
  start_py "$REAL_MARK" P3 ignore
  require_env_visible "$P1"
  require_env_visible "$P2"
  require_env_visible "$P3"
  sleep 0.5   # TERM を無視する設定が効くまで待つ
  kill -KILL "$OWNER_PID"
  sleep 0.2
  run env SESSION_REAPER_OWNER_WAIT_SECS=5 SESSION_REAPER_TERM_GRACE_SECS=1 \
    "$REAPER" --session-end "$REAL_MARK"
  [ "$status" -eq 0 ]
  cat "$LOG"
  sleep 0.3
  run alive "$P1"; [ "$status" -ne 0 ]
  run alive "$P3"; [ "$status" -ne 0 ]
  alive "$P2"
  grep -Eq " TERM pid=${P1} comm=[^ ]+ mark=${REAL_MARK} trigger=session-end" "$LOG"
  grep -Eq " KILL pid=${P3} comm=[^ ]+ mark=${REAL_MARK} trigger=session-end" "$LOG"
  run grep -Eq "pid=${P2} " "$LOG"
  [ "$status" -ne 0 ]
}

@test "real: an unreadable child (/bin/sleep) of a marked python3 is stopped, not orphaned by its parent's TERM" {
  wt_require_process_listing
  command -v python3 >/dev/null 2>&1 || skip "python3 unavailable"
  start_fake_owner
  ( wt_close_inherited_fds && CLAUDE_SESSION_PROC_MARK="$REAL_MARK" \
      exec python3 -c 'import subprocess, time; subprocess.Popen(["/bin/sleep", "300"]); time.sleep(300)' ) &
  P1=$!
  wt_track_pid "$P1"
  # 子の sleep は skip より先に記録する（環境変数が読めず skip すると、teardown で親だけ止まり子が残る）
  local i=0 C1=""
  while [ -z "$C1" ] && [ "$i" -lt 25 ]; do
    C1=$(pgrep -P "$P1" sleep | head -1)
    sleep 0.2
    i=$((i + 1))
  done
  [ -n "$C1" ]
  wt_track_pid "$C1"
  require_env_visible "$P1"
  kill -KILL "$OWNER_PID"
  sleep 0.2
  run env SESSION_REAPER_OWNER_WAIT_SECS=5 SESSION_REAPER_TERM_GRACE_SECS=1 \
    "$REAPER" --session-end "$REAL_MARK"
  [ "$status" -eq 0 ]
  cat "$LOG"
  sleep 0.3
  run alive "$P1"; [ "$status" -ne 0 ]
  run alive "$C1"; [ "$status" -ne 0 ]
  grep -Eq " TERM pid=${C1} comm=sleep mark=${REAL_MARK} trigger=session-end" "$LOG"
}

@test "real: session-end hook returns within 1.5s and the detached reaper survives killing the hook's process group" {
  wt_require_process_listing
  command -v python3 >/dev/null 2>&1 || skip "python3 unavailable"
  command -v perl >/dev/null 2>&1 || skip "perl unavailable"
  start_fake_owner
  start_py "$REAL_MARK" P1
  require_env_visible "$P1"

  # フックを新しいプロセスグループの中で起動し、戻ったらグループごと KILL する。
  local grp="${BATS_TEST_TMPDIR}/grp" t0 t1
  t0=$(perl -MTime::HiRes=time -e 'printf "%.3f", time')
  ( wt_close_inherited_fds && SESSION_REAPER_HOOK_PID="$OWNER_PID" SESSION_REAPER_OWNER_WAIT_SECS=20 \
      SESSION_REAPER_TERM_GRACE_SECS=1 GRP="$grp" \
      exec perl -e 'setpgrp(0,0); open(my $f,">",$ENV{GRP}) or die; print $f $$; close $f;
                    system(@ARGV); exit($? >> 8)' -- "$END_SH" </dev/null )
  t1=$(perl -MTime::HiRes=time -e 'printf "%.3f", time')
  perl -e 'exit(($ARGV[1] - $ARGV[0]) < 1.5 ? 0 : 1)' "$t0" "$t1"
  kill -KILL "-$(cat "$grp")" 2>/dev/null || true

  # 後始末は持ち主の終了を待って生きている
  sleep 0.5
  pgrep -f "session-proc-reaper.sh --session-end ${REAL_MARK}" >/dev/null
  alive "$P1"

  # 持ち主が終わると後始末が止める
  kill -KILL "$OWNER_PID"
  wait_for_log "TERM pid=${P1} " 15
  local i=0
  while alive "$P1" && [ "$i" -lt 25 ]; do sleep 0.2; i=$((i + 1)); done
  run alive "$P1"; [ "$status" -ne 0 ]
  grep -Eq " TERM pid=${P1} comm=[^ ]+ mark=${REAL_MARK} trigger=session-end" "$LOG"
}

@test "real: the detached reaper does not carry CLAUDE_SESSION_PROC_MARK" {
  wt_require_process_listing
  start_fake_owner
  ( wt_close_inherited_fds && CLAUDE_SESSION_PROC_MARK="$REAL_MARK" SESSION_REAPER_HOOK_PID="$OWNER_PID" \
      SESSION_REAPER_OWNER_WAIT_SECS=20 exec "$END_SH" </dev/null )
  local rp="" i=0
  while [ -z "$rp" ] && [ "$i" -lt 25 ]; do
    rp=$(pgrep -f "session-proc-reaper.sh --session-end ${REAL_MARK}" | head -1)
    sleep 0.2; i=$((i + 1))
  done
  [ -n "$rp" ]
  # Linux の ps -E では環境変数が読めず、読めないまま「持っていない」と通ってしまうので /proc を読む
  if [ -r "/proc/$rp/environ" ]; then
    run bash -c "tr '\\0' '\\n' </proc/$rp/environ | grep -q '^CLAUDE_SESSION_PROC_MARK='"
  else
    run bash -c "ps -ww -E -o command= -p $rp | grep -q 'CLAUDE_SESSION_PROC_MARK='"
  fi
  [ "$status" -ne 0 ]
}

# ---------------------------------------------------------------------------
# 2 記録（PostToolUse で裏に回った Bash のシェルの子孫を記録する）
# ---------------------------------------------------------------------------

# 持ち主がもういない目印（555 は lstart.txt に無い）
GONE_MARK="555.FriSep251011182026"

# ツールのシェルを含む固定出力。400 は `tail | grep` を裏で走らせたシェル（読めない子 401・402、
# 目印を空にした node 403 とその子 404、目印を持つ node 405 とその子 406）。410/415 は `make test` と
# `maketest`、420 は引用符と改行を含むコマンド、430/431 は同じコマンドの並行起動、440 はグループの
# リーダーでないもの、450 は持ち主の子でないもの、460 は空白の数だけが違うもの、470 は目印を
# 空にして OS 付属のコマンドを起動したもの。
make_tool_fixture() {
  rm -rf "$FIX"
  mkdir -p "$FIX"
  cat >"$FIX/ps-args.txt" <<'EOF'
  100     1   100 /Users/x/.local/bin/claude
  400   100   400 /bin/zsh -c source /Users/x/.claude/shell-snapshots/snap.sh 2>/dev/null || true && export CLAUDE_SESSION_PROC_MARK=100.FriSep251011182026 && eval 'tail -n +1 -f /s/t.log | grep -m1 DONE' < /dev/null && pwd -P >| /tmp/claude-1-cwd
  410   100   410 /bin/zsh -c export X=1 && eval 'make test' < /dev/null && pwd -P >| /tmp/claude-2-cwd
  415   100   415 /bin/zsh -c export X=1 && eval 'maketest' < /dev/null && pwd -P >| /tmp/claude-3-cwd
  420   100   420 /bin/zsh -c export X=1 && eval 'echo '"'"'a b'"'"'\012sleep 60' < /dev/null && pwd -P >| /tmp/claude-4-cwd
  430   100   430 /bin/zsh -c export X=1 && eval 'sleep 77' < /dev/null && pwd -P >| /tmp/claude-5-cwd
  431   100   431 /bin/zsh -c export X=1 && eval 'sleep 77' < /dev/null && pwd -P >| /tmp/claude-6-cwd
  440   100   400 /bin/zsh -c export X=1 && eval 'sleep 88' < /dev/null && pwd -P >| /tmp/claude-7-cwd
  450   999   450 /bin/zsh -c export X=1 && eval 'sleep 99' < /dev/null && pwd -P >| /tmp/claude-8-cwd
  460   100   460 /bin/zsh -c export X=1 && eval 'printf x;  sleep 66' < /dev/null && pwd -P >| /tmp/claude-9-cwd
  470   100   470 /bin/zsh -c export X=1 && eval 'CLAUDE_SESSION_PROC_MARK= nohup /bin/sleep 55' < /dev/null && pwd -P >| /tmp/claude-10-cwd
  690   100   690 /bin/sh -c hook
  700   690   690 bash session-proc-mark.sh
EOF
  cat >"$FIX/ps-env.txt" <<EOF
  100     1 /Users/x/.local/bin/claude HOME=/Users/x PATH=/bin
  400   100 /bin/zsh -c export CLAUDE_SESSION_PROC_MARK=${M} && eval tail
  401   400 /usr/bin/tail -n +1 -f /s/t.log
  402   400 /usr/bin/grep -m1 DONE
  403   400 node empty.js CLAUDE_SESSION_PROC_MARK= PATH=/bin
  404   403 /bin/sleep 30
  405   400 node dev.js CLAUDE_SESSION_PROC_MARK=${M} PATH=/bin
  406   405 /bin/sh -c esbuild
  410   100 /bin/zsh -c export X=1 && eval make test
  411   410 /usr/bin/make test
  415   100 /bin/zsh -c export X=1 && eval maketest
  416   415 /usr/bin/make
  420   100 /bin/zsh -c export X=1 && eval echo
  421   420 /bin/sleep 60
  430   100 /bin/zsh -c export X=1 && eval sleep 77
  432   430 /bin/sleep 77
  431   100 /bin/zsh -c export X=1 && eval sleep 77
  433   431 /bin/sleep 77
  440   100 /bin/zsh -c export X=1 && eval sleep 88
  441   440 /bin/sleep 88
  450   999 /bin/zsh -c export X=1 && eval sleep 99
  451   450 /bin/sleep 99
  460   100 /bin/zsh -c export X=1 && eval printf
  461   460 /bin/sleep 66
  470   100 /bin/zsh -c export X=1 && eval sleep 55
  471   470 /bin/sleep 55
  690   100 /bin/sh -c hook
  700   690 bash session-proc-mark.sh PATH=/bin
EOF
  : >"$FIX/ps-comm.txt"
  : >"$FIX/lstart.txt"
  local p c
  for p in 100:/Users/x/.local/bin/claude 400:/bin/zsh 401:/usr/bin/tail 402:/usr/bin/grep 403:node \
    404:/bin/sleep 405:node 406:/bin/sh 410:/bin/zsh 411:/usr/bin/make 415:/bin/zsh 416:/usr/bin/make \
    420:/bin/zsh 421:/bin/sleep 430:/bin/zsh 432:/bin/sleep 431:/bin/zsh 433:/bin/sleep 440:/bin/zsh \
    441:/bin/sleep 450:/bin/zsh 451:/bin/sleep 460:/bin/zsh 461:/bin/sleep 470:/bin/zsh 471:/bin/sleep 690:/bin/sh 700:bash; do
    c=${p#*:}; p=${p%%:*}
    printf '  %s S %s\n' "$p" "$c" >>"$FIX/ps-comm.txt"
    if [ "$p" = 100 ]; then
      printf '  100 Fri Sep 25 10:11:18 2026\n' >>"$FIX/lstart.txt"
    else
      printf '  %s Fri Dec  4 10:%02d:00 2026\n' "$p" "$((p % 60))" >>"$FIX/lstart.txt"
    fi
  done
  export SESSION_REAPER_PS_FIXTURE_DIR="$FIX"
}

# 固定出力での開始時刻
tok() { reaper_fn srp_start_token "$1"; }

# コマンド $1 を記録する（持ち主 100、目印 M、持ち主の欄 $2）
record_cmd() { # <command> <agent>
  local cmdf="${BATS_TEST_TMPDIR}/cmd"
  printf '%s' "$1" >"$cmdf"
  reaper_fn srp_record "$M" 100 "$2" "$cmdf"
}

LEDGER() { printf '%s/session-proc-ledger/%s' "$LOGDIR" "${1:-$M}"; }

@test "record: exactly one matching shell -> its unreadable descendants are recorded with the agent" {
  make_tool_fixture
  run record_cmd 'tail -n +1 -f /s/t.log | grep -m1 DONE' a1
  [ "$status" -eq 0 ]
  cat "$(LEDGER)"
  [ "$(wc -l <"$(LEDGER)" | tr -d ' ')" = 2 ]
  grep -qx "401 $(tok 401) 400 $(tok 400) a1 /usr/bin/tail" "$(LEDGER)"
  grep -qx "402 $(tok 402) 400 $(tok 400) a1 /usr/bin/grep" "$(LEDGER)"
  # 記録できたときはログに書かない
  [ ! -s "$LOG" ]
}

@test "record: the shell itself, empty-mark child and its subtree, marked node and its /bin/sh are not recorded" {
  make_tool_fixture
  record_cmd 'tail -n +1 -f /s/t.log | grep -m1 DONE' a1
  for p in 400 403 404 405 406; do
    run grep -q "^$p " "$(LEDGER)"
    [ "$status" -ne 0 ]
  done
}

@test "record: two shells with the same command -> all descendants recorded with owner '-'" {
  make_tool_fixture
  record_cmd 'sleep 77' a1
  cat "$(LEDGER)"
  grep -q "^432 .* 430 .* - /bin/sleep$" "$(LEDGER)"
  grep -q "^433 .* 431 .* - /bin/sleep$" "$(LEDGER)"
  run grep -q ' a1 ' "$(LEDGER)"
  [ "$status" -ne 0 ]
}

@test "record: no shell -> record-miss logged, nothing recorded" {
  make_tool_fixture
  record_cmd 'sleep 5' a1
  [ ! -e "$(LEDGER)" ]
  grep -q "record-miss mark=${M} agent=a1 trigger=post-tool-use" "$LOG"
}

@test "record: 'make' does not match a shell running 'make test' or 'maketest'" {
  make_tool_fixture
  record_cmd 'make' main
  [ ! -e "$(LEDGER)" ]
  grep -q "record-miss mark=${M} agent=main" "$LOG"
  # 逆向きも含みで一致しない: 'make test' は 'make test' のシェルにだけ当たる
  record_cmd 'make test' main
  grep -q "^411 " "$(LEDGER)"
  run grep -q "^416 " "$(LEDGER)"
  [ "$status" -ne 0 ]
}

@test "record: command with quotes and a newline matches the shell's quoted form" {
  make_tool_fixture
  record_cmd "echo 'a b'
sleep 60" a1
  grep -q "^421 .* 420 .* a1 /bin/sleep$" "$(LEDGER)"
  [ "$(wc -l <"$(LEDGER)" | tr -d ' ')" = 1 ]
}

# 固定出力にツールのシェル $1（引数の eval の中身は $2）と、その子の tail（$1 + 1）を足す
add_tool_shell() { # <pid> <quoted command>
  local c=$(($1 + 1))
  printf "  %s   100   %s /bin/zsh -c export X=1 && eval '%s' < /dev/null && pwd -P >| /tmp/claude-x-cwd\n" "$1" "$1" "$2" >>"$FIX/ps-args.txt"
  printf '  %s   100 /bin/zsh -c export X=1 && eval tail\n  %s   %s /usr/bin/tail -f x\n' "$1" "$c" "$1" >>"$FIX/ps-env.txt"
  printf '  %s S /bin/zsh\n  %s S /usr/bin/tail\n' "$1" "$c" >>"$FIX/ps-comm.txt"
  printf '  %s Fri Dec  4 11:00:00 2026\n  %s Fri Dec  4 11:00:01 2026\n' "$1" "$c" >>"$FIX/lstart.txt"
}

@test "record: a shell whose command differs only in whitespace or quotes is another command -> record-miss" {
  make_tool_fixture
  local q="'\"'\"'"
  add_tool_shell 480 "tail -f ${q}ab${q}"
  add_tool_shell 482 'tail -f "a b"'
  add_tool_shell 484 'tail -f a b'
  local n=0 cmd
  for cmd in "tail -f 'a b'" 'tail -f ab' 'tail -f "ab"' 'tail -f a  b' 'tail -f a
b' 'printf x; sleep 66'; do
    n=$((n + 1))
    record_cmd "$cmd" a1
    echo "cmd=$cmd"
    [ ! -e "$(LEDGER)" ]
    [ "$(grep -c 'record-miss' "$LOG")" = "$n" ]
  done
}

@test "record: quotes, tab, newline, backslashes, non-ASCII and surrounding spaces match the shell's quoted form exactly" {
  make_tool_fixture
  # ps が実際に出す形: ' は '"'"'、タブは \011、改行は \012。バックスラッシュと日本語はそのまま
  local q="'\"'\"'"
  add_tool_shell 480 "  tail -f ${q}a  \"b\"${q}\\011\\\\ \\n 日本語 ✅\\012true  "
  record_cmd "$(printf '  tail -f \047a  "b"\047\t\\\\ \\n 日本語 ✅\ntrue  ')" a1
  cat "$FIX/ps-args.txt" "$LOG" 2>/dev/null | tail -2
  grep -q "^481 .* 480 .* a1 /usr/bin/tail$" "$(LEDGER)"
}

# 関数 $1 の実行が終わった直後に、固定出力の PID $2 の開始時刻を別のものに変えてから記録する
# （一覧を取ったあとに PID が別のプロセスに渡った状態）
record_with_reuse_after() { # <function> <pid>
  local cmdf="${BATS_TEST_TMPDIR}/cmd"
  printf '%s' 'tail -n +1 -f /s/t.log | grep -m1 DONE' >"$cmdf"
  bash -c '. "$REAPER"
    eval "orig_$(declare -f "$1")"
    eval "$1() { orig_$1 \"\$@\"; reuse; }"
    P=$2
    reuse() {
      sed "s/^  $P .*/  $P Sat Jan  2 03:04:05 2027/" "$FIX/lstart.txt" >"$FIX/lstart.new"
      mv "$FIX/lstart.new" "$FIX/lstart.txt"
    }
    srp_record "$3" 100 a1 "$4"' _ "$1" "$2" "$M" "$cmdf"
}

@test "record: the start time is the one in the listing that identified the descendant, not a later read" {
  make_tool_fixture
  local before
  before=$(tok 401)
  record_with_reuse_after srp_select_shell_descendants 401
  cat "$(LEDGER)"
  [ "$(tok 401)" != "$before" ]
  grep -q "^401 ${before} 400 .* a1 /usr/bin/tail$" "$(LEDGER)"
}

@test "record: a shell pid reused after it was matched does not lend its descendants" {
  make_tool_fixture
  record_with_reuse_after srp_find_tool_shells 400
  [ ! -e "$(LEDGER)" ]
}

@test "record: a command that clears the mark itself is not recorded (its OS-bundled child is unreadable)" {
  make_tool_fixture
  run record_cmd 'CLAUDE_SESSION_PROC_MARK= nohup /bin/sleep 55' a1
  [ "$status" -eq 0 ]
  [ ! -e "$(LEDGER)" ]
}

@test "record: a non-leader shell and a shell under another parent are not candidates" {
  make_tool_fixture
  record_cmd 'sleep 88' a1
  record_cmd 'sleep 99' a1
  [ ! -e "$(LEDGER)" ]
  [ "$(grep -c 'record-miss' "$LOG")" = 2 ]
}

# --- mark.sh（PostToolUse） ---

post_input() { # <shape>
  local cmd='tail -n +1 -f /s/t.log | grep -m1 DONE'
  case "$1" in
    fg)      printf '{"session_id":"s","hook_event_name":"PostToolUse","tool_name":"Bash","tool_input":{"command":"%s","description":"x"},"tool_response":{"stdout":"","stderr":"","interrupted":false}}' "$cmd" ;;
    spaced)  printf '{"session_id":"s","hook_event_name": "PostToolUse","tool_name":"Bash","tool_input":{"command":"%s","run_in_background": true},"tool_response":{"stdout":""},"agent_id":"a1"}' "$cmd" ;;
    compact) printf '{"session_id":"s","hook_event_name":"PostToolUse","tool_name":"Bash","tool_input":{"command":"%s","run_in_background":true},"tool_response":{"stdout":""},"agent_id":"a1"}' "$cmd" ;;
    taskid)  printf '{"session_id":"s","hook_event_name":"PostToolUse","tool_name":"Bash","tool_input":{"command":"%s","timeout":120000},"tool_response":{"stdout":"partial","backgroundTaskId":"b1x2","timedOutAfterMs":120000}}' "$cmd" ;;
    fakebg)  printf '{"session_id":"s","hook_event_name":"PostToolUse","tool_name":"Bash","tool_input":{"command":"echo \\"run_in_background\\":true","run_in_background":false},"tool_response":{"stdout":""}}' ;;
  esac
}

@test "mark.sh PostToolUse: foreground call writes nothing, outputs nothing, exit 0" {
  make_tool_fixture
  run env SESSION_REAPER_HOOK_PID=700 "$MARK_SH" < <(post_input fg)
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ ! -e "$(LEDGER)" ]
  [ ! -e "$LOG" ]
  [ ! -e "$LOGDIR/session-devserver-cleanup.sweep-stamp" ]
}

@test "mark.sh PostToolUse: 'run_in_background' in the text but false in JSON -> nothing recorded" {
  make_tool_fixture
  run env SESSION_REAPER_HOOK_PID=700 "$MARK_SH" < <(post_input fakebg)
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ ! -e "$(LEDGER)" ]
}

@test "mark.sh PostToolUse: spaced, compact and backgroundTaskId inputs are recorded silently" {
  make_tool_fixture
  local shape
  for shape in spaced compact taskid; do
    rm -rf "$LOGDIR"
    run env SESSION_REAPER_HOOK_PID=700 "$MARK_SH" < <(post_input "$shape")
    [ "$status" -eq 0 ]
    [ -z "$output" ]
    echo "shape=$shape"; cat "$(LEDGER)"
    grep -q "^401 .* 400 .* /usr/bin/tail$" "$(LEDGER)"
    grep -q "^402 .* 400 .* /usr/bin/grep$" "$(LEDGER)"
    # PostToolUse では掃除のスタンプを見ない（作らない）
    [ ! -e "$LOGDIR/session-devserver-cleanup.sweep-stamp" ]
  done
  # agent_id があれば持ち主の欄に、無ければ main
  grep -q ' main /usr/bin/tail$' "$(LEDGER)"
}

@test "mark.sh PostToolUse: agent_id is written to the owner column" {
  make_tool_fixture
  env SESSION_REAPER_HOOK_PID=700 "$MARK_SH" < <(post_input compact)
  grep -q ' a1 /usr/bin/tail$' "$(LEDGER)"
}

# ---------------------------------------------------------------------------
# 3 記録からの停止（固定出力。信号は送らず DRY 行だけ）
# ---------------------------------------------------------------------------

@test "ledger session-end: owner gone -> recorded pids with the same start time are stopped, ledger removed" {
  make_tool_fixture
  mkdir -p "$LOGDIR/session-proc-ledger"
  printf '401 %s 400 %s a1 /usr/bin/tail\n402 WrongTok 400 %s a1 /usr/bin/grep\n' \
    "$(tok 401)" "$(tok 400)" "$(tok 400)" >"$(LEDGER "$GONE_MARK")"
  run env SESSION_REAPER_OWNER_WAIT_SECS=0 "$REAPER" --session-end "$GONE_MARK"
  [ "$status" -eq 0 ]
  cat "$LOG"
  grep -q "DRY pid=401 comm=tail mark=${GONE_MARK} trigger=session-end" "$LOG"
  run grep -q "pid=402 " "$LOG"
  [ "$status" -ne 0 ]
  [ ! -e "$(LEDGER "$GONE_MARK")" ]
}

@test "ledger session-end: owner alive -> nothing stopped and the ledger is kept" {
  make_tool_fixture
  mkdir -p "$LOGDIR/session-proc-ledger"
  printf '401 %s 400 %s a1 /usr/bin/tail\n' "$(tok 401)" "$(tok 400)" >"$(LEDGER)"
  run env SESSION_REAPER_OWNER_WAIT_SECS=0 "$REAPER" --session-end "$M"
  [ "$status" -eq 0 ]
  grep -q "none mark=${M} trigger=session-end reason=owner-alive" "$LOG"
  run grep -q "DRY" "$LOG"
  [ "$status" -ne 0 ]
  [ -s "$(LEDGER)" ]
}

@test "ledger sweep: a ledger of a gone owner is processed even without marked processes; live owner's is kept" {
  make_tool_fixture
  mkdir -p "$LOGDIR/session-proc-ledger"
  printf '421 %s 420 %s main /bin/sleep\n' "$(tok 421)" "$(tok 420)" >"$(LEDGER "$GONE_MARK")"
  printf '401 %s 400 %s a1 /usr/bin/tail\n' "$(tok 401)" "$(tok 400)" >"$(LEDGER)"
  run "$REAPER" --sweep
  [ "$status" -eq 0 ]
  cat "$LOG"
  grep -q "DRY pid=421 comm=sleep mark=${GONE_MARK} trigger=sweep" "$LOG"
  run grep -q "pid=401 " "$LOG"
  [ "$status" -ne 0 ]
  [ ! -e "$(LEDGER "$GONE_MARK")" ]
  [ -s "$(LEDGER)" ]
}

@test "ledger merge: a desc pid with a valid record becomes the ledger row in place; mark and stale rows stay" {
  make_tool_fixture
  mkdir -p "$LOGDIR/session-proc-ledger"
  {
    printf '401 %s 400 %s a1 /usr/bin/tail\n' "$(tok 401)" "$(tok 400)"
    printf '402 WrongTok 400 %s a1 /usr/bin/grep\n' "$(tok 400)"
    printf '405 %s 400 %s a1 node\n' "$(tok 405)" "$(tok 400)"
    printf '421 %s 420 %s a1 /bin/sleep\n' "$(tok 421)" "$(tok 420)"
  } >"$(LEDGER)"
  run reaper_fn srp_merge_ledger_targets "402 desc 400 /usr/bin/grep
401 desc 400 /usr/bin/tail
405 mark 400 node
400 mark 100 /bin/zsh" "$(LEDGER)" ""
  echo "$output"
  [ "$status" -eq 0 ]
  [ "$output" = "421 ledger $(tok 421) /bin/sleep
402 desc 400 /usr/bin/grep
401 ledger $(tok 401) /usr/bin/tail
405 mark 400 node
400 mark 100 /bin/zsh" ]
}

# ---------------------------------------------------------------------------
# 4 サブエージェント終了時の停止
# ---------------------------------------------------------------------------

# a1 のシェルが終わった記録（421。シェル 499 は一覧に無い）、a1 のシェルが生きている記録（401）、
# main・-・a2 のシェルが終わった記録
write_subagent_ledger() {
  mkdir -p "$LOGDIR/session-proc-ledger"
  {
    printf '401 %s 400 %s a1 /usr/bin/tail\n' "$(tok 401)" "$(tok 400)"
    printf '421 %s 499 GoneShellTok a1 /bin/sleep\n' "$(tok 421)"
    printf '432 %s 499 GoneShellTok main /bin/sleep\n' "$(tok 432)"
    printf '433 %s 499 GoneShellTok - /bin/sleep\n' "$(tok 433)"
    printf '441 %s 499 GoneShellTok a2 /bin/sleep\n' "$(tok 441)"
  } >"$(LEDGER)"
}

@test "subagent-stop: only a1's records whose shell is gone are stopped; ledger untouched" {
  make_tool_fixture
  write_subagent_ledger
  local before
  before=$(cat "$(LEDGER)")
  run "$REAPER" --subagent-stop "$M" a1
  [ "$status" -eq 0 ]
  cat "$LOG"
  grep -q "DRY pid=421 comm=sleep mark=${M} trigger=subagent-stop" "$LOG"
  [ "$(grep -c 'DRY' "$LOG")" = 1 ]
  [ "$(cat "$(LEDGER)")" = "$before" ]
}

@test "subagent-stop: no records for the agent -> nothing logged" {
  make_tool_fixture
  write_subagent_ledger
  run "$REAPER" --subagent-stop "$M" a9
  [ "$status" -eq 0 ]
  [ ! -e "$LOG" ]
}

@test "subagent-stop: records exist but nothing to stop -> one 'none' line with trigger=subagent-stop" {
  make_tool_fixture
  mkdir -p "$LOGDIR/session-proc-ledger"
  printf '401 %s 400 %s a1 /usr/bin/tail\n' "$(tok 401)" "$(tok 400)" >"$(LEDGER)"
  run "$REAPER" --subagent-stop "$M" a1
  [ "$status" -eq 0 ]
  grep -q "none mark=${M} agent=a1 trigger=subagent-stop" "$LOG"
}

@test "subagent-stop: malformed agent_id or reserved values are refused" {
  make_tool_fixture
  for a in main - '' 'a b'; do
    run "$REAPER" --subagent-stop "$M" "$a"
    [ "$status" -eq 2 ]
  done
}

@test "end.sh SubagentStop: detached stop for the agent, returns within 1.5s" {
  make_tool_fixture
  write_subagent_ledger
  local t0 t1
  t0=$(perl -MTime::HiRes=time -e 'printf "%.3f", time')
  run env SESSION_REAPER_HOOK_PID=700 "$END_SH" \
    < <(printf '{"session_id":"s","hook_event_name":"SubagentStop","agent_id":"a1","agent_type":"x","stop_hook_active":false}')
  t1=$(perl -MTime::HiRes=time -e 'printf "%.3f", time')
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  perl -e 'exit(($ARGV[1] - $ARGV[0]) < 1.5 ? 0 : 1)' "$t0" "$t1"
  wait_for_log "DRY pid=421 comm=sleep mark=${M} trigger=subagent-stop" 10
}

@test "end.sh SubagentStop: no agent_id -> nothing stopped, nothing logged" {
  make_tool_fixture
  write_subagent_ledger
  run env SESSION_REAPER_HOOK_PID=700 "$END_SH" \
    < <(printf '{"session_id":"s","hook_event_name":"SubagentStop","stop_hook_active":false}')
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  run env SESSION_REAPER_HOOK_PID=700 "$END_SH" \
    < <(printf '{"session_id":"s","hook_event_name":"SubagentStop","agent_id":""}')
  [ "$status" -eq 0 ]
  sleep 1
  [ ! -e "$LOG" ]
}

# ---------------------------------------------------------------------------
# 3 / 4 実プロセス（macOS。このテストが起動したものだけが対象）
# ---------------------------------------------------------------------------

# 偽の持ち主（comm が claude の perl）を起動し、その直接の子として Claude Code のツールのシェルと
# 同じ形の bash（グループのリーダー、`eval '<コマンド>' < /dev/null` の引数）を起動する。
# シェルの下で `tail -n +1 -f <file> | grep -m1 DONE` が動く。
start_owner_with_tool_shell() {
  [ "$(uname -s)" = Darwin ] || skip "real tool-shell test runs on macOS"
  command -v perl >/dev/null 2>&1 || skip "perl unavailable"
  TLOG="${BATS_TEST_TMPDIR}/t.log"
  : >"$TLOG"
  TCMD="tail -n +1 -f ${TLOG} | grep -m1 DONE"
  local q=${TCMD//\'/\'\"\'\"\'}
  ( wt_close_inherited_fds && exec -a "${BATS_TEST_TMPDIR}/bin/claude" perl -e '
      $SIG{CHLD} = "IGNORE";
      my $p = fork; die unless defined $p;
      if ($p == 0) { setpgrp(0, 0); exec "/bin/bash", "-c", $ARGV[0]; exit 127 }
      sleep 300;' -- "export CLAUDE_SESSION_PROC_MARK=x && eval '${q}' < /dev/null && pwd -P >| /dev/null" ) &
  OWNER_PID=$!
  wt_track_pid "$OWNER_PID"
  local i=0
  SHELL_PID="" TAIL_PID="" GREP_PID=""
  while [ "$i" -lt 25 ]; do
    SHELL_PID=$(pgrep -P "$OWNER_PID" bash | head -1)
    if [ -n "$SHELL_PID" ]; then
      TAIL_PID=$(pgrep -P "$SHELL_PID" tail | head -1)
      GREP_PID=$(pgrep -P "$SHELL_PID" grep | head -1)
    fi
    [ -n "$TAIL_PID" ] && [ -n "$GREP_PID" ] && break
    sleep 0.2
    i=$((i + 1))
  done
  [ -n "$SHELL_PID" ] && wt_track_pid "$SHELL_PID"
  [ -n "$TAIL_PID" ] && wt_track_pid "$TAIL_PID"
  [ -n "$GREP_PID" ] && wt_track_pid "$GREP_PID"
  [ -n "$TAIL_PID" ] && [ -n "$GREP_PID" ]
  [ "$(ps -o comm= -p "$OWNER_PID")" = "${BATS_TEST_TMPDIR}/bin/claude" ] || skip "argv[0] is not reported as comm"
  REAL_MARK="${OWNER_PID}.$(bash -c '. "$REAPER"; srp_start_token '"$OWNER_PID")"
  export OWNER_PID REAL_MARK
}

record_real() { # <agent>
  local cmdf="${BATS_TEST_TMPDIR}/cmd"
  printf '%s' "$TCMD" >"$cmdf"
  reaper_fn srp_record "$REAL_MARK" "$OWNER_PID" "$1" "$cmdf"
}

wait_gone() { # <pid>
  local i=0
  while alive "$1" && [ "$i" -lt 25 ]; do sleep 0.2; i=$((i + 1)); done
  ! alive "$1" || return 1
}

@test "real ledger: tail under a background tool shell is recorded (shell itself is not)" {
  wt_require_process_listing
  start_owner_with_tool_shell
  record_real a1
  cat "$(LEDGER "$REAL_MARK")"
  grep -q "^${TAIL_PID} [A-Za-z0-9]* ${SHELL_PID} [A-Za-z0-9]* a1 " "$(LEDGER "$REAL_MARK")"
  run grep -q "^${SHELL_PID} " "$(LEDGER "$REAL_MARK")"
  [ "$status" -ne 0 ]
}

@test "real ledger: after the shell is stopped (TaskStop), subagent-stop stops the orphaned tail" {
  wt_require_process_listing
  start_owner_with_tool_shell
  record_real a1
  # シェルが生きている間は止めない
  run env SESSION_REAPER_TERM_GRACE_SECS=1 "$REAPER" --subagent-stop "$REAL_MARK" a1
  [ "$status" -eq 0 ]
  alive "$TAIL_PID"
  kill -TERM "$SHELL_PID"
  wait_gone "$SHELL_PID"
  [ "$(ps -o ppid= -p "$TAIL_PID" | tr -d ' ')" = 1 ]
  run env SESSION_REAPER_TERM_GRACE_SECS=1 "$REAPER" --subagent-stop "$REAL_MARK" a1
  [ "$status" -eq 0 ]
  cat "$LOG"
  wait_gone "$TAIL_PID"
  grep -Eq " TERM pid=${TAIL_PID} comm=tail mark=${REAL_MARK} trigger=subagent-stop" "$LOG"
  # 別のサブエージェントの終了では止まらない（a2 は記録が無く、ログにも書かない）
  run grep -q 'agent=a2' "$LOG"
  [ "$status" -ne 0 ]
}

@test "real ledger: subagent-stop for another agent leaves the orphaned tail; session-end stops it after the owner exits" {
  wt_require_process_listing
  start_owner_with_tool_shell
  record_real a1
  kill -TERM "$SHELL_PID"
  wait_gone "$SHELL_PID"
  run "$REAPER" --subagent-stop "$REAL_MARK" a2
  [ "$status" -eq 0 ]
  alive "$TAIL_PID"
  # 持ち主が生きている間は session-end も止めず、記録も消さない
  run env SESSION_REAPER_OWNER_WAIT_SECS=1 "$REAPER" --session-end "$REAL_MARK"
  [ "$status" -eq 0 ]
  alive "$TAIL_PID"
  [ -s "$(LEDGER "$REAL_MARK")" ]
  kill -KILL "$OWNER_PID"
  sleep 0.2
  run env SESSION_REAPER_OWNER_WAIT_SECS=5 SESSION_REAPER_TERM_GRACE_SECS=1 \
    "$REAPER" --session-end "$REAL_MARK"
  [ "$status" -eq 0 ]
  cat "$LOG"
  wait_gone "$TAIL_PID"
  grep -Eq " TERM pid=${TAIL_PID} comm=tail mark=${REAL_MARK} trigger=session-end" "$LOG"
  [ ! -e "$(LEDGER "$REAL_MARK")" ]
}

@test "real ledger: a recorded pid whose start time differs is not stopped" {
  wt_require_process_listing
  start_owner_with_tool_shell
  record_real a1
  kill -TERM "$SHELL_PID"
  wait_gone "$SHELL_PID"
  local f
  f=$(LEDGER "$REAL_MARK")
  awk '{ $2 = "MonJan11000002001"; print }' "$f" >"$f.new" && mv "$f.new" "$f"
  run env SESSION_REAPER_TERM_GRACE_SECS=1 "$REAPER" --subagent-stop "$REAL_MARK" a1
  [ "$status" -eq 0 ]
  sleep 0.3
  alive "$TAIL_PID"
  run grep -q "pid=${TAIL_PID} " "$LOG"
  [ "$status" -ne 0 ]
}

@test "real ledger: a recorded tail also selected as desc is stopped even if its shell exits before the signal" {
  wt_require_process_listing
  start_owner_with_tool_shell
  record_real a1
  local base targets
  base="${TAIL_PID} desc ${SHELL_PID} $(ps -o comm= -p "$TAIL_PID")"
  targets=$(reaper_fn srp_merge_ledger_targets "$base" "$(LEDGER "$REAL_MARK")" "")
  echo "$targets"
  kill -TERM "$SHELL_PID"
  wait_gone "$SHELL_PID"
  run env SESSION_REAPER_TERM_GRACE_SECS=1 bash -c '. "$REAPER"; srp_stop_targets "$@"' _ "$targets" "$REAL_MARK" session-end
  [ "$status" -eq 0 ]
  cat "$LOG"
  wait_gone "$TAIL_PID"
  grep -Eq " TERM pid=${TAIL_PID} comm=tail mark=${REAL_MARK} trigger=session-end" "$LOG"
}

# ---------------------------------------------------------------------------
# 1.7 配線
# ---------------------------------------------------------------------------

@test "hooks.json: SessionStart/PostToolUse(Bash) run session-proc-mark.sh, SessionEnd/SubagentStop run session-proc-end.sh" {
  run python3 -c "
import json
d = json.load(open('${HOOKS_JSON}'))['hooks']
start = [h['command'] for g in d['SessionStart'] for h in g['hooks']]
end = [h['command'] for g in d['SessionEnd'] for h in g['hooks']]
assert any(c == '\"\${CLAUDE_PLUGIN_ROOT}/scripts/session-proc-mark.sh\"' for c in start), start
assert any(c == '\"\${CLAUDE_PLUGIN_ROOT}/scripts/session-proc-end.sh\"' for c in end), end
assert all(g.get('matcher') == 'startup|resume|clear' for g in d['SessionStart']), d['SessionStart']
post = [(g.get('matcher'), h['command'], h.get('timeout')) for g in d['PostToolUse'] for h in g['hooks']]
assert ('Bash', '\"\${CLAUDE_PLUGIN_ROOT}/scripts/session-proc-mark.sh\"', 10) in post, post
sub = [(h['command'], h.get('timeout')) for g in d['SubagentStop'] for h in g['hooks']]
assert ('\"\${CLAUDE_PLUGIN_ROOT}/scripts/session-proc-end.sh\"', 5) in sub, sub
"
  echo "$output"
  [ "$status" -eq 0 ]
}

@test "scripts: exist, are executable and pass bash -n" {
  for f in "$REAPER" "$MARK_SH" "$END_SH"; do
    [ -x "$f" ]
    bash -n "$f"
  done
}

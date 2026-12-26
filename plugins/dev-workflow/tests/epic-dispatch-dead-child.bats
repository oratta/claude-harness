#!/usr/bin/env bats
# epic-dispatch.sh が死んだ子の running の記録を扱う振る舞い（#2167）。
# スタブと記録の置き方は epic-dispatch.bats の関数をそのまま読み込んで使う（定義を 2 か所に置かない）。
# gh の「PR の変更ファイル」だけは、dead_stubs がこのファイルのスタブを前段に足して返す。

# 読み込む関数。epic-dispatch.bats で名前が変わったら setup が落ちる
for fn in setup put_record rec_of rec_get guard_stub make_stub dispatch gh_seq calls set_files put_peer set_current set_terms reply_ready; do
  def="$(awk -v n="$fn" 'index($0, n "() {") == 1 { f=1; if ($0 ~ /}[[:space:]]*$/ && $0 ~ /[{].*;[[:space:]]*}[[:space:]]*$/) { print; exit } } f { print } f && /^}/ { exit }' "$(dirname "$BATS_TEST_FILENAME")/epic-dispatch.bats")"
  eval "$def"
  declare -F "$fn" >/dev/null || { echo "helper not found in epic-dispatch.bats: $fn" >&2; exit 1; }
done
unset fn def

# --- launch: 死んだ子の記録（#2167） ---
# spec: specs/dev-workflow-epic-dispatch.md

# lsof のスタブ（cwd の一覧は lsof_out。lsof_exit で終わる）。会話ログの置き場は BATS_TEST_TMPDIR の下にする
dead_stubs() {
  export STUB_BIN
  {
    echo '#!/bin/bash'
    echo 'cat "$STUB_CFG/lsof_out" 2>/dev/null; exit "$(cat "$STUB_CFG/lsof_exit" 2>/dev/null || echo 0)"'
  } > "$STUB_BIN/lsof"
  chmod +x "$STUB_BIN/lsof"
  printf 'p1\nfcwd\nn/somewhere/else\n' > "$STUB_CFG/lsof_out"
  printf '[]\n' > "$STUB_CFG/pr_out"
  export CLAUDE_PROJECTS_DIR="$BATS_TEST_TMPDIR/projects"
  # 死んだ子の open の PR の変更ファイル。prfiles_<P> を返し、prfiles_fail_<P> で失敗する。ほかは元の gh のスタブへ渡す
  mv "$STUB_BIN/gh" "$STUB_BIN/gh.base"
  cat > "$STUB_BIN/gh" <<'SH'
#!/bin/bash
case "${2-}" in
  */pulls/[0-9]*/files)
    pn="${2%/files}"; pn="${pn##*/}"
    [ ! -e "$STUB_CFG/prfiles_fail_$pn" ] || { echo "gh: mock failure for pull files $pn" >&2; exit 1; }
    cat "$STUB_CFG/prfiles_$pn" 2>/dev/null
    exit 0 ;;
esac
exec "$STUB_BIN/gh.base" "$@"
SH
  chmod +x "$STUB_BIN/gh"
}

# 子 <N> の worktree の会話ログに、<秒> 前の活動を 1 行置く
put_log() {
  local d; d="$CLAUDE_PROJECTS_DIR/$(printf '%s' "$BATS_TEST_TMPDIR/work/issue-$1" | sed 's/[^A-Za-z0-9]/-/g')"
  local ts
  mkdir -p "$d"
  # date -u -r <epoch> は GNU date では時刻を作れないので Python で UTC 時刻を作り、失敗したら fixture 作成を失敗させる
  ts="$(python3 -c 'import datetime,sys,time; print(datetime.datetime.fromtimestamp(time.time()-int(sys.argv[1]), datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"))' "$2")" || return 1
  [ -n "$ts" ] || return 1
  printf '{"type":"assistant","timestamp":"%s"}\n' "$ts" > "$d/s.jsonl"
}

@test "launch dead child: a dead running record becomes stopped, uses no slot and is not an overlap peer" {
  make_stub orca; dead_stubs
  set_files 11 a/x.sh; set_files 12 a/x.sh
  put_peer 11; put_log 11 99999
  run dispatch launch 400 12
  [ "$output" = "launched 12" ]
  [ "$(rec_get 11 stop)" = stopped ]
  [ "$(rec_get 11 status)" = running ]
  [ "$(rec_get 11 dead.reason)" = "no process, no PR" ]
  grep -q '^marked 11 stopped (dead child: no process, no PR)$' "$BATS_TEST_TMPDIR/stderr"
  grep -q 'in use 0' "$BATS_TEST_TMPDIR/stderr"
}

@test "launch dead child: a child with a process in its worktree or recent log activity stays running and in use" {
  make_stub orca; dead_stubs
  set_files 11 a/x.sh; set_files 12 a/x.sh
  put_peer 11; put_log 11 99999
  printf 'p1\nfcwd\nn%s/sub\n' "$BATS_TEST_TMPDIR/work/issue-11" > "$STUB_CFG/lsof_out"
  run dispatch launch 400 12
  [ "$output" = "deferred 12 overlap 11=a/x.sh" ]
  [ "$(rec_get 11 stop)" = "" ]
  grep -q 'in use 1' "$BATS_TEST_TMPDIR/stderr"
  printf 'p1\nfcwd\nn/somewhere/else\n' > "$STUB_CFG/lsof_out"
  put_log 11 10
  run dispatch launch 400 12
  [ "$output" = "deferred 12 overlap 11=a/x.sh" ]
  [ "$(rec_get 11 stop)" = "" ]
}

@test "launch dead child: a dead child with an open PR or committed changes is stopped but still an overlap peer" {
  make_stub orca; dead_stubs
  set_files 12 a/x.sh
  put_peer 11; put_log 11 99999
  printf 'a/x.sh\n' > "$STUB_CFG/diff_11"
  printf '[{"number":5,"headRefName":"oratta/issue-11"}]\n' > "$STUB_CFG/pr_out"
  run dispatch launch 400 12
  [ "${output%%=*}" = "deferred 12 overlap 11" ]
  [ "$(rec_get 11 stop)" = stopped ]
  grep -q 'dead child: no process, open PR' "$BATS_TEST_TMPDIR/stderr"
  grep -q 'in use 0' "$BATS_TEST_TMPDIR/stderr"
  printf '[]\n' > "$STUB_CFG/pr_out"
  rm -f "$(rec_of 400 12)"
  run dispatch launch 400 12
  [ "${output%%=*}" = "deferred 12 overlap 11" ]
  : > "$STUB_CFG/diff_11"
  rm -f "$(rec_of 400 12)"
  run dispatch launch 400 12
  [ "$output" = "launched 12" ]
}

@test "launch dead child: unreadable process, PR or log information keeps the record running" {
  make_stub orca; dead_stubs
  set_files 11 a/x.sh; set_files 12 a/x.sh
  put_peer 11; put_log 11 99999
  echo 1 > "$STUB_CFG/pr_exit"
  run dispatch launch 400 12
  [ "$output" = "deferred 12 overlap 11=a/x.sh" ]
  [ "$(rec_get 11 stop)" = "" ]
  rm -f "$STUB_CFG/pr_exit"
  : > "$STUB_CFG/lsof_out"; echo 1 > "$STUB_CFG/lsof_exit"
  run dispatch launch 400 12
  [ "$output" = "deferred 12 overlap 11=a/x.sh" ]
  [ "$(rec_get 11 stop)" = "" ]
}

@test "launch dead child: done and waiting records are not rewritten" {
  make_stub orca; dead_stubs
  set_files 12 a/x.sh
  for st in done waiting; do
    put_peer 11 status="$st"; put_log 11 99999
    run dispatch launch 400 12
    [ "$(rec_get 11 status)" = "$st" ]
    [ "$(rec_get 11 stop)" = "" ]
    rm -f "$(rec_of 400 12)"
  done
  run grep -q 'dead child' "$BATS_TEST_TMPDIR/stderr"
  [ "$status" -eq 1 ]
}

@test "in-use dead child: the record is not rewritten and the child is shown as dead" {
  dead_stubs
  put_peer 11; put_log 11 99999
  run dispatch in-use
  [ "$status" -eq 0 ]
  [ "$(rec_get 11 stop)" = "" ]
  case "$output" in *"in use 0: #11(dead)"*) ;; *) false ;; esac
}

@test "launch dead child: lsof that prints partial output and exits non-zero leaves the record running" {
  make_stub orca; dead_stubs
  set_files 11 a/x.sh; set_files 12 a/x.sh
  put_peer 11; put_log 11 99999
  echo 1 > "$STUB_CFG/lsof_exit"
  run dispatch launch 400 12
  [ "$output" = "deferred 12 overlap 11=a/x.sh" ]
  [ "$(rec_get 11 stop)" = "" ]
}

@test "launch dead child: a child with no readable log activity time is not judged dead" {
  make_stub orca; dead_stubs
  set_files 11 a/x.sh; set_files 12 a/x.sh
  put_peer 11
  run dispatch launch 400 12
  [ "$output" = "deferred 12 overlap 11=a/x.sh" ]
  [ "$(rec_get 11 stop)" = "" ]
  run grep -q 'dead child' "$BATS_TEST_TMPDIR/stderr"
  [ "$status" -eq 1 ]
}

@test "launch dead child: a child whose issue state cannot be read is counted, not judged dead" {
  make_stub orca; dead_stubs
  set_files 11 a/x.sh; set_files 12 a/x.sh
  put_peer 11; put_log 11 99999
  gh_seq 11 FAIL
  run dispatch launch 400 12
  [ "$(rec_get 11 stop)" = "" ]
  grep -q 'could not read the state of #11; counting it as in use' "$BATS_TEST_TMPDIR/stderr"
}

@test "in-use dead child: a record already marked dead is shown as dead" {
  make_stub orca; dead_stubs
  set_files 11 a/x.sh; set_files 12 a/x.sh
  put_peer 11; put_log 11 99999
  run dispatch launch 400 12
  [ "$(rec_get 11 stop)" = stopped ]
  run dispatch in-use
  [ "$status" -eq 0 ]
  case "$output" in *"#11(dead)"*) ;; *) false ;; esac
}

@test "launch dead child: an empty local diff is compared with the open PR's files, and unreadable PR files defer" {
  make_stub orca; dead_stubs
  set_files 12 a/x.sh
  put_peer 11; put_log 11 99999
  : > "$STUB_CFG/diff_11"
  printf '[{"number":5,"headRefName":"oratta/issue-11"}]\n' > "$STUB_CFG/pr_out"
  printf 'a/x.sh\n' > "$STUB_CFG/prfiles_5"
  run dispatch launch 400 12
  [ "$output" = "deferred 12 overlap 11=a/x.sh" ]
  [ "$(rec_get 11 stop)" = stopped ]
  rm -f "$(rec_of 400 12)"
  printf 'b/y.sh\n' > "$STUB_CFG/prfiles_5"
  run dispatch launch 400 12
  [ "$output" = "launched 12" ]
  rm -f "$(rec_of 400 12)"
  touch "$STUB_CFG/prfiles_fail_5"
  run dispatch launch 400 12
  [ "${output#deferred 12}" != "$output" ]
  grep -q 'could not read the files of the open PR of 11' "$BATS_TEST_TMPDIR/stderr"
}

@test "launch dead child: a non-empty local diff is still unioned with every open PR's files" {
  make_stub orca; dead_stubs
  set_files 12 a/x.sh
  put_peer 11; put_log 11 99999
  printf 'c/z.sh\n' > "$STUB_CFG/diff_11"
  printf '[{"number":5,"headRefName":"oratta/issue-11"},{"number":6,"headRefName":"oratta/issue-11"}]\n' > "$STUB_CFG/pr_out"
  printf 'b/y.sh\n' > "$STUB_CFG/prfiles_5"
  printf 'a/x.sh\n' > "$STUB_CFG/prfiles_6"
  run dispatch launch 400 12
  [ "$output" = "deferred 12 overlap 11=a/x.sh" ]
}

@test "reply dead child: a child marked dead that is running again gets the reply in its terminal and the dead mark is cleared" {
  reply_ready term-a-11
  dead_stubs
  local f; f="$(rec_of 1122 11)"
  jq '.status = "running" | .stop = "stopped" | .dead = {at: "2026-12-01T00:00:00Z", reason: "no process, no PR"}' "$f" > "$f.new"
  mv "$f.new" "$f"
  printf 'p1\nfcwd\nn%s\n' "$BATS_TEST_TMPDIR/work/issue-11" > "$STUB_CFG/lsof_out"
  run dispatch reply --as owner 400 11 'A で進めて'
  [ "$status" -eq 0 ] || { echo "status=$status output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
  [ "$output" = "sent 11" ]
  [ "$(rec_get 11 stop)" = "" ]
  [ "$(rec_get 11 dead)" = null ]
}

@test "reply dead child: a child still dead keeps its dead mark after the reply" {
  reply_ready term-a-11
  dead_stubs
  local f; f="$(rec_of 1122 11)"
  jq '.status = "running" | .stop = "stopped" | .dead = {at: "2026-12-01T00:00:00Z", reason: "no process, no PR"}' "$f" > "$f.new"
  mv "$f.new" "$f"
  put_log 11 99999
  run dispatch reply --as owner 400 11 'A で進めて'
  [ "$(rec_get 11 stop)" = stopped ]
  [ "$(rec_get 11 dead.reason)" = "no process, no PR" ]
}

@test "reply dead child: a new stop written while sending to a revived child keeps its stop mark" {
  reply_ready term-a-11
  dead_stubs
  local f; f="$(rec_of 1122 11)"
  jq '.status = "running" | .stop = "stopped" | .stop_uuid = "u1" | .dead = {at: "2026-12-01T00:00:00Z", reason: "no process, no PR"}' "$f" > "$f.new"
  mv "$f.new" "$f"
  printf 'p1\nfcwd\nn%s\n' "$BATS_TEST_TMPDIR/work/issue-11" > "$STUB_CFG/lsof_out"
  printf 'jq %s %s > %s.new && mv %s.new %s\n' "'.stop_uuid = \"u2\"'" "$f" "$f" "$f" "$f" > "$STUB_CFG/hook_send_term-a-11"
  run dispatch reply --as owner 400 11 'A で進めて'
  [ "$output" = "sent 11" ]
  [ "$(rec_get 11 stop)" = stopped ]
  [ "$(rec_get 11 stop_uuid)" = u2 ]
  [ "$(rec_get 11 dead.reason)" = "no process, no PR" ]
}

@test "reply dead child: a dead mark rewritten while sending to a revived child is kept" {
  reply_ready term-a-11
  dead_stubs
  local f; f="$(rec_of 1122 11)"
  jq '.status = "running" | .stop = "stopped" | .stop_uuid = "u1" | .dead = {at: "2026-12-01T00:00:00Z", reason: "no process, no PR"}' "$f" > "$f.new"
  mv "$f.new" "$f"
  printf 'p1\nfcwd\nn%s\n' "$BATS_TEST_TMPDIR/work/issue-11" > "$STUB_CFG/lsof_out"
  printf 'jq %s %s > %s.new && mv %s.new %s\n' "'.dead = {at: \"2026-12-02T00:00:00Z\", reason: \"again\"}'" "$f" "$f" "$f" "$f" > "$STUB_CFG/hook_send_term-a-11"
  run dispatch reply --as owner 400 11 'A で進めて'
  [ "$output" = "sent 11" ]
  [ "$(rec_get 11 stop)" = stopped ]
  [ "$(rec_get 11 dead.reason)" = "again" ]
}

@test "reply dead child: a failed process check does not hide a fresh log, so the revived child's dead mark is cleared" {
  reply_ready term-a-11
  dead_stubs
  local f; f="$(rec_of 1122 11)"
  jq '.status = "running" | .stop = "stopped" | .dead = {at: "2026-12-01T00:00:00Z", reason: "no process, no PR"}' "$f" > "$f.new"
  mv "$f.new" "$f"
  : > "$STUB_CFG/lsof_out"; echo 1 > "$STUB_CFG/lsof_exit"
  put_log 11 10
  run dispatch reply --as owner 400 11 'A で進めて'
  [ "$output" = "sent 11" ]
  [ "$(rec_get 11 dead)" = null ]
}

@test "reply dead child: a dead-marked child whose liveness is unknown gets the reply in its terminal and keeps the mark" {
  reply_ready term-a-11
  dead_stubs
  local f; f="$(rec_of 1122 11)"
  jq '.status = "running" | .stop = "stopped" | .dead = {at: "2026-12-01T00:00:00Z", reason: "no process, no PR"}' "$f" > "$f.new"
  mv "$f.new" "$f"
  echo 1 > "$STUB_CFG/lsof_exit"
  put_log 11 99999
  run dispatch reply --as owner 400 11 'A で進めて'
  [ "$output" = "sent 11" ]
  [ "$(rec_get 11 stop)" = stopped ]
  [ "$(rec_get 11 dead.reason)" = "no process, no PR" ]
}

# tmux のペイン一覧の取得だけが失敗し、tmux 自体は動いている（ペインの有無を判別できない）
pane_list_fails() {
  {
    echo '#!/bin/bash'
    echo 'case "$1" in list-panes) exit 1 ;; list-sessions) exit 0 ;; esac; exit 1'
  } > "$STUB_BIN/tmux"
  chmod +x "$STUB_BIN/tmux"
}

@test "launch dead child: a failed pane list while tmux is running is unknown and keeps the record running" {
  make_stub orca; dead_stubs; pane_list_fails
  set_files 11 a/x.sh; set_files 12 a/x.sh
  put_peer 11; put_log 11 99999
  run dispatch launch 400 12
  [ "$output" = "deferred 12 overlap 11=a/x.sh" ]
  [ "$(rec_get 11 stop)" = "" ]
  [ "$(rec_get 11 dead)" = null ]
  grep -q 'in use 1' "$BATS_TEST_TMPDIR/stderr"
}

@test "in-use dead child: a child whose liveness is unknown uses a slot and is not shown as dead" {
  dead_stubs; pane_list_fails
  put_peer 11; put_log 11 99999
  run dispatch in-use
  [ "$status" -eq 0 ]
  [ "$(rec_get 11 stop)" = "" ]
  case "$output" in *"in use 1"*) ;; *) false ;; esac
  case "$output" in *"(dead)"*) false ;; *) ;; esac
}

@test "reply dead child: explicit --relaunch to a dead-marked child whose liveness is unknown sends to its terminal without closing it" {
  reply_ready term-a-11
  dead_stubs
  local f; f="$(rec_of 1122 11)"
  jq '.status = "running" | .stop = "stopped" | .dead = {at: "2026-12-01T00:00:00Z", reason: "no process, no PR"}' "$f" > "$f.new"
  mv "$f.new" "$f"
  echo 1 > "$STUB_CFG/lsof_exit"
  put_log 11 99999
  run dispatch reply --relaunch --as owner 400 11 'A で進めて'
  [ "$output" = "sent 11" ]
  [ "$(calls '^orca terminal send --terminal term-a-11 ')" -eq 1 ]
  [ "$(calls '^orca terminal close')" -eq 0 ]
  [ "$(calls '^orca terminal create')" -eq 0 ]
  [ "$(rec_get 11 dead.reason)" = "no process, no PR" ]
}

@test "launch dead child: lsof with no cwd line, or tmux with no pane line or an unexplained error, keeps the record running" {
  make_stub orca; dead_stubs
  set_files 11 a/x.sh; set_files 12 a/x.sh
  put_peer 11; put_log 11 99999
  printf 'p1\nfcwd\n' > "$STUB_CFG/lsof_out"
  run dispatch launch 400 12
  [ "$output" = "deferred 12 overlap 11=a/x.sh" ]
  [ "$(rec_get 11 stop)" = "" ]
  printf 'p1\nfcwd\nn/somewhere/else\n' > "$STUB_CFG/lsof_out"
  local body
  for body in 'exit 0' 'echo "error connecting to /tmp/t (Permission denied)" >&2; exit 1'; do
    printf '#!/bin/bash\n%s\n' "$body" > "$STUB_BIN/tmux"; chmod +x "$STUB_BIN/tmux"
    run dispatch launch 400 12
    [ "$output" = "deferred 12 overlap 11=a/x.sh" ]
    [ "$(rec_get 11 stop)" = "" ]
  done
  printf '#!/bin/bash\necho "no server running on /tmp/t" >&2; exit 1\n' > "$STUB_BIN/tmux"
  run dispatch launch 400 12
  [ "$(rec_get 11 stop)" = stopped ]
}

@test "reply dead child: --cli does not switch a dead-marked child whose liveness is unknown" {
  reply_ready term-a-11
  dead_stubs
  local f; f="$(rec_of 1122 11)"
  jq '.status = "running" | .stop = "stopped" | .dead = {at: "2026-12-01T00:00:00Z", reason: "no process, no PR"}' "$f" > "$f.new"
  mv "$f.new" "$f"
  echo 1 > "$STUB_CFG/lsof_exit"
  put_log 11 99999
  run dispatch reply --relaunch --cli codex --as owner 400 11 'A'
  [ "$output" = "skipped 11 not-stopped" ]
  [ "$(calls '^orca terminal ')" -eq 0 ]
}

# 実物の tmux は、UTF-8 と指定されない C ロケールではパスの非 ASCII 文字を _ に置き換える
@test "launch dead child: a pane in a non-ASCII worktree path is evidence of life (tmux is asked for UTF-8 output)" {
  make_stub orca; dead_stubs
  set_files 11 a/x.sh; set_files 12 a/x.sh
  local wt="$BATS_TEST_TMPDIR/work/日本語"
  mkdir -p "$wt"
  put_peer 11 worktree="$wt"
  # 古い会話ログを、この worktree の置き場（スクリプトの transcript_dir と同じ決め方）に置く
  put_log 11 99999
  mv "$CLAUDE_PROJECTS_DIR/$(printf '%s' "$BATS_TEST_TMPDIR/work/issue-11" | sed 's/[^A-Za-z0-9]/-/g')" \
    "$CLAUDE_PROJECTS_DIR/$(printf '%s' "$wt" | sed 's/[^A-Za-z0-9]/-/g')"
  printf '#!/bin/bash\nif [ "$1" = -u ]; then echo %q; else echo %q; fi\n' "$wt" "$BATS_TEST_TMPDIR/work/______" > "$STUB_BIN/tmux"
  chmod +x "$STUB_BIN/tmux"
  run dispatch launch 400 12
  [ "$output" = "deferred 12 overlap 11=a/x.sh" ]
  [ "$(rec_get 11 stop)" = "" ]
}

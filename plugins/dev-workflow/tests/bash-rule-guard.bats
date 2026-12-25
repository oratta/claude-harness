#!/usr/bin/env bats
# 別プロジェクトのプロセスの停止を止める hook（issue #2328）。実際に起こしたプロセスに対して判定だけを確かめ、kill は実行しない

load ../../../tests/lib/git-isolate

setup() {
  git_isolate_config
  HOOKS="$(cd "$(dirname "$BATS_TEST_FILENAME")/../hooks" && pwd)"
  T="$(cd "$BATS_TEST_TMPDIR" && pwd -P)"
  unset DEV_WORKFLOW_PROCESS_GUARD
  # テストのリポジトリは一時領域に作るので、一時領域とみなす場所を差し替える
  export TMPDIR="$T/tmp" GUARD_TMP_ROOTS="$T/scratch"
  mkdir -p "$T/tmp" "$T/plain" "$T/scratch/clone"
  local r
  for r in mine other; do
    git init -q "$T/$r"
    git -C "$T/$r" -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m init
  done
  git init -q "$T/scratch/clone"
  git -C "$T/mine" worktree add -q "$T/wt" 2>/dev/null
  PIDS=()
}

teardown() {
  [ "${#PIDS[@]}" -eq 0 ] || kill "${PIDS[@]}" 2>/dev/null || true
}

# spawn <作業ディレクトリ> [セッション ID] — ポートを開けて待つプロセスを起こし、PID と PORT に入れる
spawn() {
  local out="$T/port.$RANDOM"
  (cd "$1" && CLAUDE_CODE_SESSION_ID="${2:-someone-else}" exec python3 -c '
import socket, sys, time
s = socket.socket(); s.bind(("127.0.0.1", 0)); s.listen()
open(sys.argv[1], "w").write(str(s.getsockname()[1])); time.sleep(60)' "$out" guard-fixture) >/dev/null 2>&1 3>&- &
  PID=$!
  PIDS+=("$PID")
  disown "$PID"
  local i
  for i in $(seq 1 100); do [ -s "$out" ] && break; sleep 0.1; done
  PORT="$(cat "$out")"
}

run_hook() { # run_hook <コマンド> [cwd]
  run bash -c 'printf "%s" "$1" | "$2/bash-rule-guard.sh"' _ \
    "$(jq -nc --arg c "$1" --arg d "${2:-$T/mine}" '{session_id:"me",cwd:$d,tool_name:"Bash",tool_input:{command:$c}}')" "$HOOKS"
}
denied() { run_hook "$@"; echo "[$1] $status $output"; [ "$status" -eq 0 ] && [[ "$output" == *'"permissionDecision": "deny"'* ]] && [[ "$output" == *"$T/other"* ]]; }
passed() { run_hook "$@"; echo "[$1] $status $output"; [ "$status" -eq 0 ] && [ -z "$output" ]; }

@test "deny: stopping a process of another project by pid, port, variable, xargs, pkill and kill-port" {
  spawn "$T/other"
  denied "kill $PID"
  denied "kill -9 $PID 2>/dev/null; sleep 1; npm run dev"
  denied "kill -s TERM $PID"
  denied "kill \$(lsof -ti:$PORT)"
  denied "kill -9 \$(lsof -t -i tcp:$PORT -sTCP:LISTEN) || true"
  denied "P=\$(lsof -tiTCP:$PORT -sTCP:LISTEN); [ -n \"\$P\" ] && kill \"\$P\""
  denied "PORT=$PORT; kill \$(lsof -ti:\$PORT)"
  denied "for p in \$(lsof -ti :$PORT); do kill \$p; done"
  denied "lsof -ti:$PORT | xargs kill -9"
  denied "lsof -i :$PORT | grep LISTEN | awk '{print \$2}' | xargs -r kill"
  denied "pkill -f 'port.*guard-fixture'"
  denied "pkill -9 -f guard-fixture"
  denied "npx --yes kill-port $PORT"
}

@test "deny: a process group of another project, and every process at once" {
  spawn "$T/other"
  denied "kill -TERM -$(ps -o pgid= -p "$PID" | tr -d ' ')"
  run_hook "kill -9 -1"
  [[ "$output" == *'"permissionDecision": "deny"'* ]]
  passed "kill -1 99999999"   # 先頭の -1 はシグナル
}

@test "deny: moving to the other project in the same command does not make its process ours" {
  spawn "$T/other"
  denied "cd $T/other && lsof -ti:$PORT | xargs kill"
}

@test "pass: processes of this project, its worktree, a non-repository, a temp area, or this session" {
  local where
  for where in mine wt plain scratch/clone; do
    spawn "$T/$where"
    passed "kill $PID"
    passed "kill \$(lsof -ti:$PORT)"
  done
  spawn "$T/mine"; passed "kill $PID" "$T/wt"
  spawn "$T/other" me; passed "kill $PID"
  spawn "$T/other"; passed "kill $PID" "$T/plain"
}

@test "pass: liveness checks, unreadable targets, and text that only mentions kill" {
  spawn "$T/other"
  passed "kill -0 $PID"
  passed "pkill -0 -f guard-fixture"
  passed "pkill -f guard-fixture -0"
  passed "kill -l"
  passed "kill \$(cat app.pid)"
  passed "kill %1"
  passed "kill 99999999"
  passed "lsof -i :$PORT"
  passed "echo 'kill $PID'; gh issue comment 1 --body \"kill $PID\""
  passed "cat <<'X'
kill $PID
X"
  passed "ls skills"
}

@test "pass: a process whose environment cannot be read is not judged" {
  # macOS は /bin/bash などの環境変数を見せない。どの OS でも同じになるよう、環境変数の無いプロセスで代える
  (cd "$T/other" && exec env -i /bin/sleep 60) >/dev/null 2>&1 3>&- &
  PIDS+=("$!")
  disown "$!"
  sleep 0.3
  passed "kill $!"
}

@test "switch: off in the hook environment passes" {
  spawn "$T/other"
  DEV_WORKFLOW_PROCESS_GUARD=off passed "kill $PID"
}

@test "failure: unreadable input, a missing part and a crash pass with one line; no python3 is silent" {
  run bash -c 'echo "kill {" | "$1/bash-rule-guard.sh"' _ "$HOOKS"
  [ "$status" -eq 1 ] && [ "${#lines[@]}" -eq 1 ] && [[ "$output" == "[dev-workflow bash-rule-guard] 効いていない: "* ]]
  mkdir "$T/copy"; cp "$HOOKS/bash-rule-guard.sh" "$T/copy/"
  ORIG="$HOOKS" HOOKS="$T/copy"
  run_hook "kill 1"
  [ "$status" -eq 1 ] && [[ "$output" == *"shell_words.py が無い"* ]]
  passed "kill 1"   # 同じ欠落は 1 セッションに 1 回
  echo "raise RuntimeError('boom')" >"$T/copy/shell_words.py"
  run_hook "kill 1"
  [ "$status" -eq 1 ] && [ "${#lines[@]}" -eq 1 ] && [[ "$output" == *"RuntimeError: boom"* ]]
  mkdir "$T/bin"; ln -s "$(command -v cat)" "$T/bin/cat"
  cp "$ORIG/shell_words.py" "$T/copy/"; ln -s "$(command -v python3)" "$T/bin/python3"
  PATH="$T/bin" run /bin/bash -c 'echo "{\"session_id\":\"s2\",\"cwd\":\"/\",\"tool_input\":{\"command\":\"kill 5\"}}" | /bin/bash "$1/bash-rule-guard.sh"' _ "$HOOKS"
  [ "$status" -eq 1 ] && [[ "$output" == *"git が無い"* ]]
  rm "$T/bin/python3"
  run env PATH="$T/bin" /bin/bash -c 'echo "kill" | /bin/bash "$1/bash-rule-guard.sh"' _ "$HOOKS"
  [ "$status" -eq 0 ] && [ -z "$output" ]
}

@test "registered in hooks.json for Bash" {
  jq -e '.hooks.PreToolUse[] | select(.matcher == "Bash") | .hooks[] | select(.command | test("/hooks/bash-rule-guard\\.sh"))' "$HOOKS/hooks.json"
}

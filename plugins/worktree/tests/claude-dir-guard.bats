#!/usr/bin/env bats
# `.claude` を丸ごと消す・移す操作を止める hook（issue #2328）

setup() {
  HOOKS="$(cd "$(dirname "$BATS_TEST_FILENAME")/../hooks" && pwd)"
  T="$(cd "$BATS_TEST_TMPDIR" && pwd -P)"
  unset WORKTREE_CLAUDE_DIR_GUARD
  export HOME="$T/home" TMPDIR="$T/tmp" GUARD_TMP_ROOTS="$T/scratch"
  mkdir -p "$T/tmp" "$T/home/.claude" "$T/repo/.claude/context-guard" "$T/repo/sub" "$T/scratch/.claude" "$T/linked"
  touch "$T/repo/.claude/settings.json" "$T/repo/.claude/context-guard/restart-requested.json"
  ln -s "$T/repo/.claude" "$T/linked/.claude"
}

run_hook() { # run_hook <コマンド> [cwd]
  run bash -c 'printf "%s" "$1" | "$2/claude-dir-guard.sh"' _ \
    "$(jq -nc --arg c "$1" --arg d "${2:-$T/repo}" '{session_id:"me",cwd:$d,tool_name:"Bash",tool_input:{command:$c}}')" "$HOOKS"
}
denied() { run_hook "$@"; echo "[$1] $status $output"; [ "$status" -eq 0 ] && [[ "$output" == *'"permissionDecision": "deny"'* ]] && [[ "$output" == *"/wt-setup"* ]]; }
passed() { run_hook "$@"; echo "[$1] $status $output"; [ "$status" -eq 0 ] && [ -z "$output" ]; }

@test "deny: removing or moving .claude itself or everything in it" {
  denied "rm -rf .claude"
  denied "rm -rf ./.claude/ && ls"
  denied "rm -rf .claude/*"
  denied "rm -rf \"$T/repo/.claude\""
  denied "mv .claude .claude.bak"
  denied "mv README.md .claude sub/"
  denied "rmdir .claude"
  denied "cd sub && rm -r ../.claude"
  denied "rm -rf ~/.claude"
  denied "cd .claude && rm -rf *"
  denied "mv -t sub .claude"
  denied "rm .claude" "$T/linked"
}

@test "pass: reading, one file under .claude, moving into it, and copies in a temp area" {
  passed "ls -la .claude; cat .claude/settings.json; cp -R .claude sub/"
  passed "rm .claude/context-guard/restart-requested.json"
  passed "rm -rf .claude/context-guard"
  passed "mv a.md .claude"
  passed "mv -t .claude a.md b.md"
  passed "cd sub && rm -rf *"
  passed "mv .claude/settings.json sub/"
  passed "rm -rf $T/scratch/.claude"
  passed "cd $T/scratch && rm -rf .claude"
  passed "(cd $T/scratch; rm -rf .claude)"
}

@test "pass: a missing .claude, unreadable places, and text that only mentions it" {
  passed "rm -rf sub/.claude"
  passed "cd \"\$WORK\" && rm -rf .claude"
  passed "rm -rf \"\$WORK/.claude\""
  passed "echo 'rm -rf .claude'"
  passed "git commit -m \"mv .claude を止める\""
  passed "cat <<'X'
rm -rf .claude
X"
}

@test "switch: off in the hook environment passes" {
  WORKTREE_CLAUDE_DIR_GUARD=off passed "rm -rf .claude"
}

@test "failure: a missing part or python3 is told once per session, a crash and unreadable input every time" {
  run bash -c 'echo ".claude rm {" | "$1/claude-dir-guard.sh"' _ "$HOOKS"
  [ "$status" -eq 1 ]
  [ "${#lines[@]}" -eq 1 ]
  [[ "$output" == "[worktree claude-dir-guard] 効いていない: "* ]] || false
  mkdir "$T/copy"; cp "$HOOKS/claude-dir-guard.sh" "$T/copy/"
  HOOKS="$T/copy"
  run_hook "rm -rf .claude"
  [ "$status" -eq 1 ]
  [[ "$output" == *"shell_words.py が無い"* ]] || false
  passed "rm -rf .claude"
  run bash -c 'for i in 1 2; do printf "%s" "$1" | "$2/claude-dir-guard.sh"; echo "rc=$?"; done' _ \
    "$(jq -nc --arg c "rm -rf .claude" '{session_id:"me",agent_id:"a1",cwd:"/",tool_input:{command:$c}}')" "$HOOKS"
  [ "$(grep -c 'rc=1' <<<"$output")" -eq 2 ]   # サブエージェントからは毎回
  echo "raise RuntimeError('boom')" >"$T/copy/shell_words.py"
  run_hook "rm -rf .claude"
  [ "$status" -eq 1 ]
  [ "${#lines[@]}" -eq 1 ]
  [[ "$output" == *"RuntimeError: boom"* ]] || false
  mkdir "$T/bin"; ln -s "$(command -v cat)" "$T/bin/cat"
  run env PATH="$T/bin" /bin/bash -c 'echo "rm .claude" | /bin/bash "$1/claude-dir-guard.sh"' _ "$HOOKS"
  [ "$status" -eq 1 ]
  [[ "$output" == *"python3 が無い"* ]] || false
  sed '/^import json, os/,/^PY$/{/^PY$/!d;}' "$HOOKS/claude-dir-guard.sh" >"$T/copy/empty.sh"; cp "$T/copy/empty.sh" "$T/copy/claude-dir-guard.sh"
  run bash -c 'printf "%s" "$1" | bash "$2/claude-dir-guard.sh"' _ "$(jq -nc --arg c "rm -rf .claude" '{session_id:"s3",cwd:"/",tool_input:{command:$c}}')" "$HOOKS"
  [ "$status" -eq 1 ]
  [[ "$output" == *"判定の本体を読めない"* ]] || false
}

@test "registered in hooks.json for Bash" {
  jq -e '.hooks.PreToolUse[] | select(.matcher == "Bash") | .hooks[] | select(.command | test("/hooks/claude-dir-guard\\.sh"))' "$HOOKS/hooks.json"
}

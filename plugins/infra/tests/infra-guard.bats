#!/usr/bin/env bats
# infra-setup で作ったプロジェクトでだけ、`supabase start` と鍵の載る `git add` を止める hook（issue #2328）

load ../../../tests/lib/git-isolate

setup() {
  git_isolate_config
  HOOKS="$(cd "$(dirname "$BATS_TEST_FILENAME")/../hooks" && pwd)"
  T="$(cd "$BATS_TEST_TMPDIR" && pwd -P)"
  unset INFRA_GUARD
  export TMPDIR="$T/tmp"
  mkdir -p "$T/tmp" "$T/app/.github/workflows" "$T/app/src"
  git init -q "$T/app"; git init -q "$T/plain"
  touch "$T/app/.github/workflows/migrate-production.yml" "$T/app/src/a.ts"
  for r in app plain; do
    echo 'NEXT_PUBLIC_SUPABASE_URL=https://abc.supabase.co' >"$T/$r/.env.local"
    echo '{}' >"$T/$r/.mcp.json"
  done
}

run_hook() { # run_hook <コマンド> [cwd]
  run bash -c 'printf "%s" "$1" | "$2/infra-guard.sh"' _ \
    "$(jq -nc --arg c "$1" --arg d "${2:-$T/app}" '{session_id:"me",cwd:$d,tool_name:"Bash",tool_input:{command:$c}}')" "$HOOKS"
}
denied() { run_hook "$1" "${3:-$T/app}"; echo "[$1] $status $output"; [ "$status" -eq 0 ] && [[ "$output" == *'"permissionDecision": "deny"'* ]] && [[ "$output" == *"$2"* ]]; }
passed() { run_hook "$@"; echo "[$1] $status $output"; [ "$status" -eq 0 ] && [ -z "$output" ]; }

@test "deny: supabase start in an infra-setup project that uses the remote database" {
  denied "supabase start" "NEXT_PUBLIC_SUPABASE_URL"
  denied "npx --yes supabase start -x studio" "supabase start"
  denied "pnpm exec supabase db start" "supabase start"
  denied "npx -y supabase@latest start" "supabase start"
  denied "cd $T/app/src && supabase start" "supabase start" "$T/plain"
  rm -r "$T/app/.github"; echo '# Environment variables and MCP config (added by infra-setup)' >"$T/app/.gitignore"
  denied "supabase start" "supabase start"
}

@test "pass: supabase start elsewhere, with a local URL, --help, and other subcommands" {
  passed "supabase start" "$T/plain"
  passed "cd $T/plain && supabase start"
  passed "cd \"\$X\" && supabase start"
  passed "supabase start --help"
  passed "supabase db push; supabase status"
  passed "echo 'supabase start'"
  echo 'NEXT_PUBLIC_SUPABASE_URL=http://127.0.0.1:54321' >"$T/app/.env.local"
  passed "supabase start"
}

@test "deny: git add that would stage .env.local or .mcp.json" {
  denied "git add ." ".env.local"
  denied "git add -A && git commit -m x" ".mcp.json"
  denied "git add .mcp.json" ".gitignore"
  denied "git add -A && git commit -m \"\$(cat <<'EOF'
Fix login that didn't work
EOF
)\"" ".env.local"
  touch "$T/app/.gitignore"
  denied "git add .gitignore .mcp.json" ".mcp.json"
  denied "git -C $T/app add --all" ".env.local" "$T/plain"
  printf '.env.local\n.mcp.json\n' >"$T/app/.gitignore"
  denied "git add -f .env.local" "-f"
  denied "git add -f ." ".mcp.json"
  denied "echo x >> .gitignore; git add -f .mcp.json" ".mcp.json"
  [ -z "$(git -C "$T/app" diff --cached --name-only)" ]   # 試すだけで、何も載せない
}

@test "pass: git add that does not stage them" {
  passed "git add src/a.ts"
  passed "git add src"
  passed "git add -A -- . ':(exclude).env.local' ':(exclude).mcp.json'"
  passed "git add -u"
  passed "git add -n ."
  passed "git add -p"
  passed "printf '.env.local\n.mcp.json\n' >> .gitignore && git add ."
  passed "git add -A" "$T/plain"
  passed "git commit -m 'git add .'"
  printf '.env.local\n.mcp.json\n' >"$T/app/.gitignore"
  passed "git add -A"
  passed "git add ."
}

@test "pass: a file the project already tracks" {
  rm "$T/app/.env.local"
  git -C "$T/app" add .mcp.json
  echo '{"a":1}' >"$T/app/.mcp.json"
  passed "git add -A"
}

@test "failure: a slow git add -n is told, and leaves no index.lock behind" {
  git -C "$T/app" config filter.slow.clean 'sleep 12; cat'
  echo '* filter=slow' >"$T/app/.gitattributes"
  run_hook "git add src/a.ts"
  [ "$status" -eq 1 ]
  [[ "$output" == *"効いていない"*"TimeoutExpired"* ]] || false
  [ ! -e "$T/app/.git/index.lock" ]
}

@test "switch: off in the hook environment passes" {
  INFRA_GUARD=off passed "git add ."
}

@test "failure: a missing part or python3 is told once per session, a crash and unreadable input every time" {
  run bash -c 'echo "supabase start {" | "$1/infra-guard.sh"' _ "$HOOKS"
  [ "$status" -eq 1 ]
  [ "${#lines[@]}" -eq 1 ]
  [[ "$output" == "[infra infra-guard] 効いていない: "* ]] || false
  mkdir "$T/copy"; cp "$HOOKS/infra-guard.sh" "$T/copy/"
  HOOKS="$T/copy"
  run_hook "supabase start"
  [ "$status" -eq 1 ]
  [[ "$output" == *"shell_words.py が無い"* ]] || false
  passed "supabase start"
  run bash -c 'for i in 1 2; do printf "%s" "$1" | "$2/infra-guard.sh"; echo "rc=$?"; done' _ \
    "$(jq -nc --arg c "supabase start" '{session_id:"me",agent_id:"a1",cwd:"/",tool_input:{command:$c}}')" "$HOOKS"
  [ "$(grep -c 'rc=1' <<<"$output")" -eq 2 ]   # サブエージェントからは毎回
  echo "raise RuntimeError('boom')" >"$T/copy/shell_words.py"
  run_hook "supabase start"
  [ "$status" -eq 1 ]
  [ "${#lines[@]}" -eq 1 ]
  [[ "$output" == *"RuntimeError: boom"* ]] || false
  mkdir "$T/bin"; ln -s "$(command -v cat)" "$T/bin/cat"
  run env PATH="$T/bin" /bin/bash -c 'echo "supabase start" | /bin/bash "$1/infra-guard.sh"' _ "$HOOKS"
  [ "$status" -eq 1 ]
  [[ "$output" == *"python3 が無い"* ]] || false
  sed '/^import json, os/,/^PY$/{/^PY$/!d;}' "$HOOKS/infra-guard.sh" >"$T/copy/empty.sh"; cp "$T/copy/empty.sh" "$T/copy/infra-guard.sh"
  run bash -c 'printf "%s" "$1" | bash "$2/infra-guard.sh"' _ "$(jq -nc --arg c "supabase start" '{session_id:"s3",cwd:"/",tool_input:{command:$c}}')" "$HOOKS"
  [ "$status" -eq 1 ]
  [[ "$output" == *"判定の本体を読めない"* ]] || false
}

@test "registered in hooks.json for Bash" {
  jq -e '.hooks.PreToolUse[] | select(.matcher == "Bash") | .hooks[] | select(.command | test("/hooks/infra-guard\\.sh"))' "$HOOKS/hooks.json"
}

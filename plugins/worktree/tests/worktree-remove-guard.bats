#!/usr/bin/env bats
# 作業中のワークツリーを消すコマンドを止める hook（issue #2345）。
# 削除のコマンドは打たず、hook に JSON を渡して判定だけを見る。ps・lsof・orca は差し替える。

setup() {
  HOOKS="$(cd "$(dirname "$BATS_TEST_FILENAME")/../hooks" && pwd)"
  SKILL="$HOOKS/../skills/wt-clean/SKILL.md"
  T="$(cd "$BATS_TEST_TMPDIR" && pwd -P)"
  unset WORKTREE_REMOVE_GUARD WT
  export HOME="$T/home" TMPDIR="$T/tmp" GUARD_TMP_ROOTS="$T/scratch" STUB="$T/stub"
  export GIT_CONFIG_GLOBAL="$T/gitconfig" GIT_CONFIG_NOSYSTEM=1
  mkdir -p "$T/tmp" "$T/home/.claude/projects" "$T/scratch" "$T/bin" "$STUB"
  git config --global user.email t@example.com
  git config --global user.name t
  R="$T/repo"; A="$T/w/issue-1"; B="$T/w/my tree"
  git init -q "$R"
  (cd "$R" && echo hi >a.md && echo '{}' >package-lock.json && git add -A && git commit -qm init &&
    git worktree add -q "$A" -b a && git worktree add -q "$B" -b b && git worktree add -q "$T/scratch/cmp" -b c) >/dev/null 2>&1
  # 900 が claude 本体、hook はその直下のグループの先頭。@ME@ は hook の python、@PG@ はそのグループ
  printf '%s\n' '800 1 800 02:00:00 -zsh|-zsh' '900 800 900 01:00:00 claude|claude' '@ME@ @PG@ @PG@ 00:01 python3|python3 -I' \
    '@PG@ 900 @PG@ 00:01 bash|bash worktree-remove-guard.sh' >"$STUB/ps"
  printf 'p1\nn/\n' >"$STUB/lsof"
  cat >"$T/bin/ps" <<'S'
#!/bin/bash
pg="$(/bin/ps -o pgid= -p "$PPID" | tr -d ' ')"
rows="$(sed "s/@ME@/$PPID/g; s/@PG@/$pg/g" "$STUB/ps")"
case "$*" in *args=*) sed -E 's/^([0-9]+) [^|]*\|/\1 /' <<<"$rows" ;; *) sed 's/|.*//' <<<"$rows" ;; esac
S
  printf '#!/bin/sh\n[ ! -e "$STUB/lsof-fails" ] || exit 1\ncat "$STUB/lsof"\n' >"$T/bin/lsof"
  printf '#!/bin/sh\necho "$*" >>"$STUB/orca.log"\n[ "$4" = "name:one" ] || exit 1\ncat "$STUB/orca"\n' >"$T/bin/orca"
  jq -nc --arg p "$A" '{result:{worktree:{path:$p}}}' >"$STUB/orca"
  chmod +x "$T/bin/"*
  export PATH="$T/bin:$PATH"
}

proc() { # proc <番号> <親> <グループ> <経過> <名前> <引数> [開いている場所]
  printf '%s %s %s %s %s|%s\n' "$1" "$2" "$3" "$4" "$5" "$6" >>"$STUB/ps"
  printf 'p%s\nn%s\n' "$1" "${7:-$A/src}" >>"$STUB/lsof"
}
reset_procs() { sed -i.bak '5,$d' "$STUB/ps"; printf 'p1\nn/\n' >"$STUB/lsof"; }
log_for() { local d="$HOME/.claude/projects/$(sed 's/[/ ._]/-/g' <<<"$1")"; mkdir -p "$d"; echo x >"$d/${2:-s}.jsonl"; echo "$d/${2:-s}.jsonl"; }

run_hook() { # run_hook <コマンド> [cwd]
  run bash -c 'printf "%s" "$1" | "$2/worktree-remove-guard.sh"' _ \
    "$(jq -nc --arg c "$1" --arg d "${2:-$R}" --arg t "${OWN_LOG:-}" '{session_id:"me",cwd:$d,transcript_path:$t,tool_name:"Bash",tool_input:{command:$c}}')" "$HOOKS"
}
denied() { # denied <コマンド> <文に含むもの> [cwd]
  run_hook "$1" "${3:-}"; echo "[$1] $status $output"
  [ "$status" -eq 0 ] && [[ "$output" == *'"permissionDecision": "deny"'* ]] && [[ "$output" == *"$2"* ]]
}
passed() { run_hook "$@"; echo "[$1] $status $output"; [ "$status" -eq 0 ] && [ -z "$output" ]; }
number() { grep -o 'WORKTREE_REMOVE_CONFIRM=[0-9a-f]*' <<<"$output" | cut -d= -f2; }

@test "deny: each sign of work stops git worktree remove and orca worktree rm" {
  proc 501 1 501 10:00 "/opt/bin/node server.js --token=dummy/value" "node server.js"
  denied "git worktree remove $A" "501(node)"   # 引数は出さない
  denied "orca worktree rm --worktree path:$A --json" "501(node)"
  reset_procs
  log_for "$A"
  denied "git worktree remove --force $A" "24 時間以内の会話ログ"
  rm -rf "$HOME/.claude/projects/"*
  git -C "$R" worktree lock --reason "agent 7" "$A"
  denied "git worktree remove -f -f $A" "agent 7"
  git -C "$R" worktree unlock "$A"
  echo new >"$A/draft.md"
  denied "git worktree remove $A --force" "draft.md"
  [[ "$output" == *"まず残す"* && "$output" == *"オーナー"* && "$output" == *"WORKTREE_REMOVE_CONFIRM="* ]] || false
}

@test "pass: no signs, other subcommands, text, and what git itself refuses" {
  proc 501 1 501 10:00 node "node server.js" "$T/w/issue-10/src"   # 名前の頭が同じだけの別の場所
  proc 502 1 502 10:00 zsh "-zsh"
  touch -t 202001010000 "$(log_for "$A")"
  echo changed >"$A/package-lock.json"
  passed "git worktree remove --force $A"
  passed "orca worktree rm --worktree path:$A --force --json"
  passed "/usr/bin/git -C $R worktree remove '$B'"
  echo x >"$A/draft.md"
  passed "git worktree list; git worktree prune; git worktree add ../x"
  passed "echo 'git worktree remove $A'; grep -rn \"git worktree remove $A\" ."
  passed "git commit -m \"git worktree remove $A を止める\""
  passed "cat <<'X'
git worktree remove $A
X"
  passed "git worktree remove $T/none; git worktree remove $R; git worktree remove; orca worktree rm --help"
  passed "orca worktree rm --environment office --worktree path:$A"
  passed "ls # git worktree remove $A"
  passed "ls -d ../w/* | xargs -n1 echo git worktree remove"
  passed "find ../w -exec echo git worktree remove {} \\;"
  passed "out=\$(git worktree remove '$B' 2>&1); out=\`git worktree remove '$B'\`"
  passed "git commit -m \"\$(cat <<'EOF'
\`git worktree remove $A\` と \$(git worktree remove $A) を止める
EOF
)\""
  passed "echo '\$(git worktree remove $A)' \"\\\`git worktree remove $A\\\` \$HOME\""
}

@test "pass: a comparison tree in a temp area, even with signs" {
  echo x >"$T/scratch/cmp/draft.md"
  proc 501 1 501 10:00 node "node server.js" "$T/scratch/cmp"
  passed "git worktree remove --force $T/scratch/cmp"
  passed "S=$T/scratch; for i in \$(seq 3); do git worktree remove --force \"\$S/wt\$i\"; done"
  passed "for d in $T/scratch/*; do git worktree remove \"\$d\"; done; git worktree remove $T/scratch/wt{1..2}"
  passed "cd $T/scratch && git -C $R worktree list && git worktree remove cmp"
  GUARD_TMP_ROOTS="$T/tmp" passed "T=\$(mktemp -d); git worktree add \"\$T/a\"; git worktree remove --force \"\$T/a\""
}

@test "pass: only helper processes and the log of this very session" {
  local own; own="$(log_for "$A" own)"
  printf 'p900\nn%s\np800\nn%s\n' "$A" "$A" >>"$STUB/lsof"
  proc 901 900 900 59:00 node "npm exec mcp-server"
  proc 902 901 900 59:00 node "node mcp-server"
  proc 903 900 903 59:00 sh "sh -c watcher"
  proc 904 903 903 59:00 git "git -c core.fsmonitor= fsmonitor--daemon run"
  proc 905 900 905 00:02 python3 "python3 other_hook.py"
  proc 906 905 905 00:01 jq "jq ."
  OWN_LOG="$own" passed "git worktree remove $A" "$A"
  denied "git worktree remove $A" "own.jsonl"
}

@test "deny: servers and tests this session started, and other sessions" {
  proc 910 900 910 05:00 zsh "/bin/zsh -c source /u/.claude/shell-snapshots/snapshot-zsh-x.sh && eval 'npm run dev'"
  proc 911 910 910 05:00 node "node next dev"
  denied "git worktree remove $A" "911(node)"
  reset_procs
  proc 912 900 912 05:00 node "npm run dev"      # exec でシェルと入れ替わり、本体の直下で動く
  denied "git worktree remove $A" "912(node)"
  reset_procs
  proc 913 900 913 00:01 zsh "/bin/zsh -c source /u/.claude/shell-snapshots/snapshot-zsh-x.sh && eval 'bats x'"
  proc 914 913 913 00:01 bats "bats x"           # hook と同時に始まっても、Bash ツールの子は数える
  denied "git worktree remove $A" "914(bats)"
  reset_procs
  proc 915 1 915 05:00 claude "claude"
  proc 916 915 915 05:00 node "npm exec mcp-server"
  denied "git worktree remove $A" "915(claude)、916(node)"
}

@test "deny: when the session body is unknown, its helpers count" {
  sed -i.bak 's/^900 .*/900 800 900 01:00:00 node|node/' "$STUB/ps"
  proc 901 900 900 59:00 node "npm exec mcp-server"
  denied "git worktree remove $A" "901(node)"
}

@test "orphans: not counted only when nothing in the tree or the logs is recent" {
  proc 501 1 501 3-00:00:00 node "node server.js"
  proc 502 501 501 3-00:00:00 esbuild "esbuild"
  denied "git worktree remove $A" "501(node)、502(esbuild)"
  find "$A" -exec touch -h -t 202001010000 {} +
  passed "git worktree remove $A"
  sed -i.bak 's/^501 1 /501 700 /' "$STUB/ps"; echo '700 1 700 3-00:00:00 Terminal|Terminal' >>"$STUB/ps"
  denied "git worktree remove $A" "501(node)"
}

@test "targets: ordinary ways of writing the path are read" {
  echo x >"$A/draft.md"; echo x >"$B/draft.md"
  denied "git worktree remove '$B'" "my tree"
  denied "cd ../w && git worktree remove issue-1" "$A"
  denied "git -C $T/w worktree remove ./issue-1" "$A" /
  denied "git worktree remove issue-1" "$A"
  denied "WT=$A; MAIN_REPO=$R
git -C \"\$MAIN_REPO\" worktree remove \"\$WT\" --force" "$A"
  denied "for n in 1 2; do git worktree remove --force $T/w/issue-\$n; done" "$A"
  WT="$A" denied 'git worktree remove "$WT"' "$A"
  denied "cd $A && sudo git worktree remove ." "$A"
  denied "orca worktree rm --worktree name:one" "$A"
  denied "git worktree remove $T/none; git worktree remove $A" "$A"
  denied "ls | xargs -I{} true; git worktree \\
 remove $A" "$A"
  denied "if ! out=\"\$(git worktree remove $A 2>&1)\"; then echo \"\$out\"; fi" "$A"
  denied "WT=$A; echo \"it's \`git worktree remove \$WT\`\"" "$A"
  denied "if true; then WT=$A; else WT=$T/none; fi; git worktree remove \$WT" "$A"
  denied "WT=$A; [ -d x ] && WT=$T/none; git worktree remove \$WT" "$A"
}

@test "targets: an unreadable target is denied with how to rewrite it, and no number" {
  local c
  for c in 'git worktree list | while read -r WT x; do git worktree remove "$WT"; done' \
    'ls ../w | xargs git worktree remove --force' 'ls | xargs -I% git worktree remove ../w/%' \
    'git worktree remove "$(cat list)"' 'orca worktree rm --worktree "path:$UNSET_VAR"' \
    'for d in ../w/*; do git worktree remove "$d"; done' 'for i in {1..2}; do git worktree remove ../w/issue-$i; done' \
    'git worktree remove ../w/issue-{1,2}' 'WT=../w/issue-*; git worktree remove $WT' \
    'read -r WT; [ -n "$WT" ] || WT=/none; git worktree remove "$WT"' \
    'find ../w -exec echo {} \; -exec git worktree remove {} \;' \
    'find ../w -name echo -exec git -C .. worktree remove --force {} \;' 'find ../w -name printf -execdir git worktree remove {} +' \
    'find ../w -exec git -C {} status \; -exec git worktree remove {} \;' \
    'orca worktree rm --worktree name:unknown' 'cd "$UNSET_VAR"; git worktree remove issue-1'; do
    WT="$T/scratch/x" denied "$c" "絶対パスを文字で"
    [ -z "$(number)" ]
  done
}

@test "confirm: a number passes only for that target in that state, one at a time" {
  local n log
  echo x >"$A/draft.md"; echo x >"$B/draft.md"; log="$(log_for "$A")"
  denied "git worktree remove $A" "draft.md"; n="$(number)"
  [ -n "$n" ]
  passed "WORKTREE_REMOVE_CONFIRM=$n git worktree remove --force $A"
  passed "WT=$A
kill_devserver_under \"\$WT\" || exit 1
WORKTREE_REMOVE_CONFIRM=$n git -C $R worktree remove --force \"\$WT\""
  passed "WORKTREE_REMOVE_CONFIRM=$n orca worktree rm --worktree path:$A --force"
  denied "WORKTREE_REMOVE_CONFIRM=$n git worktree remove '$B'" "今の状態のものではない"
  denied "WORKTREE_REMOVE_CONFIRM=0000000000 git worktree remove $A" "$n"
  denied "WORKTREE_REMOVE_CONFIRM=$n git worktree remove $A; git worktree remove $A" "削除は 1 つだけ書く"
  [[ "$output" != *"今の状態のものではない"* ]] || false
  denied "echo WORKTREE_REMOVE_CONFIRM=$n; git worktree remove $A" "$n"
  denied "WORKTREE_REMOVE_CONFIRM=$n git worktree remove $A; WORKTREE_REMOVE_CONFIRM=$n git worktree remove '$B'" "1 つずつ"
  [ -z "$(number)" ]
  touch -t 202001010000 "$A/draft.md"
  denied "WORKTREE_REMOVE_CONFIRM=$n git worktree remove $A" "今の状態のものではない"
  [ "$(number)" != "$n" ]; n="$(number)"
  passed "WORKTREE_REMOVE_CONFIRM=$n git worktree remove $A"
  touch -t "$(date '+%Y%m%d')0000" "$log"
  proc 501 1 501 10:00 node "node server.js"
  denied "WORKTREE_REMOVE_CONFIRM=$n git worktree remove $A" "501(node)"
}

@test "pass: reap and the other scripts with their own checks" {
  echo x >"$A/draft.md"
  passed "bash plugins/dev-workflow/scripts/epic-dispatch.sh reap 12"
  passed "bash plugins/dev-workflow/scripts/epic-launch-tmux.sh remove $A"
}

@test "uninspectable: a failed check counts as a sign, and a number still works" {
  touch "$STUB/lsof-fails"; : >"$STUB/lsof"
  denied "git worktree remove $A" "プロセスを検査できない"
  passed "WORKTREE_REMOVE_CONFIRM=$(number) git worktree remove $A"
  rm "$STUB/lsof-fails"; printf 'p1\nn/\n' >"$STUB/lsof"
  passed "git worktree remove $A"
  cp "$A/.git" "$T/dotgit"; echo "gitdir: $T/nowhere" >"$A/.git"
  denied "git worktree remove $A" "未コミットの変更を検査できない"
  [[ "$output" == *"ロックの状態を検査できない"* ]] || false
  cp "$T/dotgit" "$A/.git"
  [ "$(id -u)" -ne 0 ] || skip "root は権限の無いフォルダも読める"
  log_for "$A" >/dev/null; chmod 000 "$HOME/.claude/projects"/*
  run_hook "git worktree remove $A"
  chmod 700 "$HOME/.claude/projects"/*
  [[ "$output" == *"会話ログを検査できない"* ]] || false
}

@test "uninspectable: pgrep stands in when lsof is missing" {
  mkdir "$T/few"
  local c
  for c in bash cat python3 git sed tr; do ln -s "$(command -v "$c")" "$T/few/$c"; done
  cp "$T/bin/ps" "$T/few/ps"
  printf '#!/bin/sh\n[ "$1" = -f ] && echo 501\n' >"$T/few/pgrep"; chmod +x "$T/few/pgrep"
  echo '501 1 501 10:00 node|node server.js' >>"$STUB/ps"
  local json; json="$(jq -nc --arg c "git worktree remove $A" --arg d "$R" '{cwd:$d,tool_input:{command:$c}}')"
  run env PATH="$T/few" bash -c 'printf "%s" "$1" | "$2/worktree-remove-guard.sh"' _ "$json" "$HOOKS"
  echo "$output"
  [[ "$output" == *"501(node)"* ]] || false
}

@test "failure: a broken guard blocks deletions, and only deletions" {
  local real="$HOOKS" what
  mkdir "$T/copy" "$T/bare"; cp "$HOOKS/worktree-remove-guard.sh" "$T/copy/"; HOOKS="$T/copy"
  ln -s "$(command -v cat)" "$T/bare/cat"
  for what in missing crash; do
    [ "$what" = missing ] || echo "raise RuntimeError('boom')" >"$T/copy/shell_words.py"
    run_hook "git worktree remove $A"
    [ "$status" -eq 2 ]
    [[ "${lines[0]}" == "[worktree worktree-remove-guard] 効いていない: "* ]] || false
    [[ "${lines[1]}" == *'! <コマンド>'* ]] || false
    passed "ls; rm -rf worktree"
  done
  HOOKS="$real"
  run env PATH="$T/bare" /bin/bash -c 'echo "{\"command\":\"git worktree remove x\"}" | /bin/bash "$1/worktree-remove-guard.sh"' _ "$HOOKS"
  [ "$status" -eq 2 ]
  [[ "$output" == *"python3 が無い"* ]] || false
  run bash -c 'echo "{\"tool_input\":{\"command\":\"git worktree remove" | "$1/worktree-remove-guard.sh"' _ "$HOOKS"
  [ "$status" -eq 2 ]
  run bash -c 'echo "{\"tool_input\":{\"command\":\"ls" | "$1/worktree-remove-guard.sh"' _ "$HOOKS"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "failure: input that may or may not be a deletion passes, and is told" {
  run bash -c 'for i in 1 2; do printf "" | "$1/worktree-remove-guard.sh"; echo "rc=$?"; done' _ "$HOOKS"
  [ "$(grep -c '効いていない: ' <<<"$output")" -eq 2 ]
  [ "$(grep -c 'rc=1' <<<"$output")" -eq 2 ]
  run bash -c 'for i in 1 2; do echo "{\"session_id\":\"s1\"}" | "$1/worktree-remove-guard.sh"; echo "rc=$?"; done' _ "$HOOKS"
  [ "$(grep -c '効いていない: ' <<<"$output")" -eq 1 ]
  [[ "$output" == *"rc=1"*"rc=0" ]] || false
}

@test "switch: only the hook environment turns it off" {
  echo x >"$A/draft.md"
  WORKTREE_REMOVE_GUARD=off passed "git worktree remove $A"
  denied "WORKTREE_REMOVE_GUARD=off git worktree remove $A" "draft.md"
}

@test "same lists as wt-clean, and registered in hooks.json" {
  local names files
  names="$(sed -n 's/^IGNORED_PROCS = "\(.*\)"\.split.*/\1/p' "$HOOKS/worktree-remove-guard.sh")"
  files="$(sed -n 's/^HARMLESS_DIRTY = "\(.*\)"\.split.*/\1/p' "$HOOKS/worktree-remove-guard.sh")"
  [ -n "$names" ] && [ -n "$files" ]
  [ "$(awk '/^detect_active_procs_under\(\) \{/,/^}$/' "$SKILL" | sed -n 's/^ *\(bash|zsh|[^)]*\)).*/\1/p')" = "$names" ]
  [ "$(sed -n 's/^HARMLESS_DIRTY_FILES="\(.*\)"/\1/p' "$SKILL")" = "$files" ]
  jq -e '.hooks.PreToolUse[] | select(.matcher == "Bash") | .hooks[] | select(.command | test("/hooks/worktree-remove-guard\\.sh")) | .timeout == 30' "$HOOKS/hooks.json"
}

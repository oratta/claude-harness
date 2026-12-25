#!/usr/bin/env bats
# レビューゲートに合格していない PR の直接マージを止める hook（issue #2329）。gh は偽物を置き、本物の GitHub には問い合わせない

load ../../../tests/lib/git-isolate

HEAD_SHA=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
OLD_SHA=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb

setup() {
  git_isolate_config
  HOOKS="$(cd "$(dirname "$BATS_TEST_FILENAME")/../hooks" && pwd)"
  T="$(cd "$BATS_TEST_TMPDIR" && pwd -P)"
  unset DEV_WORKFLOW_MERGE_GUARD DEV_WORKFLOW_UNATTENDED DEV_WORKFLOW_GIT_GUARD_NO_ASK DEVELOP_ROLE GH_REPO GH_HOST
  export TMPDIR="$T/tmp" FAKE="$T/fake"
  mkdir -p "$T/tmp" "$T/bin" "$T/repo/sub" "$FAKE"
  : >"$FAKE/calls"
  # 偽の gh: 呼び出しを記録し、PR の指し方（無ければ current）と同じ名前のファイルを返す
  cat >"$T/bin/gh" <<'SH'
#!/bin/bash
echo "$PWD|$*" >>"$FAKE/calls"
[ -z "${FAKE_SLEEP:-}" ] || exec sleep "$FAKE_SLEEP"
[ "$1 $2" = "pr view" ] || { echo "unexpected: $*" >&2; exit 9; }
sel=current
while [ $# -gt 0 ]; do [ "$1" = "--" ] && { sel="${2:-current}"; break; }; shift; done
f="$FAKE/${sel//\//_}"
[ -f "$f" ] || { echo "no pull requests found for $sel" >&2; exit 1; }
cat "$f"
SH
  chmod +x "$T/bin/gh"
  PATH="$T/bin:$PATH"
  pr 1; pr 1 current; pr 1 feat/x; pr 1 https://github.com/o/r/pull/1
  LABELS='["needs-approval"]' pr 2
}

comment() { jq -nc --arg a "${3:-OWNER}" --arg b "$1"$'\n'"対象 HEAD: $2"$'\n\n本文' '{authorAssociation:$a,body:$b}'; }
# pr <番号> [ファイル名] — LABELS と COMMENTS（1 行 1 件の JSON）で中身を変える。既定は合格した PR
pr() {
  local comments="${COMMENTS-$(comment '## リスク宣言' "$HEAD_SHA"; comment '## 動作確認' "$HEAD_SHA")}"
  local name="${2:-$1}"
  jq -n --argjson n "$1" --arg h "$HEAD_SHA" --argjson l "${LABELS:-[\"agent-review:passed\"]}" --argjson c "$(jq -sc . <<<"$comments")" \
    '{number:$n,url:"https://github.com/o/r/pull/\($n)",headRefOid:$h,labels:[$l[]|{name:.}],comments:$c}' >"$FAKE/${name//\//_}"
}

payload() { # MODE と AGENT で呼び出し元を変える
  jq -nc --arg c "$1" --arg d "$T/repo" --arg m "${MODE-default}" --arg a "${AGENT:-}" \
    '{session_id:"me",cwd:$d,permission_mode:$m,tool_name:"Bash",tool_input:{command:$c}} + (if $a == "" then {} else {agent_id:$a} end)'
}
run_hook() { run bash -c 'printf "%s" "$1" | "$2/merge-gate-guard.sh"' _ "$(payload "$1")" "$HOOKS"; echo "[$1] $status $output"; }
passed() { run_hook "$1"; [ "$status" -eq 0 ] && [ -z "$output" ]; }
# stopped <ask|deny> <コマンド> [理由に含む文]...
stopped() {
  local want="$1" command="$2" text; shift 2
  run_hook "$command"
  [ "$status" -eq 0 ] || return 1
  [ "$(jq -r .hookSpecificOutput.permissionDecision <<<"$output")" = "$want" ] || return 1
  REASON="$(jq -r .hookSpecificOutput.permissionDecisionReason <<<"$output")"
  for text; do [[ "$REASON" == *"$text"* ]] || { echo "無い: $text"; return 1; }; done
}
untouched() { : >"$FAKE/calls"; passed "$1" && [ ! -s "$FAKE/calls" ]; }

@test "pass: a PR that passed the gate, however it is named" {
  passed "gh pr merge 1"
  passed "gh pr merge 1 --squash --delete-branch -t 'x 2' --body \"\$(date)\""
  passed "gh pr merge -sd --auto 1"
  passed "gh pr merge https://github.com/o/r/pull/1 -m"
  passed "gh pr merge feat/x"
  passed "gh pr merge"
  passed "gh api -X PUT repos/o/r/pulls/1/merge -f merge_method=squash"
  passed "gh api --method=PUT /repos/{owner}/{repo}/pulls/1/merge"
  passed "if true; then gh pr merge 1 2>&1 | tail -3; fi"
}

@test "pass: a renewed gate passes even with old and outsider comments left" {
  COMMENTS="$(comment '## リスク宣言' "$OLD_SHA"; comment '## 動作確認' "$OLD_SHA"; comment '## 動作確認' "$HEAD_SHA" NONE
    for _ in $(seq 120); do comment 'x' "$OLD_SHA"; done
    comment '## リスク宣言' "$HEAD_SHA" MEMBER; comment '## 動作確認' "$HEAD_SHA" COLLABORATOR)" pr 3
  passed "gh pr merge 3"
}

@test "stop: a PR that has not passed, with what is missing" {
  stopped ask "gh pr merge 2" "https://github.com/o/r/pull/2" "agent-review:passed が無い" "needs-approval" "pr-review-gate"
  stopped ask "gh pr merge 2 --auto" "https://github.com/o/r/pull/2"
  stopped ask "gh api repos/o/r/pulls/2/merge -X PUT" "https://github.com/o/r/pull/2"
  local l
  for l in agent-review:pending agent-review:failed needs-approval; do
    LABELS="[\"agent-review:passed\",\"$l\"]" pr 4
    stopped ask "gh pr merge 4" "$l"
  done
  COMMENTS="$(comment '## リスク宣言' "$HEAD_SHA")" pr 4
  stopped ask "gh pr merge 4" "## 動作確認"
  COMMENTS="$(comment '## リスク宣言' "$HEAD_SHA" NONE; comment '## 動作確認' "$HEAD_SHA")" pr 4
  stopped ask "gh pr merge 4" "## リスク宣言"
  LABELS='[]' COMMENTS='' pr 4   # ゲートを使っていないリポジトリの PR
  stopped ask "gh pr merge 4" "agent-review:passed が無い"
}

@test "stop: commits pushed after the pass" {
  COMMENTS="$(comment '## リスク宣言' "$OLD_SHA"; comment '## 動作確認' "$OLD_SHA")" pr 5
  stopped ask "gh pr merge 5" "今の HEAD" "取り直"
  stopped ask "git push && gh pr merge 1" "git push" "分けて"
  stopped ask "git -C sub push origin HEAD; gh pr merge 1" "git push"
  passed "git -C push status; gh pr merge 1 && git push"
}

@test "stop: every merge in the command needs a pass" {
  stopped ask "gh pr merge 1 && gh pr merge 2" "pull/2"
  [[ "$REASON" != *"pull/1"* ]] || false
  stopped ask "gh pr merge 1; (cd sub; gh api -X PUT repos/o/r/pulls/2/merge)" "pull/2"
}

@test "target: -R, cd and variables in the same command name the PR" {
  passed "N=1; gh pr merge \$N -R o/r"
  passed "gh pr merge -Ro/r 1"
  passed "R=o/r N='1'
gh api -X PUT \"repos/\$R/pulls/\${N}/merge\""
  grep -q -- "-R o/r --json .* -- 1$" "$FAKE/calls"
  passed "cd sub && gh pr merge"
  tail -1 "$FAKE/calls" | grep -q "^$T/repo/sub|"
  stopped ask "export N=2; gh pr merge \"\$N\"" "pull/2"
}

@test "stop: a PR that cannot be read from the command, without asking GitHub" {
  local c
  for c in 'for n in 1 2; do gh pr merge $n; done' 'echo 1 | xargs gh pr merge --squash' 'gh pr merge $(cat n)' 'gh pr merge $N' \
    'N=1; N=2; gh pr merge $N' 'N=1; read N; gh pr merge $N' 'gh pr merge 1 $FLAGS' 'gh pr merge 1 -R $R' \
    'GH_REPO=o/r gh pr merge 1' 'export GH_HOST=h; gh pr merge 1' 'gh api --hostname h -X PUT repos/o/r/pulls/1/merge' \
    'gh api -X PUT repos/o/r/pulls/$N/merge' 'cd "$D" && gh pr merge 1' 'cd nowhere && gh pr merge 1' \
    'git checkout x && gh pr merge' 'gh pr checkout 1; gh pr merge' \
    "gh api graphql -f query='mutation { mergePullRequest(input: {}) { clientMutationId } }'" \
    'Q="mutation { enablePullRequestAutoMerge }"; gh api graphql -f query="$Q"'; do
    stopped ask "$c" "決められない" "文字のまま" || return 1
  done
  [ ! -s "$FAKE/calls" ]
}

@test "stop: the pass cannot be confirmed" {
  stopped ask "gh pr merge 99" "確かめられない" "no pull requests found for 99"
  [ "$(jq 'has("systemMessage")' <<<"$output")" = false ]
  echo '{"number":' >"$FAKE/6"
  stopped ask "gh pr merge 6" "確かめられない" "応答"
  echo '{"number":6,"url":"u","headRefOid":"","labels":[],"comments":[]}' >"$FAKE/6"
  stopped ask "gh pr merge 6" "確かめられない" "応答"
  sed 's/^BUDGET = .*/BUDGET = 1/' "$HOOKS/merge-gate-guard.sh" >"$T/tmp/merge-gate-guard.sh"
  chmod +x "$T/tmp/merge-gate-guard.sh"; cp "$HOOKS/shell_words.py" "$T/tmp/"
  FAKE_SLEEP=20 HOOKS="$T/tmp" stopped ask "gh pr merge 1" "確かめられない" "時間切れ"
}

@test "stop: an internal failure after the merge is recognized is also told" {
  local p message
  mkdir "$T/nogh"
  for p in bash cat python3 git; do ln -s "$(command -v $p)" "$T/nogh/$p"; done
  for p in default dontAsk; do
    run env PATH="$T/nogh" bash -c 'printf "%s" "$1" | "$2/merge-gate-guard.sh"' _ "$(MODE=$p payload "gh pr merge 1 -R o/r")" "$HOOKS"
    [ "$status" -eq 0 ]
    message="$(jq -r .systemMessage <<<"$output")"
    [[ "$message" == "[dev-workflow merge-gate-guard] 効いていない: "*gh* ]] || false
    [[ "$output" == *"確かめられない"* ]] || false
  done
  [[ "$output" == *"https://github.com/o/r/pull/1"* ]] || false
  sed 's/^def view(.*/&\n    raise RuntimeError("boom")/' "$HOOKS/merge-gate-guard.sh" >"$T/tmp/merge-gate-guard.sh"
  chmod +x "$T/tmp/merge-gate-guard.sh"; cp "$HOOKS/shell_words.py" "$T/tmp/"
  HOOKS="$T/tmp" stopped ask "gh pr merge 1" "RuntimeError: boom"
  [[ "$(jq -r .systemMessage <<<"$output")" == *"効いていない"*"RuntimeError: boom"* ]] || false
}

@test "failure: unreadable input and a broken part pass with one line; no python3 is silent" {
  run bash -c 'echo "gh pr merge {" | "$1/merge-gate-guard.sh"' _ "$HOOKS"
  [ "$status" -eq 1 ]
  [ "${#lines[@]}" -eq 1 ]
  [[ "$output" == "[dev-workflow merge-gate-guard] 効いていない: "* ]] || false
  mkdir "$T/copy"; cp "$HOOKS/merge-gate-guard.sh" "$T/copy/"
  HOOKS="$T/copy"
  run_hook "gh pr merge 2"
  [ "$status" -eq 1 ]
  [[ "$output" == *"shell_words.py が無い"* ]] || false
  passed "gh pr merge 2"   # 同じ欠落は 1 セッションに 1 回
  AGENT=a1 run_hook "gh pr merge 2"; [ "$status" -eq 1 ]
  AGENT=a1 run_hook "gh pr merge 2"; [ "$status" -eq 1 ]
  echo "raise RuntimeError('boom')" >"$T/copy/shell_words.py"
  run_hook "gh pr merge 2"
  [ "$status" -eq 1 ]
  [ "${#lines[@]}" -eq 1 ]
  [[ "$output" == *"RuntimeError: boom"* ]] || false
  mkdir "$T/nopy"; ln -s "$(command -v cat)" "$T/nopy/cat"
  run env PATH="$T/nopy" /bin/bash -c 'echo "gh pr merge 2" | /bin/bash "$1/merge-gate-guard.sh"' _ "$HOOKS"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "decision: ask for the owner's session, deny with a handover elsewhere" {
  local m
  for m in default acceptEdits plan bypassPermissions; do MODE=$m stopped ask "gh pr merge 2" "pr-review-gate"; done
  for m in dontAsk auto ""; do MODE=$m stopped deny "gh pr merge 2" "打ち直さず" "https://github.com/o/r/pull/2"; done
  AGENT=a1 stopped deny "gh pr merge 2" "打ち直さず" "https://github.com/o/r/pull/2"
  [[ "$REASON" != *"pr-review-gate"* ]] || false
  AGENT=a1 stopped deny 'gh pr merge $(cat n)' "打ち直さず" "元のコマンド" "決められない"
  [[ "$REASON" != *"文字のまま"* ]] || false
  AGENT=a1 stopped deny "git push; gh pr merge 1" "打ち直さず" "https://github.com/o/r/pull/1"
  [[ "$REASON" != *"分けて"* ]] || false
  DEVELOP_ROLE=implement stopped deny "gh pr merge 2"
  DEV_WORKFLOW_UNATTENDED=1 stopped deny "gh pr merge 2"
  DEV_WORKFLOW_GIT_GUARD_NO_ASK=no stopped deny "gh pr merge 2"
  DEV_WORKFLOW_UNATTENDED=" 0 " DEV_WORKFLOW_GIT_GUARD_NO_ASK=" " stopped ask "gh pr merge 2"
}

@test "pass: text that only mentions a merge, without asking GitHub" {
  untouched "grep -rn 'gh pr merge 2' docs | head"
  untouched "rg \"gh pr merge\" ."
  untouched "gh pr comment 2 --body 'gh pr merge 2'"
  untouched "gh issue comment 2 --body \"\$(cat <<'X'
gh pr merge 2
X
)\""
  untouched "cat > a.md <<X
gh pr merge 2
X"
  untouched "git commit -m 'gh pr merge 2 を止める'"
  untouched "ls # gh pr merge 2"
  untouched "gh pr merge --help"
  untouched "gh pr merge 2 --disable-auto"
  untouched "gh api repos/o/r/pulls/2/merge"
  untouched "gh api repos/o/r/pulls/2/merge -i --jq .merged"
  untouched "gh api graphql -f query='{ repository { mergeCommitAllowed } }'"
  untouched "git merge origin/main && git push"
  untouched "gh pr view 2 --json mergedAt"
}

@test "switch: off in the hook environment passes; a prefix in the command does not" {
  DEV_WORKFLOW_MERGE_GUARD=off untouched "gh pr merge 2"
  stopped ask "DEV_WORKFLOW_MERGE_GUARD=off gh pr merge 2"
}

@test "registered in hooks.json for Bash" {
  jq -e '.hooks.PreToolUse[] | select(.matcher == "Bash") | .hooks[] | select(.command | test("/hooks/merge-gate-guard\\.sh")) | .timeout > 20' "$HOOKS/hooks.json"
}

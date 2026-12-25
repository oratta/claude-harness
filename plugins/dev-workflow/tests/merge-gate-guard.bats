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

# comment <見出し> <HEAD> [投稿者の関係] [3 行目から後ろ]
comment() { jq -nc --arg a "${3:-OWNER}" --arg b "$1"$'\n'"対象 HEAD: $2"$'\n'"${4-リスクなし — x}" '{authorAssociation:$a,url:"https://github.com/o/r/pull/1#issuecomment-1",body:$b}'; }
HEADS=('## リスク宣言' '## 仕様宣言' '## 動作確認' '## ドキュメント文字列の整合確認')
# records <HEAD> [投稿者の関係] — 合格に要る記録の全部。SKIP の見出しは除く。RISK でリスク宣言の 3 行目からを変える
records() {
  local h
  for h in "${HEADS[@]}"; do
    [ "$h" = "${SKIP:-}" ] && continue
    if [ "$h" = '## リスク宣言' ]; then comment "$h" "$1" "${2:-OWNER}" "${RISK-リスクなし — x}"; else comment "$h" "$1" "${2:-OWNER}"; fi
  done
}
NEED='主のリスク許容が必要。'
ALLOWED="$NEED"$'\n- 主の回答: 許容 — 進めてよい\n- 真正性確認: 済'
REFUSED="$NEED"$'\n- 主の回答: 許容 — 進めてよい\n- 真正性確認: 済\n- 主の回答: 不許容 — やめる'
# pr <番号> [ファイル名] — LABELS と COMMENTS（1 行 1 件の JSON）で中身を変える。既定は合格した PR
pr() {
  local comments="${COMMENTS-$(records "$HEAD_SHA")}"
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
  COMMENTS="$(records "$OLD_SHA"; records "$HEAD_SHA" NONE
    for _ in $(seq 120); do comment 'x' "$OLD_SHA"; done
    records "$HEAD_SHA" MEMBER)" pr 3
  passed "gh pr merge 3"
  COMMENTS="$(records "$OLD_SHA"; records "$HEAD_SHA" COLLABORATOR)" pr 3
  passed "gh pr merge 3"
}

@test "stop: a PR that has not passed, with what is missing" {
  stopped ask "gh pr merge 2" "https://github.com/o/r/pull/2" "agent-review:passed が無い" "needs-approval" "pr-review-gate"
  stopped ask "gh pr merge 2 --auto" "https://github.com/o/r/pull/2"
  stopped ask "gh api repos/o/r/pulls/2/merge -X PUT" "https://github.com/o/r/pull/2"
  local l h
  for l in agent-review:pending agent-review:failed needs-approval; do
    LABELS="[\"agent-review:passed\",\"$l\"]" pr 4
    stopped ask "gh pr merge 4" "$l"
  done
  for h in "${HEADS[@]}"; do
    COMMENTS="$(SKIP="$h" records "$HEAD_SHA")" pr 4
    stopped ask "gh pr merge 4" "足りない記録: 「${h}」"
    [[ "$REASON" != *"今の HEAD（"* ]] || false   # 古い HEAD の記録は無い
    COMMENTS="$(SKIP="$h" records "$HEAD_SHA"; comment "$h" "$HEAD_SHA" NONE)" pr 4
    stopped ask "gh pr merge 4" "足りない記録: 「${h}」"
  done
  LABELS='[]' COMMENTS='' pr 4   # ゲートを使っていないリポジトリの PR
  stopped ask "gh pr merge 4" "agent-review:passed が無い"
}

@test "stop: commits pushed after the pass" {
  COMMENTS="$(records "$OLD_SHA")" pr 5
  stopped ask "gh pr merge 5" "合格が今の HEAD（${HEAD_SHA:0:9}）のものでない" "取り直"
  COMMENTS="$(SKIP='## 仕様宣言' records "$HEAD_SHA"; comment '## 仕様宣言' "$OLD_SHA")" pr 5
  stopped ask "gh pr merge 5" "のものでない" "「## 仕様宣言」"
  COMMENTS="$(SKIP='## 仕様宣言' records "$HEAD_SHA"; comment '## 仕様宣言' "$OLD_SHA" NONE)" pr 5
  stopped ask "gh pr merge 5" "「## 仕様宣言」"
  [[ "$REASON" != *"のものでない"* ]] || false
  stopped ask "git push && gh pr merge 1" "git push" "分けて"
  stopped ask "git -C sub push origin HEAD; gh pr merge 1" "git push"
  passed "git -C push status; gh pr merge 1 && git push"
}

@test "stop: a declaration that needs the owner's acceptance without a valid one" {
  local risk
  for risk in "$NEED" "$REFUSED" "読めない種類"; do
    COMMENTS="$(records "$OLD_SHA"; RISK="$risk" records "$HEAD_SHA")" pr 7
    stopped ask "gh pr merge 7" "https://github.com/o/r/pull/1#issuecomment-1" || return 1
    [[ "$REASON" != *"のものでない"* ]] || return 1   # 足りない記録ではないので、古い HEAD の話にしない
  done
  COMMENTS="$(RISK="$ALLOWED" records "$HEAD_SHA")" pr 7
  passed "gh pr merge 7"
}

# judged — COMMENTS を、auto-merge.yml から切り出した判定そのもの（取得だけ偽の gh）に掛けた結果
judged() {
  local block
  block="$(sed -n '/# >>> passed-head-binding/,/# <<< passed-head-binding/p' "$HOOKS/../templates/auto-merge/.github/workflows/auto-merge.yml")"
  REST="$(jq -sc '[map({author_association:.authorAssociation,html_url:.url,body})]' <<<"$COMMENTS")" REPO=o/r N=1 HEAD_SHA="$HEAD_SHA" \
    bash -c 'set -euo pipefail; gh() { printf "%s" "$REST"; }; judge() { '"$block"'
      }; judge >/dev/null; printf "%s\n" "$BOUND"'
}

@test "records: the same comments get the same result as auto-merge, and every line of it is shown" {
  local risk skip line verdict oks=0 stops=0
  for risk in "リスクなし — x" "$NEED" "$ALLOWED" "$REFUSED" "読めない種類"; do
    for skip in '' '## 仕様宣言' '## リスク宣言'; do
      COMMENTS="$(RISK="$risk" SKIP="$skip" records "$HEAD_SHA")"
      pr 8
      verdict="$(judged)"; [ -n "$verdict" ] || return 1
      if [ "$verdict" = ok ]; then
        passed "gh pr merge 8" || return 1
        oks=$((oks + 1))
      else
        while IFS= read -r line; do
          stopped ask "gh pr merge 8" "$line" || return 1
          AGENT=a1 stopped deny "gh pr merge 8" "$line" "打ち直さず" || return 1
          [[ "$REASON" != *"直し方: "* ]] || return 1
        done <<<"$verdict"
        stops=$((stops + 1))
      fi
    done
  done
  [ "$oks" -eq 2 ] && [ "$stops" -eq 13 ]
}

# copied — hook と、記録の判定を読む auto-merge.yml だけの写しを作り、HOOKS をそこに向ける
copied() {
  local root="$T/copy" from="$HOOKS"
  mkdir -p "$root/hooks" "$root/templates/auto-merge/.github/workflows"
  cp "$from/merge-gate-guard.sh" "$from/shell_words.py" "$root/hooks/"
  YML="$root/templates/auto-merge/.github/workflows/auto-merge.yml"
  cp "$from/../templates/auto-merge/.github/workflows/auto-merge.yml" "$YML"
  HOOKS="$root/hooks"
}

@test "records: a new condition in auto-merge.yml takes effect without touching the hook" {
  copied
  passed "gh pr merge 1"
  sed -i.bak 's/^\( *\)"## 仕様宣言",/&\n\1"## 新しい記録",/' "$YML"
  grep -q '新しい記録' "$YML"
  stopped ask "gh pr merge 1" "「## 新しい記録」"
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

# asked <指し方> <コマンド> — 照会した PR が 1 つで、それが <指し方> であること
asked() { : >"$FAKE/calls"; passed "$2" && [ "$(wc -l <"$FAKE/calls")" -eq 1 ] && grep -q -- "-- $1$" "$FAKE/calls"; }

@test "target: a process substitution is one argument, so the PR after it is the one judged" {
  stopped ask "gh pr merge --squash --body-file <(echo test) 2" "pull/2"
  stopped ask "gh pr merge -F <(echo 'a ) b') 2 && cat < <(echo x)" "pull/2"
  stopped ask "gh pr merge <(echo 1)" "決められない"
  asked 1 "gh pr merge --squash --body-file <(echo test) 1"
  asked 1 "gh pr merge 1 --body-file=<(echo test)"
  asked 1 "gh pr merge --body 'a <( b' 1 --subject 'c ) d'"
}

@test "target: a variable changed by an arithmetic for is not decided by an earlier assignment" {
  stopped ask 'N=1; for ((N=1;N<=2;N++)); do gh pr merge "$N" --squash; done' "決められない"
  stopped ask $'N=1\nfor (( i=0; i<$((3)); i++, N++ ))\ndo gh pr merge $N\ndone' "決められない"
  asked 1 'N=1; for ((i=0;i<3;i++)); do gh pr merge "$N" --squash && break; done'
  asked 1 'N=1; gh pr merge "$N" --squash'
}

@test "target: a variable changed by anything but a plain assignment is not decided, wherever the change is" {
  local c
  for c in 'N=1; ((N++)); gh pr merge $N' 'N=1; while ((N<=3)); do gh pr merge $N; ((N++)); done' 'N=1; : $((N+=1)); gh pr merge $N' \
    'N=1; ((N=2)); gh pr merge $N' 'N=1; N+=2; gh pr merge $N' 'N=1; let N=2; gh pr merge $N' 'N=1; let "N += 1"; gh pr merge $N' \
    'N=1; printf -v N 2; gh pr merge $N' 'N=1; printf -vN 2; gh pr merge $N' 'D=sub; D+=/deep; cd $D && gh pr merge 1'; do
    stopped ask "$c" "決められない" || return 1
  done
  [ ! -s "$FAKE/calls" ]
  # 値を読むだけの式と、単純な代入は、今までどおり
  asked 1 'N=1; if ((N>=1 && N!=2)); then gh pr merge $N; fi; echo "$((N+1))"; printf "%s\n" N'
  asked 1 'N=1; gh pr merge $N'
  asked 1 'D=sub; cd "$D" && gh pr merge 1'
}

@test "target: cd to a variable assigned in the same command is followed" {
  asked 1 'D=sub; cd "$D" && gh pr merge 1'
  grep -q "^$T/repo/sub|" "$FAKE/calls"
  asked 1 "D=$T; cd \"\${D}/repo/sub\" && gh pr merge 1"
  grep -q "^$T/repo/sub|" "$FAKE/calls"
  asked 1 'cd sub && gh pr merge 1'
  : >"$FAKE/calls"
  stopped ask 'D=sub; D=other; cd "$D" && gh pr merge 1' "どのディレクトリ"
  stopped ask 'D=$(pwd); cd "$D" && gh pr merge 1' "どのディレクトリ"
  stopped ask 'D=nowhere; cd "$D" && gh pr merge 1' "どのディレクトリ"
  [ ! -s "$FAKE/calls" ]
}

@test "target: a merge behind a prefix command whose option takes a value is judged" {
  local p
  for p in 'env -u FOO' 'timeout -s TERM 60' 'timeout -k 5 60' 'sudo -u me' 'nice -n 5' 'caffeinate -i' \
    'timeout 60' 'timeout --signal=TERM 60' 'time' 'nohup' 'command' 'env FOO=1' 'if ! env -u FOO'; do
    stopped ask "$p gh pr merge 2" "pull/2" || return 1
    asked 1 "$p gh pr merge 1" || return 1
  done
  stopped ask "gtimeout 60 gh pr merge 2" "pull/2"
  : >"$FAKE/calls"
  for p in 'env -u GH_REPO' 'env -u GH_HOST' 'env -uGH_REPO' 'env --unset=GH_HOST' 'env -u FOO GH_REPO=o/x'; do
    stopped ask "$p gh pr merge 1" "GH_REPO か GH_HOST" || return 1
  done
  stopped ask "echo 1 | env -u FOO xargs gh pr merge" "xargs"
  [ ! -s "$FAKE/calls" ]
  untouched "timeout 60 rg 'gh pr merge'"
  untouched "env -u FOO grep 'gh pr merge' x"
  untouched "env -u FOO gh pr view 2 --json mergedAt"
  untouched "timeout -k 5 60 gh pr comment 2 --body 'gh pr merge 2'"
}

@test "target: GH_HOST and GH_REPO in the text of a merge are not environment settings" {
  asked 1 "gh pr merge 1 --squash --body 'GH_HOST=github.com'"
  asked 1 "gh pr merge 1 --subject 'GH_REPO=xxx' -b GH_REPO"
  local c
  for c in 'GH_HOST=h gh pr merge 1' 'env GH_REPO=o/x gh pr merge 1' 'export GH_REPO=o/x; gh pr merge 1' 'unset GH_REPO; gh pr merge 1'; do
    stopped ask "$c" "GH_REPO か GH_HOST" || return 1
  done
}

@test "graphql: only the operation in the query counts, not strings, comments or variables" {
  untouched "gh api graphql -f query='mutation(\$body:String!){addComment(input:{subjectId:\"x\",body:\$body}){clientMutationId}}' -f body='gh pr merge 2 or mergePullRequest'"
  untouched "gh api graphql -f query='mutation{addComment(input:{subjectId:\"x\",body:\"a \\\" \`mergePullRequest\` b\"}){clientMutationId}}'"
  untouched "gh api graphql -f query='# mergePullRequest
    mutation{addComment(input:{body:\"\"\"a \" mergePullRequest
    \"\"\"}){clientMutationId}}'"
  local c
  for c in "-f query='mutation{mergePullRequest(input:{pullRequestId:\"x\"}){clientMutationId}}'" \
    "-F id=x -f query='# \"
      mutation(\$id:ID!){a:enablePullRequestAutoMerge(input:{pullRequestId:\$id}){clientMutationId}}'" \
    '-f query="mutation{mergePullRequest(input:{pullRequestId:\"$ID\"}){clientMutationId}}"' \
    '-f query="$(printf "mutation{mergePullRequest(input:{})}")"'; do
    stopped ask "gh api graphql $c" "graphql のマージ" || return 1
  done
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
  copied
  sed -i.bak 's/^BUDGET = .*/BUDGET = 1/' "$HOOKS/merge-gate-guard.sh"
  FAKE_SLEEP=20 stopped ask "gh pr merge 1" "確かめられない" "時間切れ"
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
  copied
  sed -i.bak 's/^def view(.*/&\n    raise RuntimeError("boom")/' "$HOOKS/merge-gate-guard.sh"
  stopped ask "gh pr merge 1" "RuntimeError: boom"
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

@test "stop: the record check cannot run, which is also told" {
  local p how
  broken_check() { # <理由に含む文>
    stopped ask "gh pr merge 1" "確かめられない" "$1" || return 1
    [[ "$(jq -r .systemMessage <<<"$output")" == "[dev-workflow merge-gate-guard] 効いていない: "*"$1"* ]] || return 1
  }
  mkdir "$T/nojq"
  for p in bash cat python3; do ln -s "$(command -v $p)" "$T/nojq/$p"; done
  ln -s "$T/bin/gh" "$T/nojq/gh"
  for p in default dontAsk; do
    run env PATH="$T/nojq" bash -c 'printf "%s" "$1" | "$2/merge-gate-guard.sh"' _ "$(MODE=$p payload "gh pr merge 1")" "$HOOKS"
    [ "$status" -eq 0 ]
    [[ "$(jq -r .systemMessage <<<"$output")" == *"効いていない"*"jq を起動できない"* ]] || false
    [[ "$(jq -r .hookSpecificOutput.permissionDecisionReason <<<"$output")" == *"確かめられない"* ]] || false
  done
  copied
  cp "$YML" "$T/yml"
  rm "$YML"; broken_check "auto-merge.yml"
  for how in 's/# >>> passed-head-binding//' 's/jq -r --arg head/jq -r --arg sha/'; do
    sed "$how" "$T/yml" >"$YML"; broken_check "取り出せない" || return 1
  done
  sed 's/def has(/def has(((/' "$T/yml" >"$YML"; broken_check "記録の判定に失敗"
  sed 's/if length == 0 then "ok"/if length == 0 then empty/' "$T/yml" >"$YML"; broken_check "記録の判定に失敗"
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

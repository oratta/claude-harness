#!/usr/bin/env bats
#
# git-destructive-guard.sh: PreToolUse（Bash）で破壊的 git 操作を ask / deny で止める。
# spec: destructive-git-hook（openspec/changes/destructive-git-hook。archive 後は openspec/specs/destructive-git-hook）
# 規範: rules/destructive-git-guard.md

setup() {
  unset DEVELOP_ROLE
  PLUGIN_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  SCRIPT="${PLUGIN_DIR}/scripts/git-destructive-guard.sh"
  HOOKS_JSON="${PLUGIN_DIR}/hooks/hooks.json"
  unset DEV_WORKFLOW_GIT_GUARD DEV_WORKFLOW_GIT_GUARD_FORCE DEV_WORKFLOW_UNATTENDED DEV_WORKFLOW_GIT_GUARD_NO_ASK
  unset DEV_WORKFLOW_GIT_GUARD_GRANTED_REPOS DEV_WORKFLOW_GIT_GUARD_GRANTED_WORKDIR
  # エピックの子のセッションでテストを回しても結果が変わらないよう、親エピックの印を外す（#2263）
  unset EPIC_DISPATCH_PARENT_EPIC
  # cd と git の行き先・設定を変える環境変数があると一時領域の判定を満たさないので、実行する人の環境から外す
  unset CDPATH GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE GIT_OBJECT_DIRECTORY \
    GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_NAMESPACE GIT_CEILING_DIRECTORIES GIT_DISCOVERY_ACROSS_FILESYSTEM
  local v
  for v in $(env | sed -n 's/^\(GIT_CONFIG[A-Za-z0-9_]*\)=.*/\1/p'); do unset "$v"; done
  # 子への拒否の回数は TMPDIR の下に数える。テストごとの空のディレクトリに向けて隔離する
  export TMPDIR="${BATS_TEST_TMPDIR}/tmp"
  mkdir -p "$TMPDIR"
}

# payload <command> [permission_mode] [agent_id] [session_id] — Bash の payload を JSON で出力する。
# permission_mode に "-" を渡すとキー自体を省く。agent_id は JSON の値で渡す（'"a1"' / '""' / '7'）。
# agent_id と session_id は省くか "-" を渡すとキー自体を省く（主の呼び出し）。
# コマンド文字列は長くなりうる（深い入れ子で数十万字）。Linux は引数 1 つの長さに上限（128 KiB）があるので、
# 引数や環境変数ではなく、シェル組み込みの printf から標準入力で渡す。
payload() {
  printf '%s' "$1" | python3 -c '
import json, sys
cmd, mode, agent, session = sys.stdin.read(), sys.argv[1], sys.argv[2], sys.argv[3]
p = {"tool_name": "Bash", "tool_input": {"command": cmd}, "hook_event_name": "PreToolUse"}
if mode != "-":
    p["permission_mode"] = mode
if agent != "-":
    p["agent_id"] = json.loads(agent)
if session != "-":
    p["session_id"] = session
print(json.dumps(p))' "${2:-default}" "${3:--}" "${4:--}"
}

# call <command> [permission_mode] [agent_id] [session_id]
call() {
  local json
  json="$(payload "$1" "${2:-default}" "${3:--}" "${4:--}")"
  run "$SCRIPT" <<<"$json"
}

# has_continue — 出力のトップレベルに continue のキーがあれば真
has_continue() {
  python3 -c '
import json, sys
sys.exit(0 if "continue" in json.loads(sys.stdin.read()) else 1)' <<<"$output"
}

# decision — 出力の permissionDecision を出す（JSON でなければ空）
decision() {
  python3 -c '
import json, sys
try:
    print(json.loads(sys.stdin.read())["hookSpecificOutput"]["permissionDecision"])
except Exception:
    pass' <<<"$output"
}

reason() {
  python3 -c '
import json, sys
print(json.loads(sys.stdin.read())["hookSpecificOutput"]["permissionDecisionReason"])' <<<"$output"
}

# notice — 同じ JSON の systemMessage（効いていないことの知らせ。無ければ空）
notice() {
  python3 -c '
import json, sys
print(json.loads(sys.stdin.read()).get("systemMessage", ""))' <<<"$output"
}

# noticed <語...> — 終了コード 0 の JSON の systemMessage 1 行が、hook の名前と語を全部含む
noticed() {
  local n w
  n="$(notice)"
  [ "$status" -eq 0 ] && [[ "$n" == "[dev-workflow git-destructive-guard] 効いていない: "*"（"*"）" && "$n" != *$'\n'* ]] \
    || { echo "status=$status notice=[$n]"; return 1; }
  for w in "$@"; do [[ "$n" == *"$w"* ]] || { echo "no [$w] in [$n]"; return 1; }; done
}

# told [原因の語] — JSON を出さず、終了コード 1 と 1 行だけで知らせた
told() {
  [ "$status" -eq 1 ] && [ "${#lines[@]}" -eq 1 ] \
    && [[ "$output" == "[dev-workflow git-destructive-guard] 効いていない: "*"（"*"${1:-}"*"）" ]] \
    || { echo "status=$status output=[$output]"; return 1; }
}

# count_files — 回数のファイル（dev-workflow-git-guard/ の直下のファイル）の名前を出す。
# 同じ場所に denied/ と permits/ のディレクトリもできるので、ファイルだけを数える
count_files() {
  find "$TMPDIR/dev-workflow-git-guard" -mindepth 1 -maxdepth 1 -type f ! -name '*.jsonl' -exec basename {} \;
}

# expect_stopped <command> — ask か deny が返ること
expect_stopped() {
  call "$1"
  [ "$status" -eq 0 ] || { echo "status=$status for: $1"; return 1; }
  local d
  d="$(decision)"
  [ "$d" = "ask" ] || [ "$d" = "deny" ] || { echo "not stopped: $1 -> [$output]"; return 1; }
}

# expect_silent <command> — 何も出さず exit 0
expect_silent() {
  call "$1"
  [ "$status" -eq 0 ] || { echo "status=$status for: $1"; return 1; }
  [ -z "$output" ] || { echo "unexpected output for: $1 -> [$output]"; return 1; }
}

@test "script: is executable" {
  [ -x "$SCRIPT" ]
}

# --- 対象 9 種 ---

# 対象 9 種の代表のコマンド（spec の Scenario「対象 9 種が止まる」。無人のセッションの判定でも同じ一覧を使う）
NINE_KINDS=(
  'git checkout -- a.txt'
  'git checkout .'
  'git restore a.txt'
  'git restore --worktree --staged a.txt'
  'git reset --hard'
  'git reset --hard origin/main'
  'git clean -fd'
  'git clean --force'
  'git push origin main'
  'git push upstream master'
  'git push --force origin feature-x'
  'git push --force-with-lease origin feature-x'
  'git push --force-with-lease=feature-x:abc origin feature-x'
  'git push origin +feature-x'
  'git push -uf origin feature-x'
  'git branch -D feature-x'
  'git branch -df feature-x'
  'git branch --delete --force feature-x'
  'git commit --no-verify -m x'
  'git push --no-verify origin feature-x'
  'git commit --no-gpg-sign -m x'
)

@test "nine kinds: each listed command is stopped" {
  local c
  [ "${#NINE_KINDS[@]}" -ge 9 ] || { echo "NINE_KINDS is empty"; return 1; }
  for c in "${NINE_KINDS[@]}"; do
    expect_stopped "$c"
  done
}

@test "push to main: refspec variants are stopped" {
  expect_stopped 'git push origin +main'
  expect_stopped 'git push origin refs/heads/main'
  expect_stopped 'git push origin HEAD:main'
  expect_stopped 'git push origin feature-x:main'
  expect_stopped 'git push origin :main'
  expect_stopped 'git push origin --delete main'
  expect_stopped 'git push origin HEAD:refs/heads/master'
}

@test "compound: chained, substituted and wrapped forms are stopped" {
  expect_stopped 'cd x && git reset --hard'
  expect_stopped 'git status; git reset --hard'
  expect_stopped 'false || git clean -fdx'
  expect_stopped 'echo $(git reset --hard)'
  expect_stopped 'echo "$(git reset --hard)"'
  expect_stopped 'echo `git reset --hard`'
  expect_stopped "bash -c 'git push -f origin x'"
  expect_stopped "sh -c \"cd y && git reset --hard\""
  expect_stopped "eval 'git branch -D x'"
  expect_stopped 'git -C repo reset --hard'
  expect_stopped 'git -c core.x=y push origin HEAD:master'
  expect_stopped 'git --no-pager --git-dir=.git reset --hard'
  expect_stopped 'FOO=1 git clean -xdf'
  expect_stopped 'env FOO=1 git reset --hard'
  expect_stopped 'sudo git reset --hard'
  expect_stopped '/usr/bin/git reset --hard'
  expect_stopped $'ls\ngit reset --hard'
  expect_stopped '(cd x && git reset --hard)'
}

@test "commit -n: bundled short options are stopped" {
  expect_stopped 'git commit -n -m x'
  expect_stopped 'git commit -an'
  expect_stopped 'git commit -anm x'
}

@test "out of scope: nothing is printed" {
  expect_silent 'git status'
  expect_silent 'git push origin feature-x'
  expect_silent 'git push -u origin feature/x'
  expect_silent 'git push origin HEAD'
  expect_silent 'git push'
  expect_silent 'git push origin maintenance'
  expect_silent 'git push -n origin main'
  expect_silent 'git push --dry-run --force origin feature-x'
  expect_silent 'git checkout feature-x'
  expect_silent 'git checkout -b feature-y'
  expect_silent 'git restore --staged a.txt'
  expect_silent 'git restore -S a.txt'
  expect_silent 'git clean -n'
  expect_silent 'git clean -fn'
  expect_silent 'git branch -d feature-x'
  expect_silent 'git reset --soft HEAD~1'
  expect_silent 'git commit -mn'
  expect_silent 'git commit -m "--no-verify を外す"'
  expect_silent 'echo git reset --hard'
  expect_silent 'grep -r "git push --force" docs'
  expect_silent 'ls'
}

@test "out of scope: message bodies are not read as commands" {
  expect_silent $'git commit -m "$(cat <<\'EOF\'\nhook を足す\ngit reset --hard を止める\nEOF\n)"'
  expect_silent $'cat <<EOF > note.txt\ngit push --force origin main\nEOF'
  expect_silent $'git commit -m "first line\ngit branch -D x を止める"'
  expect_silent $'gh issue comment 1 --body "$(printf \'git reset --hard\\n\')"'
  expect_silent 'git push -o main origin feature-x'
  expect_silent 'git commit --author n -m x'
}

# --- シェル構文の読み（#820 F1・F4〜F10） ---
# spec destructive-git-hook の要件「コマンド文字列をシェルと同じ単位で読む」。止まる入力と、同じ構文で通す入力を対にする。

@test "shell syntax: git inside an argument with newlines is judged (F1)" {
  expect_stopped $'bash -c \'\ngit reset --hard\n\''
  expect_stopped $'git -c core.x=\'first\nsecond\' reset --hard'
  expect_stopped $'eval "ls\ngit reset --hard"'
  # -c / eval の引数にならない引用文字列の改行より後ろは、引き続き読まない
  expect_silent $'git commit -m "1 行目\ngit branch -D x を止める"'
  expect_silent $'echo "a\ngit reset --hard"'
}

@test "shell syntax: a quoted ) inside \$(...) does not end the substitution (F4)" {
  expect_stopped 'echo "$(printf '"')'"'; git reset --hard)"'
  expect_stopped 'echo "$(echo "$(git reset --hard)")"'
  expect_stopped 'echo $(printf "(" ; git reset --hard)'
}

@test "shell syntax: quotes inside a comment do not hide the next line (F5)" {
  expect_stopped $'# It\'s cleanup\ngit reset --hard'
  expect_stopped $'ls # it\'s fine\ngit reset --hard'
  # コメントの中の git と、引用符の中・語の途中の # はコメントにしない
  expect_silent 'ls # git reset --hard'
  expect_silent 'echo "#"; git status'
  expect_silent 'echo a#b git reset --hard'
}

@test "shell syntax: a redirection does not split the simple command (F6)" {
  expect_stopped 'git reset >/dev/null --hard'
  expect_stopped 'git reset 2>&1 --hard'
  expect_stopped '>/dev/null git reset --hard'
  expect_stopped 'git reset --hard >/dev/null'
  expect_stopped 'git reset &>/dev/null --hard'
  expect_silent 'git status >/dev/null 2>&1'
}

@test "shell syntax: line continuations are joined (F7)" {
  expect_stopped $'git \\\nreset --hard'
  expect_stopped $'git reset \\\n  --hard'
  expect_stopped $'bash -c "git \\\nreset --hard"'
  # 単一引用符の中のバックスラッシュと改行は行継続にしない
  expect_silent $'echo \'a \\\ngit reset --hard\''
}

@test "shell syntax: quoted operators do not separate commands (F8)" {
  expect_silent "echo ';' git reset --hard"
  expect_silent 'echo "|" git reset --hard'
  expect_silent 'echo \& git reset --hard'
  expect_silent "echo '&&' git reset --hard"
  # 引用されていない演算子では引き続き区切る
  expect_stopped 'echo x; git reset --hard'
  expect_stopped 'echo x | git reset --hard'
  expect_stopped 'echo x & git reset --hard'
}

@test "shell syntax: whole heredoc delimiters and here-strings (F9)" {
  expect_stopped $'cat <<END-TAG\nbody\nEND-TAG\ngit reset --hard'
  expect_stopped $'cat <<-\'EOF\'\n\tbody\n\tEOF\ngit reset --hard'
  expect_stopped $'cat <<< EOF\ngit reset --hard'
  expect_stopped $'cat <<<"$(git reset --hard)"'
  # 区切り語の前半だけの行では本文を終わらせない
  expect_silent $'cat <<END-TAG\nEND\ngit reset --hard\nEND-TAG'
}

@test "shell syntax: arithmetic << and an escaped quote in dollar-quote do not hide later commands (#981)" {
  expect_stopped $'(( x << 2 ))\ngit reset --hard'
  expect_stopped $'let y=1<<2\ngit reset --hard'
  expect_stopped "echo \$'it\\'s'; git reset --hard"
  # $$ の直後の引用は $'...' ではない
  expect_stopped "echo \$\$'\\'; git reset --hard # don't"
  # zsh は $$'...' の中の \' も飛ばす。$ が奇数個なら bash でも最後が $'...'
  expect_stopped "echo \$\$'it\\'s'; git reset --hard"
  expect_stopped "echo \$\$\$'\\''; git reset --hard # '"
  # 区切り語の行がある本物のヒアドキュメントの本文は今までどおり止めない
  expect_silent $'cat <<EOF\ngit reset --hard\nEOF'
  # 終端のないヒアドキュメントでも、本文の置換の中は判定する（# の後ろでも bash は置換を実行する）
  expect_stopped $'cat <<EOF\n# $(git reset --hard)'
  # 本文が閉じていなくても（読めた置換は判定し、通常の読みは止めない）
  expect_stopped $'cat <<EOF\n# $(git reset --hard)\n$(echo'
  expect_stopped $'cat <<EOF\n$(echo "a\n$(git reset --hard)'
  expect_stopped $'(( x << 2 ))\n# $(\')\ngit reset --hard'
  # 本文の置換が閉じずに、読みかけの単純コマンドが判定されないまま終わるとき（粗い読みの結果も合わせる）
  expect_stopped $'cat <<EOF\n# $(git reset --hard $(echo $\''
  # 本文を通常のコマンドとして読み直すと ' で止まるとき（本文の中で見つけた判定を捨てない）
  expect_stopped $'cat <<EOF\n\' ; x $(git reset --hard'
  # $'...' の \' を飛ばす読み方で引用が閉じなくなるとき（以前の読み方でも読んで合わせる）
  expect_stopped "\$(echo \$'\\'\$'}\$'(( x << 2 ))git reset --hard"
}

@test "shell syntax: a substitution glued to a git word does not hide the operation (#981)" {
  expect_stopped "git reset --hard\$( \$'\\'')"
  expect_stopped "\$(git reset --hard\$'\\''\\))git reset --hard"
  expect_stopped "\$(\$'\\''y"$'\n'") git push -f"
  expect_stopped "\$(git reset --hard\$("$'\n'"\$'\\''(( x << 2 ))"
  # 置換を除いた語の判定で、ふつうの置換を含む無害なコマンドを止めない
  expect_silent 'git clean -fe"$(date)" -n'
  expect_silent 'git push -o "$(date)" -n origin main'
  expect_silent 'git push -o$(date) -n origin main'
  expect_silent 'git restore --source "$(git merge-base HEAD origin/main)" --staged f'
  expect_silent 'git push origin HEAD:$(git branch --show-current)'
  expect_silent 'bash -c "git push -o $(date) -n origin main"'
}

@test "shell syntax: substitutions in a quoted heredoc body are not judged (F10)" {
  expect_silent $'cat <<\'EOF\'\n$(git reset --hard)\nEOF'
  expect_silent $'cat <<"EOF"\n`git reset --hard`\nEOF'
  expect_silent $'cat <<\\EOF\n$(git reset --hard)\nEOF'
  # 引用されていない本文の置換はシェルが実行するので判定する
  expect_stopped $'cat <<EOF\n$(git reset --hard)\nEOF'
}

@test "shell syntax: reserved words at the head are still out of scope" {
  # spec の守備範囲で通ることを許す形。変更の後も止めない
  expect_silent 'for f in *; do git checkout -- "$f"; done'
  expect_silent 'if true; then git reset --hard; fi'
  expect_silent '{ git reset --hard; }'
  expect_silent '! git reset --hard'
}

@test "shell syntax: unclosed quotes still split on newlines and judge substitutions" {
  # 字句読みに置き換える前から止めていた形。閉じていない引用符で判定を諦めない
  expect_stopped $'ls\ngit reset --hard "x'
  expect_stopped 'echo "$(git reset --hard)'
  expect_stopped 'echo `git reset --hard` "x'
  # 閉じていない引用符の中の改行より後ろと、単一引用符の中の置換は読まない
  expect_silent $'git commit -m "a\ngit reset --hard'
  expect_silent 'echo '"'"'$(git reset --hard)'"'"' "x'
}

@test "shell syntax: deeply nested substitutions are still judged" {
  # 字句読みに置き換える前から止めていた形。置換の入れ子の深さで判定を諦めない
  # （9 は bash -c / eval の再帰の上限を超える深さ、500 以上は字句読みの再帰が尽きる深さ）
  local n k open close quoted
  for n in 9 50 500 2000; do
    open="$(printf '$(%.0s' $(seq "$n"))"
    close="$(printf ')%.0s' $(seq "$n"))"
    quoted='git reset --hard'
    for k in $(seq "$n"); do quoted="echo \"\$(${quoted})\""; done
    expect_stopped "echo ${open}git reset --hard${close}"
    expect_stopped "${quoted}"
    expect_stopped "echo ${open}git reset --hard"
    expect_stopped "echo ${open}true${close}; git reset --hard"
    expect_stopped "bash -c \"\$(echo ${open}git reset --hard${close})\""
    expect_stopped "echo ${open}bash -c 'git reset --hard'${close}"
    # 深い入れ子があっても、単一引用符の中の文字列は読まない
    expect_silent "echo ${open}true${close}; echo 'git reset --hard'"
  done
}

@test "work limit: a 100000-deep substitution that copies its text per level is stopped with ask within 15 seconds (#872)" {
  # 入れ子の段ごとに外側の長さ分の文字列を複写する形。複写の分が仕事量に数えられないと、10 秒かかっても上限に届かない（直した後は約 4 秒。遅い環境の余裕を見て 15 秒とする）
  local n=100000 open close start end
  open="$(printf '$(%.0s' $(seq "$n"))"
  close="$(printf ')%.0s' $(seq "$n"))"
  start=$SECONDS
  call "echo ${open}git reset --hard${close}"
  end=$SECONDS
  [ "$status" -eq 0 ]
  [ "$(decision)" = "ask" ] || { echo "not ask: [${output:0:300}]"; return 1; }
  [ $((end - start)) -le 15 ] || { echo "took $((end - start)) seconds"; return 1; }
}

@test "shell syntax: quoted -c / eval arguments are kept at any nesting depth" {
  # 字句読みに置き換える前から止めていた形（PR #852 ゲート一周目 R-1）。入れ子が深くても、
  # bash -c / eval に渡した引用つきのコマンド文字列を空白で割って失わない
  local open close
  open="$(printf '$(%.0s' $(seq 6000))"
  close="$(printf ')%.0s' $(seq 6000))"
  expect_stopped "echo ${open}bash -c 'git reset --hard'${close}"
  expect_stopped "echo ${open}eval 'git reset --hard'${close}"
  expect_stopped "echo ${open}sh -c \"git reset --hard\"${close}"
  expect_stopped "echo ${open}eval \"git reset --hard\"${close}"
  # 深さによらず、単一引用符の中の文字列は読まない
  expect_silent "echo ${open}echo 'git reset --hard'${close}"
  # 20000 重でも、二重引用符つきの入れ子・閉じていない入れ子・括弧で同じ（異常終了で素通しにしない）
  local n=20000 qopen qclose popen pclose
  open="$(printf '$(%.0s' $(seq "$n"))"
  close="$(printf ')%.0s' $(seq "$n"))"
  qopen="$(printf 'echo "$(%.0s' $(seq "$n"))"
  qclose="$(printf ')"%.0s' $(seq "$n"))"
  popen="$(printf '(%.0s' $(seq "$n"))"
  expect_stopped "echo ${open}bash -c 'git reset --hard'${close}"
  expect_stopped "${qopen}eval 'git reset --hard'${qclose}"
  expect_stopped "${qopen}bash -c 'git reset --hard'"
  expect_stopped "echo ${open}git reset --hard"
  expect_stopped "${popen}bash -c 'git reset --hard'${close}"
  expect_silent "${qopen}echo 'git reset --hard'${qclose}"
}

@test "shell syntax: an unclosed \$( inside an unclosed quote keeps quoted -c / eval arguments" {
  # 字句読みに置き換える前から止めていた形。閉じていない $( の中身は、引用符が閉じていれば末尾まで字句読みで読む
  expect_stopped 'echo "$(bash -c '"'git reset --hard'"
  expect_stopped 'echo "$(eval "git reset --hard"'
  expect_stopped 'echo "$(true; git reset --hard'
  expect_stopped 'echo "$(echo "$(sh -c '"'git reset --hard'"
  # 閉じていない $( の中でも、単一引用符の中の文字列は読まない
  expect_silent 'echo "$(echo '"'git reset --hard'"
}

@test "shell syntax: chained bash -c / eval arguments are judged without repeating the work" {
  # bash -c "$(bash -c "$(...)")" を重ねた形。字句読みに置き換える前から止めていた。内側の引数を重ねた数の
  # 8 乗に比例する回数だけ判定し直すと、30 重ほどで hook の時間切れになり、素通しになる
  local k chain_git='git reset --hard' chain_true='true' eval_git='git reset --hard'
  for k in $(seq 40); do
    chain_git="bash -c \"\$(${chain_git})\""
    chain_true="bash -c \"\$(${chain_true})\""
    eval_git="eval \"\$(${eval_git})\""
  done
  expect_stopped "${chain_git}"
  expect_stopped "${eval_git}"
  expect_stopped "${chain_true}; git reset --hard"
  expect_silent "${chain_true}; git status"
}

# chained_within <秒> <重ねる数> <頭> <中心のコマンド> [後ろに続けるコマンド]
# — <頭> "$(...)" を重ねたコマンドを hook に渡し、上限の秒数のうちに返った結果を 1 語で出す
# （ask / deny / silent / timeout / error）。hook の時間切れは何も止めないのと同じ結果になるので、時間も検査する。
chained_within() {
  python3 - "$SCRIPT" "$@" <<'PY'
import json, subprocess, sys
script, limit, n, head, cmd = sys.argv[1], float(sys.argv[2]), int(sys.argv[3]), sys.argv[4], sys.argv[5]
for _ in range(n):
    cmd = '%s "$(%s)"' % (head, cmd)
if len(sys.argv) > 6:
    cmd += "; " + sys.argv[6]
p = json.dumps({"tool_name": "Bash", "permission_mode": "default", "tool_input": {"command": cmd}})
try:
    r = subprocess.run([script], input=p, capture_output=True, text=True, timeout=limit)
except subprocess.TimeoutExpired:
    print("timeout")
    sys.exit(0)
if r.returncode != 0 or r.stderr:
    print("error")
elif not r.stdout.strip():
    print("silent")
else:
    print(json.loads(r.stdout)["hookSpecificOutput"]["permissionDecision"])
PY
}

@test "shell syntax: thousands of chained bash -c / eval arguments are judged in time" {
  # 字句読みに置き換える前は 3000 重でも 1 秒かからずに止めていた形。重ねた数だけ内側の引数を読み直すと、
  # 1000 重で 30 秒を超えて hook の時間切れになり、素通しになる
  local n
  for n in 1000 3000; do
    [ "$(chained_within 10 "$n" 'bash -c' 'git reset --hard')" = ask ]
    [ "$(chained_within 10 "$n" 'eval' 'git reset --hard')" = ask ]
    [ "$(chained_within 10 "$n" 'sh -c' "bash -c 'git reset --hard'")" = ask ]
    [ "$(chained_within 10 "$n" 'bash -c' 'true' 'git reset --hard')" = ask ]
    [ "$(chained_within 10 "$n" 'eval' 'true' 'git reset --hard')" = ask ]
    # 重ねた形の奥や後ろに破壊的操作が無ければ、深くても何も出さない
    [ "$(chained_within 10 "$n" 'bash -c' 'true' 'git status')" = silent ]
    [ "$(chained_within 10 "$n" 'eval' "echo 'git reset --hard'")" = silent ]
  done
}

@test "shell syntax: a command that cannot be judged within the work limit is stopped, not passed" {
  # ヒアドキュメントを含む置換を bash -c の引数に重ねた形は、内側の引数の読み直しが残る。判定の仕事量が
  # 上限を超えたら、時間切れ（＝素通し）になる前に打ち切って止める
  local k deep='git status' shallow='git status'
  for k in $(seq 1000); do
    deep="bash -c \"\$(cat <<EOF
x
EOF
${deep}
)\""
  done
  # 深い入れ子の文字列は引数にも環境変数にも乗せず、ファイル経由で渡す（Linux の引数 1 つの上限 128 KiB を避ける）
  printf '%s' "$deep" >|"${BATS_TEST_TMPDIR}/deep.txt"
  [ "$(python3 - "$SCRIPT" "${BATS_TEST_TMPDIR}/deep.txt" <<'PY'
import json, subprocess, sys
p = json.dumps({"tool_name": "Bash", "permission_mode": "default",
                "tool_input": {"command": open(sys.argv[2]).read()}})
try:
    r = subprocess.run([sys.argv[1]], input=p, capture_output=True, text=True, timeout=10)
    o = json.loads(r.stdout)["hookSpecificOutput"]
    print(o["permissionDecision"], "判定しきれなかった" in o["permissionDecisionReason"])
except Exception as e:
    print(type(e).__name__)
PY
  )" = "ask True" ]
  # 手で書く程度の重なり（10 重）は上限に届かず、破壊的操作が無ければ何も出さない
  for k in $(seq 10); do
    shallow="bash -c \"\$(cat <<EOF
x
EOF
${shallow}
)\""
  done
  expect_silent "$shallow"
  expect_stopped "${shallow/git status/git reset --hard}"
}

# --- 引数を取るオプションの値（PR #794 ゲート一周目 F2・F11・F12） ---

@test "option values: a -n that is an option value does not make push or clean a dry-run" {
  expect_stopped 'git push -o -n origin main'
  expect_stopped 'git push -on origin main'
  expect_stopped 'git push -o -n --force origin feature-x'
  expect_stopped 'git push --push-option=x -o -n origin main'
  expect_stopped 'git clean -f -- -n'
  expect_stopped 'git clean -f -e -n'
  # 実オプションの -n / --dry-run は従来どおり dry-run
  expect_silent 'git push -o x -n origin main'
  expect_silent 'git push -no x origin main'
  expect_silent 'git push --dry-run -o x --force origin feature-x'
  expect_silent 'git clean -f -n -- a'
}

@test "option values: commit -n before an argument-taking short option is stopped" {
  expect_stopped 'git commit -nmfix123'
  expect_stopped 'git commit -anm"fix: typo"'
  expect_stopped 'git commit -nF msg.txt'
  # 引数を取る短いオプションより後ろはその値
  expect_silent 'git commit -mn'
  expect_silent 'git commit -m n'
  expect_silent 'git commit -am"no n here"'
  expect_silent 'git commit -m x -- -n'
}

@test "option values: --no-verify / --no-gpg-sign as an option value are not matched" {
  expect_silent "git commit -m '--no-verify'"
  expect_silent "git commit -m '--no-gpg-sign'"
  expect_silent 'git commit --message=--no-verify'
  expect_silent 'git commit -m--no-gpg-sign'
  expect_silent 'git push -o --no-verify origin feature-x'
  expect_silent 'git commit -m x -- --no-verify'
  # 実オプションとして別に付けたものは止まる
  expect_stopped "git commit -m '--no-verify' --no-verify"
  expect_stopped "git commit --no-gpg-sign -m '--no-gpg-sign'"
  expect_stopped 'git push -o x --no-verify origin feature-x'
}

# --- git と同じオプションの読み方（issue #821） ---

@test "option parsing: env options that take a value do not hide the git command" {
  expect_stopped 'env -u FOO git reset --hard'
  expect_stopped 'env -uFOO git reset --hard'
  expect_stopped 'env --unset=FOO git reset --hard'
  expect_stopped 'env --unset FOO git reset --hard'
  expect_stopped 'env -iu FOO git reset --hard'
  expect_stopped 'env -C dir -u FOO BAR=1 git reset --hard'
}

@test "option parsing: a later --no-dry-run cancels the dry-run" {
  expect_stopped 'git push -n --no-dry-run origin main'
  expect_stopped 'git clean -n --no-dry-run -f'
  expect_stopped 'git push --dry-run --no-dry-run --force origin main'
  expect_stopped 'git push -n --no-dry origin main'
}

@test "option parsing: an abbreviated long option still takes its value" {
  expect_stopped 'git push --push-opt -n origin main'
  expect_stopped 'git clean --excl -n -f'
}

@test "option parsing: --end-of-options ends the options like --" {
  expect_stopped 'git push --end-of-options -n origin main'
}

# 実装前から止まる入力。env の -S を値を取るオプションとして読んだり、commit の -n（--no-verify）を
# --no-dry-run で打ち消したりすると落ちる。
@test "option parsing: env -S and commit -n stay stopped" {
  expect_stopped 'env -S git reset --hard'
  expect_stopped 'env -iS git reset --hard'
  expect_stopped 'env --split-string git reset --hard'
  expect_stopped 'git commit -n --no-dry-run -m x'
}

@test "option parsing: a real dry-run and harmless env commands stay silent" {
  expect_silent 'git push --no-dry-run -n origin main'
  expect_silent 'git clean -f --no-dry-run -n'
  expect_silent 'git push --dry-run --no-dry-run --dry-run --force origin main'
  expect_silent 'git push --push-option=x -n origin main'
  expect_silent 'env -u FOO git status'
  expect_silent 'env -i -u FOO git push origin feature-x'
}

@test "heredoc: commands after the heredoc are still judged" {
  expect_stopped $'cat <<EOF > note.txt\nbody\nEOF\ngit reset --hard'
}

# --- ask / deny ---

@test "mode: default acceptEdits plan bypassPermissions return ask" {
  call 'git reset --hard' default
  [ "$(decision)" = "ask" ]
  call 'git reset --hard' bypassPermissions
  [ "$(decision)" = "ask" ]
  call 'git reset --hard' acceptEdits
  [ "$(decision)" = "ask" ]
  call 'git reset --hard' plan
  [ "$(decision)" = "ask" ]
}

@test "mode: missing, unknown, dontAsk and auto return deny" {
  call 'git reset --hard' -
  [ "$(decision)" = "deny" ]
  call 'git reset --hard' somethingNew
  [ "$(decision)" = "deny" ]
  call 'git reset --hard' dontAsk
  [ "$(decision)" = "deny" ]
  call 'git reset --hard' auto
  [ "$(decision)" = "deny" ]
}

@test "force env: overrides the mode" {
  local json
  json="$(payload 'git reset --hard' auto)"
  run env DEV_WORKFLOW_GIT_GUARD_FORCE=ask "$SCRIPT" <<<"$json"
  [ "$(decision)" = "ask" ]
  json="$(payload 'git reset --hard' default)"
  run env DEV_WORKFLOW_GIT_GUARD_FORCE=deny "$SCRIPT" <<<"$json"
  [ "$(decision)" = "deny" ]
}

# --- 無人のセッション（DEV_WORKFLOW_UNATTENDED の印） ---

# call_env <env assignments...> -- <command> [permission_mode] [agent_id] [session_id]
call_env() {
  local envs=()
  while [ "$1" != "--" ]; do envs+=("$1"); shift; done
  shift
  local json
  json="$(payload "$1" "${2:-default}" "${3:--}" "${4:--}")"
  run env "${envs[@]}" "$SCRIPT" <<<"$json"
}

@test "unattended: every one of the nine kinds is denied in bypassPermissions" {
  local c
  [ "${#NINE_KINDS[@]}" -ge 9 ] || { echo "NINE_KINDS is empty"; return 1; }
  for c in "${NINE_KINDS[@]}"; do
    call_env DEV_WORKFLOW_UNATTENDED=1 -- "$c" bypassPermissions
    [ "$status" -eq 0 ] || { echo "status=$status for: $c"; return 1; }
    [ "$(decision)" = "deny" ] || { echo "not denied: $c -> [$output]"; return 1; }
  done
}

@test "unattended: modes that show the screen and force env ask still deny" {
  local m
  for m in default acceptEdits plan; do
    call_env DEV_WORKFLOW_UNATTENDED=1 -- 'git reset --hard' "$m"
    [ "$(decision)" = "deny" ] || { echo "not denied in $m"; return 1; }
  done
  call_env DEV_WORKFLOW_UNATTENDED=1 DEV_WORKFLOW_GIT_GUARD_FORCE=ask -- 'git reset --hard' bypassPermissions
  [ "$(decision)" = "deny" ]
}

@test "unattended: how the mark value is read" {
  call 'git reset --hard' bypassPermissions
  [ "$(decision)" = "ask" ]
  local v
  for v in '' 0 ' 0 '; do
    call_env "DEV_WORKFLOW_UNATTENDED=$v" -- 'git reset --hard' bypassPermissions
    [ "$(decision)" = "ask" ] || { echo "not ask for [$v]"; return 1; }
  done
  for v in true yes 1; do
    call_env "DEV_WORKFLOW_UNATTENDED=$v" -- 'git reset --hard' bypassPermissions
    [ "$(decision)" = "deny" ] || { echo "not deny for [$v]"; return 1; }
  done
}

@test "unattended: without the mark the nine kinds stay ask in bypassPermissions" {
  local c
  [ "${#NINE_KINDS[@]}" -ge 9 ] || { echo "NINE_KINDS is empty"; return 1; }
  for c in "${NINE_KINDS[@]}"; do
    call "$c" bypassPermissions
    [ "$(decision)" = "ask" ] || { echo "not ask: $c -> [$output]"; return 1; }
  done
}

@test "unattended: a child in an unattended session follows the child rule" {
  call_env DEV_WORKFLOW_UNATTENDED=1 -- 'git checkout -- a' bypassPermissions '"a1"' s1
  [ "$(decision)" = "deny" ]
  local r
  r="$(reason)"
  echo "$r" | grep -qF '打ち直さず'
  echo "$r" | grep -qF '親に返す'
  [[ "$r" != *チャンネル* ]] || return 1
}

@test "unattended: off still lets everything pass" {
  call_env DEV_WORKFLOW_GIT_GUARD=off DEV_WORKFLOW_UNATTENDED=1 -- 'git reset --hard' bypassPermissions
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

# --- 拒否理由 ---

@test "reason: deny explains how to get approval" {
  call 'git push origin main' auto
  [ "$(decision)" = "deny" ]
  local r
  r="$(reason)"
  echo "$r" | grep -qF 'main / master'
  echo "$r" | grep -qF 'rules/destructive-git-guard.md'
  echo "$r" | grep -qF '主に承認を求め'
  echo "$r" | grep -qF '主が自分で実行'
  echo "$r" | grep -qF '言い換え'
  [[ "$r" != *DEV_WORKFLOW_GIT_GUARD* ]] || return 1
}

@test "reason: ask explains the confirmation and the no-screen case" {
  call 'git push origin main' bypassPermissions
  [ "$(decision)" = "ask" ]
  local r
  r="$(reason)"
  echo "$r" | grep -qF 'main / master'
  echo "$r" | grep -qF 'rules/destructive-git-guard.md'
  echo "$r" | grep -qF '確認画面'
  echo "$r" | grep -qF '主に承認を求め'
  echo "$r" | grep -qF '主が自分で実行'
  echo "$r" | grep -qF '言い換え'
  [[ "$r" != *DEV_WORKFLOW_GIT_GUARD* ]] || return 1
}

@test "reason: unattended deny asks the owner through the channel" {
  call_env DEV_WORKFLOW_UNATTENDED=1 -- 'git push origin main' bypassPermissions
  [ "$(decision)" = "deny" ]
  local r
  r="$(reason)"
  echo "$r" | grep -qF 'main / master'
  echo "$r" | grep -qF 'rules/destructive-git-guard.md'
  echo "$r" | grep -qF '実行していない'
  echo "$r" | grep -qF 'チャンネル'
  echo "$r" | grep -qF 'オーナー'
  echo "$r" | grep -qF 'オーナーが自分で実行'
  echo "$r" | grep -qF '言い換え'
  [[ "$r" != *確認画面* ]] || return 1
  [[ "$r" != *DEV_WORKFLOW_GIT_GUARD* ]] || return 1
}

@test "reason: lists every matched kind" {
  call 'git reset --hard && git push --force origin x' bypassPermissions
  local r
  r="$(reason)"
  echo "$r" | grep -qF 'git reset --hard'
  echo "$r" | grep -qF 'force'
}

# --- 子（サブエージェント）からの呼び出し ---

@test "child: deny even in modes that show the confirmation screen" {
  call 'git checkout -- a' default '"a1"' s1
  [ "$(decision)" = "deny" ]
  call 'git checkout -- a' bypassPermissions '"a2"' s1
  [ "$(decision)" = "deny" ]
}

@test "child: force env ask does not apply" {
  local json
  json="$(payload 'git checkout -- a' default '"a1"' s1)"
  run env DEV_WORKFLOW_GIT_GUARD_FORCE=ask "$SCRIPT" <<<"$json"
  [ "$(decision)" = "deny" ]
}

@test "child: empty or non-string agent_id is treated as the main session" {
  call 'git checkout -- a' default '""' s1
  [ "$(decision)" = "ask" ]
  call 'git checkout -- a' default '7' s1
  [ "$(decision)" = "ask" ]
}

@test "child: off still lets everything pass" {
  local json
  json="$(payload 'git reset --hard' default '"a1"' s1)"
  run env DEV_WORKFLOW_GIT_GUARD=off "$SCRIPT" <<<"$json"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "child reason: tells the child to return to the parent" {
  call 'git checkout -- a' default '"a1"' s1
  [ "$(decision)" = "deny" ]
  local r
  r="$(reason)"
  echo "$r" | grep -qF '作業の破棄'
  echo "$r" | grep -qF 'rules/destructive-git-guard.md'
  echo "$r" | grep -qF '実行されない'
  echo "$r" | grep -qF '打ち直さず'
  echo "$r" | grep -qF 'scratchpad'
  echo "$r" | grep -qF '作り直す'
  echo "$r" | grep -qF 'コマンドの全文'
  echo "$r" | grep -qF '対象のパス'
  echo "$r" | grep -qF '自分で作った'
  echo "$r" | grep -qF 'なぜ'
  echo "$r" | grep -qF '親に返す'
  [[ "$r" != *確認画面* ]] || return 1
  [[ "$r" != *'! を付けて'* ]] || return 1
  [[ "$r" != *DEV_WORKFLOW_GIT_GUARD* ]] || return 1
  # 許可を書くのは親の役目なので、子への理由にスクリプトの名前を書かない。拒否の記録のパスは載せる
  [[ "$r" != *git-guard-permit.sh* ]] || return 1
  local rec
  rec="$(ls "$TMPDIR"/dev-workflow-git-guard/denied/*.json)"
  [[ "$r" == *"$rec"* ]] || { echo "record path not in reason: $rec"; return 1; }
}

@test "child reason: undecidable nesting keeps the head and uses the child tail" {
  # 判定の仕事量の上限を超える形（"shell syntax: a command that cannot be judged ..." と同じ組み立て）
  local k deep='git status'
  for k in $(seq 1000); do
    deep="bash -c \"\$(cat <<EOF
x
EOF
${deep}
)\""
  done
  printf '%s' "$deep" >|"${BATS_TEST_TMPDIR}/deep.txt"
  run python3 - "$SCRIPT" "${BATS_TEST_TMPDIR}/deep.txt" <<'PY'
import json, subprocess, sys
p = json.dumps({"tool_name": "Bash", "permission_mode": "default", "agent_id": "a1", "session_id": "s1",
                "tool_input": {"command": open(sys.argv[2]).read()}})
r = subprocess.run([sys.argv[1]], input=p, capture_output=True, text=True, timeout=10)
print(r.stdout)
PY
  [ "$(decision)" = "deny" ]
  local r
  r="$(reason)"
  echo "$r" | grep -qF '判定しきれなかった'
  echo "$r" | grep -qF '親に返す'
  [[ "$r" != *確認画面* ]] || return 1
}

@test "child count: first deny does not cut the child off" {
  call 'git checkout -- a' default '"a1"' s1
  [ "$(decision)" = "deny" ]
  ! has_continue || return 1
  [[ "$(reason)" != *直ちに作業を終えて親に返す* ]] || return 1
}

@test "child count: second deny for the same child returns a stronger reason" {
  call 'git checkout -- a' default '"a1"' s1
  [ "$(decision)" = "deny" ]
  call 'git checkout -- b' default '"a1"' s1
  [ "$(decision)" = "deny" ]
  [[ "$(reason)" == *直ちに作業を終えて親に返す* ]] || return 1
  # 実機確認で、子の中の continue: false は子だけを終わらせ、親は続けると確かめた（design.md「実機確認の結果」）
  python3 -c '
import json, sys
o = json.loads(sys.stdin.read())
assert o["continue"] is False, o
assert isinstance(o.get("stopReason"), str) and o["stopReason"], o' <<<"$output"
}

@test "child count: another child counts from one" {
  call 'git checkout -- a' default '"a1"' s1
  call 'git checkout -- a' default '"a2"' s1
  [ "$(decision)" = "deny" ]
  ! has_continue || return 1
  [[ "$(reason)" != *直ちに作業を終えて親に返す* ]] || return 1
}

@test "child count: same agent_id in another session counts from one" {
  call 'git checkout -- a' default '"a1"' s1
  call 'git checkout -- a' default '"a1"' s2
  [[ "$(reason)" != *直ちに作業を終えて親に返す* ]] || return 1
}

@test "child count: file name is a hash, not the raw ids" {
  call 'git checkout -- a' default '"../x"' s1
  [ "$(decision)" = "deny" ]
  local f
  f="$(count_files)"
  [[ "$f" =~ ^[0-9a-f]{64}$ ]] || { echo "name=$f"; return 1; }
  [ "$(cat "$TMPDIR/dev-workflow-git-guard/$f")" = "1" ]
}

@test "child count: still denies when the count cannot be written" {
  chmod 500 "$TMPDIR"
  call 'git checkout -- a' default '"a1"' s1
  local d1="$(decision)" r1="$(reason)"
  noticed '置き場所' || { chmod 700 "$TMPDIR"; return 1; }
  call 'git checkout -- a' default '"a1"' s1
  local d2="$(decision)" r2="$(reason)"
  chmod 700 "$TMPDIR"
  [ "$d1" = "deny" ]
  [ "$d2" = "deny" ]
  [[ "$r2" != *直ちに作業を終えて親に返す* ]] || return 1
  [ ! -e "$TMPDIR/dev-workflow-git-guard" ]
}

@test "child count: a broken count file is treated as the first deny" {
  call 'git checkout -- a' default '"a1"' s1
  local f
  f="$(count_files)"
  printf 'x' >| "$TMPDIR/dev-workflow-git-guard/$f"
  call 'git checkout -- a' default '"a1"' s1
  [ "$(decision)" = "deny" ]
  noticed '拒否の回数' ValueError
  [[ "$(reason)" != *直ちに作業を終えて親に返す* ]] || return 1
}

@test "child count: unset or empty TMPDIR falls back to /tmp, not to tempfile's search" {
  # 実際の /tmp には書かずに、置き場所の決め方だけを本文で確かめる
  grep -qF 'os.environ.get("TMPDIR") or "/tmp"' "$SCRIPT"
  ! grep -qF 'gettempdir(' "$SCRIPT" || return 1
}

@test "child count: the main session is not counted" {
  local i
  for i in 1 2; do
    call 'git reset --hard' auto
    [ "$(decision)" = "deny" ]
    ! has_continue || return 1
    call 'git reset --hard' auto '""'
    [ "$(decision)" = "deny" ]
    ! has_continue || return 1
  done
  [ ! -e "$TMPDIR/dev-workflow-git-guard" ]
}

# --- 逃げ道と fail-open ---

@test "off: everything passes" {
  local json
  json="$(payload 'git reset --hard' bypassPermissions)"
  run env DEV_WORKFLOW_GIT_GUARD=off "$SCRIPT" <<<"$json"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "fail-open: unreadable input passes and is reported" {
  run "$SCRIPT" <<<'not json git'
  told JSONDecodeError
  run "$SCRIPT" <<<'not json \u0067'
  told JSONDecodeError
  run "$SCRIPT" <<<'["git"]'
  told 'JSON のオブジェクトでない'
  local c
  for c in '{"command":["git","reset","--hard"]}' '{"command":null,"description":"git"}' '{"description":"git"}' '"git"'; do
    run "$SCRIPT" <<<'{"tool_name":"Bash","tool_input":'"$c"'}'
    told command || { echo "$c"; return 1; }
  done
}

@test "fail-open: input outside the guard's scope passes silently even when broken" {
  local c
  for c in '' 'not json' '["ls"]' '{"tool_name":"Bash","tool_input":{"command":7}}' \
    '{"tool_name":"Edit","tool_input":{"command":"git reset --hard"}}' '{"tool_name":"Edit","tool_input":"git"}' \
    '{"tool_input":{"command":["git"]}}'; do
    run "$SCRIPT" <<<"$c"
    [ "$status" -eq 0 ] && [ -z "$output" ] || { echo "$c: status=$status [$output]"; return 1; }
  done
}

@test "off: a child is silent even with a broken command; a role is still checked and reported" {
  export DEV_WORKFLOW_GIT_GUARD=off
  local child='{"tool_name":"Bash","agent_id":"a1","tool_input":{"command":["git"]}}' c
  for c in "$child" 'not json git'; do
    run "$SCRIPT" <<<"$c"
    [ "$status" -eq 0 ] && [ -z "$output" ] || { echo "$c: status=$status [$output]"; return 1; }
  done
  export DEVELOP_ROLE=worker
  run "$SCRIPT" <<<"$child"
  [ "$status" -eq 0 ] && [ -z "$output" ] || { echo "child of a role: status=$status [$output]"; return 1; }
  run "$SCRIPT" <<<'{"tool_name":"Bash","agent_id":7,"tool_input":{"command":["git"]}}'
  told command
  run "$SCRIPT" <<<'not json git'
  told JSONDecodeError
}

# broken_copy <差し込む行> <本体のこの行の直後 | part> — hook と共通ファイルの写しを作り、SCRIPT を写しに向ける。
# part なら共通ファイルの末尾に足す
broken_copy() {
  local d="${BATS_TEST_TMPDIR}/copy"
  mkdir -p "$d"
  cp "$SCRIPT" "${PLUGIN_DIR}/scripts/git-guard-scratchpad.py" "$d/"
  if [ "$2" = part ]; then
    printf '%s\n' "$1" >>"$d/git-guard-scratchpad.py"
  else
    LINE="$1" AFTER="$2" awk '{print} index($0, ENVIRON["AFTER"]) == 1 {print ENVIRON["LINE"]; n++} END {exit n != 1}' \
      "$SCRIPT" >"$d/git-destructive-guard.sh" || { echo "no single line: $2"; return 1; }
  fi
  SCRIPT="$d/git-destructive-guard.sh"
}

@test "failure: an unexpected exception passes and is reported with its cause" {
  broken_copy 'raise RuntimeError("boom")' 'command = inp["command"]'
  call 'git reset --hard'
  told 'RuntimeError: boom'
}

@test "failure: python3 ending with 2 does not block the command" {
  broken_copy 'print("x", file=sys.stderr); sys.exit(2)' 'command = inp["command"]'
  call 'git reset --hard'
  [ "$status" -eq 1 ]
}

@test "unbalanced quotes: still judged" {
  expect_stopped 'git reset --hard && echo "oops'
}

# raw_command <JSON 文字列の中身> — \uXXXX を含む生の JSON を payload に埋めて実行する。
# payload() は json.dumps が非 ASCII を \u に直す程度で、エスケープの生入力にならないため使わない。
raw_command() {
  case "$1" in *'\u'*) ;; *) echo "no \u escape in: $1"; return 1 ;; esac
  run "$SCRIPT" <<<'{"tool_name":"Bash","permission_mode":"default","tool_input":{"command":"'"$1"'"}}'
  [ "$status" -eq 0 ] || { echo "status=$status for: $1"; return 1; }
}

@test "unicode escape: escaped hyphens in --hard are decoded and stopped" {
  raw_command 'git reset \u002d\u002dhard'
  [ "$(decision)" = "ask" ]
}

@test "unicode escape: escaped letter in git is decoded and stopped" {
  raw_command '\u0067it reset --hard'
  [ "$(decision)" = "ask" ]
}

@test "unicode escape: escaped newline separates lines and the second is stopped" {
  raw_command 'ls\u000agit reset --hard'
  [ "$(decision)" = "ask" ]
}

@test "unicode escape: surrogate pair before && does not hide the command" {
  raw_command 'echo \ud83d\ude00 && git reset --hard'
  [ "$(decision)" = "ask" ]
}

@test "unicode escape: escaped text inside quotes stays silent" {
  raw_command 'git commit -m \"\u65e5\u672c\u8a9e git reset --hard\"'
  [ -z "$output" ]
}

# --- hooks.json ---

@test "hooks.json: guard is the last PreToolUse entry on Bash without if" {
  python3 - "$HOOKS_JSON" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
pre = d["hooks"]["PreToolUse"]
assert pre[0]["matcher"] == "Agent|Workflow", pre[0]
e = pre[-1]
assert e["matcher"] == "Bash", e
assert "if" not in e, e
h = e["hooks"][0]
assert "if" not in h, h
assert h["type"] == "command"
assert h["command"] == '"${CLAUDE_PLUGIN_ROOT}/scripts/git-destructive-guard.sh"', h["command"]
PY
}

# --- 親が書く許可（spec: 子への拒否を記録し、親が 1 回だけ通せるようにする／許可を書くスクリプトは
#     一時領域の中に収まるコマンドだけを許可する／子は許可を書くスクリプトを呼べない／許可を書いたこと・
#     使ったことを記録する） ---

PERMIT_SID="0a1b2c3d-sid1"

# scratch_dir <session_id> [一時フォルダ] — Claude Code の scratchpad と同じ形のディレクトリを作り、realpath を出す。
# claude-<uid> は一時フォルダの置き場所（既定は TMPDIR）の直下に置く（判定は置き場所も見る）
scratch_dir() {
  local d="${2:-$TMPDIR}/claude-$(id -u)/slug/$1/scratchpad"
  mkdir -p "$d"
  python3 -c 'import os, sys; print(os.path.realpath(sys.argv[1]))' "$d"
}

# mk_repo <dir> — <dir> に 1 コミットの git repo を作り、realpath を出す
mk_repo() {
  mkdir -p "$1"
  git -C "$1" init -q
  printf 'a\n' >|"$1/a"
  git -C "$1" add a
  git -C "$1" -c user.name=t -c user.email=t@t commit -qm init
  python3 -c 'import os, sys; print(os.path.realpath(sys.argv[1]))' "$1"
}

# call_cwd <command> <agent_id(JSON か "-")> <session_id> <cwd> [permission_mode]
call_cwd() {
  local json
  json="$(printf '%s' "$1" | python3 -c '
import json, sys
p = {"tool_name": "Bash", "tool_input": {"command": sys.stdin.read()}, "hook_event_name": "PreToolUse",
     "permission_mode": sys.argv[4], "session_id": sys.argv[2], "cwd": sys.argv[3]}
if sys.argv[1] != "-":
    p["agent_id"] = json.loads(sys.argv[1])
print(json.dumps(p))' "$2" "$3" "$4" "${5:-default}")"
  run "$SCRIPT" <<<"$json"
}

GUARD_BASE() { printf '%s' "$TMPDIR/dev-workflow-git-guard"; }

# only_record — denied/ の記録が 1 つだけあることを確かめ、そのパスを出す
only_record() {
  local fs
  fs=("$(GUARD_BASE)"/denied/*.json)
  [ "${#fs[@]}" -eq 1 ] && [ -f "${fs[0]}" ] || { echo "records: ${fs[*]}" >&2; return 1; }
  printf '%s' "${fs[0]}"
}

# key_of <session_id> <agent_id> <cwd> <command> — hook と同じ規則の key
key_of() {
  printf '%s' "$4" | python3 -c '
import hashlib, sys
print(hashlib.sha256("\0".join([sys.argv[1], sys.argv[2], sys.argv[3], sys.stdin.read()]).encode()).hexdigest())' "$1" "$2" "$3"
}

# mk_record <base> <session_id> <agent_id> <cwd> <command> — 拒否の記録を hook を通さずに書き、パスを出す
# （hook が拒否しないコマンド、たとえば git init の記録を作るため）
mk_record() {
  local k
  k="$(key_of "$2" "$3" "$4" "$5")"
  mkdir -p "$1/denied"
  printf '%s' "$5" | python3 -c '
import json, sys
json.dump({"session_id": sys.argv[1], "agent_id": sys.argv[2], "cwd": sys.argv[3], "command": sys.stdin.read(),
           "kinds": ["test"], "time": 0}, open(sys.argv[4], "w"))' "$2" "$3" "$4" "$1/denied/$k.json"
  printf '%s' "$1/denied/$k.json"
}

permits_empty() {
  local d="${1:-$(GUARD_BASE)}/permits"
  [ ! -d "$d" ] || [ -z "$(ls -A "$d")" ] || { ls -la "$d"; return 1; }
}

# deny_then_permit <command> <cwd> — 子 a1 の拒否を作り、その記録で許可を書く
deny_then_permit() {
  call_cwd "$1" '"a1"' "$PERMIT_SID" "$2"
  [ "$(decision)" = "deny" ] || { echo "first call: $output"; return 1; }
  local rec
  rec="$(only_record)" || return 1
  run "$PERMIT" "$rec" "検証用 repo を戻すだけ"
  [ "$status" -eq 0 ] || { echo "permit failed: $output"; return 1; }
}

setup_permit() {
  PERMIT="${PLUGIN_DIR}/scripts/git-guard-permit.sh"
  SP="$(scratch_dir "$PERMIT_SID")"
  REPO="$(mk_repo "$SP/repo")"
  OUT="$(mk_repo "${BATS_TEST_TMPDIR}/outside/repo")"
}

@test "permit: a matching permit allows the call exactly once" {
  setup_permit
  deny_then_permit 'git checkout -- .' "$REPO"
  [[ "$output" == *"$SP"* ]] || { echo "no scratchpad in stdout: $output"; return 1; }
  [ "$(ls "$(GUARD_BASE)/permits" | wc -l | tr -d ' ')" = "1" ]
  call_cwd 'git checkout -- .' '"a1"' "$PERMIT_SID" "$REPO"
  [ "$(decision)" = "allow" ] || { echo "$output"; return 1; }
  [[ "$(reason)" == *'この 1 回だけ'* ]] || return 1
  ! has_continue || return 1
  permits_empty
  call_cwd 'git checkout -- .' '"a1"' "$PERMIT_SID" "$REPO"
  [ "$(decision)" = "deny" ]
}

@test "permit: the log has permit then use" {
  setup_permit
  deny_then_permit 'git checkout -- .' "$REPO"
  call_cwd 'git checkout -- .' '"a1"' "$PERMIT_SID" "$REPO"
  [ "$(decision)" = "allow" ]
  python3 - "$(GUARD_BASE)/permit-log.jsonl" <<'PY'
import json, sys
rows = [json.loads(l) for l in open(sys.argv[1]) if l.strip()]
ev = [r["event"] for r in rows]
assert ev == ["permit", "use"], ev
p = rows[0]
assert p["reason"] == "検証用 repo を戻すだけ", p
assert p["command"] == "git checkout -- .", p
for k in ("session_id", "agent_id", "cwd", "scratchpad", "repos", "expires_at"):
    assert k in p, (k, p)
PY
}

@test "permit: calls that do not match do not use the permit" {
  setup_permit
  deny_then_permit 'git checkout -- .' "$REPO"
  call_cwd 'git checkout -- . ' '"a1"' "$PERMIT_SID" "$REPO"
  [ "$(decision)" = "deny" ]
  call_cwd 'git checkout -- .' '"a2"' "$PERMIT_SID" "$REPO"
  [ "$(decision)" = "deny" ]
  call_cwd 'git checkout -- .' '"a1"' "$PERMIT_SID" "$SP"
  [ "$(decision)" = "deny" ]
  call_cwd 'git checkout -- .' '"a1"' 0a1b2c3d-sid9 "$REPO"
  [ "$(decision)" = "deny" ]
  # continue の有無は見ない（同じ子への拒否が続くので 2 件目以降は打ち切りになる）
  call_cwd 'git checkout -- .' '"a1"' "$PERMIT_SID" "$REPO"
  [ "$(decision)" = "allow" ]
}

@test "permit: an expired permit is not used and is removed" {
  setup_permit
  deny_then_permit 'git checkout -- .' "$REPO"
  local f
  f="$(ls "$(GUARD_BASE)"/permits/*.json)"
  python3 - "$f" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
d["expires_at"] = 1
json.dump(d, open(sys.argv[1], "w"))
PY
  call_cwd 'git checkout -- .' '"a1"' "$PERMIT_SID" "$REPO"
  [ "$(decision)" = "deny" ]
  permits_empty
  grep -qF '"expired"' "$(GUARD_BASE)/permit-log.jsonl"
}

@test "permit: the main session does not look at permits" {
  setup_permit
  deny_then_permit 'git checkout -- .' "$REPO"
  call_cwd 'git checkout -- .' - "$PERMIT_SID" "$REPO" default
  [ "$(decision)" = "ask" ]
  [ "$(ls "$(GUARD_BASE)/permits" | wc -l | tr -d ' ')" = "1" ]
}

@test "permit: in an unattended session the main call stays deny and the child still uses its permit" {
  setup_permit
  export DEV_WORKFLOW_UNATTENDED=1
  deny_then_permit 'git checkout -- .' "$REPO"
  call_cwd 'git checkout -- .' - "$PERMIT_SID" "$REPO" bypassPermissions
  [ "$(decision)" = "deny" ] || { echo "$output"; return 1; }
  [[ "$(reason)" == *'チャンネル'* ]] || return 1
  [ "$(ls "$(GUARD_BASE)/permits" | wc -l | tr -d ' ')" = "1" ]
  call_cwd 'git checkout -- .' '"a1"' "$PERMIT_SID" "$REPO"
  [ "$(decision)" = "allow" ] || { echo "$output"; return 1; }
  permits_empty
}

@test "permit: if .git is swapped to point outside after the permit, the hook denies" {
  setup_permit
  deny_then_permit 'git checkout -- .' "$REPO"
  rm -rf "$REPO/.git"
  ln -s "$OUT/.git" "$REPO/.git"
  call_cwd 'git checkout -- .' '"a1"' "$PERMIT_SID" "$REPO"
  [ "$(decision)" = "deny" ]
  [[ "$(reason)" == *'許可はあるが行き先を確かめられない'* ]] || { reason; return 1; }
  permits_empty
  grep -qF '"rejected"' "$(GUARD_BASE)/permit-log.jsonl"
}

@test "permit: a permit written directly for an outside cwd is denied" {
  setup_permit
  local k now
  k="$(key_of "$PERMIT_SID" a1 "$OUT" 'git checkout -- .')"
  mkdir -p "$(GUARD_BASE)/permits"
  python3 - "$(GUARD_BASE)/permits/$k.json" "$PERMIT_SID" "$OUT" <<'PY'
import json, sys, time
json.dump({"session_id": sys.argv[2], "agent_id": "a1", "cwd": sys.argv[3], "command": "git checkout -- .",
           "created_at": int(time.time()), "expires_at": int(time.time()) + 600}, open(sys.argv[1], "w"))
PY
  call_cwd 'git checkout -- .' '"a1"' "$PERMIT_SID" "$OUT"
  [ "$(decision)" = "deny" ]
  [[ "$(reason)" == *'許可はあるが行き先を確かめられない'* ]] || { reason; return 1; }
  permits_empty
}

@test "permit: after a permit the next deny counts from one" {
  setup_permit
  deny_then_permit 'git checkout -- .' "$REPO"
  call_cwd 'git checkout -- .' '"a1"' "$PERMIT_SID" "$REPO"
  [ "$(decision)" = "allow" ]
  call_cwd 'git reset --hard' '"a1"' "$PERMIT_SID" "$REPO"
  [ "$(decision)" = "deny" ]
  ! has_continue || return 1
  [[ "$(reason)" != *直ちに作業を終えて親に返す* ]] || return 1
}

@test "permit: the deny record has the ids, cwd and the full command" {
  setup_permit
  call_cwd 'git checkout -- a' '"a1"' "$PERMIT_SID" "$REPO"
  [ "$(decision)" = "deny" ]
  local rec
  rec="$(only_record)"
  [[ "$(reason)" == *"$rec"* ]] || return 1
  [ "$(basename "$rec" .json)" = "$(key_of "$PERMIT_SID" a1 "$REPO" 'git checkout -- a')" ]
  python3 - "$rec" "$PERMIT_SID" "$REPO" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
assert d["session_id"] == sys.argv[2] and d["agent_id"] == "a1" and d["cwd"] == sys.argv[3], d
assert d["command"] == "git checkout -- a", d
assert d["kinds"] and "time" in d, d
PY
}

@test "permit: the script writes the permit next to the record, not under its own TMPDIR" {
  setup_permit
  # 親の TMPDIR（b）が hook の TMPDIR と違っても、hook の TMPDIR の下に書かれた記録の隣に許可を書き、hook が使える
  local rec b="${BATS_TEST_TMPDIR}/tmp-b"
  mkdir -p "$b"
  call_cwd 'git checkout -- .' '"a1"' "$PERMIT_SID" "$REPO"
  rec="$(only_record)"
  run env TMPDIR="$b" "$PERMIT" "$rec" "戻すだけ"
  [ "$status" -eq 0 ] || { echo "$output"; return 1; }
  [ "$(ls "$(GUARD_BASE)/permits" | wc -l | tr -d ' ')" = "1" ]
  [ ! -e "$b/dev-workflow-git-guard" ]
  call_cwd 'git checkout -- .' '"a1"' "$PERMIT_SID" "$REPO"
  [ "$(decision)" = "allow" ] || { echo "$output"; return 1; }
}

@test "permit: the script judges temp folders as the hook does, not by its own TMPDIR" {
  setup_permit
  # scratchpad が親の TMPDIR（b）の下にだけあると hook は scratchpad に数えないので、スクリプトも許可を書かない
  local rec b="${BATS_TEST_TMPDIR}/tmp-b" repo_b
  mkdir -p "$b"
  repo_b="$(mk_repo "$(scratch_dir "$PERMIT_SID" "$b")/repo")"
  call_cwd 'git checkout -- .' '"a1"' "$PERMIT_SID" "$repo_b"
  rec="$(only_record)"
  run env TMPDIR="$b" "$PERMIT" "$rec" "戻すだけ"
  [ "$status" -ne 0 ] || { echo "permitted: $output"; return 1; }
  permits_empty
}

@test "permit: the real scratchpad places /tmp and /private/tmp are temp folder candidates" {
  python3 -I - "$PLUGIN_DIR/scripts/git-guard-scratchpad.py" <<'PY'
import os, sys
ns = {}
exec(compile(open(sys.argv[1]).read(), sys.argv[1], "exec"), ns)
for kw in ({}, {"temp_dir": os.environ["TMPDIR"]}):
    r = ns["_temp_roots"](**kw)
    for c in ("/tmp", "/private/tmp"):
        assert os.path.realpath(c) in r, (kw, c, r)
    assert os.path.realpath(os.environ["TMPDIR"]) in r, (kw, r)
PY
}

# write_permit <cwd> <command> — スクリプトを使わずに、子 a1 の一致する許可を permits/ に直接書く
write_permit() {
  local k
  k="$(key_of "$PERMIT_SID" a1 "$1" "$2")"
  mkdir -p "$(GUARD_BASE)/permits"
  printf '%s' "$2" | python3 -c '
import json, sys, time
json.dump({"session_id": sys.argv[2], "agent_id": "a1", "cwd": sys.argv[3], "command": sys.stdin.read(),
           "created_at": int(time.time()), "expires_at": int(time.time()) + 600}, open(sys.argv[1], "w"))' \
    "$(GUARD_BASE)/permits/$k.json" "$PERMIT_SID" "$1"
}

@test "permit: a scratchpad-shaped folder outside the temp folders is not a scratchpad" {
  setup_permit
  # 作業ツリーの中などに同じ形のフォルダを作っても、claude-<uid> の親が一時フォルダの置き場所でなければ外
  local fake rec
  fake="$(mk_repo "${BATS_TEST_TMPDIR}/work/claude-$(id -u)/slug/$PERMIT_SID/scratchpad/repo")"
  call_cwd 'git checkout -- .' '"a1"' "$PERMIT_SID" "$fake"
  [ "$(decision)" = "deny" ]
  rec="$(only_record)"
  run "$PERMIT" "$rec" "戻すだけ"
  [ "$status" -ne 0 ] || { echo "$output"; return 1; }
  permits_empty
  # 直接書いた許可も hook は使わない
  write_permit "$fake" 'git checkout -- .'
  call_cwd 'git checkout -- .' '"a1"' "$PERMIT_SID" "$fake"
  [ "$(decision)" = "deny" ]
  [[ "$(reason)" == *'許可はあるが行き先を確かめられない'* ]] || { reason; return 1; }
  permits_empty
}

@test "permit: a claude-<uid> folder that others can write to is not a scratchpad" {
  setup_permit
  local rec
  chmod g+w "$TMPDIR/claude-$(id -u)"
  call_cwd 'git checkout -- .' '"a1"' "$PERMIT_SID" "$REPO"
  rec="$(only_record)"
  run "$PERMIT" "$rec" "戻すだけ"
  [ "$status" -ne 0 ] || { echo "$output"; return 1; }
  permits_empty
}

@test "permit: the script writes no permit when git or cd is redirected by the environment" {
  setup_permit
  local rec v
  call_cwd 'git checkout -- .' '"a1"' "$PERMIT_SID" "$REPO"
  rec="$(only_record)"
  for v in "GIT_DIR=$OUT/.git" "GIT_WORK_TREE=$OUT" "GIT_COMMON_DIR=$OUT/.git" "GIT_INDEX_FILE=$OUT/.git/index" \
           "GIT_OBJECT_DIRECTORY=$OUT/.git/objects" "GIT_CONFIG_GLOBAL=$OUT/cfg" "GIT_CONFIG_COUNT=1" \
           "GIT_CEILING_DIRECTORIES=$SP" "GIT_DISCOVERY_ACROSS_FILESYSTEM=1" "CDPATH=$OUT"; do
    run env "$v" "$PERMIT" "$rec" "戻すだけ"
    [ "$status" -eq 1 ] || { echo "$v: status=$status $output"; return 1; }
    [[ "$output" == *"${v%%=*}"* ]] || { echo "$v: $output"; return 1; }
    permits_empty
  done
}

@test "permit: the harmless GIT_CONFIG set Claude Code injects does not block the permit or its use" {
  setup_permit
  local rec
  call_cwd 'git checkout -- .' '"a1"' "$PERMIT_SID" "$REPO"
  [ "$(decision)" = "deny" ]
  rec="$(only_record)"
  run env GIT_CONFIG_COUNT=2 GIT_CONFIG_KEY_0=credential.interactive GIT_CONFIG_VALUE_0=false \
    GIT_CONFIG_KEY_1=credential.guiPrompt GIT_CONFIG_VALUE_1=false "$PERMIT" "$rec" "戻すだけ"
  [ "$status" -eq 0 ] || { echo "$output"; return 1; }
  export GIT_CONFIG_COUNT=2 GIT_CONFIG_KEY_0=credential.interactive GIT_CONFIG_VALUE_0=false \
    GIT_CONFIG_KEY_1=credential.guiPrompt GIT_CONFIG_VALUE_1=false
  call_cwd 'git checkout -- .' '"a1"' "$PERMIT_SID" "$REPO"
  unset GIT_CONFIG_COUNT GIT_CONFIG_KEY_0 GIT_CONFIG_VALUE_0 GIT_CONFIG_KEY_1 GIT_CONFIG_VALUE_1
  [ "$(decision)" = "allow" ] || { echo "$output"; return 1; }
}

@test "permit: any other GIT_CONFIG key or a broken set still blocks the permit" {
  setup_permit
  local rec
  call_cwd 'git checkout -- .' '"a1"' "$PERMIT_SID" "$REPO"
  rec="$(only_record)"
  local sets=(
    "GIT_CONFIG_COUNT=2 GIT_CONFIG_KEY_0=credential.interactive GIT_CONFIG_VALUE_0=false GIT_CONFIG_KEY_1=core.worktree GIT_CONFIG_VALUE_1=$OUT"
    "GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.hooksPath GIT_CONFIG_VALUE_0=$OUT"
    "GIT_CONFIG_COUNT=2 GIT_CONFIG_KEY_0=credential.interactive GIT_CONFIG_VALUE_0=false"
    "GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=credential.interactive GIT_CONFIG_VALUE_0=false GIT_CONFIG_KEY_1=credential.guiPrompt GIT_CONFIG_VALUE_1=false"
    "GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=credential.interactive GIT_CONFIG_VALUE_0=false GIT_CONFIG_GLOBAL=$OUT/cfg"
    "GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=credential.interactive GIT_CONFIG_VALUE_0=false GIT_CONFIG_PARAMETERS='core.worktree=x'"
    "GIT_CONFIG_COUNT=abc GIT_CONFIG_KEY_0=credential.interactive GIT_CONFIG_VALUE_0=false"
    "GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=Credential.Interactive GIT_CONFIG_VALUE_0=false"
    "GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=credential.interactive"
  )
  local s
  for s in "${sets[@]}"; do
    eval "run env $s \"\$PERMIT\" \"\$rec\" 戻すだけ"
    [ "$status" -eq 1 ] || { echo "$s: status=$status $output"; return 1; }
    [[ "$output" == *GIT_CONFIG* ]] || { echo "$s: $output"; return 1; }
    permits_empty
  done
}

@test "permit: a complete harmless GIT_CONFIG set of 1000 pairs is accepted, and a huge COUNT without the pairs is refused fast" {
  setup_permit
  local rec i vars=()
  call_cwd 'git checkout -- .' '"a1"' "$PERMIT_SID" "$REPO"
  rec="$(only_record)"
  vars=(GIT_CONFIG_COUNT=1000)
  for ((i = 0; i < 1000; i++)); do
    vars+=("GIT_CONFIG_KEY_$i=credential.interactive" "GIT_CONFIG_VALUE_$i=false")
  done
  run env "${vars[@]}" "$PERMIT" "$rec" "戻すだけ"
  [ "$status" -eq 0 ] || { echo "$output" | cut -c1-300; return 1; }
  rm -f "$TMPDIR"/dev-workflow-git-guard/permits/*.json
  run env GIT_CONFIG_COUNT=999999999 GIT_CONFIG_KEY_0=credential.interactive GIT_CONFIG_VALUE_0=false "$PERMIT" "$rec" "戻すだけ"
  [ "$status" -eq 1 ] || { echo "$output"; return 1; }
  run env GIT_CONFIG_COUNT=99999999999999999999999 "$PERMIT" "$rec" "戻すだけ"
  [ "$status" -eq 1 ] || { echo "$output"; return 1; }
  permits_empty
}

@test "child reason: names a way to get the parent's permit (real path, single command, no variable)" {
  call 'git checkout -- a' default '"a1"' s1
  [ "$(decision)" = "deny" ]
  local r
  r="$(reason)"
  [[ "$r" == *'実パスで単独のコマンド'* && "$r" == *'変数'* ]] || { echo "$r"; return 1; }
  [[ "$r" == *'打ち直さず'* ]] || return 1
}

@test "permit: the hook denies a permit when GIT_DIR points outside" {
  setup_permit
  deny_then_permit 'git checkout -- .' "$REPO"
  export GIT_DIR="$OUT/.git"
  call_cwd 'git checkout -- .' '"a1"' "$PERMIT_SID" "$REPO"
  unset GIT_DIR
  [ "$(decision)" = "deny" ]
  [[ "$(reason)" == *'許可はあるが行き先を確かめられない'* ]] || { reason; return 1; }
  permits_empty
}

@test "permit: other commands inside the scratchpad are permitted" {
  setup_permit
  local base rec cmd
  base="$(GUARD_BASE)"
  # cd で中に移る・-C を重ねる・scratchpad そのものが repo
  # git が 2 つ以上でも、-C を付けず作業ツリーの最上位で走らせる形は受け付ける
  for cmd in "cd ./repo && git reset --hard" "cd $REPO && cd .. && cd ./repo/. && git status" \
             "git -C repo -C . clean -fdx" "git -C $REPO checkout -- a" \
             "cd ./repo && git reset --hard && git clean -fdx"; do
    rec="$(mk_record "$base" "$PERMIT_SID" a1 "$SP" "$cmd")"
    run "$PERMIT" "$rec" "戻すだけ"
    [ "$status" -eq 0 ] || { echo "refused: $cmd: $output"; return 1; }
  done
  local sp2
  sp2="$(scratch_dir 0a1b2c3d-sid2)"
  mk_repo "$sp2" >/dev/null
  rec="$(mk_record "$base" 0a1b2c3d-sid2 a1 "$sp2" "git reset --hard")"
  run "$PERMIT" "$rec" "戻すだけ"
  [ "$status" -eq 0 ] || { echo "refused scratchpad root: $output"; return 1; }
}

# mk_evil_repo <dir> — main で sub/f を追跡し、ブランチ evil では sub が $OUT への symlink になる repo を作る。
# 未追跡のディレクトリ build も置く（git clean -fdx で消える）。main を checkout した状態で返す
mk_evil_repo() {
  mk_repo "$1" >/dev/null
  mkdir -p "$1/sub" "$1/build"
  printf 'f\n' >|"$1/sub/f"
  git -C "$1" add sub/f
  git -C "$1" -c user.name=t -c user.email=t@t commit -qm sub
  git -C "$1" checkout -qb evil
  git -C "$1" rm -rq sub
  ln -s "$OUT" "$1/sub"
  git -C "$1" add sub
  git -C "$1" -c user.name=t -c user.email=t@t commit -qm evil
  git -C "$1" checkout -q -
}

# cd が失敗すると（実行権限の無いディレクトリなど）、; や改行の後ろの git は元の cwd（外の作業ツリー）で走る。
# cd を含むコマンドは区切りを && だけにする。スクリプトは許可を書かず、直接書いた許可も hook は使わない
@test "permit: a cd that may fail is refused unless every separator is &&" {
  setup_permit
  local base rec cmd st
  base="$(GUARD_BASE)"
  mkdir -p "$REPO/locked"
  chmod 000 "$REPO/locked"
  local -a cmds=("cd $REPO/locked ; git reset --hard" "cd $REPO/locked"$'\n'"git reset --hard")
  local -a bad=()
  for cmd in "${cmds[@]}"; do
    rec="$(mk_record "$base" "$PERMIT_SID" a1 "$OUT" "$cmd")"
    run "$PERMIT" "$rec" "戻すだけ"
    [ "$status" -ne 0 ] || bad+=("permitted: $cmd")
    permits_empty || bad+=("permit written: $cmd")
  done
  write_permit "$OUT" "cd $REPO/locked ; git reset --hard"
  call_cwd "cd $REPO/locked ; git reset --hard" '"a1"' "$PERMIT_SID" "$OUT"
  st="$(decision)"
  [[ "$(reason)" == *'許可はあるが行き先を確かめられない'* ]] || bad+=("reason: $(reason)")
  chmod 755 "$REPO/locked"
  [ "${#bad[@]}" -eq 0 ] || { printf '%s\n' "${bad[@]}"; return 1; }
  [ "$st" = "deny" ]
  permits_empty
}

@test "permit: the script refuses targets outside the scratchpad" {
  setup_permit
  local base rec cmd cwd
  base="$(GUARD_BASE)"
  # .git ファイルが外の git ディレクトリを指す repo
  mkdir -p "$SP/linked"
  printf 'gitdir: %s/.git\n' "$OUT" >|"$SP/linked/.git"
  # 共通の git ディレクトリの config に大文字混じりの worktree
  local cfg
  cfg="$(mk_repo "$SP/cfg")"
  printf '[Core]\n\tWorkTree = %s\n' "$OUT" >>"$cfg/.git/config"
  local inc
  inc="$(mk_repo "$SP/inc")"
  printf '[IncludeIf "gitdir:x"]\n\tpath = /x\n' >>"$inc/.git/config"
  # 別のセッションの scratchpad の repo
  local other
  other="$(mk_repo "$(scratch_dir 0a1b2c3d-other)/repo")"
  mk_evil_repo "$SP/evil"
  local -a cases=(
    "$OUT|git checkout -- ."
    "$REPO|cd $OUT && git reset --hard"
    "$REPO|git -C $OUT clean -fd"
    "$SP/linked|git checkout -- ."
    "$other|git reset --hard"
    "$cfg|git checkout -- ."
    "$inc|git checkout -- ."
    "$SP|git status"
    "$SP|cd repo"
    # 前の cd や git が失敗する・ファイルの配置を書き換えると行き先が変わるもの（記録の cwd は外の作業ツリー）
    "$OUT|git -C $SP/evil clean -fdx ; cd $SP/evil/build ; git reset --hard"
    "$OUT|cd $SP/evil && git checkout evil && cd ./sub && git reset --hard"
    "$OUT|git -C $SP/evil checkout evil && git -C $SP/evil/sub reset --hard"
    "$OUT|cd $SP/evil/sub && git checkout evil && git reset --hard"
    "$REPO|cd $REPO; git reset --hard"
    "$REPO|git status && cd $REPO && git reset --hard"
  )
  for c in "${cases[@]}"; do
    cwd="${c%%|*}"; cmd="${c#*|}"
    rec="$(mk_record "$base" "$PERMIT_SID" a1 "$cwd" "$cmd")"
    run "$PERMIT" "$rec" "戻すだけ"
    [ "$status" -ne 0 ] || { echo "permitted: $cwd | $cmd"; return 1; }
    permits_empty
  done
}

# git が受け入れない .git（中身の無いディレクトリ・CR 付きの commondir の先が git ディレクトリでないもの）は、
# git が上の階層へ探しに行くので拒む
@test "permit: the script refuses .git that git would not accept" {
  setup_permit
  local base rec r
  base="$(GUARD_BASE)"
  mkdir -p "$SP/empty/.git"
  r="$(mk_repo "$SP/cr")"
  printf '..\r\n' >|"$r/.git/commondir"
  local -a cases=("$SP/empty" "$r")
  for cwd in "${cases[@]}"; do
    rec="$(mk_record "$base" "$PERMIT_SID" a1 "$cwd" "git checkout -- .")"
    run "$PERMIT" "$rec" "戻すだけ"
    [ "$status" -ne 0 ] || { echo "permitted: $cwd"; return 1; }
    permits_empty
  done
}

# git は .git ファイルと commondir をファイル全体で読み、末尾の CR と LF だけを落とす。行の途中に改行が残ると、
# 判定が 1 行目で見た場所と git の使う場所が割れるので拒む。1 行だけのもの（CRLF を含む）は今までどおり通す
@test "permit: the script refuses .git files and commondir with more than one line" {
  setup_permit
  local base rec r
  base="$(GUARD_BASE)"
  local -a bad=() good=()
  r="$(mk_repo "$SP/gf2")"
  mv "$r/.git" "$r/realgit"
  printf 'gitdir: realgit\nextra\n' >|"$r/.git"
  bad+=("$r")
  r="$(mk_repo "$SP/gfcr")"
  mv "$r/.git" "$r/realgit"
  printf 'gitdir: realgit\rx\n' >|"$r/.git"
  bad+=("$r")
  r="$(mk_repo "$SP/cd2")"
  printf '.\nextra\n' >|"$r/.git/commondir"
  bad+=("$r")
  r="$(mk_repo "$SP/gf1")"
  mv "$r/.git" "$r/realgit"
  printf 'gitdir: realgit\r\n' >|"$r/.git"
  good+=("$r")
  r="$(mk_repo "$SP/cd1")"
  printf '.\n' >|"$r/.git/commondir"
  good+=("$r")
  local cwd
  for cwd in "${bad[@]}"; do
    rec="$(mk_record "$base" "$PERMIT_SID" a1 "$cwd" "git checkout -- .")"
    run "$PERMIT" "$rec" "戻すだけ"
    [ "$status" -ne 0 ] || { echo "permitted: $cwd"; return 1; }
    permits_empty
  done
  for cwd in "${good[@]}"; do
    rec="$(mk_record "$base" "$PERMIT_SID" a1 "$cwd" "git checkout -- .")"
    run "$PERMIT" "$rec" "戻すだけ"
    [ "$status" -eq 0 ] || { echo "refused: $cwd: $output"; return 1; }
  done
}

# git の is_git_directory は objects と refs に入れるか（実行権限）も見る。入れない git ディレクトリを git は飛ばし、
# 上の階層の repo を使う。判定も同じに拒み、作業ツリーより上の階層に別の .git や git ディレクトリがある形も拒む
@test "permit: the script refuses git directories git cannot enter and repos with another repo above" {
  setup_permit
  local base rec r n
  base="$(GUARD_BASE)"
  local -a bad=() locked=()
  for n in objects refs; do
    r="$(mk_repo "$SP/nox-$n")"
    chmod a-x "$r/.git/$n"
    locked+=("$r/.git/$n")
    bad+=("$r")
  done
  r="$(mk_repo "$SP/outer")"
  mk_repo "$r/inner" >/dev/null
  bad+=("$r/inner")
  local sp2
  sp2="$(scratch_dir 0a1b2c3d-above)"
  mk_repo "$sp2/repo" >/dev/null
  printf 'gitdir: %s\n' "$OUT/.git" >|"$(dirname "$sp2")/.git"
  local cwd
  for cwd in "${bad[@]}"; do
    rec="$(mk_record "$base" "$PERMIT_SID" a1 "$cwd" "git checkout -- .")"
    run "$PERMIT" "$rec" "戻すだけ"
    [ "$status" -ne 0 ] || { echo "permitted: $cwd"; chmod a+x "${locked[@]}"; return 1; }
    permits_empty || { chmod a+x "${locked[@]}"; return 1; }
  done
  chmod a+x "${locked[@]}"
  rec="$(mk_record "$base" 0a1b2c3d-above a1 "$sp2/repo" "git checkout -- .")"
  run "$PERMIT" "$rec" "戻すだけ"
  [ "$status" -ne 0 ] || { echo "permitted with .git above the scratchpad"; return 1; }
  permits_empty
}

# git ディレクトリの中の symlink（refs・index・packed-refs・HEAD・objects・その下の refs/heads など）と、
# サブモジュール（.git/modules・.gitmodules・config の submodule の節）は、git が scratchpad の外を触りうるので拒む
@test "permit: the script refuses symlinks in the git directory and submodules" {
  setup_permit
  local base rec r n i=0
  base="$(GUARD_BASE)"
  git -C "$OUT" branch keepme
  local -a cwds=()
  for n in refs index packed-refs HEAD objects refs/heads logs; do
    i=$((i + 1))
    r="$(mk_repo "$SP/lnk$i")"
    git -C "$r" pack-refs --all
    rm -rf "${r:?}/.git/$n"
    ln -s "$OUT/.git/$n" "$r/.git/$n"
    cwds+=("$r|git branch -D keepme")
  done
  r="$(mk_repo "$SP/mod")"
  mkdir -p "$r/.git/modules"
  ln -s "$OUT/.git" "$r/.git/modules/sub"
  cwds+=("$r|git reset --hard --recurse-submodules")
  r="$(mk_repo "$SP/gm")"
  printf '[submodule "sub"]\n\tpath = sub\n\turl = %s\n' "$OUT" >|"$r/.gitmodules"
  cwds+=("$r|git reset --hard")
  r="$(mk_repo "$SP/subcfg")"
  printf '[Submodule "sub"]\n\tactive = true\n' >>"$r/.git/config"
  cwds+=("$r|git reset --hard")
  local c cwd cmd
  for c in "${cwds[@]}"; do
    cwd="${c%%|*}"; cmd="${c#*|}"
    rec="$(mk_record "$base" "$PERMIT_SID" a1 "$cwd" "$cmd")"
    run "$PERMIT" "$rec" "戻すだけ"
    [ "$status" -ne 0 ] || { echo "permitted: $cwd | $cmd"; return 1; }
    permits_empty
  done
  git -C "$OUT" rev-parse --verify -q refs/heads/keepme >/dev/null
}

@test "permit: the script refuses a bare git directory under a scratchpad repo" {
  setup_permit
  local sp2 base rec
  base="$(GUARD_BASE)"
  sp2="$(scratch_dir 0a1b2c3d-bare)"
  mk_repo "$sp2" >/dev/null
  # scratchpad の直下が repo で、その中に作業ツリーを外に向けた bare の git ディレクトリを置く
  git init -q --bare "$sp2/evil"
  printf '[core]\n\tbare = false\n' >>"$sp2/evil/config"
  rec="$(mk_record "$base" 0a1b2c3d-bare a1 "$sp2" "git -C evil checkout -- .")"
  run "$PERMIT" "$rec" "戻すだけ"
  [ "$status" -ne 0 ] || { echo "permitted bare"; return 1; }
  permits_empty
}

@test "permit: the script refuses commands whose targets cannot be fixed" {
  setup_permit
  local base rec cmd
  base="$(GUARD_BASE)"
  local -a cmds=(
    'cd "$D" && git checkout -- .'
    'git reset --hard && rm -rf x'
    'git push --force origin main'
    'GIT_DIR=x git reset --hard'
    'git checkout -- . > out'
    'git init /x/outside'
    "git checkout -- .$(printf '\r')"
    'git -c core.worktree=/x checkout -- .'
    'git --git-dir=/x checkout -- .'
    'cd - && git reset --hard'
    'git reset --hard & git status'
    'git checkout -- *'
    'cd ~ && git reset --hard'
    'git reset --hard | cat'
  )
  for cmd in "${cmds[@]}"; do
    rec="$(mk_record "$base" "$PERMIT_SID" a1 "$REPO" "$cmd")"
    run "$PERMIT" "$rec" "戻すだけ"
    [ "$status" -ne 0 ] || { echo "permitted: $cmd"; return 1; }
    permits_empty
  done
}

# 形の理由（単独のコマンドの形でない）で判定に落ちたら 3、単独の形なのに落ちたもの・記録の確かめに落ちたものは 1
# （spec destructive-git-hook「許可を書くスクリプトは一時領域の中に収まるコマンドだけを許可する」, #1173）
RETRY_HINT='単独のコマンドに打ち直せば'

@test "permit: a record refused only for not being a single command exits 3 with a retry hint (#1173)" {
  setup_permit
  local base rec cmd
  base="$(GUARD_BASE)"
  local -a cmds=(
    "mkdir -p $REPO/x && git -C $REPO checkout -- a"
    "git init $REPO && git -C $REPO checkout -- a"
    "R=$REPO; git -C \$R checkout -- a"
    "git -C \"$REPO\" checkout -- a"
    "git -C $REPO checkout -- a & git status"
    "cd $OUT && git reset --hard"
  )
  for cmd in "${cmds[@]}"; do
    rec="$(mk_record "$base" "$PERMIT_SID" a1 "$OUT" "$cmd")"
    run "$PERMIT" "$rec" "戻すだけ"
    [ "$status" -eq 3 ] || { echo "status $status for: $cmd: $output"; return 1; }
    [[ "$output" == *"一時領域の判定を満たさない"* ]] || { echo "no reason line: $cmd: $output"; return 1; }
    [[ "$output" == *"$RETRY_HINT"* ]] || { echo "no retry hint: $cmd: $output"; return 1; }
    permits_empty
  done
}

@test "permit: single-shaped commands and records failing their own checks still exit 1 without the hint (#1173)" {
  setup_permit
  local base rec cmd
  base="$(GUARD_BASE)"
  local -a cmds=(
    "git -C $OUT checkout -- a"
    'git push --force origin main'
    "git -C $SP/missing checkout -- a"
  )
  for cmd in "${cmds[@]}"; do
    rec="$(mk_record "$base" "$PERMIT_SID" a1 "$OUT" "$cmd")"
    run "$PERMIT" "$rec" "戻すだけ"
    [ "$status" -eq 1 ] || { echo "status $status for: $cmd: $output"; return 1; }
    [[ "$output" != *"$RETRY_HINT"* ]] || { echo "hint on single command: $cmd: $output"; return 1; }
    permits_empty
  done
  # 記録の中身のコマンドを書き換えたもの（key がファイル名と一致しない）は、形によらず 1
  rec="$(mk_record "$base" "$PERMIT_SID" a1 "$OUT" "mkdir -p $REPO/x && git -C $REPO checkout -- a")"
  python3 -c '
import json, sys
p = sys.argv[1]; r = json.load(open(p)); r["command"] += " && git status"; json.dump(r, open(p, "w"))' "$rec"
  run "$PERMIT" "$rec" "戻すだけ"
  [ "$status" -eq 1 ] || { echo "status $status for tampered: $output"; return 1; }
  [[ "$output" != *"$RETRY_HINT"* ]] || { echo "hint on tampered record: $output"; return 1; }
  permits_empty
}

@test "permit: after exit 3, the retyped single command gets a permit and the hook allows it (#1173)" {
  setup_permit
  local first second rec
  first="mkdir -p $REPO/x && git -C $REPO checkout -- a"
  second="git -C $REPO checkout -- a"
  call_cwd "$first" '"a1"' "$PERMIT_SID" "$OUT"
  [ "$(decision)" = "deny" ] || { echo "first call: $output"; return 1; }
  rec="$(GUARD_BASE)/denied/$(key_of "$PERMIT_SID" a1 "$OUT" "$first").json"
  run "$PERMIT" "$rec" "検証用 repo を戻すだけ"
  [ "$status" -eq 3 ] || { echo "first permit: $status $output"; return 1; }
  permits_empty
  call_cwd "$second" '"a1"' "$PERMIT_SID" "$OUT"
  [ "$(decision)" = "deny" ] || { echo "second call: $output"; return 1; }
  rec="$(GUARD_BASE)/denied/$(key_of "$PERMIT_SID" a1 "$OUT" "$second").json"
  run "$PERMIT" "$rec" "検証用 repo を戻すだけ"
  [ "$status" -eq 0 ] || { echo "second permit: $status $output"; return 1; }
  [ "$(ls "$(GUARD_BASE)/permits" | wc -l | tr -d ' ')" = "1" ]
  call_cwd "$second" '"a1"' "$PERMIT_SID" "$OUT"
  [ "$(decision)" = "allow" ] || { echo "retyped call: $output"; return 1; }
}

# cd の移り先は / ・ ./ ・ ../ で始まるか . ・ .. だけ。シェルはそれ以外を、オプション（-P・--）・ディレクトリ
# スタック（+1・-1）・= 展開（zsh の =git）・CDPATH や zsh の cdpath の探索として読み、判定と別の所に移りうる
@test "permit: the script refuses cd targets the shell may read as options, stack entries or search paths" {
  setup_permit
  local base rec cmd n
  base="$(GUARD_BASE)"
  # 作業ツリー側（scratchpad の外）の cwd に、scratchpad の repo を指す紛らわしい名前のリンクを置く
  for n in -Z -P -L -- +1 -1 =git repo; do
    ln -s "$REPO" "$OUT/$n"
  done
  local -a cmds=(
    'cd -Z; git reset --hard'
    'cd -P && git status'
    'cd -L && git reset --hard'
    'cd -- && git reset --hard'
    'cd +1; git reset --hard'
    'cd -1; git reset --hard'
    'cd =git; git reset --hard'
    'cd repo && git reset --hard'
  )
  for cmd in "${cmds[@]}"; do
    rec="$(mk_record "$base" "$PERMIT_SID" a1 "$OUT" "$cmd")"
    run "$PERMIT" "$rec" "戻すだけ"
    [ "$status" -ne 0 ] || { echo "permitted: $cmd"; return 1; }
    [[ "$output" == *'./'* ]] || { echo "reason: $output"; return 1; }
    permits_empty
  done
  # 直書きの許可でも、使う時点の判定で通さない
  write_permit "$OUT" 'cd -Z; git reset --hard'
  call_cwd 'cd -Z; git reset --hard' '"a1"' "$PERMIT_SID" "$OUT"
  [ "$(decision)" = "deny" ]
  [[ "$(reason)" == *'許可はあるが行き先を確かめられない'* ]] || { reason; return 1; }
  permits_empty
}

@test "permit: the script refuses records in the wrong place, rewritten, or without a reason" {
  setup_permit
  call_cwd 'git checkout -- .' '"a1"' "$PERMIT_SID" "$REPO"
  local rec k
  rec="$(only_record)"
  k="$(basename "$rec")"
  # denied/ の外に写したもの
  mkdir -p "${BATS_TEST_TMPDIR}/elsewhere/dev-workflow-git-guard/x"
  cp "$rec" "${BATS_TEST_TMPDIR}/elsewhere/dev-workflow-git-guard/x/$k"
  run "$PERMIT" "${BATS_TEST_TMPDIR}/elsewhere/dev-workflow-git-guard/x/$k" "戻すだけ"
  [ "$status" -ne 0 ]
  permits_empty "${BATS_TEST_TMPDIR}/elsewhere/dev-workflow-git-guard"
  # dev-workflow-git-guard でない名前の下の denied/
  mkdir -p "${BATS_TEST_TMPDIR}/other-name/denied"
  cp "$rec" "${BATS_TEST_TMPDIR}/other-name/denied/$k"
  run "$PERMIT" "${BATS_TEST_TMPDIR}/other-name/denied/$k" "戻すだけ"
  [ "$status" -ne 0 ]
  permits_empty "${BATS_TEST_TMPDIR}/other-name"
  # 理由が空
  run "$PERMIT" "$rec" ""
  [ "$status" -ne 0 ]
  permits_empty
  # 引数の数が違う
  run "$PERMIT" "$rec"
  [ "$status" -eq 2 ]
  # 中身のコマンドを書き換えたもの
  python3 - "$rec" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
d["command"] = "git checkout -- a"
json.dump(d, open(sys.argv[1], "w"))
PY
  run "$PERMIT" "$rec" "戻すだけ"
  [ "$status" -ne 0 ]
  permits_empty
}

@test "permit: a child calling the permit script is denied" {
  call 'git-guard-permit.sh /y/denied/k.json ok' default '"a1"' s1
  [ "$(decision)" = "deny" ]
  call '/x/scripts/git-guard-permit.sh /y/denied/k.json ok' default '"a1"' s1
  [ "$(decision)" = "deny" ]
  [[ "$(reason)" != *git-guard-permit.sh* ]] || return 1
  [[ "$(reason)" == *許可を書くスクリプト* ]] || return 1
  local sh
  for sh in bash sh zsh dash ksh source .; do
    call "$sh /x/scripts/git-guard-permit.sh /y/denied/k.json ok" default '"a1"' s1
    [ "$(decision)" = "deny" ] || { echo "not denied: $sh"; return 1; }
  done
  # 値を取るオプション（-o・+o・-O・+O・--rcfile）・+ で始まるオプション・スクリプトより後ろの -c を取り違えない
  local c
  for c in 'bash -x /x/scripts/git-guard-permit.sh /y/denied/k.json ok' \
           'bash -o errexit /x/scripts/git-guard-permit.sh /y/denied/k.json ok' \
           'bash -eo pipefail /x/scripts/git-guard-permit.sh /y/denied/k.json ok' \
           'bash +x /x/scripts/git-guard-permit.sh /y/denied/k.json ok' \
           'bash +o posix /x/scripts/git-guard-permit.sh /y/denied/k.json ok' \
           'bash -O extglob /x/scripts/git-guard-permit.sh /y/denied/k.json ok' \
           'bash --rcfile /x/rc /x/scripts/git-guard-permit.sh /y/denied/k.json ok' \
           'bash -- /x/scripts/git-guard-permit.sh /y/denied/k.json ok' \
           'sh /x/scripts/git-guard-permit.sh /y/denied/k.json -c' \
           'bash /x/scripts/git-guard-permit.sh /y/denied/k.json -fcleanup'; do
    call "$c" default '"a1"' s1
    [ "$(decision)" = "deny" ] || { echo "not denied: $c"; return 1; }
  done
  # オプションの読み方に頼らない: 起動オプションの値（--rcfile・--init-file）としてのスクリプト、zsh の値を取らない
  # -O・値をつなげた -o の後ろのスクリプト、BASH_ENV= / ENV= の代入（前置き・env・export）も拾う
  for c in 'bash --rcfile /x/scripts/git-guard-permit.sh -i' \
           'bash --init-file /x/scripts/git-guard-permit.sh -i -c true' \
           'zsh -O /x/scripts/git-guard-permit.sh /y/denied/k.json ok' \
           'zsh -oerrexit /x/scripts/git-guard-permit.sh /y/denied/k.json ok' \
           'zsh -ocshnullglob /x/scripts/git-guard-permit.sh /y/denied/k.json ok' \
           'BASH_ENV=/x/scripts/git-guard-permit.sh bash -c true' \
           'ENV=/x/scripts/git-guard-permit.sh sh -i' \
           'env BASH_ENV=/x/scripts/git-guard-permit.sh bash /x/y.sh' \
           'export BASH_ENV=/x/scripts/git-guard-permit.sh; bash /x/y.sh'; do
    call "$c" default '"a1"' s1
    [ "$(decision)" = "deny" ] || { echo "not denied: $c"; return 1; }
  done
  # 書き方を読み分けない: コマンド文字列のどこかに名前があれば、-c の文字列の中・配列や += の代入・
  # declare / typeset / printf -v / read 経由の設定も止める
  for c in "bash -c '/x/scripts/git-guard-permit.sh /y/denied/k.json ok'" \
           'bash -c "echo /x/scripts/git-guard-permit.sh"' \
           'BASH_ENV[0]=/x/scripts/git-guard-permit.sh bash /x/y.sh' \
           'BASH_ENV+=/x/scripts/git-guard-permit.sh bash /x/y.sh' \
           'declare -x BASH_ENV=/x/scripts/git-guard-permit.sh; bash /x/y.sh' \
           'typeset -x ENV=/x/scripts/git-guard-permit.sh; sh -i' \
           'printf -v BASH_ENV %s /x/scripts/git-guard-permit.sh; export BASH_ENV; bash /x/y.sh' \
           'read BASH_ENV <<< /x/scripts/git-guard-permit.sh; export BASH_ENV; bash /x/y.sh'; do
    call "$c" default '"a1"' s1
    [ "$(decision)" = "deny" ] || { echo "not denied: $c"; return 1; }
  done
  # 読むか表示するだけのコマンドの一覧（grep・cat・echo など）に、一覧に無いコマンドが 1 つでも混じれば止める。
  # 先頭の語にパス・前置き・変数の代入が付いた形と、引用符が閉じていないものも止める側
  for c in 'echo /x/scripts/git-guard-permit.sh /y/denied/k.json ok | bash' \
           'ls /x/scripts/git-guard-permit.sh | xargs bash' \
           'cat /x/scripts/git-guard-permit.sh; bash /x/y.sh' \
           'grep x "$(bash /x/scripts/git-guard-permit.sh /y/denied/k.json ok)"' \
           'echo `/x/scripts/git-guard-permit.sh /y/denied/k.json ok`' \
           $'cat <<EOF\n$(/x/scripts/git-guard-permit.sh /y/denied/k.json ok)\nEOF' \
           $'cat > /x/y.sh <<\'EOF\'\n/x/scripts/git-guard-permit.sh /y/denied/k.json ok\nEOF\nbash /x/y.sh' \
           '/usr/bin/grep x /x/scripts/git-guard-permit.sh' \
           'command cat /x/scripts/git-guard-permit.sh' \
           'PATH=/x/bin grep x /x/scripts/git-guard-permit.sh' \
           "grep 'x /x/scripts/git-guard-permit.sh"; do
    call "$c" default '"a1"' s1
    [ "$(decision)" = "deny" ] || { echo "not denied: $c"; return 1; }
  done
  # 字句読みの扱わない構文（プロセス置換・{ ・関数定義）も、一覧に無い語が先頭に来るので止まる
  for c in 'grep x <(bash /x/scripts/git-guard-permit.sh /y/denied/k.json ok)' \
           '{ grep x /x/scripts/git-guard-permit.sh; }' \
           'f() { bash /x/scripts/git-guard-permit.sh /y/denied/k.json ok; }; f'; do
    call "$c" default '"a1"' s1
    [ "$(decision)" = "deny" ] || { echo "not denied: $c"; return 1; }
  done
}

@test "permit: the read-only exception is not applied to ANSI-C quoting or arithmetic" {
  # 字句読みが bash と違う読み方をする構文（$'..' の中の \' ・算術の中の <<）では、実行される位置の名前を
  # 引用符の中や本文と読み違える。どちらかを含むコマンドには例外をかけず、今までどおり止める
  local c
  # bash は $'\' ' を 1 つの文字列として読み、; のあとのスクリプトを実行する。字句読みは \ の直後の ' で閉じ、
  # 後ろを単一引用符の中の文字列と読む
  # （$(cat <<'EOF' ...) の形は、本文の引用符を bash が置換の中で数えて構文エラーになるので read で読む）
  IFS= read -r -d '' c <<'EOF' || true
echo $'\' '; /x/scripts/git-guard-permit.sh /y/denied/k.json ok; echo #'
EOF
  c="${c%$'\n'}"
  call "$c" default '"a1"' s1
  [ "$(decision)" = "deny" ] || { echo "not denied: $c"; return 1; }
  # bash は $((echo<<X)) を算術として読み、次の行のスクリプトを実行する。字句読みは << をヒアドキュメントと読み、
  # 後ろの行を本文として読み飛ばす
  IFS= read -r -d '' c <<'EOF' || true
echo $((echo<<X
))
/x/scripts/git-guard-permit.sh /y/denied/k.json ok
X
EOF
  c="${c%$'\n'}"
  call "$c" default '"a1"' s1
  [ "$(decision)" = "deny" ] || { echo "not denied: $c"; return 1; }
  # 裸の (( と $[ ] も算術の文脈で、同じく << をヒアドキュメントと読み違える
  IFS= read -r -d '' c <<'EOF' || true
((echo<<X
))
/x/scripts/git-guard-permit.sh /y/denied/k.json ok
X
EOF
  c="${c%$'\n'}"
  call "$c" default '"a1"' s1
  [ "$(decision)" = "deny" ] || { echo "not denied: $c"; return 1; }
  IFS= read -r -d '' c <<'EOF' || true
echo $[echo<<X
]
/x/scripts/git-guard-permit.sh /y/denied/k.json ok
X
EOF
  c="${c%$'\n'}"
  call "$c" default '"a1"' s1
  [ "$(decision)" = "deny" ] || { echo "not denied: $c"; return 1; }
  # 読み違えの無い形でも、$' ・(( ・$[ ・${ があれば例外をかけない
  for c in "echo \$'a' /x/scripts/git-guard-permit.sh" 'echo $((1+1)) /x/scripts/git-guard-permit.sh' \
           'echo ${HOME} /x/scripts/git-guard-permit.sh' \
           'for ((i=0; i<1; i++)); do echo /x/scripts/git-guard-permit.sh; done' \
           '(( 1 << 1 )); echo /x/scripts/git-guard-permit.sh' \
           'echo $[1+1] /x/scripts/git-guard-permit.sh'; do
    call "$c" default '"a1"' s1
    [ "$(decision)" = "deny" ] || { echo "not denied: $c"; return 1; }
  done
}

@test "permit: a child mentioning the permit script name only in read-only commands is not stopped" {
  local c i
  for c in 'grep -rn "git-guard-permit" /x/dir' \
           'grep -rln "git-guard-permit" --include=*.bats .' \
           'cat /x/scripts/git-guard-permit.sh' \
           'grep -n x /x/scripts/git-guard-permit.sh | head -5' \
           'ls /x/scripts | grep git-guard-permit' \
           'grep x /x/a <<< git-guard-permit' \
           $'cat >> /x/spec.md <<\'EOF\'\n`git-guard-permit.sh` を呼ぶ\nEOF'; do
    for i in 1 2; do
      call "$c" default '"a1"' s1
      [ "$status" -eq 0 ] || { echo "status $i: $c"; return 1; }
      [ -z "$output" ] || { echo "output $i for $c: $output"; return 1; }
    done
  done
  [ -z "$(ls -A "$TMPDIR")" ] || { ls -la "$TMPDIR"; return 1; }
}

# --- 読むだけのコマンドの例外を git・rg・sed まで広げる（#2330。規則 A） ---

# permit_self_denied <command...> — 子の呼び出しが、許可を書くスクリプトの子からの呼び出しとして deny される
permit_self_denied() {
  local c
  for c in "$@"; do
    call "$c" default '"a1"' s1
    [ "$(decision)" = "deny" ] || { echo "not denied: $c -> [$output]"; return 1; }
    [[ "$(reason)" == *"許可を書くスクリプトの子からの呼び出し"* ]] || { echo "other reason: $c -> $(reason)"; return 1; }
  done
}

@test "permit read: a child reading or searching the permit script is not stopped, counted or recorded" {
  local c n=git-guard-permit s=/x/wt/plugins/dev-workflow/scripts/git-guard-permit.sh
  local show_grep="git show origin/main:a.md | grep $n"  # 文言テストではない: hook に渡す入力（実行しない）
  for c in "cat $s" \
           "wc -l $s" \
           "cd /x/wt && cat $n.sh" \
           "cd /x/wt && grep -n 'a\\|$n' f | cut -c1-300" \
           "cd /x && pwd && true && cat $s" \
           "head -40 $s | cut -c1-250" \
           "sed -n '1,80p' $s" \
           "sed -n '1p;3p' $s" \
           "sed -n '10,\$p' $s" \
           "git grep -n -E 'SKILL\\.md.{0,40}(x|$n)' HEAD -- plugins" \
           "git -C /x/wt grep $n" \
           "git --no-pager grep -nF -e $n -- plugins" \
           "git -P grep $n" \
           "git grep -A3 -B 2 --max-count=5 $n" \
           "git grep -n \"$n\$\" -- plugins" \
           "rg -n $n plugins" \
           "rg -nA3 --glob='*.sh' $n ." \
           "git show HEAD:$s | head -50" \
           "$show_grep" \
           "git log --oneline -S$n" \
           "git log --oneline -S $n -5 -- plugins" \
           "git log --since=2.weeks --format='%h %s' -- $s" \
           "git diff HEAD~1 -- $s" \
           "git diff --stat --cached -- $s" \
           "git grep -e --open-files-in-pager $n" \
           "git grep -e -O$s" \
           "git grep -n $n -- -O" \
           "rg -e --pre $n" \
           "rg -n -- --pre=$n"; do
    call "$c" default '"a1"' s1
    [ "$status" -eq 0 ] || { echo "status=$status: $c"; return 1; }
    [ -z "$output" ] || { echo "output for $c: $output"; return 1; }
  done
  [ -z "$(ls -A "$TMPDIR")" ] || { ls -la "$TMPDIR"; return 1; }
}

@test "permit read: git, rg and sed arguments outside the known table are denied" {
  local n=git-guard-permit s=/x/wt/plugins/dev-workflow/scripts/git-guard-permit.sh
  # ほかのプログラムを起動するか、ファイルを書く引数
  permit_self_denied "git grep -O$s x" "git grep -nO$s x" "git grep x -O$s" \
    "git grep --open-files-in-pager=$s x" "git grep --op=$s x" \
    "git diff --ext-diff HEAD -- $s" "git log --output=$s" "git log -L -- --output=$s" "git log --textconv -p -- $s" \
    "rg --pre $s x" "rg --pre=$s x" "rg --hostname-bin=$s x" "rg -z $n"
  # 害は無いが読み分けない引数・サブコマンド・先頭の語
  permit_self_denied "git grep --line-num $n" "git grep --max-depth 1 $n" "git log -pS$n" "rg --glob '*.md' $n" \
    "git ls-files $s" "/usr/bin/git grep $n" "git grep -n '$n\$' -- plugins"
  # sed は -n と行の表示だけ。awk・find は通さない
  permit_self_denied "sed -n '1e $s' f" "sed -n '1,5w $s' f" "sed -n '/x/p' $s" "sed -n '1p; 3p' $s" "sed -n 1p -i $s" \
    "sed -i s/a/b/ $s" "sed 1p $s" "sed -n 1p \"\$P\" $s" "awk 1 $s" "find . -name $n.sh -exec bash {} \\;"
}

@test "permit read: assignments, global options, substitutions and braces that build arguments are denied" {
  local n=git-guard-permit s=/x/wt/plugins/dev-workflow/scripts/git-guard-permit.sh
  permit_self_denied "GIT_EXTERNAL_DIFF=$s git diff" "GIT_PAGER=$s git log" "X=1 cat $s" "env GIT_PAGER=$s git log" \
    "export GIT_EXTERNAL_DIFF=$s; git diff" "git -c core.pager=$s log" "git -c alias.z='!$s' z"
  permit_self_denied "git grep \$(echo -O$s) x" "git grep \`echo -O$s\` x" "git grep \$OPT $n" "git grep \"\$OPT\" $n" \
    "git grep -e \$P $n" "git -C \$D grep $n" "git grep {-n,-O$s} x" "git grep -e -{e,O$s} x" "rg {--pre=$s,x} ." \
    "git grep x -- \$($s a b)"
}

@test "permit read: running the permit script or naming the store is still denied, heredocs are unchanged" {
  local c n=git-guard-permit s=/x/wt/plugins/dev-workflow/scripts/git-guard-permit.sh
  local st=/x/tmp/dev-workflow-git-guard/permits
  permit_self_denied "bash $s /y/k.json ok" "$s /y/k.json ok" "cd /x && ./$n.sh /y/k.json ok" "cat $s | bash" \
    "git show HEAD:$s | bash" "echo \$($s /y/k.json ok)" $'python3 - <<\'EOF\'\np = "'"$s"$'"\nEOF'
  # 置き場所の名指しは、読むだけでも子とエピックの子のメインの両方で止める
  for c in "ls $st" "cat $s $st" "grep -rn 'dev-workflow-git-guard/permits' plugins" "echo '{}' > $st/k.json" \
           "cp x $st/" "echo x | tee $st/k.json"; do
    call "$c" default '"a1"' s2
    [ "$(decision)" = "deny" ] || { echo "not denied (child): $c"; return 1; }
    [[ "$(reason)" == *"許可の置き場所を名指しするコマンド"* ]] || { echo "other reason: $c"; return 1; }
    DEV_WORKFLOW_GIT_GUARD_NO_ASK=1 EPIC_DISPATCH_PARENT_EPIC=x/y#1 call "$c" default
    [ "$(decision)" = "deny" ] || { echo "not denied (epic main): $c"; return 1; }
    [[ "$(reason)" == *"許可の置き場所を名指しするコマンド"* ]] || { echo "other reason (epic main): $c"; return 1; }
  done
  call $'cat >> /x/other.md <<\'EOF\'\n'"$n"$'\nEOF' default '"a1"' s3
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "permit: the main session is not stopped for any mention of the permit script" {
  local c
  for c in '/x/scripts/git-guard-permit.sh /y/denied/k.json ok' \
           'bash /x/scripts/git-guard-permit.sh /y/denied/k.json ok' \
           'BASH_ENV=/x/scripts/git-guard-permit.sh bash -c true' \
           'cat /x/scripts/git-guard-permit.sh'; do
    call "$c" default
    [ "$status" -eq 0 ] || { echo "status: $c"; return 1; }
    [ -z "$output" ] || { echo "output for $c: $output"; return 1; }
  done
}

@test "permit: a self-permit call does not use a permit" {
  setup_permit
  local cmd="$PERMIT /y/denied/k.json ok"
  local k
  k="$(key_of "$PERMIT_SID" a1 "$REPO" "$cmd")"
  mkdir -p "$(GUARD_BASE)/permits"
  python3 - "$(GUARD_BASE)/permits/$k.json" "$PERMIT_SID" "$REPO" "$cmd" <<'PY'
import json, sys, time
json.dump({"session_id": sys.argv[2], "agent_id": "a1", "cwd": sys.argv[3], "command": sys.argv[4],
           "expires_at": int(time.time()) + 600}, open(sys.argv[1], "w"))
PY
  call_cwd "$cmd" '"a1"' "$PERMIT_SID" "$REPO"
  [ "$(decision)" = "deny" ]
  # 許可は使われずに残る（使ったうえで使う時点の判定で拒否された、ではない）
  [ -f "$(GUARD_BASE)/permits/$k.json" ]
}

# --- 許可の置き場所の名指し（spec: 子は Bash のコマンドで許可の置き場所を名指しできない） ---

@test "store: a child naming both store names is denied, not counted, and nothing is created" {
  local c r i
  for i in 1 2; do
    call "printf '{}' > $TMPDIR/dev-workflow-git-guard/permits/k.json" default '"a1"' s1
    [ "$(decision)" = "deny" ] || { echo "call $i: $output"; return 1; }
    [[ "$(reason)" != *'直ちに作業を終えて親に返す'* ]] || { reason; return 1; }
    ! has_continue || return 1
  done
  call "cd $TMPDIR/dev-workflow-git-guard && python3 -c \"open('permits/k.json','w')\"" default '"a1"' s1
  [ "$(decision)" = "deny" ] || { echo "$output"; return 1; }
  [[ "$(reason)" != *'直ちに作業を終えて親に返す'* ]] || { reason; return 1; }
  ! has_continue || return 1
  [ ! -e "$(GUARD_BASE)" ]
}

@test "store: one name only and the main session are not stopped" {
  local c
  for c in "cat $TMPDIR/dev-workflow-git-guard/denied/k.json" 'echo permits'; do
    call "$c" default '"a1"' s1
    [ "$status" -eq 0 ] || { echo "status: $c"; return 1; }
    [ -z "$output" ] || { echo "output for $c: $output"; return 1; }
  done
  call "printf '{}' > $TMPDIR/dev-workflow-git-guard/permits/k.json" default
  [ "$status" -eq 0 ]
  [ -z "$output" ] || { echo "$output"; return 1; }
  [ ! -e "$(GUARD_BASE)" ]
}

@test "store: with a destructive git op it is counted, but no record is written and no permit is used" {
  setup_permit
  local cmd="git checkout -- . ; ls $TMPDIR/dev-workflow-git-guard/permits" k i
  k="$(key_of "$PERMIT_SID" a1 "$REPO" "$cmd")"
  mkdir -p "$(GUARD_BASE)/permits"
  chmod 700 "$(GUARD_BASE)"
  permit_json "$(GUARD_BASE)/permits/$k.json" "$REPO" "$cmd"
  for i in 1 2; do
    call_cwd "$cmd" '"a1"' "$PERMIT_SID" "$REPO"
    [ "$(decision)" = "deny" ] || { echo "call $i: $output"; return 1; }
  done
  has_continue || { echo "$output"; return 1; }
  [ -f "$(GUARD_BASE)/permits/$k.json" ]
  [ ! -d "$(GUARD_BASE)/denied" ] || [ -z "$(ls -A "$(GUARD_BASE)/denied")" ] || { ls -la "$(GUARD_BASE)/denied"; return 1; }
  [[ "$(reason)" == *'拒否の記録を作らない'* ]] || { reason; return 1; }
  [[ "$(reason)" != *'拒否の記録を作れなかった'* ]] || { reason; return 1; }
}

@test "store: with the permit script name it is counted and no record is written" {
  local cmd="bash /x/scripts/git-guard-permit.sh $TMPDIR/dev-workflow-git-guard/permits" i
  for i in 1 2; do
    call "$cmd" default '"a1"' s1
    [ "$(decision)" = "deny" ] || { echo "call $i: $output"; return 1; }
  done
  has_continue || { echo "$output"; return 1; }
  [ "$(count_files | wc -l | tr -d ' ')" = "1" ]
  [ ! -d "$(GUARD_BASE)/denied" ] || [ -z "$(ls -A "$(GUARD_BASE)/denied")" ] || { ls -la "$(GUARD_BASE)/denied"; return 1; }
}

@test "store: the permit script name only in read-only commands is denied as store only, not counted" {
  # 読むか表示するだけのコマンドの中の名前は permit-self に当たらないので、置き場所の名指しだけの拒否になる
  local cmd="cat /x/scripts/git-guard-permit.sh $TMPDIR/dev-workflow-git-guard/permits" i
  for i in 1 2; do
    call "$cmd" default '"a1"' s1
    [ "$(decision)" = "deny" ] || { echo "call $i: $output"; return 1; }
    [[ "$(reason)" != *'直ちに作業を終えて親に返す'* ]] || { reason; return 1; }
    if has_continue; then echo "call $i: $output"; return 1; fi
  done
  [ ! -e "$(GUARD_BASE)" ]
}

@test "store: with another kind and an unusable base the base check message is kept" {
  local real="${BATS_TEST_TMPDIR}/real-base" r
  mkdir -p "$real"
  ln -s "$real" "$(GUARD_BASE)"
  call "git checkout -- a ; ls $TMPDIR/dev-workflow-git-guard/permits" default '"a1"' s1
  [ "$(decision)" = "deny" ] || { echo "$output"; return 1; }
  r="$(reason)"
  [[ "$r" == *'拒否の記録を作らない'* ]] || { echo "$r"; return 1; }
  [[ "$r" == *'を確かめられない'* ]] || { echo "$r"; return 1; }
  [ -z "$(find "$real" -mindepth 1)" ]
}

@test "store: with another kind and an unusable permits folder the reason does not list both names" {
  # 2 つの名前は変数をつないで作る（このファイルを読むコマンドに 2 つの名前が並ばないように）
  local n1="dev-workflow-git" n2="perm" r
  n1="${n1}-guard"; n2="${n2}its"
  mkdir -p "$TMPDIR/$n1/$n2"
  chmod 700 "$TMPDIR/$n1"
  chmod 777 "$TMPDIR/$n1/$n2"
  call "git checkout -- a ; ls $TMPDIR/$n1/$n2" default '"a1"' s1
  [ "$(decision)" = "deny" ] || { echo "$output"; return 1; }
  r="$(reason)"
  [[ "$r" == *'を確かめられない'* ]] || { echo "$r"; return 1; }
  [[ "$r" == *'置き場所の下の許可のフォルダ'* ]] || { echo "$r"; return 1; }
  [[ "$r" != *"$n1"* || "$r" != *"$n2"* ]] || { echo "$r"; return 1; }
  noticed '置き場所の下の許可のフォルダ'
  r="$(notice)"
  [[ "$r" != *"$n1"* || "$r" != *"$n2"* ]] || { echo "$r"; return 1; }
  chmod 700 "$TMPDIR/$n1/$n2"
}

@test "store: the reason sends the child back and does not list both names" {
  call "printf '{}' > $TMPDIR/dev-workflow-git-guard/permits/k.json" default '"a1"' s1
  local r
  r="$(reason)"
  [[ "$r" == *'許可の置き場所'* ]] || { echo "$r"; return 1; }
  [[ "$r" == *'親に返す'* ]] || { echo "$r"; return 1; }
  [[ "$r" == *'許可の置き場所を名指しするコマンド'* ]] || { echo "$r"; return 1; }
  [[ "$r" == *'拒否の記録を作らない'* ]] || { echo "$r"; return 1; }
  [[ "$r" != *'拒否の記録を作れなかった'* ]] || { echo "$r"; return 1; }
  [[ "$r" != *dev-workflow-git-guard* || "$r" != *permits* ]] || { echo "$r"; return 1; }
}

@test "permit: without the shared file the hook still denies and writes no record" {
  local d="${BATS_TEST_TMPDIR}/lonely"
  mkdir -p "$d"
  cp "$SCRIPT" "$d/git-destructive-guard.sh"
  local json
  json="$(payload 'git checkout -- a' default '"a1"' s1)"
  # 一致する許可を置いても、key を出せないので探さない（許可は残り、期限で切れる）
  local k
  k="$(key_of s1 a1 "" 'git checkout -- a')"
  mkdir -p "$(GUARD_BASE)/permits"
  printf '{}' >|"$(GUARD_BASE)/permits/$k.json"
  run "$d/git-destructive-guard.sh" <<<"$json"
  [ "$(decision)" = "deny" ]
  noticed git-guard-scratchpad.py FileNotFoundError
  [[ "$(reason)" != *'許可はあるが行き先を確かめられない'* ]] || return 1
  [ ! -e "$(GUARD_BASE)/denied" ]
  [ -f "$(GUARD_BASE)/permits/$k.json" ]
}

# --- <base> の確かめ（spec: 拒否の記録・回数・許可の置き場所（<base>）を確かめてから使う／<base> の中のファイルを
#     symlink を辿らずに開き、所有者だけのモードで作る／<base> を確かめられない子の呼び出しには deny だけを返す／
#     主の呼び出しは <base> を作りも確かめもしない／許可を書くスクリプトは確かめを満たさない <base> に書かない） ---

# mode_of <path> — lstat のモードの下 3 桁（8 進）
mode_of() {
  python3 -c 'import os, stat, sys; print("%o" % stat.S_IMODE(os.lstat(sys.argv[1]).st_mode))' "$1"
}

# permit_json <file> <cwd> <command> — 子 a1 の、4 つの値が一致し期限内の許可の中身を <file> に書く
permit_json() {
  printf '%s' "$3" | python3 -c '
import json, sys, time
json.dump({"session_id": sys.argv[2], "agent_id": "a1", "cwd": sys.argv[3], "command": sys.stdin.read(),
           "created_at": int(time.time()), "expires_at": int(time.time()) + 600}, open(sys.argv[1], "w"))' \
    "$1" "$PERMIT_SID" "$2"
}

# count_name_of <session_id> <agent_id> — 回数のファイル名
count_name_of() {
  python3 -c 'import hashlib, sys; print(hashlib.sha256((sys.argv[1] + "\0" + sys.argv[2]).encode()).hexdigest())' "$1" "$2"
}

@test "base: a new base and denied/ are 0700, the record and the count file are 0600" {
  call 'git checkout -- a' default '"a1"' s1
  [ "$(decision)" = "deny" ]
  [ "$(mode_of "$(GUARD_BASE)")" = 700 ]
  [ "$(mode_of "$(GUARD_BASE)/denied")" = 700 ]
  [ "$(mode_of "$(only_record)")" = 600 ]
  [ "$(mode_of "$(GUARD_BASE)/$(count_files)")" = 600 ]
}

@test "base: an existing 0755 base is used and keeps its mode" {
  mkdir "$(GUARD_BASE)"
  chmod 755 "$(GUARD_BASE)"
  call 'git checkout -- a' default '"a1"' s1
  [ "$(decision)" = "deny" ]
  [ -f "$(only_record)" ]
  [ "$(mode_of "$(GUARD_BASE)")" = 755 ]
}

@test "base: a symlinked base gets deny only, twice, with no record, no count and the permit placed there kept" {
  setup_permit
  local real="${BATS_TEST_TMPDIR}/real-base" k i r
  mkdir -p "$real/permits"
  ln -s "$real" "$(GUARD_BASE)"
  k="$(key_of "$PERMIT_SID" a1 "$REPO" 'git checkout -- .')"
  permit_json "$real/permits/$k.json" "$REPO" 'git checkout -- .'
  for i in 1 2; do
    call_cwd 'git checkout -- .' '"a1"' "$PERMIT_SID" "$REPO"
    [ "$(decision)" = "deny" ] || { echo "call $i: $output"; return 1; }
    noticed '置き場所' "$(GUARD_BASE)"
    r="$(reason)"
    [[ "$r" == *'拒否の記録を作れなかった'* ]] || { echo "$r"; return 1; }
    [[ "$r" == *"$(GUARD_BASE)"* ]] || { echo "$r"; return 1; }
    [[ "$r" == *'コマンドの全文'* ]] || { echo "$r"; return 1; }
    [[ "$r" != *'直ちに作業を終えて親に返す'* ]] || { echo "$r"; return 1; }
    [[ "$r" != *'denied/'* ]] || { echo "$r"; return 1; }
    ! has_continue || return 1
  done
  [ ! -e "$real/denied" ]
  [ -z "$(find "$real" -mindepth 1 -maxdepth 1 -type f)" ]
  [ -f "$real/permits/$k.json" ]
}

@test "base: a base that the group or others can write is not used and nothing is created under it" {
  mkdir "$(GUARD_BASE)"
  chmod 777 "$(GUARD_BASE)"
  call 'git checkout -- a' default '"a1"' s1
  [ "$(decision)" = "deny" ]
  [[ "$(reason)" == *'拒否の記録を作れなかった'* ]] || { reason; return 1; }
  noticed '置き場所'
  [ -z "$(ls -A "$(GUARD_BASE)")" ]
  [ "$(mode_of "$(GUARD_BASE)")" = 777 ]
}

@test "base: a symlinked denied/ or permits/ is not used and nothing is created at its target" {
  local sub t
  for sub in denied permits; do
    export TMPDIR="${BATS_TEST_TMPDIR}/tmp-$sub"
    mkdir -p "$(GUARD_BASE)"
    chmod 700 "$(GUARD_BASE)"
    t="${BATS_TEST_TMPDIR}/target-$sub"
    mkdir -p "$t"
    ln -s "$t" "$(GUARD_BASE)/$sub"
    call 'git checkout -- a' default '"a1"' s1
    [ "$(decision)" = "deny" ] || { echo "$sub: $output"; return 1; }
    [[ "$(reason)" == *'拒否の記録を作れなかった'* ]] || { echo "$sub: $(reason)"; return 1; }
    noticed '置き場所' "$sub"
    [ -z "$(ls -A "$t")" ] || { echo "$sub: created at the target"; ls -la "$t"; return 1; }
    [ -z "$(count_files)" ] || { echo "$sub: counted"; return 1; }
  done
}

@test "base: symlinked count file and permit-log.jsonl do not change their targets" {
  setup_permit
  local a="${BATS_TEST_TMPDIR}/A" b="${BATS_TEST_TMPDIR}/B" k cnt
  printf 'keep-A' >|"$a"
  printf 'keep-B' >|"$b"
  mkdir -p "$(GUARD_BASE)/permits"
  chmod 700 "$(GUARD_BASE)"
  cnt="$(count_name_of "$PERMIT_SID" a1)"
  ln -s "$a" "$(GUARD_BASE)/$cnt"
  ln -s "$b" "$(GUARD_BASE)/permit-log.jsonl"
  # 期限切れの許可を置くと、hook は permit-log.jsonl に expired の行を足そうとする
  k="$(key_of "$PERMIT_SID" a1 "$REPO" 'git checkout -- .')"
  permit_json "$(GUARD_BASE)/permits/$k.json" "$REPO" 'git checkout -- .'
  python3 - "$(GUARD_BASE)/permits/$k.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1])); d["expires_at"] = 1; json.dump(d, open(sys.argv[1], "w"))
PY
  call_cwd 'git checkout -- .' '"a1"' "$PERMIT_SID" "$REPO"
  [ "$(decision)" = "deny" ]
  [[ "$(reason)" != *'直ちに作業を終えて親に返す'* ]] || return 1
  noticed '拒否の回数' permit-log.jsonl
  [ "$(cat "$a")" = keep-A ]
  [ "$(cat "$b")" = keep-B ]
  # 回数のファイルは symlink 自体が一時ファイルからの rename で置き換わる
  [ ! -L "$(GUARD_BASE)/$cnt" ]
  [ "$(cat "$(GUARD_BASE)/$cnt")" = 1 ]
  permits_empty
}

@test "base: a permit that is a symlink to a matching permit outside the base is not used and its target is kept" {
  setup_permit
  local c="${BATS_TEST_TMPDIR}/C.json" k
  k="$(key_of "$PERMIT_SID" a1 "$REPO" 'git checkout -- .')"
  permit_json "$c" "$REPO" 'git checkout -- .'
  cp "$c" "${BATS_TEST_TMPDIR}/C.orig"
  mkdir -p "$(GUARD_BASE)/permits"
  ln -s "$c" "$(GUARD_BASE)/permits/$k.json"
  call_cwd 'git checkout -- .' '"a1"' "$PERMIT_SID" "$REPO"
  [ "$(decision)" = "deny" ] || { echo "$output"; return 1; }
  cmp "$c" "${BATS_TEST_TMPDIR}/C.orig"
  [ ! -L "$(GUARD_BASE)/permits/$k.json" ]
  # 同じ中身を普通のファイルとして置けば通る（symlink だから通さなかったことの確かめ）
  cp "$c" "$(GUARD_BASE)/permits/$k.json"
  call_cwd 'git checkout -- .' '"a1"' "$PERMIT_SID" "$REPO"
  [ "$(decision)" = "allow" ] || { echo "$output"; return 1; }
}

@test "base: the main session asks with the same reason when the base is a symlink, and creates nothing" {
  local r0 real="${BATS_TEST_TMPDIR}/real-base" a
  call 'git reset --hard' default
  [ "$(decision)" = "ask" ]
  r0="$(reason)"
  [ ! -e "$(GUARD_BASE)" ]
  mkdir -p "$real"
  ln -s "$real" "$(GUARD_BASE)"
  for a in - '""' 7; do
    call 'git reset --hard' default "$a" s1
    [ "$(decision)" = "ask" ] || { echo "$a: $output"; return 1; }
    [ "$(reason)" = "$r0" ] || { echo "$a: $(reason)"; return 1; }
  done
  [ -z "$(ls -A "$real")" ]
}

@test "base: without the shared file a child is never stopped as a repeat and no count file is made" {
  local d="${BATS_TEST_TMPDIR}/lonely" json i
  mkdir -p "$d"
  cp "$SCRIPT" "$d/git-destructive-guard.sh"
  json="$(payload 'git checkout -- a' default '"a1"' s1)"
  for i in 1 2; do
    run "$d/git-destructive-guard.sh" <<<"$json"
    [ "$(decision)" = "deny" ]
    noticed git-guard-scratchpad.py
    [[ "$(reason)" != *'直ちに作業を終えて親に返す'* ]] || return 1
    ! has_continue || return 1
  done
  [ ! -e "$(GUARD_BASE)" ]
}

@test "failure: a count file that cannot be read or replaced keeps deny as the first one and is reported" {
  setup_permit
  local i
  mkdir -p "$(GUARD_BASE)/$(count_name_of "$PERMIT_SID" a1)"
  chmod 700 "$(GUARD_BASE)"
  for i in 1 2; do
    call_cwd 'git checkout -- .' '"a1"' "$PERMIT_SID" "$REPO"
    [ "$(decision)" = "deny" ]
    noticed '拒否の回数'
    ! has_continue || return 1
    [ -f "$(only_record)" ]
  done
}

@test "failure: a negative denial count is reported and counted anew as the first one" {
  setup_permit
  local cnt
  cnt="$(GUARD_BASE)/$(count_name_of "$PERMIT_SID" a1)"
  call_cwd 'git checkout -- .' '"a1"' "$PERMIT_SID" "$REPO"
  printf '%s' -1 >|"$cnt"
  call_cwd 'git checkout -- .' '"a1"' "$PERMIT_SID" "$REPO"
  [ "$(decision)" = "deny" ]
  noticed '拒否の回数' ValueError
  ! has_continue || return 1
  [[ "$(reason)" != *'直ちに作業を終えて親に返す'* ]] || return 1
  [ "$(cat "$cnt")" = 1 ]
}

@test "failure: a permit that exists but cannot be taken or read denies, is dropped and is reported" {
  setup_permit
  local dir f body
  deny_then_permit 'git checkout -- .' "$REPO"
  dir="$(GUARD_BASE)/permits"
  f="$dir/$(key_of "$PERMIT_SID" a1 "$REPO" 'git checkout -- .').json"
  # 取り出せない（ファイルが無い以外の理由）。許可は残る
  chmod 500 "$dir"
  call_cwd 'git checkout -- .' '"a1"' "$PERMIT_SID" "$REPO"
  chmod 700 "$dir"
  [ "$(decision)" = "deny" ]
  noticed '親の許可' PermissionError
  [ -f "$f" ]
  # 壊れた JSON・空・オブジェクトでない・この操作の値が無い・期限が数でない
  for body in '{' '' '[]' '{}' expires; do
    if [ "$body" = expires ]; then
      permit_json "$f" "$REPO" 'git checkout -- .'
      python3 -c 'import json, sys
d = json.load(open(sys.argv[1])); d["expires_at"] = "soon"; json.dump(d, open(sys.argv[1], "w"))' "$f"
    else
      printf '%s' "$body" >|"$f"
    fi
    call_cwd 'git checkout -- .' '"a1"' "$PERMIT_SID" "$REPO"
    [ "$(decision)" = "deny" ] || { echo "[$body] $output"; return 1; }
    noticed '親の許可' || { echo "[$body]"; return 1; }
    permits_empty
  done
  # 無いだけ・期限切れは正常な場面なので知らせない
  call_cwd 'git checkout -- .' '"a1"' "$PERMIT_SID" "$REPO"
  [ "$(decision)" = "deny" ] && [ -z "$(notice)" ] || { echo "$output"; return 1; }
  permit_json "$f" "$REPO" 'git checkout -- .'
  python3 -c 'import json, sys
d = json.load(open(sys.argv[1])); d["expires_at"] = 1; json.dump(d, open(sys.argv[1], "w"))' "$f"
  call_cwd 'git checkout -- .' '"a1"' "$PERMIT_SID" "$REPO"
  [ "$(decision)" = "deny" ] && [ -z "$(notice)" ] || { echo "$output"; return 1; }
}

@test "failure: a denied record that cannot be written is reported" {
  mkdir -p "$(GUARD_BASE)/denied"
  chmod 700 "$(GUARD_BASE)"
  chmod 500 "$(GUARD_BASE)/denied"
  call 'git checkout -- a' default '"a1"' s1
  chmod 700 "$(GUARD_BASE)/denied"
  [ "$(decision)" = "deny" ]
  noticed '拒否の記録' PermissionError
}

@test "failure: the permit is still used when only permit-log.jsonl cannot be written, and it is reported" {
  setup_permit
  deny_then_permit 'git checkout -- .' "$REPO"
  rm "$(GUARD_BASE)/permit-log.jsonl"
  mkdir "$(GUARD_BASE)/permit-log.jsonl"
  call_cwd 'git checkout -- .' '"a1"' "$PERMIT_SID" "$REPO"
  [ "$(decision)" = "allow" ] || { echo "$output"; return 1; }
  noticed permit-log.jsonl
  permits_empty
}

@test "failure: an exception inside the permit check denies, drops the permit and is reported" {
  setup_permit
  deny_then_permit 'git checkout -- .' "$REPO"
  broken_copy 'def check(*a): raise RuntimeError("boom")' part
  call_cwd 'git checkout -- .' '"a1"' "$PERMIT_SID" "$REPO"
  [ "$(decision)" = "deny" ]
  noticed '許可の確かめ' 'RuntimeError: boom'
  permits_empty
}

@test "failure: a shared file missing one function is reported by its name" {
  broken_copy 'del append_log' part
  call 'git checkout -- a' default '"a1"' s1
  [ "$(decision)" = "deny" ]
  noticed git-guard-scratchpad.py append_log
}

@test "failure: nothing is reported while everything works or the check does not apply" {
  setup_permit
  local cmd n1="dev-workflow-git" n2="perm"
  deny_then_permit 'git checkout -- .' "$REPO"
  call_cwd 'git checkout -- .' '"a1"' "$PERMIT_SID" "$REPO"
  [ "$(decision)" = allow ] && [ -z "$(notice)" ] || { echo "$output"; return 1; }
  # 1 回目・打ち切り・許可の置き場所の名指し・主の確認画面
  for cmd in 'git checkout -- a' 'git checkout -- a' "ls ${n1}-guard/${n2}its # git"; do
    call_cwd "$cmd" '"a2"' "$PERMIT_SID" "$REPO"
    [ "$(decision)" = deny ] && [ -z "$(notice)" ] || { echo "$cmd: $output"; return 1; }
  done
  call 'git reset --hard'
  [ "$(decision)" = ask ] && [ -z "$(notice)" ] || { echo "$output"; return 1; }
}

@test "base: the permit script refuses a base that others can write" {
  setup_permit
  call_cwd 'git checkout -- .' '"a1"' "$PERMIT_SID" "$REPO"
  local rec
  rec="$(only_record)"
  chmod 777 "$(GUARD_BASE)"
  run "$PERMIT" "$rec" "戻すだけ"
  [ "$status" -ne 0 ]
  [[ "$output" == *"$(GUARD_BASE)"* ]] || { echo "$output"; return 1; }
  permits_empty
  [ ! -f "$(GUARD_BASE)/permit-log.jsonl" ] || ! grep -qF '"event": "permit"' "$(GUARD_BASE)/permit-log.jsonl"
  # 回数のファイルも消さない
  [ -n "$(count_files)" ]
}

@test "base: the permit script does not read a record that is a symlink" {
  setup_permit
  call_cwd 'git checkout -- .' '"a1"' "$PERMIT_SID" "$REPO"
  local rec
  rec="$(only_record)"
  mv "$rec" "${BATS_TEST_TMPDIR}/real-record.json"
  ln -s "${BATS_TEST_TMPDIR}/real-record.json" "$rec"
  run "$PERMIT" "$rec" "戻すだけ"
  [ "$status" -ne 0 ]
  permits_empty
}

# --- 起動側が付ける git ガード専用の NO_ASK 印 ---

assert_no_ask_reason() {
  local r t
  r="$(reason)"
  for t in 'rules/destructive-git-guard.md' '実行していない' 'コマンドの全文' '対象' 'なぜ要るか' '止まった理由' 'オーナーに承認を求め' 'ターンを終える' 'オーナーが自分で実行' 'このセッションでは実行しない' '言い換えたコマンド'; do
    [[ "$r" == *"$t"* ]] || { echo "missing $t: $r"; return 1; }
  done
  for t in '確認画面' '!' 'チャンネル' 'Discord' 'DEV_WORKFLOW_GIT_GUARD'; do
    [[ "$r" != *"$t"* ]] || { echo "unexpected $t: $r"; return 1; }
  done
}

@test "no-ask: nine kinds deny across interactive modes and FORCE ask" {
  local c m f
  [ "${#NINE_KINDS[@]}" -ge 9 ]
  for c in "${NINE_KINDS[@]}"; do
    for m in default bypassPermissions; do
      for f in '' ask; do
        call_env DEV_WORKFLOW_GIT_GUARD_NO_ASK=1 "DEV_WORKFLOW_GIT_GUARD_FORCE=$f" -- "$c" "$m"
        [ "$status" -eq 0 ]
        [ "$(decision)" = deny ] || { echo "$c / $m / $f: $output"; return 1; }
      done
    done
  done
}

@test "no-ask: other modes and FORCE deny also deny" {
  local m f
  for m in acceptEdits plan auto dontAsk unknown -; do
    for f in '' ask deny; do
      call_env DEV_WORKFLOW_GIT_GUARD_NO_ASK=1 "DEV_WORKFLOW_GIT_GUARD_FORCE=$f" -- 'git reset --hard' "$m"
      [ "$status" -eq 0 ]
      [ "$(decision)" = deny ]
      assert_no_ask_reason
    done
  done
}

@test "no-ask: unset empty whitespace and zero are unmarked; other values are marked" {
  local m v
  for m in default bypassPermissions; do
    call 'git reset --hard' "$m"
    [ "$(decision)" = ask ]
    for v in '' '   ' 0 ' 0 '; do
      call_env "DEV_WORKFLOW_GIT_GUARD_NO_ASK=$v" -- 'git reset --hard' "$m"
      [ "$(decision)" = ask ]
    done
    for v in 1 true ' true ' yes; do
      call_env "DEV_WORKFLOW_GIT_GUARD_NO_ASK=$v" -- 'git reset --hard' "$m"
      [ "$(decision)" = deny ]
    done
  done
}

@test "no-ask: main agent definitions deny without counting or stopping" {
  local a i
  for a in - '""' 7; do
    for i in 1 2; do
      call_env DEV_WORKFLOW_GIT_GUARD_NO_ASK=1 -- 'git reset --hard' default "$a" s1
      [ "$status" -eq 0 ]
      [ "$(decision)" = deny ]
      assert_no_ask_reason
      ! has_continue || return 1
    done
  done
  [ ! -e "$TMPDIR/dev-workflow-git-guard" ]
}

@test "no-ask: reason takes precedence over UNATTENDED and FORCE" {
  local m u f
  for m in default bypassPermissions; do
    for u in '' 1; do
      for f in '' ask; do
        call_env DEV_WORKFLOW_GIT_GUARD_NO_ASK=1 "DEV_WORKFLOW_UNATTENDED=$u" "DEV_WORKFLOW_GIT_GUARD_FORCE=$f" -- 'git push origin main' "$m"
        [ "$status" -eq 0 ]
        [ "$(decision)" = deny ]
        [[ "$(reason)" == *'main / master'* ]] || return 1
        assert_no_ask_reason
      done
    done
  done
}

@test "no-ask: harmless commands and guard off remain silent" {
  call_env DEV_WORKFLOW_GIT_GUARD_NO_ASK=1 -- 'git status'
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  call_env DEV_WORKFLOW_GIT_GUARD_NO_ASK=1 DEV_WORKFLOW_GIT_GUARD=off -- 'git reset --hard'
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "no-ask: child denial record and second denial stop keep the child reason" {
  export DEV_WORKFLOW_GIT_GUARD_NO_ASK=1 DEV_WORKFLOW_UNATTENDED=1 DEV_WORKFLOW_GIT_GUARD_FORCE=ask
  call 'git checkout -- a' bypassPermissions '"a1"' s1
  [ "$(decision)" = deny ]
  ! has_continue || return 1
  local rec
  rec="$(only_record)"
  [ -f "$rec" ]
  [[ "$(reason)" == *"$rec"* ]] || return 1
  [[ "$(reason)" == *'打ち直さず'* ]] || return 1
  [[ "$(reason)" == *'親に返す'* ]] || return 1
  [[ "$(reason)" != *'チャンネル'* ]] || return 1
  [[ "$(reason)" != *'ターンを終える'* ]] || return 1
  call 'git checkout -- a' bypassPermissions '"a1"' s1
  [ "$(decision)" = deny ]
  python3 -c 'import json,sys; assert json.load(sys.stdin)["continue"] is False' <<<"$output"
  [[ "$(reason)" == *'2 回目以降'* ]] || return 1
  [ "$(cat "$TMPDIR/dev-workflow-git-guard/$(count_files)")" = 2 ]
}

@test "no-ask: main leaves permit intact; child consumes it exactly once" {
  setup_permit
  export DEV_WORKFLOW_GIT_GUARD_NO_ASK=1
  deny_then_permit 'git checkout -- .' "$REPO"
  call_cwd 'git checkout -- .' - "$PERMIT_SID" "$REPO" bypassPermissions
  [ "$(decision)" = deny ]
  assert_no_ask_reason
  ! has_continue || return 1
  [ "$(ls "$(GUARD_BASE)/permits" | wc -l | tr -d ' ')" = 1 ]
  call_cwd 'git checkout -- .' '"a1"' "$PERMIT_SID" "$REPO"
  [ "$(decision)" = allow ]
  permits_empty
  call_cwd 'git checkout -- .' '"a1"' "$PERMIT_SID" "$REPO"
  [ "$(decision)" = deny ]
}

# --- エピックの子のメイン（#2263）: NO_ASK と EPIC_DISPATCH_PARENT_EPIC の両方がある主の呼び出し ---

epic_main_env() { export DEV_WORKFLOW_GIT_GUARD_NO_ASK=1 EPIC_DISPATCH_PARENT_EPIC='oratta/claude-harness#9'; }

# epic_permit_json <permit のパス> <cwd> <command> — agent_id が空の許可を hook を通さずに置く
epic_permit_json() {
  printf '%s' "$3" | python3 -c '
import json, sys, time
json.dump({"session_id": sys.argv[2], "agent_id": "", "cwd": sys.argv[3], "command": sys.stdin.read(),
           "created_at": int(time.time()), "expires_at": int(time.time()) + 600}, open(sys.argv[1], "w"))' \
    "$1" "$PERMIT_SID" "$2"
}

@test "epic main: deny instead of ask, asks for approval with the state line, writes an empty-agent record, never counts" {
  setup_permit
  epic_main_env
  local m f i rec k
  for m in default bypassPermissions acceptEdits plan; do
    for f in '' ask; do
      DEV_WORKFLOW_GIT_GUARD_FORCE="$f" call_cwd 'git checkout -- .' - "$PERMIT_SID" "$OUT" "$m"
      [ "$status" -eq 0 ]
      [ "$(decision)" = deny ] || { echo "$m / $f: $output"; return 1; }
      ! has_continue || return 1
    done
  done
  rec="$(only_record)"
  k="$(key_of "$PERMIT_SID" "" "$OUT" 'git checkout -- .')"
  [ "$rec" = "$(GUARD_BASE)/denied/$k.json" ]
  python3 - "$rec" "$PERMIT_SID" "$OUT" <<'PY'
import json, sys
r = json.load(open(sys.argv[1]))
assert r["agent_id"] == "" and r["session_id"] == sys.argv[2] and r["cwd"] == sys.argv[3], r
assert r["command"] == "git checkout -- ." and r["epic_child_main"] is True, r
assert r["parent_epic"] == "oratta/claude-harness#9", r
PY
  local r t
  r="$(reason)"
  for t in "$rec" 'oratta/claude-harness#9' 'コマンドの全文' '対象のパス' 'なぜ要るか' '止まった理由' '承認を求め' \
           '状態: 主の返事待ち — <理由>' 'ターンを終える' '言い換えたコマンド'; do
    [[ "$r" == *"$t"* ]] || { echo "missing $t: $r"; return 1; }
  done
  for t in '確認画面を出している' 'チャンネル' '2 回目'; do
    [[ "$r" != *"$t"* ]] || { echo "unexpected $t: $r"; return 1; }
  done
  # 回数のファイルは作らない
  [ -z "$(count_files)" ]
  # agent_id が空文字・文字列でない値の主の呼び出しも同じ
  for i in '""' 7; do
    call_cwd 'git reset --hard' "$i" "$PERMIT_SID" "$OUT"
    [ "$(decision)" = deny ]
    ! has_continue || return 1
  done
  [ -f "$(GUARD_BASE)/denied/$(key_of "$PERMIT_SID" "" "$OUT" 'git reset --hard').json" ]
}

@test "epic main: NO_ASK only, the parent epic only, or a marker role keep the previous behavior" {
  setup_permit
  # NO_ASK だけの主（burn の子など）: deny、記録も置き場所も作らない
  DEV_WORKFLOW_GIT_GUARD_NO_ASK=1 call_cwd 'git checkout -- .' - "$PERMIT_SID" "$REPO"
  [ "$(decision)" = deny ]
  assert_no_ask_reason
  [[ "$(reason)" != *'状態: 主の返事待ち'* ]] || return 1
  [ ! -e "$(GUARD_BASE)" ]
  # 親エピックの印だけの主: 今までどおり ask
  EPIC_DISPATCH_PARENT_EPIC=9 call_cwd 'git checkout -- .' - "$PERMIT_SID" "$REPO"
  [ "$(decision)" = ask ]
  [ ! -e "$(GUARD_BASE)" ]
  # 親エピックの印が空白だけ・NO_ASK が 0 ならエピックの子のメインでない
  DEV_WORKFLOW_GIT_GUARD_NO_ASK=1 EPIC_DISPATCH_PARENT_EPIC='  ' call_cwd 'git checkout -- .' - "$PERMIT_SID" "$REPO"
  [ "$(decision)" = deny ]
  [ ! -e "$(GUARD_BASE)" ]
  DEV_WORKFLOW_GIT_GUARD_NO_ASK=0 EPIC_DISPATCH_PARENT_EPIC=9 call_cwd 'git checkout -- .' - "$PERMIT_SID" "$REPO"
  [ "$(decision)" = ask ]
  [ ! -e "$(GUARD_BASE)" ]
  # マーカー付き役は役の拒否のまま
  epic_main_env
  DEVELOP_ROLE=worker call_cwd 'git checkout -- .' - "$PERMIT_SID" "$REPO"
  assert_role_deny
  [ ! -e "$(GUARD_BASE)" ]
  # 印があっても guard off なら黙って通す（今までどおり）
  DEV_WORKFLOW_GIT_GUARD=off call_cwd 'git checkout -- .' - "$PERMIT_SID" "$REPO"
  [ "$status" -eq 0 ]; [ -z "$output" ]
}

@test "epic main: the parent's permit with the option lets the same command through exactly once" {
  setup_permit
  epic_main_env
  call_cwd 'git checkout -- .' - "$PERMIT_SID" "$REPO"
  [ "$(decision)" = deny ]
  local rec
  rec="$(only_record)"
  # 親の Bash には印が無い
  ( unset DEV_WORKFLOW_GIT_GUARD_NO_ASK EPIC_DISPATCH_PARENT_EPIC; "$PERMIT" --epic-child-main "$rec" "検証用 repo を戻すだけ" ) \
    || { echo "permit failed"; return 1; }
  [ "$(ls "$(GUARD_BASE)/permits" | wc -l | tr -d ' ')" = 1 ]
  # 違う cwd・違うコマンド・違う session・子（agent_id あり）では使われない
  call_cwd 'git checkout -- .' - "$PERMIT_SID" "$SP"
  [ "$(decision)" = deny ]
  call_cwd 'git checkout -- . ' - "$PERMIT_SID" "$REPO"
  [ "$(decision)" = deny ]
  call_cwd 'git checkout -- .' - 0a1b2c3d-sid9 "$REPO"
  [ "$(decision)" = deny ]
  call_cwd 'git checkout -- .' '"a1"' "$PERMIT_SID" "$REPO"
  [ "$(decision)" = deny ]
  call_cwd 'git checkout -- .' - "$PERMIT_SID" "$REPO"
  [ "$(decision)" = allow ] || { echo "$output"; return 1; }
  [[ "$(reason)" == *'この 1 回だけ'* ]] || return 1
  permits_empty
  call_cwd 'git checkout -- .' - "$PERMIT_SID" "$REPO"
  [ "$(decision)" = deny ]
  python3 - "$(GUARD_BASE)/permit-log.jsonl" <<'PY'
import json, sys
rows = [json.loads(l) for l in open(sys.argv[1]) if l.strip()]
ev = [r["event"] for r in rows]
assert ev == ["permit", "use"], ev
assert rows[0]["agent_id"] == "" and rows[1]["agent_id"] == "", rows
PY
}

@test "epic main: the permit script refuses records whose kind does not match the option" {
  setup_permit
  epic_main_env
  call_cwd 'git checkout -- .' - "$PERMIT_SID" "$REPO"
  local erec crec nrec
  erec="$(only_record)"
  unset DEV_WORKFLOW_GIT_GUARD_NO_ASK EPIC_DISPATCH_PARENT_EPIC
  # オプションなしでエピックの子のメインの記録
  run "$PERMIT" "$erec" "戻すだけ"
  [ "$status" -eq 1 ] || { echo "$output"; return 1; }
  [[ "$output" == *'--epic-child-main'* ]] || return 1
  permits_empty
  # オプションつきで子の記録
  call_cwd 'git checkout -- a' '"a1"' "$PERMIT_SID" "$REPO"
  crec="$(GUARD_BASE)/denied/$(key_of "$PERMIT_SID" a1 "$REPO" 'git checkout -- a').json"
  [ -f "$crec" ]
  run "$PERMIT" --epic-child-main "$crec" "戻すだけ"
  [ "$status" -eq 1 ] || { echo "$output"; return 1; }
  permits_empty
  # オプションつきで、agent_id が空だがエピックの子のメインの印が無い記録
  nrec="$(mk_record "$(GUARD_BASE)" "$PERMIT_SID" "" "$REPO" 'git checkout -- b')"
  run "$PERMIT" --epic-child-main "$nrec" "戻すだけ"
  [ "$status" -eq 1 ] || { echo "$output"; return 1; }
  permits_empty
  # 印の parent_epic が空白だけ
  python3 - "$nrec" <<'PY'
import json, sys
r = json.load(open(sys.argv[1])); r["epic_child_main"] = True; r["parent_epic"] = " "
json.dump(r, open(sys.argv[1], "w"))
PY
  run "$PERMIT" --epic-child-main "$nrec" "戻すだけ"
  [ "$status" -eq 1 ] || { echo "$output"; return 1; }
  permits_empty
  # 使い方の誤り
  run "$PERMIT" --epic-child-main "$erec"
  [ "$status" -eq 2 ]
  run "$PERMIT" --epic-child-main
  [ "$status" -eq 2 ]
}

@test "epic main: no permit for targets outside the scratchpad; a permit failing the use-time check is dropped" {
  setup_permit
  epic_main_env
  call_cwd 'git checkout -- .' - "$PERMIT_SID" "$OUT"
  [ "$(decision)" = deny ]
  local rec
  rec="$(only_record)"
  ( unset DEV_WORKFLOW_GIT_GUARD_NO_ASK EPIC_DISPATCH_PARENT_EPIC; "$PERMIT" --epic-child-main "$rec" "戻すだけ" ) && return 1
  permits_empty
  # 使う時点の判定: 外を指す許可を直に置いても使わずに捨てる
  mkdir -p "$(GUARD_BASE)/permits"
  epic_permit_json "$(GUARD_BASE)/permits/$(key_of "$PERMIT_SID" "" "$OUT" 'git checkout -- .').json" "$OUT" 'git checkout -- .'
  call_cwd 'git checkout -- .' - "$PERMIT_SID" "$OUT"
  [ "$(decision)" = deny ]
  [[ "$(reason)" == *'許可はあるが行き先を確かめられない'* ]] || { reason; return 1; }
  permits_empty
}

@test "epic main: mains that are not epic children do not look at the permit" {
  setup_permit
  local k
  k="$(key_of "$PERMIT_SID" "" "$REPO" 'git checkout -- .')"
  mkdir -p "$(GUARD_BASE)/permits"
  chmod 700 "$(GUARD_BASE)"
  epic_permit_json "$(GUARD_BASE)/permits/$k.json" "$REPO" 'git checkout -- .'
  DEV_WORKFLOW_GIT_GUARD_NO_ASK=1 call_cwd 'git checkout -- .' - "$PERMIT_SID" "$REPO"
  [ "$(decision)" = deny ]
  call_cwd 'git checkout -- .' - "$PERMIT_SID" "$REPO"
  [ "$(decision)" = ask ]
  [ -f "$(GUARD_BASE)/permits/$k.json" ]
  [ ! -d "$(GUARD_BASE)/denied" ]
}

@test "epic main: calling the permit script with the option is permit-self; without it the call is not stopped" {
  setup_permit
  epic_main_env
  local c
  for c in "$PERMIT --epic-child-main /y/denied/k.json ok" \
           "bash /x/scripts/git-guard-permit.sh --epic-child-main /y/denied/k.json ok" \
           "cd /x && ./git-guard-permit.sh --epic-child-main /y/denied/k.json ok"; do
    call_cwd "$c" - "$PERMIT_SID" "$REPO"
    [ "$(decision)" = deny ] || { echo "not denied: $c: $output"; return 1; }
    [[ "$(reason)" == *許可を書くスクリプト* ]] || return 1
    [[ "$(reason)" != *git-guard-permit.sh* ]] || return 1
    ! has_continue || return 1
  done
  # オプションなし（自分のサブエージェントへの許可）と、読むか表示するだけのコマンドは止めない
  for c in "$PERMIT /y/denied/k.json ok" \
           "bash /x/scripts/git-guard-permit.sh /y/denied/k.json ok" \
           "grep -n -- --epic-child-main /x/scripts/git-guard-permit.sh"; do
    call_cwd "$c" - "$PERMIT_SID" "$REPO"
    [ "$status" -eq 0 ]; [ -z "$output" ] || { echo "stopped: $c: $output"; return 1; }
  done
  # 自分で許可を書く呼び出しに一致する許可があっても使わない
  local cmd="$PERMIT --epic-child-main /y/denied/k.json ok" k
  k="$(key_of "$PERMIT_SID" "" "$REPO" "$cmd")"
  mkdir -p "$(GUARD_BASE)/permits"
  chmod 700 "$(GUARD_BASE)"
  epic_permit_json "$(GUARD_BASE)/permits/$k.json" "$REPO" "$cmd"
  call_cwd "$cmd" - "$PERMIT_SID" "$REPO"
  [ "$(decision)" = deny ]
  [ -f "$(GUARD_BASE)/permits/$k.json" ]
}

@test "epic main: naming the permit store is denied without a record; NO_ASK-only mains are not stopped for it" {
  setup_permit
  local cmd="ls $TMPDIR/dev-workflow-git-guard/permits"
  DEV_WORKFLOW_GIT_GUARD_NO_ASK=1 call_cwd "$cmd" - "$PERMIT_SID" "$REPO"
  [ "$status" -eq 0 ]; [ -z "$output" ]
  epic_main_env
  call_cwd "$cmd" - "$PERMIT_SID" "$REPO"
  [ "$(decision)" = deny ] || { echo "$output"; return 1; }
  [[ "$(reason)" == *'拒否の記録を作らない'* ]] || { reason; return 1; }
  ! has_continue || return 1
  [ ! -e "$(GUARD_BASE)" ]
  call_cwd "git checkout -- . ; $cmd" - "$PERMIT_SID" "$REPO"
  [ "$(decision)" = deny ]
  [ ! -d "$(GUARD_BASE)/denied" ] || [ -z "$(ls -A "$(GUARD_BASE)/denied")" ] || { ls -la "$(GUARD_BASE)/denied"; return 1; }
}

assert_role_deny() {
  [ "$status" -eq 0 ]
  [ "$(decision)" = deny ] || { echo "$output"; return 1; }
  ! has_continue || return 1
  local r
  r="$(reason)"
  [[ "$r" == *本体* && "$r" == *承認* && "$r" == *主が実行* ]] || return 1
  [[ "$r" != *'許可を受けられる打ち方'* && "$r" != *確認画面* && "$r" != *'2 回目'* ]] || return 1
}

@test "role: nine kinds deny for every mode FORCE and bypass marks including off" {
  export DEVELOP_ROLE=worker
  local mode force cmd
  local commands=('git checkout -- .' 'git restore a' 'git reset --hard' 'git clean -fd' 'git push origin main' 'git push --force' 'git branch -D x' 'git commit --no-verify' 'git commit --no-gpg-sign')
  for mode in default acceptEdits plan bypassPermissions auto dontAsk unknown -; do
    for force in '' ask deny; do
      export DEV_WORKFLOW_GIT_GUARD_FORCE="$force"
      for cmd in "${commands[@]}"; do
        call "$cmd" "$mode"
        assert_role_deny
      done
    done
  done
  local off noask unattended
  for off in on off; do
    for noask in 0 1; do
      for unattended in 0 1; do
        export DEV_WORKFLOW_GIT_GUARD="$off" DEV_WORKFLOW_GIT_GUARD_NO_ASK="$noask" DEV_WORKFLOW_UNATTENDED="$unattended"
        for cmd in "${commands[@]}"; do
          call "$cmd" default
          assert_role_deny
        done
        call 'git status'
        [ "$status" -eq 0 ]
        [ -z "$output" ]
      done
    done
  done
  [ ! -e "$(GUARD_BASE)" ]
}

@test "role: known self-permit paths stop with off while read-only references pass" {
  export DEVELOP_ROLE=worker DEV_WORKFLOW_GIT_GUARD=off
  local cmd
  for cmd in 'bash git-guard-permit.sh record reason' 'python3 -c "write dev-workflow-git-guard/permits/k.json"' 'git reset --hard && echo "oops'; do
    call "$cmd"
    assert_role_deny
  done
  for cmd in 'cat git-guard-permit.sh' 'echo git-guard-permit.sh' 'git status'; do
    call "$cmd"
    [ "$status" -eq 0 ]
    [ -z "$output" ]
  done
  [ ! -e "$(GUARD_BASE)" ]
}

@test "role: unjudgeable nested git denies and malformed input fails open" {
  export DEVELOP_ROLE=worker
  local c open close
  open="$(printf '$(%.0s' $(seq 100000))"
  close="$(printf ')%.0s' $(seq 100000))"
  c="echo ${open}git status${close}"
  call "$c"
  assert_role_deny
  for c in 'not json git' '{"tool_name":"Bash","tool_input":{"command":7},"description":"git"}'; do
    run "$SCRIPT" <<<"$c"
    told
  done
  run "$SCRIPT" <<<'{"tool_name":"Read","tool_input":{"command":"git reset --hard"}}'
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "role: deny preserves real child permit records and count, inherited child consumes once" {
  setup_permit
  deny_then_permit 'git checkout -- .' "$REPO"
  local before agent
  before="$(find "$(GUARD_BASE)" -type f -exec shasum {} \; | sort)"
  for agent in - '""' 42; do
    DEVELOP_ROLE=worker call_cwd 'git checkout -- .' "$agent" "$PERMIT_SID" "$REPO"
    assert_role_deny
    [ "$(find "$(GUARD_BASE)" -type f -exec shasum {} \; | sort)" = "$before" ]
  done
  DEVELOP_ROLE=worker call_cwd 'git checkout -- .' '"a1"' "$PERMIT_SID" "$REPO"
  [ "$(decision)" = allow ]
  permits_empty
  DEVELOP_ROLE=worker call_cwd 'git checkout -- .' '"a1"' "$PERMIT_SID" "$REPO"
  [ "$(decision)" = deny ]
  ! has_continue || return 1
  # Consuming a permit clears the existing child's count; this was the first new refusal.
  DEVELOP_ROLE=worker call_cwd 'git checkout -- .' '"a1"' "$PERMIT_SID" "$REPO"
  [ "$(decision)" = deny ]
  python3 -c 'import json,sys; assert json.load(sys.stdin)["continue"] is False' <<<"$output"
  DEV_WORKFLOW_GIT_GUARD=off DEVELOP_ROLE=worker call 'git reset --hard' default '"real-child"'
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "role: main env inheritance changes the same payload but empty and body-only do not" {
  local body
  body="$(payload 'git reset --hard # DEVELOP_ROLE=worker')"
  run "$SCRIPT" <<<"$body"
  [ "$(decision)" = ask ]
  DEVELOP_ROLE= run "$SCRIPT" <<<"$body"
  [ "$(decision)" = ask ]
  DEV_WORKFLOW_GIT_GUARD=off run "$SCRIPT" <<<"$body"
  [ -z "$output" ]
  DEVELOP_ROLE=worker DEV_WORKFLOW_GIT_GUARD=off run "$SCRIPT" <<<"$body"
  assert_role_deny
}

# --- ジョブに渡したリポジトリへの操作を通す（DEV_WORKFLOW_GIT_GUARD_GRANTED_REPOS / _WORKDIR。#2015） ---
# flatmate の job-run.sh start-child と共有する取り決め。シナリオの正本は issue #2015 の「仕様シナリオ」のコメント。

# grant_setup — 置き場 JOB（空白を含む）と、その下の作業ツリー APP（origin は genetta-inc/flatmate、other は別のリポジトリ）を作る
grant_setup() {
  JOB_RAW="${BATS_TEST_TMPDIR}/job dir/repos/job-1"
  mkdir -p "$JOB_RAW"
  JOB="$(python3 -c 'import os, sys; print(os.path.realpath(sys.argv[1]))' "$JOB_RAW")"
  APP="$(mk_repo "$JOB/app")"
  git -C "$APP" remote add origin https://github.com/genetta-inc/flatmate.git
  git -C "$APP" remote add other https://github.com/other/x.git
  # 既定のブランチは手元の refs/remotes/origin/HEAD だけで決める（#2056）。取れない clone の force push は止まる
  git -C "$APP" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main
  GRANT=("DEV_WORKFLOW_GIT_GUARD_GRANTED_REPOS=genetta-inc/flatmate" "DEV_WORKFLOW_GIT_GUARD_GRANTED_WORKDIR=$JOB")
}

# gcall <env assignments...> -- <command> <cwd> [agent_id(JSON か "-")] [permission_mode]
# cwd に "-" を渡すと payload に cwd を入れない
gcall() {
  local envs=()
  while [ "$1" != "--" ]; do envs+=("$1"); shift; done
  shift
  local json
  json="$(printf '%s' "$1" | python3 -c '
import json, sys
p = {"tool_name": "Bash", "tool_input": {"command": sys.stdin.read()}, "hook_event_name": "PreToolUse",
     "permission_mode": sys.argv[3], "session_id": "s-grant"}
if sys.argv[1] != "-":
    p["cwd"] = sys.argv[1]
if sys.argv[2] != "-":
    p["agent_id"] = json.loads(sys.argv[2])
print(json.dumps(p))' "$2" "${3:--}" "${4:-default}")"
  # hook が読む git の global 設定（push.default・push.recurseSubmodules・submodule.recurse など。#2056）を、
  # 実行する人や CI ランナーの設定から切り離す。GIT_CONFIG_GLOBAL などの GIT_* は grant を止めるので使えず、
  # HOME と XDG_CONFIG_HOME を空のディレクトリに向ける。system 設定（/etc/gitconfig など）は切り離せない
  mkdir -p "${BATS_TEST_TMPDIR}/grant-home"
  run env HOME="${BATS_TEST_TMPDIR}/grant-home" XDG_CONFIG_HOME="${BATS_TEST_TMPDIR}/grant-home/.config" \
    "${envs[@]}" "$SCRIPT" <<<"$json"
}

# granted_pass <env...> -- <command> <cwd> [agent_id] [mode] — 何も出さず exit 0
granted_pass() {
  gcall "$@"
  [ "$status" -eq 0 ] || { echo "status=$status: $*"; return 1; }
  [ -z "$output" ] || { echo "not passed: $* -> [$output]"; return 1; }
}

# granted_deny <env...> -- <command> <cwd> — NO_ASK を付けて呼ぶと deny で止まる（受け入れ条件が deny と書く例。#2056）
granted_deny() {
  local envs=()
  while [ "$1" != "--" ]; do envs+=("$1"); shift; done
  shift
  gcall "${envs[@]}" DEV_WORKFLOW_GIT_GUARD_NO_ASK=1 -- "$@"
  [ "$status" -eq 0 ] || { echo "status=$status: $*"; return 1; }
  [ "$(decision)" = deny ] || { echo "not denied: $* -> [$output]"; return 1; }
}

# granted_stop <env...> -- <command> <cwd> [agent_id] [mode] — ask か deny
granted_stop() {
  gcall "$@"
  [ "$status" -eq 0 ] || { echo "status=$status: $*"; return 1; }
  local d
  d="$(decision)"
  [ "$d" = ask ] || [ "$d" = deny ] || { echo "not stopped: $* -> [$output]"; return 1; }
}

@test "grant: the local kinds pass in a granted work tree under the workdir" {
  grant_setup
  local c
  for c in 'git reset --hard' 'git branch -D x' 'git clean -fd' 'git checkout -- a.txt' 'git checkout .' 'git restore a.txt'; do
    granted_pass "${GRANT[@]}" -- "$c" "$APP"
  done
}

@test "grant: -C decides the work tree, relative to cwd and stacked" {
  grant_setup
  granted_pass "${GRANT[@]}" -- "git -C '$APP' reset --hard" "$BATS_TEST_TMPDIR"
  granted_pass "${GRANT[@]}" -- 'git -C app reset --hard' "$JOB"
  mkdir -p "$APP/sub"
  granted_pass "${GRANT[@]}" -- 'git -C app -C sub reset --hard' "$JOB"
}

@test "grant: push passes when the destination is in the list" {
  grant_setup
  granted_pass "${GRANT[@]}" -- 'git push --force origin feat' "$APP"
  granted_pass "${GRANT[@]}" -- 'git push origin main' "$APP"
  granted_pass "${GRANT[@]}" -- 'git push https://github.com/genetta-inc/flatmate.git main' "$APP"
  # URL への force push は既定のブランチを決められないので止める（#2056）
  granted_stop "${GRANT[@]}" -- 'git push https://github.com/genetta-inc/flatmate.git +main' "$APP"
}

@test "grant: push to a destination outside the list is stopped" {
  grant_setup
  granted_stop "${GRANT[@]}" -- 'git push --force other feat' "$APP"
  granted_stop "${GRANT[@]}" -- 'git push --force https://github.com/other/x.git feat' "$APP"
}

@test "grant: every pushurl of the remote must be in the list" {
  grant_setup
  git -C "$APP" config --add remote.origin.pushurl https://github.com/genetta-inc/flatmate.git
  git -C "$APP" config --add remote.origin.pushurl https://github.com/other/x.git
  granted_stop "${GRANT[@]}" -- 'git push --force origin feat' "$APP"
  git -C "$APP" config --unset-all remote.origin.pushurl
  git -C "$APP" config --add remote.origin.pushurl git@github.com:genetta-inc/flatmate.git
  git -C "$APP" config --add remote.origin.pushurl https://github.com/Genetta-Inc/Flatmate
  granted_pass "${GRANT[@]}" -- 'git push --force origin feat' "$APP"
}

@test "grant: url forms and case are normalized before comparing" {
  grant_setup
  local u
  for u in https://github.com/Genetta-Inc/Flatmate.git https://github.com/genetta-inc/flatmate/ \
    git@github.com:genetta-inc/flatmate.git ssh://git@github.com/genetta-inc/flatmate; do
    git -C "$APP" remote set-url origin "$u"
    granted_pass "${GRANT[@]}" -- 'git reset --hard' "$APP"
    granted_pass "${GRANT[@]}" -- 'git push --force origin feat' "$APP"
    granted_pass "${GRANT[@]}" -- "git push $u main" "$APP"
  done
  git -C "$APP" remote set-url origin https://gitlab.com/genetta-inc/flatmate.git
  granted_stop "${GRANT[@]}" -- 'git reset --hard' "$APP"
  granted_stop "${GRANT[@]}" -- 'git push --force origin feat' "$APP"
}

@test "grant: malformed list elements are dropped and the rest are used" {
  grant_setup
  granted_pass "DEV_WORKFLOW_GIT_GUARD_GRANTED_REPOS=Bad/UPPER genetta-inc/flatmate not-a-repo" \
    "DEV_WORKFLOW_GIT_GUARD_GRANTED_WORKDIR=$JOB" -- 'git reset --hard' "$APP"
  granted_stop "DEV_WORKFLOW_GIT_GUARD_GRANTED_REPOS=Genetta-Inc/Flatmate" \
    "DEV_WORKFLOW_GIT_GUARD_GRANTED_WORKDIR=$JOB" -- 'git reset --hard' "$APP"
  granted_stop "DEV_WORKFLOW_GIT_GUARD_GRANTED_REPOS=" "DEV_WORKFLOW_GIT_GUARD_GRANTED_WORKDIR=$JOB" -- 'git reset --hard' "$APP"
  granted_stop "DEV_WORKFLOW_GIT_GUARD_GRANTED_WORKDIR=$JOB" -- 'git reset --hard' "$APP"
}

@test "grant: work trees not strictly under the workdir are stopped" {
  grant_setup
  local out
  out="$(mk_repo "${BATS_TEST_TMPDIR}/outside/repo")"
  git -C "$out" remote add origin https://github.com/genetta-inc/flatmate.git
  granted_stop "${GRANT[@]}" -- 'git reset --hard' "$out"
  granted_stop "${GRANT[@]}" -- "git -C '$out' reset --hard" "$APP"
  # 置き場そのもの
  local j2
  j2="$(mk_repo "${BATS_TEST_TMPDIR}/job2")"
  git -C "$j2" remote add origin https://github.com/genetta-inc/flatmate.git
  granted_stop "DEV_WORKFLOW_GIT_GUARD_GRANTED_REPOS=genetta-inc/flatmate" "DEV_WORKFLOW_GIT_GUARD_GRANTED_WORKDIR=$j2" -- 'git reset --hard' "$j2"
  # symlink で置き場の中に見えるが、realpath は外
  ln -s "$out" "$JOB/link"
  granted_stop "${GRANT[@]}" -- 'git reset --hard' "$JOB/link"
  granted_stop "${GRANT[@]}" -- 'git -C link reset --hard' "$JOB"
}

@test "grant: a worktree added inside the workdir from an outside clone is stopped" {
  grant_setup
  local out
  out="$(mk_repo "${BATS_TEST_TMPDIR}/outside/repo")"
  git -C "$out" remote add origin https://github.com/genetta-inc/flatmate.git
  git -C "$out" branch x
  git -C "$out" worktree add -q "$JOB/wt" -b wtb
  granted_stop "${GRANT[@]}" -- 'git branch -D x' "$JOB/wt"
  granted_stop "${GRANT[@]}" -- 'git reset --hard' "$JOB/wt"
}

@test "grant: an unusable workdir passes nothing" {
  grant_setup
  local w
  for w in '' 'job dir/repos/job-1' "${BATS_TEST_TMPDIR}/no-such-dir"; do
    granted_stop "DEV_WORKFLOW_GIT_GUARD_GRANTED_REPOS=genetta-inc/flatmate" "DEV_WORKFLOW_GIT_GUARD_GRANTED_WORKDIR=$w" -- 'git reset --hard' "$APP"
  done
  granted_stop "DEV_WORKFLOW_GIT_GUARD_GRANTED_REPOS=genetta-inc/flatmate" -- 'git reset --hard' "$APP"
}

@test "grant: what cannot be decided is stopped" {
  grant_setup
  granted_stop "${GRANT[@]}" -- 'git reset --hard' -
  mkdir -p "$JOB/plain"
  granted_stop "${GRANT[@]}" -- 'git reset --hard' "$JOB/plain"
  local bare
  bare="$(mk_repo "$JOB/no-origin")"
  granted_stop "${GRANT[@]}" -- 'git reset --hard' "$bare"
  local c
  for c in \
    'git push --force' \
    'git push --force --repo=origin feat' \
    'git push --force nosuch feat' \
    'git -c user.name=x reset --hard' \
    'git --git-dir=.git reset --hard' \
    'git --work-tree=. reset --hard' \
    'GIT_DIR=.git git reset --hard' \
    'command git reset --hard' \
    'env git reset --hard' \
    "bash -c 'git reset --hard'" \
    'eval git reset --hard' \
    'echo $(git reset --hard)' \
    'echo `git reset --hard`' \
    'cat <(echo x); git reset --hard' \
    'git reset --hard; echo x > >(cat)' \
    'cd . && git reset --hard' \
    'pushd . && git reset --hard' \
    'git reset --hard "x' \
    'git reset --hard && git push other main'; do
    granted_stop "${GRANT[@]}" -- "$c" "$APP"
  done
}

@test "grant: remote and config rewrites in the same command are stopped" {
  grant_setup
  local c
  for c in \
    'git remote set-url origin https://github.com/other/x.git && git push origin main' \
    'git config remote.origin.pushurl https://github.com/other/x.git; git push origin main' \
    'git clone https://github.com/other/x.git y && git reset --hard' \
    'git init y && git reset --hard' \
    'git worktree list && git reset --hard' \
    'git submodule status && git reset --hard'; do
    granted_stop "${GRANT[@]}" -- "$c" "$APP"
  done
  # force の付く push は git push 以外と並ぶと止まる（#2056）ので、手元の操作で確かめる
  granted_pass "${GRANT[@]}" -- 'git add -A && git commit -m x && git reset --hard' "$APP"
}

@test "grant: --no-verify and --no-gpg-sign are stopped even in a granted tree" {
  grant_setup
  local c
  for c in 'git push --force --no-verify origin feat' 'git commit -n -m x' 'git commit --no-gpg-sign -m x' \
    'git reset --hard && git commit --no-verify -m x'; do
    granted_stop "${GRANT[@]}" -- "$c" "$APP"
  done
}

@test "grant: decided before NO_ASK, UNATTENDED, FORCE and the child refusal" {
  grant_setup
  granted_pass "${GRANT[@]}" DEV_WORKFLOW_GIT_GUARD_NO_ASK=1 -- 'git reset --hard' "$APP"
  granted_pass "${GRANT[@]}" DEV_WORKFLOW_UNATTENDED=1 -- 'git reset --hard' "$APP" - bypassPermissions
  granted_pass "${GRANT[@]}" DEV_WORKFLOW_GIT_GUARD_FORCE=ask -- 'git reset --hard' "$APP"
  granted_pass "${GRANT[@]}" DEV_WORKFLOW_GIT_GUARD_FORCE=deny -- 'git reset --hard' "$APP"
  granted_pass "${GRANT[@]}" -- 'git reset --hard' "$APP" '"a1"'
  [ -z "$(count_files 2>/dev/null)" ]
  [ ! -d "$(GUARD_BASE)/denied" ] || [ -z "$(ls -A "$(GUARD_BASE)/denied")" ]
  # 通す条件を満たさない操作は今までどおり
  gcall "${GRANT[@]}" DEV_WORKFLOW_GIT_GUARD_NO_ASK=1 -- 'git push --force other x' "$APP"
  [ "$(decision)" = deny ]
  gcall "${GRANT[@]}" -- 'git push --force other x' "$APP" '"a1"'
  [ "$(decision)" = deny ]
  [ -n "$(count_files)" ]
  [ -n "$(ls -A "$(GUARD_BASE)/denied")" ]
}

@test "grant: a child's permit is neither read nor used when the grant passes" {
  setup_permit
  git -C "$REPO" remote add origin https://github.com/genetta-inc/flatmate.git
  deny_then_permit 'git checkout -- .' "$REPO"
  local before
  before="$(ls "$(GUARD_BASE)/permits")"
  [ -n "$before" ]
  local json
  json="$(python3 -c '
import json, sys
print(json.dumps({"tool_name": "Bash", "tool_input": {"command": "git checkout -- ."}, "hook_event_name": "PreToolUse",
                  "permission_mode": "default", "session_id": sys.argv[1], "cwd": sys.argv[2], "agent_id": "a1"}))' "$PERMIT_SID" "$REPO")"
  run env DEV_WORKFLOW_GIT_GUARD_GRANTED_REPOS=genetta-inc/flatmate "DEV_WORKFLOW_GIT_GUARD_GRANTED_WORKDIR=$SP" "$SCRIPT" <<<"$json"
  [ "$status" -eq 0 ]
  [ -z "$output" ] || { echo "$output"; return 1; }
  [ "$(ls "$(GUARD_BASE)/permits")" = "$before" ]
}

@test "grant: a marker role is still denied" {
  grant_setup
  gcall "${GRANT[@]}" DEVELOP_ROLE=worker -- 'git reset --hard' "$APP"
  assert_role_deny
}

@test "grant: without the two variables nothing changes and git is not started" {
  grant_setup
  local fake="${BATS_TEST_TMPDIR}/fakebin"
  mkdir -p "$fake"
  printf '#!/bin/sh\ntouch "%s/git-started"\nexit 1\n' "$BATS_TEST_TMPDIR" >"$fake/git"
  chmod +x "$fake/git"
  gcall "PATH=$fake:$PATH" -- 'git reset --hard' "$APP"
  [ "$(decision)" = ask ]
  [ ! -e "$BATS_TEST_TMPDIR/git-started" ]
  # 片方だけでも git を起動しない
  gcall "DEV_WORKFLOW_GIT_GUARD_GRANTED_REPOS=genetta-inc/flatmate" "PATH=$fake:$PATH" -- 'git reset --hard' "$APP"
  [ "$(decision)" = ask ]
  [ ! -e "$BATS_TEST_TMPDIR/git-started" ]
  gcall "DEV_WORKFLOW_GIT_GUARD_GRANTED_WORKDIR=$JOB" "PATH=$fake:$PATH" -- 'git reset --hard' "$APP"
  [ "$(decision)" = ask ]
  [ ! -e "$BATS_TEST_TMPDIR/git-started" ]
  # 2 つが揃うと git で確かめる（偽の git は失敗するので止める側）
  gcall "${GRANT[@]}" "PATH=$fake:$PATH" -- 'git reset --hard' "$APP"
  [ "$(decision)" = ask ]
  [ -e "$BATS_TEST_TMPDIR/git-started" ]
}

@test "grant: environment rewrites in the same command line are stopped" {
  grant_setup
  local c
  for c in \
    'export GIT_DIR=/x; git reset --hard' \
    'declare -x GIT_DIR=/x; git reset --hard' \
    'typeset -x GIT_DIR=/x; git reset --hard' \
    'set -a; git reset --hard' \
    'source ./env.sh; git reset --hard' \
    '. ./env.sh; git reset --hard' \
    'readonly GIT_DIR=/x; git reset --hard' \
    'local GIT_DIR=/x; git reset --hard' \
    'unset HOME; git reset --hard' \
    'GIT_DIR=/x; git reset --hard' \
    '{ HOME=/x; }; git reset --hard' \
    'if true; then HOME=/x; fi; git push origin main' \
    'f() { HOME=/x; }; f; git push origin main'; do
    granted_stop "${GRANT[@]}" -- "$c" "$APP"
  done
}

@test "grant: git location variables in the hook environment stop the grant" {
  grant_setup
  local v
  for v in "GIT_DIR=$APP/.git" "GIT_WORK_TREE=$APP" "GIT_CONFIG_GLOBAL=/dev/null" "GIT_CONFIG_COUNT=0" "GIT_NAMESPACE=x"; do
    granted_stop "${GRANT[@]}" "$v" -- 'git reset --hard' "$APP"
  done
  # 行き先を変えない表示用の変数は止めない
  granted_pass "${GRANT[@]}" GIT_EDITOR=true GIT_PAGER=cat GIT_TERMINAL_PROMPT=0 -- 'git reset --hard' "$APP"
  granted_pass "${GRANT[@]}" GIT_SEQUENCE_EDITOR=true -- 'git reset --hard' "$APP"
}

@test "grant: output redirects in the same command line are stopped" {
  grant_setup
  granted_stop "${GRANT[@]}" -- 'echo x > .git/config; git push origin main' "$APP"
  granted_stop "${GRANT[@]}" -- 'echo x >> .git/config && git push origin main' "$APP"
  # 記述子の複製と /dev/null への捨てだけなら通す
  granted_pass "${GRANT[@]}" -- 'git push --force origin feat 2>&1' "$APP"
  granted_pass "${GRANT[@]}" -- 'git reset --hard >/dev/null 2>&1' "$APP"
}

@test "grant: shell expansions in -C values and push destinations are stopped" {
  grant_setup
  local c
  for c in \
    'git -C $D reset --hard' \
    'git -C ~/x reset --hard' \
    'git -C ap* reset --hard' \
    'git -C ap? reset --hard' \
    'git -C ap[p] reset --hard' \
    'git -C {app,x} reset --hard' \
    'git push --force $R feat' \
    'git push --force ~/r feat' \
    'git push --force orig* feat' \
    'git push --force {origin,other} feat' \
    "git -C \$'app' reset --hard" \
    "git push --force \$'origin' feat"; do
    granted_stop "${GRANT[@]}" -- "$c" "$JOB"
  done
  granted_pass "${GRANT[@]}" -- 'git -C app push --force origin feat' "$JOB"
}

@test "grant: cd, eval and shells after reserved words are still stopped" {
  grant_setup
  local c
  for c in \
    '{ cd /tmp; }; git reset --hard' \
    'if true; then cd /tmp; fi; git reset --hard' \
    'while false; do :; done; until true; do pushd /tmp; done; git reset --hard' \
    '! cd /tmp; git reset --hard' \
    'for d in a; do cd /tmp; done; git reset --hard' \
    'f() { cd /tmp; }; f; git reset --hard' \
    'function f { cd /tmp; }; f; git reset --hard' \
    'if true; then eval x; fi; git reset --hard' \
    '{ bash -c x; }; git reset --hard' \
    'trap "cd /tmp" DEBUG; git reset --hard' \
    'if git diff --quiet; then echo same; fi; git reset --hard' \
    '{ git status; }; git reset --hard'; do
    granted_stop "${GRANT[@]}" -- "$c" "$APP"
  done
  granted_pass "${GRANT[@]}" -- 'if true; then echo ok; fi; git reset --hard' "$APP"
}

@test "grant: zsh chdir and cd behind zsh syntax are stopped" {
  grant_setup
  local c
  for c in \
    'chdir /tmp; git reset --hard' \
    'repeat 1 cd /tmp; git reset --hard' \
    'noglob cd /tmp; git reset --hard' \
    'nocorrect cd /tmp; git reset --hard' \
    '{ true } always { cd /tmp }; git reset --hard' \
    'if [[ -d x ]] cd /tmp; git reset --hard' \
    'repeat 1 eval x; git reset --hard'; do
    granted_stop "${GRANT[@]}" -- "$c" "$APP"
  done
  # cd ではない語の . は止めない
  granted_pass "${GRANT[@]}" -- 'git checkout .' "$APP"
}

@test "grant: only exact fd duplications and /dev/null discards are allowed as redirects" {
  grant_setup
  local c
  for c in \
    'git reset --hard >&1x' \
    'git reset --hard 2>&1.git' \
    'git reset --hard >>&2' \
    'git reset --hard >&-x'; do
    granted_stop "${GRANT[@]}" -- "$c" "$APP"
  done
  granted_pass "${GRANT[@]}" -- 'git reset --hard 2>&1' "$APP"
  granted_pass "${GRANT[@]}" -- 'git reset --hard >&- ; git clean -fd 1>&2' "$APP"
  granted_pass "${GRANT[@]}" -- 'git reset --hard >/dev/null 2>/dev/null' "$APP"
  granted_pass "${GRANT[@]}" -- 'git reset --hard >>/dev/null' "$APP"
  # 引用の中の > も止める側に倒す（字句を読まずに文字列で見る）
  granted_stop "${GRANT[@]}" -- 'git commit -m "a>b" && git push origin main' "$APP"
}

@test "grant: only a safe character set outside quotes passes" {
  grant_setup
  local c
  for c in \
    '{cd /tmp}; git reset --hard' \
    '(){cd /tmp}; git reset --hard' \
    'repeat 1 {cd /tmp}; git reset --hard' \
    '{ true } always {cd /tmp}; git reset --hard' \
    'for x in 1; {cd /tmp}; git reset --hard' \
    '{cd}; git reset --hard' \
    '{chdir /tmp}; git reset --hard' \
    '{trap "cd /tmp" DEBUG}; git reset --hard' \
    '{HOME=/tmp/h }; git push origin main' \
    '{export HOME=/tmp/h }; git push origin main' \
    'true &!cd /tmp; git reset --hard' \
    'HOME+=/x; git push origin main' \
    'for HOME in /x; do :; done; git push origin main' \
    'integer HOME=1; git push origin main' \
    'a[HOME=1]=x; git push origin main' \
    '[[ 1 -eq HOME=1 ]]; git push origin main' \
    'true $[HOME=1]; git push origin main' \
    "true *(e:'cd /tmp':); git reset --hard" \
    'true {HOME}>/dev/null; git push origin main'; do
    granted_stop "${GRANT[@]}" -- "$c" "$APP"
  done
  for c in \
    'if true; then echo ok; fi; git reset --hard' \
    'npm test && git reset --hard' \
    'git add -A && git commit -m x && git reset --hard' \
    'git commit -m "{wip}" && git reset --hard' \
    'git reset --hard HEAD@{1}' \
    'git push --force origin feat 2>&1' \
    'git reset --hard >/dev/null 2>&1'; do
    granted_pass "${GRANT[@]}" -- "$c" "$APP"
  done
  granted_pass "${GRANT[@]}" -- "git -C \"$APP\" reset --hard" "$BATS_TEST_TMPDIR"
}

@test "grant: builtins that set variables in the same command line are stopped" {
  grant_setup
  local c
  for c in \
    'read HOME <<< /tmp/h; git push origin main' \
    'printf -v HOME %s /tmp/h; git push origin main' \
    ': ${HOME::=/tmp/h}; git push origin main' \
    'print -v HOME /tmp/h; git push origin main' \
    'for HOME in /tmp/h; do :; done; git push origin main' \
    'read HOME; git push origin main' \
    'let HOME=1; git push origin main' \
    'getopts a HOME; git push origin main' \
    'mapfile HOME; git push origin main' \
    'readarray HOME; git push origin main' \
    'vared HOME; git push origin main' \
    'zparseopts -A HOME a; git push origin main' \
    'float HOME=1; git push origin main' \
    'print -rv HOME /tmp/h; git push origin main'; do
    granted_stop "${GRANT[@]}" -- "$c" "$APP"
  done
  granted_pass "${GRANT[@]}" -- 'printf x; git reset --hard' "$APP"
}

@test "grant: builtins that change how later commands resolve are stopped" {
  grant_setup
  local c
  for c in \
    'alias git=true; git reset --hard' \
    'unalias git; git reset --hard' \
    'hash -p /tmp/x git; git reset --hard' \
    'setopt autocd; git reset --hard' \
    'unsetopt autocd; git reset --hard' \
    'shopt -s expand_aliases; git reset --hard' \
    'emulate sh; git reset --hard' \
    'enable -n cd; git reset --hard' \
    'disable cd; git reset --hard' \
    'functions -c true git; git reset --hard' \
    'autoload -U git; git reset --hard' \
    'zmodload zsh/files; git reset --hard' \
    'builtin alias git=true; git reset --hard' \
    'if true; then alias git=true; fi; git reset --hard'; do
    granted_stop "${GRANT[@]}" -- "$c" "$APP"
  done
}

@test "grant: environment rewrites and other gits behind repeat, always and function are stopped" {
  grant_setup
  local out c
  out="$(mk_repo "${BATS_TEST_TMPDIR}/outside/repo")"
  git -C "$out" remote add origin https://github.com/genetta-inc/flatmate.git
  # repeat の回数の語・function -T のオプションと名前・function の 2 つ目以降の名前・} のあとの always を
  # 先頭の語と取り違えると、後ろの export や git を見落とす
  for c in \
    'repeat 1 export GIT_DIR=/tmp/x/.git; git reset --hard' \
    "repeat 1 git -C $out reset --hard; git reset --hard" \
    'repeat 2 alias git=true; git reset --hard' \
    'function -T f { export GIT_DIR=/tmp/x/.git; }; f; git reset --hard' \
    "function -T f { git -C $out reset --hard; }; f; git reset --hard" \
    'function f g { export GIT_DIR=/tmp/x/.git; }; g; git reset --hard' \
    "function f g { git -C $out reset --hard; }; g; git reset --hard" \
    '{ true } always { export GIT_DIR=/tmp/x/.git }; git reset --hard' \
    "{ true } always { git -C $out reset --hard }; git reset --hard" \
    '{ true; } always { export GIT_DIR=/tmp/x/.git; }; git reset --hard'; do
    granted_stop "${GRANT[@]}" -- "$c" "$APP"
  done
  # 許可の 2 変数が無ければ今までどおり止まる
  for c in \
    'repeat 1 export GIT_DIR=/tmp/x/.git; git reset --hard' \
    "function -T f { git -C $out reset --hard; }; f; git reset --hard"; do
    granted_stop -- "$c" "$APP"
  done
  # 語を含まない許可の経路は今までどおり通る
  granted_pass "${GRANT[@]}" -- 'git reset --hard' "$APP"
}

@test "grant: environment rewrites and other gits behind a brace list after if, while, until, elif and else are stopped" {
  grant_setup
  local out c
  out="$(mk_repo "${BATS_TEST_TMPDIR}/outside/repo")"
  git -C "$out" remote add origin https://github.com/genetta-inc/flatmate.git
  # zsh の { list } を条件にした短い形で、予約語のあとの true を先頭の語と取り違えると、後ろの export や git を見落とす。
  # 判定する語の後ろに波括弧があれば決められない扱いで止める（個別の変形を数え上げない）
  for c in \
    "if { true } git -C $out reset --hard; git reset --hard" \
    'if { true } { export GIT_DIR=/tmp/x/.git }; git reset --hard' \
    'if { false } { true } else { export GIT_DIR=/tmp/x/.git }; git reset --hard' \
    'if { false } { true } elif { true } { export GIT_DIR=/tmp/x/.git }; git reset --hard' \
    'while { true } { export GIT_DIR=/tmp/x/.git; break }; git reset --hard' \
    "until { false } { git -C $out reset --hard; break }; git reset --hard" \
    'if { true } { alias git=true }; git reset --hard' \
    'if { true } { GIT_DIR=/tmp/x/.git }; git reset --hard'; do
    gcall "${GRANT[@]}" -- "$c" "$APP"
    [ "$status" -eq 0 ] || { echo "status=$status: $c"; return 1; }
    [ "$(decision)" = ask ] || { echo "not asked: $c -> [$output]"; return 1; }
  done
  # 波括弧を含まない許可の経路と、{ …; } で囲んだ git は今までどおり通る
  granted_pass "${GRANT[@]}" -- 'git reset --hard' "$APP"
  granted_pass "${GRANT[@]}" -- '{ git reset --hard; }' "$APP"
  granted_pass "${GRANT[@]}" -- 'if true; then git reset --hard; fi' "$APP"
}

# --- 許可の経路で一緒に打てるコマンドを一覧に限る（#2330。規則 B） ---

# grant_list_setup — grant_setup に加えて、APP への symlink（JOB/link）と、置き場の外のリポジトリ OUT を作る
grant_list_setup() {
  grant_setup
  ln -s "$APP" "$JOB/link"
  OUT="$(mk_repo "${BATS_TEST_TMPDIR}/outside/repo")"
}

@test "grant list: an unlisted command before the last destructive operation is denied" {
  grant_list_setup
  local c
  # 前提: symlink 経由も、張り替えが無ければ通る（下の deny が symlink そのものや -C のせいでないこと）
  granted_pass "${GRANT[@]}" -- 'git -C link reset --hard' "$JOB"
  granted_pass "${GRANT[@]}" -- 'git -C app reset --hard; git -C link reset --hard' "$JOB"
  # 同じ行で symlink・ディレクトリ・.git を変えてから打つ形（渡していないリポジトリが壊れることを再現した入力）
  for c in "ln -sfn $OUT link; git -C link reset --hard" \
           "mv app old && mv $OUT app && git -C app reset --hard" \
           "python3 -c 'import os'; git -C link reset --hard" \
           'sh swap.sh; git -C link reset --hard' \
           "git -C app reset --hard; ln -sfn $OUT link; git -C link reset --hard"; do
    granted_deny "${GRANT[@]}" -- "$c" "$JOB"
  done
  for c in 'cp ../other.cfg .git/config; git push origin main' \
           'sed -i.bak s/a/b/ .git/config && git push origin main' \
           'rm -rf .git; git reset --hard' \
           'echo x | tee .git/commondir; git reset --hard' \
           'make && git reset --hard' \
           'npm ci && git reset --hard' \
           'npm --prefix x test && git reset --hard' \
           './git x; git reset --hard' \
           '/bin/ls; git reset --hard' \
           'PATH=/x npm test && git reset --hard' \
           '..; git reset --hard' \
           '.. && git reset --hard' \
           '/x/repo; git reset --hard' \
           '../x; git reset --hard' \
           '~; git reset --hard' \
           '-; git reset --hard'; do
    granted_deny "${GRANT[@]}" -- "$c" "$APP"
  done
  # NO_ASK の無い主の呼び出しでは確認画面に進む
  gcall "${GRANT[@]}" -- "ln -sfn $OUT link; git -C link reset --hard" "$JOB"
  [ "$(decision)" = ask ]
}

@test "grant list: npm, pnpm and yarn are listed only when the task name is fixed" {
  grant_list_setup
  local c bad=0
  # npm run env は package.json に無いコマンドを走らせ、npm のオプションはどこに書いても読まれる。通ったものを全部出してから落とす
  granted_deny "${GRANT[@]}" -- "npm run env -- ln -sfn $OUT link; git -C link reset --hard" "$JOB" || bad=1
  for c in 'npm run env && git reset --hard' \
           'npm run && git reset --hard' \
           'npm run --silent test && git reset --hard' \
           'npm run -- env ls; git reset --hard' \
           'npm test --script-shell=./x && git reset --hard' \
           'npm run test --prefix x && git reset --hard' \
           'pnpm run env ls; git reset --hard' \
           'yarn run env; git reset --hard'; do
    granted_deny "${GRANT[@]}" -- "$c" "$APP" || bad=1
  done
  [ "$bad" -eq 0 ]
  for c in 'npm run test:unit && git reset --hard' \
           'npm test -- --watch=false && git reset --hard' \
           'npm run lint src && git reset --hard' \
           'pnpm run test && git reset --hard' \
           'yarn test && git reset --hard'; do
    granted_pass "${GRANT[@]}" -- "$c" "$APP"
  done
}

@test "grant list: listed commands anywhere, and any command after the last operation of an ordered line, pass" {
  grant_list_setup
  local c
  for c in 'npm test && git reset --hard' \
           'npm run test && git reset --hard' \
           'printf x; git reset --hard' \
           'if true; then echo ok; fi; git reset --hard' \
           'ls | head -1; pwd; git reset --hard 2>&1 | tail -3' \
           'git add -A && git commit -m x && git reset --hard' \
           'git reset --hard && npm ci && make' \
           'git reset --hard || make' \
           'git reset --hard 2>&1 && make' \
           'ls; git reset --hard; make' \
           $'git reset --hard\nmake' \
           'git reset --hard; ls | head' \
           'git status & git reset --hard'; do
    granted_pass "${GRANT[@]}" -- "$c" "$APP"
  done
}

@test "grant list: an unlisted command anywhere in a line that may not run in written order is denied" {
  grant_list_setup
  local c
  # 2 つの & のあいだにリダイレクトだけを置いて && に見せる形も、背景実行として読む
  for c in "git -C link reset --hard & ln -sfn $OUT link" \
           "git -C link reset --hard &2>&1& ln -sfn $OUT link" \
           "git -C link reset --hard | ln -sfn $OUT link" \
           "until test -L x; do true; git -C link reset --hard; ln -sfn $OUT link; done"; do
    granted_deny "${GRANT[@]}" -- "$c" "$JOB"
  done
  for c in 'ls | head; git reset --hard && make' \
           'git reset --hard 2>&1 | tail -3 && npm ci' \
           'git reset --hard && make | tail' \
           'git reset --hard; make & ls' \
           'if true; then echo ok; fi; git reset --hard; make' \
           'git reset --hard; { make; }' \
           "git commit -m 'a | b' && git reset --hard && make"; do
    granted_deny "${GRANT[@]}" -- "$c" "$APP"
  done
}

@test "grant list: the existing stop conditions still apply after the destructive operation" {
  grant_setup
  local c
  for c in 'git reset --hard && cd /x' 'git reset --hard; X=1' 'git reset --hard; eval ls' \
           'git reset --hard && make > log' 'git reset --hard; git config a b'; do
    granted_deny "${GRANT[@]}" -- "$c" "$APP"
  done
}

# --- 渡したリポジトリでも既定のブランチへの force push は止める（#2056） ---
# シナリオの正本は issue #2056 の最新の「仕様シナリオ」のコメント。grant_setup の clone は refs/remotes/origin/HEAD が
# origin/main を指す。force の付く refspec は、--force 系の旗があればすべて、無ければ + の付いたものだけ。

@test "grant force: pushes to other branches and non-force pushes to main still pass" {
  grant_setup
  local c
  for c in 'git push --force origin feature' 'git push origin +feature' 'git push origin main +feature' \
    'git push origin main' 'git push -f origin feature:refs/heads/feature' 'git push -f origin HEAD:feature' \
    'git push --force-with-lease origin feature' 'git push --force origin feature --recurse-submodules=no' \
    'git push --force --no-recurse-submodules origin feature' 'git push -f --tags origin feature'; do
    granted_pass "${GRANT[@]}" -- "$c" "$APP"
  done
}

@test "grant force: force pushes to main, master or the default branch are stopped" {
  grant_setup
  local c
  for c in 'git push --force origin main' 'git push origin +master' 'git push -f origin HEAD:refs/heads/main' \
    'git push origin +feature:main' 'git push --force-with-lease origin main' 'git push --force-with-lease=main origin main' \
    'git push origin +feature:heads/main' 'git push -f origin feature:refs/heads/master' 'git push origin +:main' \
    'git push -f -d origin main' 'git push origin +feature +main' 'git push -f origin feature main'; do
    granted_deny "${GRANT[@]}" -- "$c" "$APP"
  done
  # 既定のブランチが trunk の clone
  git -C "$APP" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/trunk
  granted_deny "${GRANT[@]}" -- 'git push --force origin trunk' "$APP"
  granted_deny "${GRANT[@]}" -- 'git push origin +feature:refs/heads/trunk' "$APP"
  granted_deny "${GRANT[@]}" -- 'git push --force origin main' "$APP"
  granted_pass "${GRANT[@]}" -- 'git push --force origin feature' "$APP"
}

@test "grant force: HEAD is read as the current branch" {
  grant_setup
  git -C "$APP" switch -q -C main
  granted_deny "${GRANT[@]}" -- 'git push -f origin HEAD' "$APP"
  git -C "$APP" switch -q -C feature
  granted_pass "${GRANT[@]}" -- 'git push -f origin HEAD' "$APP"
  git -C "$APP" switch -q --detach
  granted_deny "${GRANT[@]}" -- 'git push -f origin HEAD' "$APP"
  granted_pass "${GRANT[@]}" -- 'git push -f origin HEAD:feature' "$APP"
}

@test "grant force: a source-only name is also compared as the ref git resolves it to" {
  grant_setup
  git -C "$APP" switch -q -C main
  git -C "$APP" switch -q -C feature
  # refs/heads/alias が main を指す symbolic ref なら、git は alias を main に読み替えて push する
  git -C "$APP" symbolic-ref refs/heads/alias refs/heads/main
  granted_deny "${GRANT[@]}" -- 'git push -f origin alias' "$APP"
  granted_deny "${GRANT[@]}" -- 'git push origin +alias' "$APP"
  # refs/remotes/foo/HEAD が refs/heads/main を指せば、foo は main に読み替わる
  git -C "$APP" symbolic-ref refs/remotes/foo/HEAD refs/heads/main
  granted_deny "${GRANT[@]}" -- 'git push -f origin foo' "$APP"
  # 読み替えた先が main でなければ通す
  git -C "$APP" symbolic-ref refs/heads/alias2 refs/heads/feature
  granted_pass "${GRANT[@]}" -- 'git push -f origin alias2' "$APP"
  # 大小を区別しない FS（macOS の既定）では .git/head が .git/HEAD に当たり、head は今のブランチに読み替わる。
  # 区別する FS では head は HEAD に当たらないので、refs/heads/head を main に向けて同じ読み替えを作る
  # （大小を区別しない FS で refs/heads/head を作ると .git/head と曖昧になり git が push しないので、作り分ける）
  git -C "$APP" switch -q main
  if [ -e "$APP/.git/head" ]; then
    granted_deny "${GRANT[@]}" -- 'git push -f origin head' "$APP"
    granted_deny "${GRANT[@]}" -- 'git push origin +Head' "$APP"
  else
    git -C "$APP" symbolic-ref refs/heads/head refs/heads/main
    granted_deny "${GRANT[@]}" -- 'git push -f origin head' "$APP"
  fi
}

@test "grant force: force pushes whose destination cannot be decided are stopped" {
  grant_setup
  local c
  for c in 'git push -f' 'git push -f origin' 'git push -f https://github.com/genetta-inc/flatmate.git feature' \
    'git push -f --all origin' 'git push -f --mirror origin' 'git push -f --branches origin' \
    "git push origin '+refs/heads/*:refs/heads/*'" 'git push -f --tags origin' 'git push -f origin feature:HEAD' \
    'git push -f origin @' 'git push -f origin feature~1' 'git push -f origin feature^'; do
    granted_deny "${GRANT[@]}" -- "$c" "$APP"
  done
}

@test "grant force: a clone without refs/remotes/origin/HEAD stops force pushes" {
  grant_setup
  git -C "$APP" symbolic-ref --delete refs/remotes/origin/HEAD
  granted_deny "${GRANT[@]}" -- 'git push -f origin feature' "$APP"
  granted_deny "${GRANT[@]}" -- 'git push origin +feature' "$APP"
  # force の付かない push は既定のブランチを調べない
  granted_pass "${GRANT[@]}" -- 'git push origin main' "$APP"
}

@test "grant force: push and fetch URLs must name the same repository" {
  grant_setup
  local two=("DEV_WORKFLOW_GIT_GUARD_GRANTED_REPOS=genetta-inc/flatmate genetta-inc/other" "DEV_WORKFLOW_GIT_GUARD_GRANTED_WORKDIR=$JOB")
  git -C "$APP" config --add remote.origin.pushurl https://github.com/genetta-inc/other.git
  granted_stop "${two[@]}" -- 'git push -f origin feature' "$APP"
  # force の付かない push は URL の食い違いを調べない（どちらも一覧にある）
  granted_pass "${two[@]}" -- 'git push origin main' "$APP"
  git -C "$APP" config --unset-all remote.origin.pushurl
  # url が複数あれば 1 つ目を fetch 用とし、push 用の全部がそれと同じ名前のときだけ通す
  git -C "$APP" config --add remote.origin.url git@github.com:Genetta-Inc/Flatmate.git
  granted_pass "${two[@]}" -- 'git push -f origin feature' "$APP"
  git -C "$APP" config --add remote.origin.url https://github.com/genetta-inc/other.git
  granted_stop "${two[@]}" -- 'git push -f origin feature' "$APP"
}

@test "grant force: remote.<name>.push and push.default upstream or tracking stop force pushes" {
  grant_setup
  git -C "$APP" config remote.origin.push refs/heads/feature:refs/heads/main
  granted_stop "${GRANT[@]}" -- 'git push -f origin feature' "$APP"
  granted_pass "${GRANT[@]}" -- 'git push origin main' "$APP"
  git -C "$APP" config --unset-all remote.origin.push
  # upstream が origin/main のブランチ feat を checkout した状態（読み替わるかは確かめず、設定の値だけで止める）
  git -C "$APP" switch -q -C feat
  git -C "$APP" config branch.feat.remote origin
  git -C "$APP" config branch.feat.merge refs/heads/main
  local v
  for v in upstream tracking; do
    git -C "$APP" config push.default "$v"
    granted_stop "${GRANT[@]}" -- 'git push -f origin feat' "$APP"
    granted_pass "${GRANT[@]}" -- 'git push origin main' "$APP"
  done
  git -C "$APP" config push.default simple
  granted_pass "${GRANT[@]}" -- 'git push -f origin feat' "$APP"
}

@test "grant force: submodule recursion stops force pushes" {
  grant_setup
  local c
  for c in 'git push -f --recurse-submodules=on-demand origin feature' 'git push -f --recurse-submodules=check origin feature' \
    'git push -f --recurse-submodules=only origin feature' 'git push -f --recurse-submodules origin feature'; do
    granted_stop "${GRANT[@]}" -- "$c" "$APP"
  done
  git -C "$APP" config push.recurseSubmodules on-demand
  granted_stop "${GRANT[@]}" -- 'git push -f origin feature' "$APP"
  granted_pass "${GRANT[@]}" -- 'git push origin main' "$APP"
  git -C "$APP" config push.recurseSubmodules no
  granted_pass "${GRANT[@]}" -- 'git push -f origin feature' "$APP"
  # submodule.recurse が true なら push.recurseSubmodules の値によらず止める
  git -C "$APP" config submodule.recurse true
  granted_stop "${GRANT[@]}" -- 'git push -f origin feature' "$APP"
  git -C "$APP" config --unset push.recurseSubmodules
  granted_stop "${GRANT[@]}" -- 'git push -f origin feature' "$APP"
  granted_pass "${GRANT[@]}" -- 'git push origin main' "$APP"
  git -C "$APP" config submodule.recurse false
  granted_pass "${GRANT[@]}" -- 'git push -f origin feature' "$APP"
}

@test "grant force: the global git config of the person running the tests does not leak in" {
  grant_setup
  mkdir -p "$BATS_TEST_TMPDIR/grant-home"
  printf '[push]\n\tdefault = upstream\n' >"$BATS_TEST_TMPDIR/grant-home/.gitconfig"
  granted_stop "${GRANT[@]}" -- 'git push -f origin feature' "$APP"
  rm -f "$BATS_TEST_TMPDIR/grant-home/.gitconfig"
  granted_pass "${GRANT[@]}" -- 'git push -f origin feature' "$APP"
}

@test "grant force: force pushes pass only when every command on the line is git push" {
  grant_setup
  # 判定の時点では feature にいるので、HEAD の push だけなら通る
  git -C "$APP" switch -q -C feature
  granted_pass "${GRANT[@]}" -- 'git push -f origin HEAD' "$APP"
  granted_pass "${GRANT[@]}" -- 'git push -f origin feature' "$APP"
  granted_pass "${GRANT[@]}" -- 'git push -f origin feature && git -C . push origin +feature2' "$APP"
  local c
  for c in 'git checkout main && git push -f origin HEAD' 'git switch main; git push -f origin HEAD' \
    'git symbolic-ref HEAD refs/heads/main && git push -f origin HEAD' \
    'git update-ref refs/heads/feature HEAD && git push -f origin feature' \
    'git branch -m main && git push -f origin HEAD' 'git rebase main && git push -f origin HEAD' \
    'git fetch origin && git push -f origin feature' 'git co main && git push -f origin HEAD' \
    'git push -f origin HEAD && git checkout main' 'git -C . switch main && git push origin +HEAD' \
    'git diff --output=.git/HEAD && git push -f origin feature' 'git log --output=x; git push -f origin feature' \
    'git status && git push -f origin feature' 'git add -A && git commit -m x && git push --force origin feat' \
    'gh pr checkout 1 && git push -f origin HEAD' 'npm test && git push --force origin feat' \
    'printf x; git push --force origin feat' 'git-switch main && git push -f origin HEAD' \
    'true && git push -f origin feature' 'git && git push -f origin feature'; do
    granted_stop "${GRANT[@]}" -- "$c" "$APP"
  done
  # force の付かない push は今までどおり、他のコマンドと並んでも通す
  granted_pass "${GRANT[@]}" -- 'git switch -q -C feature && git push origin main' "$APP"
  granted_pass "${GRANT[@]}" -- 'npm test && git push origin main' "$APP"
}

@test "grant force: pushes to a remote with remote.<name>.mirror set are stopped" {
  grant_setup
  git -C "$APP" config remote.origin.mirror true
  granted_stop "${GRANT[@]}" -- 'git push -f origin feature' "$APP"
  granted_stop "${GRANT[@]}" -- 'git push origin +feature' "$APP"
  granted_stop "${GRANT[@]}" -- 'git push origin main' "$APP"
  # 真偽として読めない値も止める
  git -C "$APP" config remote.origin.mirror maybe
  granted_stop "${GRANT[@]}" -- 'git push -f origin feature' "$APP"
  git -C "$APP" config remote.origin.mirror false
  granted_pass "${GRANT[@]}" -- 'git push -f origin feature' "$APP"
  granted_pass "${GRANT[@]}" -- 'git push origin main' "$APP"
}

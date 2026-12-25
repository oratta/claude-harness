#!/usr/bin/env bats
#
# hook スクリプトが python3 を呼ぶ形の検査（issue #869）。
#
# #869: Python 本体を fd 3 のヒアドキュメントに付けて /dev/fd/3 として python3 に読ませる形は、Python 3.9
#       （macOS 標準の /usr/bin/python3 は 3.9.6）で複数行の本体が実行されず rc=0・無出力で終わる。hook は
#       何も判定しないまま通す。本体は変数に読んで `python3 -I -c` で渡す。
#
# 3.9 が無い環境でも検査が空にならないよう、版に依らない検査（/dev/fd を使っていないこと・python3 に
# 渡る引数の形・本体の大きさ）を常に走らせ、3.9 での実行だけを 3.9 がある環境に限る。

setup() {
  PLUGIN_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  ROOT="$(cd "${PLUGIN_DIR}/../.." && pwd)"
  SCRIPTS="${PLUGIN_DIR}/scripts"
  WORK="${BATS_TEST_TMPDIR}/work"
  mkdir -p "${WORK}/home" "${WORK}/shim"
  # 実環境の ~/.claude と実行中セッションのアカウントを読ませない
  export HOME="${WORK}/home"
  export USAGE_SNAPSHOT="${WORK}/none.json"
  export CLAUDE_ACCOUNTS_FILE="${WORK}/accounts.json"
  export USAGE_SESSIONS_DIR="${WORK}/.usage-sessions"
  export USAGE_PROBE_STATE="${WORK}/.usage-probe-state"
  export USAGE_PROBE_LOCK="${WORK}/.usage-probe.lock"
  # rm-permission-guard は子の payload で拒否の記録を ${TMPDIR:-/tmp}/dev-workflow-git-guard に書くので、本物の置き場所に書かない
  export TMPDIR="${WORK}/tmp"
  mkdir -p "$TMPDIR"
  unset CLAUDE_SECURESTORAGE_CONFIG_DIR DEV_WORKFLOW_GIT_GUARD DEV_WORKFLOW_GIT_GUARD_FORCE DEV_WORKFLOW_GIT_GUARD_NO_ASK \
    DEV_WORKFLOW_MODEL_GUARD DEV_WORKFLOW_CONTEXT_TRIPWIRE DEV_WORKFLOW_UNATTENDED DEV_WORKFLOW_OWNER_NUMBER_CHECK DEVELOP_ROLE || true
  GIT_PAYLOAD='{"tool_name":"Bash","tool_input":{"command":"git reset --hard"},"hook_event_name":"PreToolUse","permission_mode":"default"}'
  AGENT_PAYLOAD='{"tool_name":"Agent","tool_input":{"subagent_type":"general-purpose","prompt":"x"}}'
}

# Python 本体を -c で渡す hook と、python3 の起動まで進む最小の payload
BODY_HOOKS="git-destructive-guard git-guard-base-write-guard rm-permission-guard agent-model-guard context-tripwire subagent-stop-guard model-switch-recache-notice owner-message-number-check"

payload_for() {
  case "$1" in
    git-destructive-guard) printf '%s' "$GIT_PAYLOAD" ;;
    git-guard-base-write-guard) printf '%s' '{"tool_name":"Write","tool_input":{"file_path":"/x/y.txt"},"hook_event_name":"PreToolUse","agent_id":"a1"}' ;;
    rm-permission-guard) printf '%s' '{"tool_name":"Bash","tool_input":{"command":"rm -rf x"},"hook_event_name":"PermissionRequest","agent_id":"a1","session_id":"s","cwd":"/tmp"}' ;;
    agent-model-guard) printf '%s' "$AGENT_PAYLOAD" ;;
    context-tripwire) printf '%s' '{"agent_id":"x","hook_event_name":"PostToolUse"}' ;;
    subagent-stop-guard) printf '%s' '{"agent_id":"x","hook_event_name":"SubagentStop"}' ;;
    model-switch-recache-notice) printf '%s' '{"hook_event_name":"PreModelSwitch"}' ;;
    owner-message-number-check) printf '%s' '{"hook_event_name":"Stop","stop_hook_active":false,"last_assistant_message":"PR #1712 を許容しますか？"}' ;;
  esac
}

# python39 — Python 3.9 の実行ファイルのパスを出す（無ければ何も出さない）
python39() {
  local c p
  for c in /usr/bin/python3 python3.9 python3; do
    p="$(command -v "$c" 2>/dev/null)" || continue
    [ -n "$p" ] || continue
    if [ "$("$p" -c 'import sys; print("%d.%d" % sys.version_info[:2])' 2>/dev/null)" = "3.9" ]; then
      printf '%s' "$p"
      return 0
    fi
  done
  return 0
}

# install_shim <実体の python3> — 引数の数と各引数を控えてから実体を起動する python3 を PATH の先頭に置く
install_shim() {
  cat >|"${WORK}/shim/python3" <<SH
#!/bin/bash
printf '%s' "\$#" >|"${WORK}/argc"
printf '%s' "\${1-}" >|"${WORK}/arg1"
printf '%s' "\${2-}" >|"${WORK}/arg2"
printf '%s' "\${3-}" >|"${WORK}/arg3"
printf '%s' "\${4-}" >|"${WORK}/arg4"
exec "$1" "\$@"
SH
  chmod +x "${WORK}/shim/python3"
}

@test "#869: no hook script feeds a Python body to python3 through /dev/fd" {
  cd "$ROOT"
  run bash -c 'git ls-files "plugins/*/scripts/*.sh" "plugins/*/hooks/*.sh" "scripts/*.sh" \
    | xargs grep -nE "^[^#]*python3[^#|;]*/dev/fd/"'
  echo "$output"
  [ -z "$output" ]
}

@test "#869: the body hooks hand python3 a non-empty body as -I -c <body>" {
  local real h first
  real="$(command -v python3)"
  install_shim "$real"
  for h in $BODY_HOOKS; do
    rm -f "${WORK}/argc" "${WORK}/arg1" "${WORK}/arg2" "${WORK}/arg3" "${WORK}/arg4"
    payload_for "$h" | PATH="${WORK}/shim:${PATH}" /bin/bash "${SCRIPTS}/${h}.sh" >/dev/null 2>&1 || true
    [ -f "${WORK}/argc" ] || { echo "$h: python3 was not started"; return 1; }
    if [ "$h" = git-destructive-guard ] || [ "$h" = rm-permission-guard ]; then
      # 本体のうしろに共通の判定ファイル（git-guard-scratchpad.py）のパスを 1 つ渡す（#1133）
      [ "$(cat "${WORK}/argc")" = 4 ] || { echo "$h: argc=$(cat "${WORK}/argc")"; return 1; }
      [ "$(cat "${WORK}/arg4")" = "${SCRIPTS}/git-guard-scratchpad.py" ] || { echo "$h: arg4=$(cat "${WORK}/arg4")"; return 1; }
    elif [ "$h" = context-tripwire ]; then
      # 本体のうしろに自分自身のパス（プラグインの場所を引く起点。#1800）を 1 つ渡す
      [ "$(cat "${WORK}/argc")" = 4 ] || { echo "$h: argc=$(cat "${WORK}/argc")"; return 1; }
      [ "$(cat "${WORK}/arg4")" = "${SCRIPTS}/context-tripwire.sh" ] || { echo "$h: arg4=$(cat "${WORK}/arg4")"; return 1; }
    else
      [ "$(cat "${WORK}/argc")" = 3 ] || { echo "$h: argc=$(cat "${WORK}/argc")"; return 1; }
    fi
    [ "$(cat "${WORK}/arg1")" = "-I" ] || { echo "$h: arg1=$(cat "${WORK}/arg1")"; return 1; }
    [ "$(cat "${WORK}/arg2")" = "-c" ] || { echo "$h: arg2=$(cat "${WORK}/arg2")"; return 1; }
    # 本体は、スクリプトのヒアドキュメントの 1 行目（import 文）から始まる
    first="$(head -n 1 "${WORK}/arg3")"
    [ "${first#import }" != "$first" ] || { echo "$h: body starts with [$first]"; return 1; }
    # スクリプトに書いたヒアドキュメントの本文と 1 バイトも違わない（多バイト文字を含む本文を read が欠かさない）
    awk '/<<.PY. \|\| true$/{f=1;next} /^PY$/{f=0} f' "${SCRIPTS}/${h}.sh" >|"${WORK}/expected"
    cmp "${WORK}/expected" "${WORK}/arg3" || { echo "$h: body differs from the heredoc"; return 1; }
    # Linux は引数 1 つの長さに上限（128 KiB）がある。本体がそれに近づいたら渡し方を見直す
    [ "$(wc -c <"${WORK}/arg3")" -lt 100000 ] || { echo "$h: body is too large for one argument"; return 1; }
  done
}

@test "#869: the bodies of the body hooks, the shared git-guard file and the permit script compile on Python 3.9" {
  local py h
  py="$(python39)"
  [ -n "$py" ] || skip "Python 3.9 が無い（/usr/bin/python3・python3.9・python3 のどれも 3.9 でない）"
  for h in $BODY_HOOKS; do
    awk '/<<.PY. \|\| true$/{f=1;next} /^PY$/{f=0} f' "${SCRIPTS}/${h}.sh" >|"${WORK}/body.py"
    [ -s "${WORK}/body.py" ] || { echo "$h: empty body"; return 1; }
    "$py" -I -c 'import sys; compile(open(sys.argv[1], encoding="utf-8").read(), sys.argv[1], "exec")' \
      "${WORK}/body.py" || { echo "$h: does not compile on 3.9"; return 1; }
  done
  # guard が子の呼び出しで読む共通の判定ファイルと、許可を書くスクリプトの本体も 3.9 で動く（#1133）。
  # 共通の判定ファイルは読み込みが失敗すると guard が黙って許可を探さなくなるので、取り込んで判定を 1 回呼ぶ
  # （実行時に評価される注釈なども拾う）
  "$py" -I -c 'import sys
ns = {}
exec(compile(open(sys.argv[1], encoding="utf-8").read(), sys.argv[1], "exec"), ns)
err, sp, repos = ns["check"]("s1", "/", "git status")
assert err and sp is None, (err, sp)' "${SCRIPTS}/git-guard-scratchpad.py" \
    || { echo "git-guard-scratchpad.py: does not run on 3.9"; return 1; }
  awk '/<<.PY. \|\| true$/{f=1;next} /^PY$/{f=0} f' "${SCRIPTS}/git-guard-permit.sh" >|"${WORK}/permit.py"
  [ -s "${WORK}/permit.py" ] || { echo "git-guard-permit: empty body"; return 1; }
  "$py" -I -c 'import sys; compile(open(sys.argv[1], encoding="utf-8").read(), sys.argv[1], "exec")' \
    "${WORK}/permit.py" || { echo "git-guard-permit: does not compile on 3.9"; return 1; }
}

@test "#869: git-destructive-guard asks for git reset --hard when python3 is Python 3.9" {
  local py
  py="$(python39)"
  [ -n "$py" ] || skip "Python 3.9 が無い（/usr/bin/python3・python3.9・python3 のどれも 3.9 でない）"
  ln -s "$py" "${WORK}/shim/python3"
  run env PATH="${WORK}/shim:/usr/bin:/bin" /bin/bash "${SCRIPTS}/git-destructive-guard.sh" <<<"$GIT_PAYLOAD"
  [ "$status" -eq 0 ]
  echo "$output" | grep -q '"permissionDecision": "ask"'
  echo "$output" | grep -q 'git reset --hard'
}

@test "#869: agent-model-guard denies a model-less Agent call when python3 is Python 3.9" {
  local py
  py="$(python39)"
  [ -n "$py" ] || skip "Python 3.9 が無い（/usr/bin/python3・python3.9・python3 のどれも 3.9 でない）"
  ln -s "$py" "${WORK}/shim/python3"
  run env PATH="${WORK}/shim:/usr/bin:/bin" /bin/bash "${SCRIPTS}/agent-model-guard.sh" <<<"$AGENT_PAYLOAD"
  [ "$status" -eq 0 ]
  echo "$output" | grep -q '"permissionDecision": "deny"'
}

@test "#869: the same payload gives the same output on Python 3.9 and on the default python3" {
  local py h
  py="$(python39)"
  [ -n "$py" ] || skip "Python 3.9 が無い（/usr/bin/python3・python3.9・python3 のどれも 3.9 でない）"
  mkdir -p "${WORK}/bin39"
  ln -s "$py" "${WORK}/bin39/python3"
  for h in git-destructive-guard agent-model-guard; do
    payload_for "$h" | PATH="${WORK}/bin39:${PATH}" /bin/bash "${SCRIPTS}/${h}.sh" >|"${WORK}/out39" 2>&1
    payload_for "$h" | /bin/bash "${SCRIPTS}/${h}.sh" >|"${WORK}/outdef" 2>&1
    [ -s "${WORK}/out39" ] || { echo "$h: no output on 3.9"; return 1; }
    cmp "${WORK}/out39" "${WORK}/outdef" || { echo "$h: output differs between 3.9 and the default"; return 1; }
  done
}

# body_less_copy <hook> <empty|unreadable> — 本体を読めなかった場合を再現する複製を作り、そのパスを出す。
#   empty:      ヒアドキュメントの中身を空にする（read は成功するが変数が空）
#   unreadable: ヒアドキュメントを、存在しないファイルからのリダイレクトに置き換える（リダイレクト自体が失敗し、
#               read が実行されない。ヒアドキュメントの一時ファイルを作れないときと同じ経路）
body_less_copy() {
  local dst="${WORK}/$1.$2.sh"
  mkdir -p "${WORK}/no-such-dir-parent"
  if [ "$2" = empty ]; then
    awk '/<<.PY. \|\| true$/{print;f=1;next} /^PY$/{f=0} !f' "${SCRIPTS}/$1.sh" >|"$dst"
  else
    awk -v src="${WORK}/no-such-dir-parent/missing/body" \
      '/<<.PY. \|\| true$/{sub(/<<.PY. \|\| true$/, "<\"" src "\" || true");print;f=1;next} /^PY$/{f=0;next} !f' \
      "${SCRIPTS}/$1.sh" >|"$dst"
  fi
  grep -q 'PY_SRC' "$dst" || return 1
  printf '%s' "$dst"
}

@test "#869: model-switch-recache-notice tells an empty or unreadable body and owner-message-number-check stays silent" {
  local h mode copy rc
  for h in model-switch-recache-notice owner-message-number-check; do
    for mode in empty unreadable; do
      copy="$(body_less_copy "$h" "$mode")"
      rc=0
      payload_for "$h" | /bin/bash "$copy" >|"${WORK}/stdout" 2>|"${WORK}/stderr" || rc=$?
      if [ "$h" = model-switch-recache-notice ]; then
        # exit 2 は切替を止めるので、1 で知らせる（#1641）
        [ "$rc" -eq 1 ] && [ ! -s "${WORK}/stdout" ] && [ "$(wc -l <"${WORK}/stderr" | tr -d ' ')" = 1 ] \
          && grep -q "^\[dev-workflow $h\] 効いていない: " "${WORK}/stderr" \
          || { echo "$h $mode: exit=$rc"; cat "${WORK}/stdout" "${WORK}/stderr"; return 1; }
        continue
      fi
      [ "$rc" -eq 0 ] || { echo "$h $mode: exit=$rc"; return 1; }
      [ ! -s "${WORK}/stdout" ] || { echo "$h $mode: stdout=$(cat "${WORK}/stdout")"; return 1; }
      [ ! -s "${WORK}/stderr" ] || { echo "$h $mode: stderr=$(cat "${WORK}/stderr")"; return 1; }
    done
  done
}

@test "#869: the four judging hooks report an empty or unreadable body on stderr and exit 1 without a verdict" {
  local h mode copy rc
  for h in git-destructive-guard agent-model-guard context-tripwire subagent-stop-guard; do
    for mode in empty unreadable; do
      copy="$(body_less_copy "$h" "$mode")"
      rc=0
      payload_for "$h" | /bin/bash "$copy" >|"${WORK}/stdout" 2>|"${WORK}/stderr" || rc=$?
      [ "$rc" -eq 1 ] || { echo "$h $mode: exit=$rc"; return 1; }
      [ ! -s "${WORK}/stdout" ] || { echo "$h $mode: stdout is not empty"; return 1; }
      grep -q "^${h}: 判定の本体を読めなかったため、判定していない\$" "${WORK}/stderr" \
        || { echo "$h $mode: message missing"; cat "${WORK}/stderr"; return 1; }
      grep -q 'unbound variable' "${WORK}/stderr" && { echo "$h $mode: unbound variable"; return 1; }
    done
  done
  return 0
}

@test "#869: model-switch-recache-notice and subagent-stop-guard give the same output on Python 3.9 and on the default python3" {
  local py h want rc
  py="$(python39)"
  [ -n "$py" ] || skip "Python 3.9 が無い（/usr/bin/python3・python3.9・python3 のどれも 3.9 でない）"
  mkdir -p "${WORK}/bin39"
  ln -s "$py" "${WORK}/bin39/python3"
  # model-switch-recache-notice: systemMessage が出る入力（model-switch-recache-notice.bats の BASE と同じ）。
  # subagent-stop-guard: 本体が session_id を読めず stderr に 1 行出し、終了コード 1 で通す入力（本体が実行された証拠になる）
  printf '%s' '{"session_id":"abc123","transcript_path":"/tmp/t.jsonl","cwd":"/tmp","hook_event_name":"PreModelSwitch","from_model":"claude-sonnet-5","to_model":"claude-opus-5","requested_model":"opus","source":"command","context_tokens":182340,"prompt_cache_warm":true,"cache_ttl":"5m","estimated_cache_write_usd":1.1396,"pricing":"catalog"}' \
    >|"${WORK}/in.model-switch-recache-notice"
  payload_for subagent-stop-guard >|"${WORK}/in.subagent-stop-guard"
  for h in model-switch-recache-notice subagent-stop-guard; do
    want=0
    [ "$h" != subagent-stop-guard ] || want=1
    rc=0
    PATH="${WORK}/bin39:${PATH}" /bin/bash "${SCRIPTS}/${h}.sh" <"${WORK}/in.${h}" >|"${WORK}/out39" 2>&1 || rc=$?
    [ "$rc" -eq "$want" ] || { echo "$h: exit=$rc on 3.9"; return 1; }
    rc=0
    /bin/bash "${SCRIPTS}/${h}.sh" <"${WORK}/in.${h}" >|"${WORK}/outdef" 2>&1 || rc=$?
    [ "$rc" -eq "$want" ] || { echo "$h: exit=$rc on the default python3"; return 1; }
    [ -s "${WORK}/out39" ] || { echo "$h: no output on 3.9"; return 1; }
    cmp "${WORK}/out39" "${WORK}/outdef" || { echo "$h: output differs between 3.9 and the default"; return 1; }
  done
  grep -q '"systemMessage"' "${WORK}/in.model-switch-recache-notice" && return 1
  PATH="${WORK}/bin39:${PATH}" /bin/bash "${SCRIPTS}/model-switch-recache-notice.sh" \
    <"${WORK}/in.model-switch-recache-notice" | grep -q '"systemMessage"'
}

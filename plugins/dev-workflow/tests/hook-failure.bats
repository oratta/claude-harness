#!/usr/bin/env bats
#
# hook が中で失敗したとき、効いていないことを主の画面に出る形で知らせる（issue #1641）。
# 決まりの正本: plugins/dev-workflow/references/hook-failure.md
#
# 各 hook の入力ごとの判定は、その hook 自身の bats が確かめる。ここに置くのは、どの hook にも同じ形で当てる確かめ
# （部品が無い・python3 が無い・想定外の例外）と、自分の bats を持たない失敗。部品は写しの中で壊し、実物は触らない。

load ../../../tests/lib/git-isolate

setup() {
  git_isolate_config
  ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/../../.." && pwd)"
  DW="${ROOT}/plugins/dev-workflow"
  WORK="${BATS_TEST_TMPDIR}/work"
  mkdir -p "${WORK}/home/.claude" "${WORK}/tmp"
  # 実環境の ~/.claude・使用量・本物の拒否の記録に触れない
  export HOME="${WORK}/home" TMPDIR="${WORK}/tmp"
  export USAGE_SNAPSHOT="${WORK}/none.json" CLAUDE_ACCOUNTS_FILE="${WORK}/accounts.json"
  export USAGE_SESSIONS_DIR="${WORK}/.usage-sessions" USAGE_PROBE_STATE="${WORK}/.usage-probe-state"
  export USAGE_PROBE_LOCK="${WORK}/.usage-probe.lock" USAGE_PROBE_RESPONSE_FILE="${WORK}/no-response.json"
  export DEV_WORKFLOW_MEMORY_DIR="${WORK}/no-memory" DEV_WORKFLOW_MEMORY_PATCHES_CACHE="${WORK}/patches.tsv"
  export TRIPWIRE_STATE_DIR="${WORK}/tripwire-state"
  unset CLAUDE_SECURESTORAGE_CONFIG_DIR CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS CLAUDE_PLUGIN_ROOT DEVELOP_ROLE \
    DEV_WORKFLOW_MODEL_GUARD DEV_WORKFLOW_GIT_GUARD DEV_WORKFLOW_GIT_GUARD_NO_ASK EPIC_DISPATCH_PARENT_EPIC \
    DEV_WORKFLOW_STOP_GUARD DEV_WORKFLOW_CONTEXT_TRIPWIRE \
    FABLE_BUDGET_MODE SHARED_BUDGET_MODE TRIPWIRES_SCOPE CLAUDE_HARNESS_DEV_DIR || true
}

# hook <入力> <コマンド...> — 終了コードを RC、標準出力を OUT、標準エラーを ERR に入れる
hook() {
  local input="$1"
  shift
  RC=0
  printf '%s' "$input" | "$@" >"${WORK}/out" 2>"${WORK}/err" || RC=$?
  OUT="$(cat "${WORK}/out")"
  ERR="$(cat "${WORK}/err")"
}

show() { echo "$1: rc=$RC"; echo "out=[$OUT]"; echo "err=[$ERR]"; return 1; }

silent() { [ "$RC" -eq 0 ] && [ -z "$OUT" ] && [ -z "$ERR" ] || show "silent"; }

# told <プラグイン> <hook> [原因に含む語] — 終了コード 1 と、hook の名前・原因の入った stderr の 1 行だけで知らせた
told() {
  [ "$RC" -eq 1 ] && [ -z "$OUT" ] && [ "$(wc -l <"${WORK}/err" | tr -d ' ')" = 1 ] || { show "told $2"; return 1; }
  [[ "$ERR" == "[$1 $2] 効いていない: "*"（"*"）" ]] || { show "told $2"; return 1; }
  [ -z "${3:-}" ] || [[ "$ERR" == *"$3"* ]] || { show "told $2 ($3)"; return 1; }
}

field() { printf '%s' "$OUT" | python3 -c 'import json,sys
d = json.load(sys.stdin)
for k in sys.argv[1].split("."):
    d = d.get(k, "") if isinstance(d, dict) else ""
print(d)' "$1"; }

copy_dw() {  # dev-workflow の写しを作り、COPY に置く
  COPY="${WORK}/dw"
  mkdir -p "$COPY"
  cp -R "${DW}/scripts" "${DW}/references" "${DW}/templates" "$COPY/"
}

no_python() {  # python3 の無い PATH を作り、NOPY に置く
  NOPY="${WORK}/nopy"
  mkdir -p "$NOPY"
  local c p
  for c in bash sh env cat tr sed awk grep head tail cut sort uniq wc find date stat touch mkdir rmdir rm mv cp ln ls \
           mktemp dirname basename uname id ps sleep nohup git jq shasum sha256sum md5 md5sum cksum; do
    p="$(command -v "$c" 2>/dev/null)" && [ -x "$p" ] && ln -sf "$p" "${NOPY}/$c"
  done
  ! PATH="$NOPY" command -v python3 >/dev/null 2>&1 || return 1
}

# explode <hook の .sh の写し> — 判定の本体の、落ちたときの知らせを仕掛けた直後に、想定外の例外を差し込む
explode() {
  awk '{print} /^sys\.excepthook = /{print "raise RuntimeError(\"boom\")"}' "$1" >"$1.new"
  grep -q 'RuntimeError("boom")' "$1.new" || { echo "no excepthook in $1"; return 1; }
  cat "$1.new" >"$1"
}

# 判定の本体を python3 で動かす dev-workflow の hook と、本体まで進む入力（INPUT に置く）
BODY_HOOKS="agent-model-guard pr-token-guard git-guard-base-write-guard develop-compact-reread prompt-tripwires-refresh unclear-reply-rephrase model-switch-recache-notice git-destructive-guard subagent-stop-guard context-tripwire"

input_for() {
  case "$1" in
    git-guard-base-write-guard) INPUT='{"agent_id":"a1","tool_name":"Write","tool_input":{"file_path":"/x/y.txt"}}' ;;
    develop-compact-reread) INPUT='{"source":"compact"}' ;;
    prompt-tripwires-refresh)
      INPUT='{"session_id":"s1"}'
      mkdir -p "$TRIPWIRE_STATE_DIR"
      echo /old/root >"${TRIPWIRE_STATE_DIR}/s1"
      ;;
    unclear-reply-rephrase) INPUT='{"prompt":"説明して"}' ;;
    model-switch-recache-notice) INPUT='{"hook_event_name":"PreModelSwitch","context_tokens":10}' ;;
    git-destructive-guard) INPUT='{"tool_name":"Bash","tool_input":{"command":"git reset --hard"}}' ;;
    subagent-stop-guard) INPUT='{"agent_id":"a1","session_id":"s1","background_tasks":[]}' ;;
    context-tripwire) INPUT='{"agent_id":"a1","session_id":"s1","hook_event_name":"PostToolUse","transcript_path":"/x/s1.jsonl"}' ;;
    *) INPUT="$AGENT" ;;
  esac
}

AGENT='{"tool_name":"Agent","tool_input":{"subagent_type":"general-purpose","model":"sonnet","prompt":"x"}}'

# ===== 代表の hook =====

@test "session-tripwires: a missing or broken usage_view.py keeps the context and reports it in systemMessage" {
  copy_dw
  hook '{}' env CLAUDE_PLUGIN_ROOT="$COPY" "${COPY}/scripts/session-tripwires.sh"
  [ "$RC" -eq 0 ] && [ -n "$OUT" ] || show "healthy"
  [ -z "$(field systemMessage)" ] || show "healthy"
  local how
  for how in missing broken; do
    if [ "$how" = missing ]; then rm "${COPY}/scripts/usage_view.py"; else echo 'raise ImportError("broken part")' >"${COPY}/scripts/usage_view.py"; fi
    hook '{}' env CLAUDE_PLUGIN_ROOT="$COPY" "${COPY}/scripts/session-tripwires.sh"
    [ "$RC" -eq 0 ] || show "$how"
    [[ "$(field hookSpecificOutput.additionalContext)" == *昇格トリップワイヤー* ]] || show "$how"
    [[ "$(field systemMessage)" == "[dev-workflow session-tripwires] 効いていない: "*残量モード*usage_view* ]] \
      || [[ "$(field systemMessage)" == "[dev-workflow session-tripwires] 効いていない: "*残量モード*"broken part"* ]] || show "$how"
  done
}

@test "session-tripwires: a missing or broken git-guard-scratchpad.py is reported at session start" {
  copy_dw
  local how
  for how in missing broken empty; do
    case "$how" in
      missing) rm "${COPY}/scripts/git-guard-scratchpad.py" ;;
      broken) echo 'def (' >"${COPY}/scripts/git-guard-scratchpad.py" ;;
      empty) : >"${COPY}/scripts/git-guard-scratchpad.py" ;;
    esac
    hook '{}' env CLAUDE_PLUGIN_ROOT="$COPY" "${COPY}/scripts/session-tripwires.sh"
    [ "$RC" -eq 0 ] || show "$how"
    [[ "$(field hookSpecificOutput.additionalContext)" == *昇格トリップワイヤー* ]] || show "$how"
    [[ "$(field systemMessage)" == *git-destructive-guard*rm-permission-guard* ]] || show "$how"
  done
}

@test "session-tripwires: every function the child permission hooks require of git-guard-scratchpad.py is checked at session start" {
  copy_dw
  local part="${COPY}/scripts/git-guard-scratchpad.py" name names
  # 要求する関数の名前は、部品を使う 2 つの hook の load_common() から読む（写しを持つと、片方に足したときに古くなる）
  names="$(python3 - "${DW}/scripts/git-destructive-guard.sh" "${DW}/scripts/rm-permission-guard.sh" <<'PY'
import re, sys
found = set()
for path in sys.argv[1:]:
    body = open(path, encoding="utf-8").read().split("def load_common():", 1)[1]
    listed = re.findall(r'"(\w+)"', re.search(r"for name in \((.*?)\):", body, re.S).group(1))
    assert listed, path
    found.update(listed)
print(" ".join(sorted(found)))
PY
)"
  [[ " $names " == *" is_rm_command "* && " $names " == *" key_of "* ]] || { echo "names=$names"; return 1; }
  hook '{}' env CLAUDE_PLUGIN_ROOT="$COPY" "${COPY}/scripts/session-tripwires.sh"
  [ "$RC" -eq 0 ] && [ -z "$(field systemMessage)" ] || show "healthy"
  for name in $names; do
    cp "${DW}/scripts/git-guard-scratchpad.py" "$part"
    echo "del ${name}" >>"$part"
    hook '{}' env CLAUDE_PLUGIN_ROOT="$COPY" "${COPY}/scripts/session-tripwires.sh"
    [ "$RC" -eq 0 ] || show "$name"
    [[ "$(field systemMessage)" == *git-destructive-guard*rm-permission-guard*"$name"* ]] || show "$name"
  done
}

@test "session-tripwires: a template without the section is reported; an empty CLAUDE_PLUGIN_ROOT stays silent" {
  copy_dw
  echo '# nothing here' >"${COPY}/templates/escalation-tripwires.md"
  hook '{}' env CLAUDE_PLUGIN_ROOT="$COPY" "${COPY}/scripts/session-tripwires.sh"
  told dev-workflow session-tripwires
  hook '{}' env CLAUDE_PLUGIN_ROOT= "${COPY}/scripts/session-tripwires.sh"
  silent
}

# ===== python3 が無い（dev-workflow は team-mode-warning.sh が代表する） =====

@test "no python3: only team-mode-warning reports it, and the other dev-workflow hooks pass silently" {
  no_python
  hook '{}' env PATH="$NOPY" "${DW}/scripts/team-mode-warning.sh"
  told dev-workflow team-mode-warning python3
  hook '{}' env PATH="$NOPY" CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS=1 "${DW}/scripts/team-mode-warning.sh"
  [ "$RC" -eq 0 ] && [ -z "$ERR" ] || show "team mode"
  [[ "$(field systemMessage)" == *CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS*"効いていない"*python3* ]] || show "team mode"
  [[ "$(field hookSpecificOutput.additionalContext)" == *CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS* ]] || show "team mode"
  hook '{}' env PATH="$NOPY" CLAUDE_PLUGIN_ROOT="$DW" "${DW}/scripts/session-tripwires.sh"
  silent
  local h
  for h in $BODY_HOOKS; do
    input_for "$h"
    hook "$INPUT" env PATH="$NOPY" CLAUDE_PLUGIN_ROOT="$DW" "${DW}/scripts/${h}.sh"
    silent || { echo "$h"; return 1; }
  done
}

# ===== 想定外の例外 =====

@test "unexpected exception: the first stderr line names the hook and the cause, and the action is not blocked" {
  copy_dw
  local h
  for h in session-tripwires $BODY_HOOKS; do
    explode "${COPY}/scripts/${h}.sh"
    input_for "$h"
    hook "$INPUT" env CLAUDE_PLUGIN_ROOT="$COPY" "${COPY}/scripts/${h}.sh"
    told dev-workflow "$h" "RuntimeError: boom"
    # 差し替えた session-tripwires.sh を、次の hook（prompt-tripwires-refresh）が呼ばないように戻す
    cp "${DW}/scripts/${h}.sh" "${COPY}/scripts/${h}.sh"
  done
}

# ===== 入力から判定に使う値を読めない（自分の bats で確かめていない hook） =====

@test "pr-token-guard: unreadable input is told, and out-of-scope input stays silent" {
  local p
  for p in 'not json' '' '[]' '{"tool_name":"Agent","tool_input":"x"}' '{"tool_name":"Agent","tool_input":null}' \
    '{"tool_name":"SendMessage","tool_input":[]}'; do
    hook "$p" "${DW}/scripts/pr-token-guard.sh"
    told dev-workflow pr-token-guard || { echo "input=$p"; return 1; }
  done
  for p in '{"tool_name":"Bash","tool_input":"x"}' '{"tool_input":"x"}' '{"tool_name":"Agent"}'; do
    hook "$p" "${DW}/scripts/pr-token-guard.sh"
    silent || { echo "input=$p"; return 1; }
  done
}

@test "pr-token-guard: when it cannot measure, the same reason is in additionalContext and systemMessage" {
  hook "{\"tool_name\":\"Agent\",\"cwd\":\"${WORK}\",\"tool_input\":{\"description\":\"W #5\"}}" "${DW}/scripts/pr-token-guard.sh"
  [ "$RC" -eq 0 ] || show "unmeasured"
  [[ "$(field hookSpecificOutput.additionalContext)" == *"git リポジトリでない"* ]] || show "unmeasured"
  [[ "$(field systemMessage)" == "[dev-workflow pr-token-guard] 効いていない: "*"git リポジトリでない"* ]] || show "unmeasured"
}

@test "git-guard-base-write-guard: a child's unreadable target is told, and input that never starts python3 stays silent" {
  local p
  for p in '{"agent_id":"a1", broken' '{"agent_id":"a1","tool_name":"Write","tool_input":"x"}' \
    '{"agent_id":"a1","tool_name":"Write","tool_input":{"file_path":3}}'; do
    hook "$p" "${DW}/scripts/git-guard-base-write-guard.sh"
    told dev-workflow git-guard-base-write-guard || { echo "input=$p"; return 1; }
  done
  for p in 'not json' '{"tool_name":"Write","tool_input":{"file_path":3}}' \
    '{"agent_id":"a1","tool_name":"Read","tool_input":3}' '{"agent_id":"a1","tool_name":"Write","tool_input":{"file_path":"/x/y.txt"}}'; do
    hook "$p" "${DW}/scripts/git-guard-base-write-guard.sh"
    silent || { echo "input=$p"; return 1; }
  done
}

@test "prompt-tripwires-refresh: a failing session-tripwires.sh, an unwritable state directory and a broken part are told" {
  copy_dw
  local id='{"session_id":"s1"}'
  mkdir -p "$TRIPWIRE_STATE_DIR"
  echo /old/root >"${TRIPWIRE_STATE_DIR}/s1"
  rm "${COPY}/scripts/usage_view.py"
  hook "$id" env CLAUDE_PLUGIN_ROOT="$COPY" "${COPY}/scripts/prompt-tripwires-refresh.sh"
  [ "$RC" -eq 0 ] && [[ "$(field systemMessage)" == *効いていない*残量モード* ]] || show "part"
  [[ "$(field hookSpecificOutput.additionalContext)" == *昇格トリップワイヤー* ]] || show "part"
  echo /old/root >"${TRIPWIRE_STATE_DIR}/s1"
  rm "${COPY}/templates/escalation-tripwires.md"
  hook "$id" env CLAUDE_PLUGIN_ROOT="$COPY" "${COPY}/scripts/prompt-tripwires-refresh.sh"
  told dev-workflow prompt-tripwires-refresh escalation-tripwires.md
  : >"${WORK}/file"
  hook "$id" env CLAUDE_PLUGIN_ROOT="$COPY" TRIPWIRE_STATE_DIR="${WORK}/file/state" "${COPY}/scripts/prompt-tripwires-refresh.sh"
  told dev-workflow prompt-tripwires-refresh
}

# ===== 1 セッションに 1 回（ツールの呼び出しごと・応答ごとに動く hook） =====

# once <プラグイン> <hook> <原因に含む語> <コマンド...> — 失敗し続ける hook が、主の画面には 1 セッションに 1 回だけ知らせる
once() {
  local plugin="$1" name="$2" cause="$3" i
  shift 3
  local rest='"tool_name":"Bash","tool_input":{"command":"ls"}}'
  for i in 1 2; do  # 子の呼び出しは毎回知らせ、控えを作らない
    hook "{\"session_id\":\"s1\",\"agent_id\":\"a1\",${rest}" "$@"
    told "$plugin" "$name" "$cause" || { echo "child $i"; return 1; }
  done
  hook "{\"session_id\":\"s1\",${rest}" "$@"
  told "$plugin" "$name" "$cause" || { echo "first"; return 1; }
  hook "{\"session_id\": \"s1\",${rest}" "$@"
  silent || { echo "second"; return 1; }
  hook "{\"session_id\":\"s1\",\"agent_id\":\"a1\",${rest}" "$@"
  told "$plugin" "$name" "$cause" || { echo "child after main"; return 1; }
  hook "{\"session_id\":\"s2\",${rest}" "$@"
  told "$plugin" "$name" "$cause" || { echo "another session"; return 1; }
  for i in 1 2; do  # 控えを置けないときは毎回
    hook "{${rest}" "$@"
    told "$plugin" "$name" "$cause" || { echo "no session_id $i"; return 1; }
    hook "{\"session_id\":\"s3\",${rest}" env TMPDIR="${WORK}/none" "$@"
    told "$plugin" "$name" "$cause" || { echo "no state dir $i"; return 1; }
  done
}

@test "secret-guard: a missing python3 or body is told once per session, and off stays silent" {
  local cr="${ROOT}/plugins/capability-registry/scripts"
  no_python
  once capability-registry secret-guard python3 env PATH="$NOPY" "${cr}/secret-guard.sh"
  mkdir -p "${WORK}/cr" "${WORK}/tmp2"
  cp "${cr}/secret-guard.sh" "${WORK}/cr/"
  TMPDIR="${WORK}/tmp2"
  once capability-registry secret-guard secret-guard.py "${WORK}/cr/secret-guard.sh"
  hook '{}' env PATH="$NOPY" CAPABILITY_REGISTRY_SECRET_GUARD=off "${cr}/secret-guard.sh"
  silent
}

@test "browser-guard: a missing python3 is told once per session, and an exception is told" {
  local cr="${ROOT}/plugins/capability-registry/scripts"
  no_python
  once capability-registry browser-guard python3 env PATH="$NOPY" "${cr}/browser-guard.sh"
  cp "${cr}/browser-guard.sh" "${WORK}/browser-guard.sh"
  explode "${WORK}/browser-guard.sh"
  hook '{"session_id":"s9"}' "${WORK}/browser-guard.sh"
  told capability-registry browser-guard "RuntimeError: boom"
}

# at_once <プラグイン> <hook> <コマンド...> — 同じセッションの呼び出しを同時に 8 本起こしても、知らせるのは 1 本だけ。
# 控えの有無を見てから作る書き方だと重なったときだけ 2 本出るので、起動の合図を待たせてそろえ、セッションを替えて繰り返す
at_once() {
  local plugin="$1" name="$2" round i pids pid
  shift 2
  for round in $(seq 1 25); do
    rm -f "${WORK}/go" "${WORK}/burst"
    pids=""
    for i in 1 2 3 4 5 6 7 8; do
      (
        until [ -e "${WORK}/go" ]; do :; done
        printf '{"session_id":"burst%s","tool_name":"Bash","tool_input":{"command":"ls"}}' "$round" | "$@" >>"${WORK}/burst" 2>&1
      ) 3>&- &
      pids="$pids $!"
    done
    : >"${WORK}/go"
    for pid in $pids; do wait "$pid" || true; done
    [ "$(wc -l <"${WORK}/burst" | tr -d ' ')" = 1 ] && [[ "$(cat "${WORK}/burst")" == "[$plugin $name] 効いていない: "* ]] \
      || { echo "$name round $round:"; cat "${WORK}/burst"; return 1; }
  done
}

@test "secret-guard, browser-guard and ledger-hook: calls running at the same time tell the same failure once" {
  cost_env
  no_python
  local cr="${ROOT}/plugins/capability-registry/scripts"
  at_once capability-registry secret-guard env PATH="$NOPY" "${cr}/secret-guard.sh"
  at_once capability-registry browser-guard env PATH="$NOPY" "${cr}/browser-guard.sh"
  at_once cost-ledger ledger-hook env PATH="$NOPY" "${CL}/ledger-hook.sh"
}

# ===== cost-ledger =====

cost_env() {  # 台帳と書き込み先一覧を置き、台帳のプラグインの写しを CL に作る
  unset CLAUDE_PLUGIN_OPTION_LEDGER_PATH COST_LEDGER_GATE_REPORT COST_LEDGER_BACKFILL CLAUDE_CONFIG_DIR GH_HOST || true
  export COST_LEDGER_PATH="${WORK}/ledger.jsonl" COST_LEDGER_WRITE_REPOS_FILE="${WORK}/write-repos" COST_LEDGER_HOOK_FOREGROUND=1
  echo example/none >"$COST_LEDGER_WRITE_REPOS_FILE"
  CL="${WORK}/cl/scripts"
  mkdir -p "$CL" "${WORK}/bin"
  cp "${ROOT}"/plugins/cost-ledger/scripts/*.{sh,py} "$CL/"
  cp "${ROOT}/plugins/cost-ledger/pricing.json" "${WORK}/cl/"
  printf '#!/bin/sh\nexit 1\n' >"${WORK}/bin/gh"  # GitHub に問い合わせない
  chmod +x "${WORK}/bin/gh"
  PATH="${WORK}/bin:${PATH}"
  START="{\"source\":\"startup\",\"cwd\":\"${WORK}\"}"
  COMMENT='{"tool_name":"Bash","tool_input":{"command":"gh pr comment 3 --body x"}}'
}

@test "cost-ledger backfill and gate-report: a missing python3, gh or .py is told, and a disabled or unconfigured hook stays silent" {
  cost_env
  no_python
  local h f input
  for h in backfill gate-report; do
    if [ "$h" = backfill ]; then input="$START"; else input="$COMMENT"; fi
    hook "$input" "${CL}/${h}.sh"
    silent || { echo "healthy $h"; return 1; }
    hook "$input" env PATH="$NOPY" "${CL}/${h}.sh"
    told cost-ledger "$h" python3
    ln -sf "$(command -v python3)" "${WORK}/python3"
    hook "$input" env PATH="${WORK}:${NOPY}" "${CL}/${h}.sh"
    told cost-ledger "$h" gh
    for f in write_allow cost_ledger gate_report; do
      mv "${CL}/${f}.py" "${WORK}/${f}.off"
      hook "$input" "${CL}/${h}.sh"
      told cost-ledger "$h" "${f}.py"
      mv "${WORK}/${f}.off" "${CL}/${f}.py"
    done
    hook "$input" env PATH="$NOPY" COST_LEDGER_GATE_REPORT=off "${CL}/${h}.sh"
    silent || { echo "off $h"; return 1; }
    hook "$input" env PATH="$NOPY" COST_LEDGER_WRITE_REPOS_FILE="${WORK}/none" "${CL}/${h}.sh"
    silent || { echo "no list $h"; return 1; }
  done
  # 台帳が未設定で書き込み先一覧だけがあるときは、gate-report が知らせる
  for h in backfill ledger-hook; do
    hook "$START" env PATH="$NOPY" COST_LEDGER_PATH= "${CL}/${h}.sh"
    silent || { echo "no ledger $h"; return 1; }
  done
  hook "$COMMENT" env PATH="$NOPY" COST_LEDGER_PATH= "${CL}/gate-report.sh"
  told cost-ledger gate-report python3
}

@test "cost-ledger backfill and gate-report: unreadable input and exceptions are told, out-of-scope input and the background work stay silent" {
  cost_env
  local p
  for p in '["gh pr comment 3"]' '{"tool_input":"gh pr comment 3"}' '{"tool_input":{"command":["gh pr comment 3"]}}'; do
    hook "$p" "${CL}/gate-report.sh"
    told cost-ledger gate-report command || { echo "input=$p"; return 1; }
  done
  hook 'not json' "${CL}/gate-report.sh"
  silent
  hook '[]' "${CL}/backfill.sh"
  told cost-ledger backfill
  hook '{"source":"clear","cwd":7}' "${CL}/backfill.sh"
  silent
  # 裏の処理が読む部品の故障は無言、入力を読む側の故障は知らせる
  echo 'raise RuntimeError("boom")' >"${CL}/cost_ledger.py"
  hook "$START" "${CL}/backfill.sh"
  silent
  hook "$COMMENT" "${CL}/gate-report.sh"
  silent
  echo 'raise RuntimeError("boom")' >"${CL}/write_allow.py"
  hook "$START" "${CL}/backfill.sh"
  told cost-ledger backfill "RuntimeError: boom"
  hook "$COMMENT" "${CL}/gate-report.sh"
  told cost-ledger gate-report "RuntimeError: boom"
}

@test "ledger-hook: a missing python3 or part and an unwritable ledger are told once per session" {
  cost_env
  no_python
  hook '{"session_id":"s0"}' "${CL}/ledger-hook.sh"
  silent
  once cost-ledger ledger-hook python3 env PATH="$NOPY" "${CL}/ledger-hook.sh"
  mkdir -p "${WORK}/tmp2" "${WORK}/tmp3"
  : >"${WORK}/file"
  TMPDIR="${WORK}/tmp2"
  once cost-ledger ledger-hook "台帳" env COST_LEDGER_PATH="${WORK}/file/ledger.jsonl" "${CL}/ledger-hook.sh"
  TMPDIR="${WORK}/tmp3"
  rm "${CL}/cost_ledger.py"
  once cost-ledger ledger-hook cost_ledger.py "${CL}/ledger-hook.sh"
}

# ===== worktree・statusline =====

worktree_env() {  # 開発元のリポジトリ（REPO）と worktree（TREE・TREE2）、プラグインのスクリプトの写し（WT）を作る
  REPO="${WORK}/repo" TREE="${WORK}/tree" TREE2="${WORK}/tree2" WT="${WORK}/wt"
  mkdir -p "$WT" "${REPO}/.claude-plugin"
  cp "${ROOT}"/plugins/worktree/scripts/*.sh "$WT/"
  echo '{"name":"oratta-claude-harness"}' >"${REPO}/.claude-plugin/marketplace.json"
  git -C "$REPO" init -q
  git -C "$REPO" add -A
  git -C "$REPO" -c user.name=t -c user.email=t@example.com commit -qm init
  git -C "$REPO" worktree add -q "$TREE"
  git -C "$REPO" worktree add -q "$TREE2"
  export SESSION_REAPER_LOG_DIR="${WORK}/reaper" SESSION_REAPER_SWEEP_INTERVAL_SECS=600
  unset CLAUDE_ENV_FILE || true
}

@test "wt-setup-guard: a missing python3 or wt-setup.sh is told once per worktree, and an exception is told" {
  worktree_env
  no_python
  cd "$TREE"
  hook '{}' env PATH="$NOPY" "${WT}/wt-setup-guard.sh"
  told worktree wt-setup-guard python3
  hook '{}' env PATH="$NOPY" "${WT}/wt-setup-guard.sh"
  silent
  cd "$TREE2"
  mv "${WT}/wt-setup.sh" "${WORK}/off"
  hook '{}' "${WT}/wt-setup-guard.sh"
  told worktree wt-setup-guard wt-setup.sh
  hook '{}' "${WT}/wt-setup-guard.sh"
  silent
  cd "$REPO"  # 本体のリポジトリは対象外
  hook '{}' "${WT}/wt-setup-guard.sh"
  silent
  mv "${WORK}/off" "${WT}/wt-setup.sh"
  explode "${WT}/wt-setup-guard.sh"
  git worktree add -q "${WORK}/tree3"
  cd "${WORK}/tree3"
  hook '{}' "${WT}/wt-setup-guard.sh"
  told worktree wt-setup-guard "RuntimeError: boom"
}

@test "wt-setup-guard: a failing wt-setup.sh is told once per worktree, and its output still reaches Claude" {
  worktree_env
  no_python
  printf 'echo half done\nexit 7\n' >"${WT}/wt-setup.sh"
  cd "$TREE"
  : >.worktreeinclude  # ほかに残る作業が無くても「残タスクなし」と渡さない
  hook '{}' "${WT}/wt-setup-guard.sh"
  [ "$RC" -eq 0 ] && [ -z "$ERR" ] || show "failing"
  [[ "$(field systemMessage)" == "[worktree wt-setup-guard] 効いていない: "*wt-setup.sh*7* ]] || show "failing"
  [[ "$(field hookSpecificOutput.additionalContext)" == *"half done"* ]] || show "failing"
  [[ "$(field hookSpecificOutput.additionalContext)" != *残タスクなし* ]] || show "failing"
  hook '{}' "${WT}/wt-setup-guard.sh"
  silent
  cd "$TREE2"
  hook '{}' env PATH="$NOPY" "${WT}/wt-setup-guard.sh"
  told worktree wt-setup-guard "終了コード 7"
}

@test "dev-dir-env-check: a missing python3 is told only where the check applies, and an exception is told" {
  worktree_env
  no_python
  cd "$REPO"
  hook '{}' env PATH="$NOPY" "${WT}/dev-dir-env-check.sh"
  told worktree dev-dir-env-check python3
  hook '{}' env PATH="$NOPY" CLAUDE_HARNESS_DEV_DIR=/x "${WT}/dev-dir-env-check.sh"
  silent
  explode "${WT}/dev-dir-env-check.sh"
  hook '{}' "${WT}/dev-dir-env-check.sh"
  told worktree dev-dir-env-check "RuntimeError: boom"
  git init -q "${WORK}/other"
  cd "${WORK}/other"
  hook '{}' env PATH="$NOPY" "${WT}/dev-dir-env-check.sh"
  silent
}

@test "session-proc-mark: a missing or broken session-proc-reaper.sh is told" {
  worktree_env
  rm "${WT}/session-proc-reaper.sh"
  hook '{}' "${WT}/session-proc-mark.sh"
  told worktree session-proc-mark session-proc-reaper.sh
  local body
  for body in 'if (' '' 'SRP_MARK_VAR=x SRP_STAMP_NAME=y'; do  # 構文の壊れ・空のファイル・関数の欠け
    printf '%s' "$body" >"${WT}/session-proc-reaper.sh"
    hook '{}' "${WT}/session-proc-mark.sh"
    told worktree session-proc-mark session-proc-reaper.sh || { echo "body=$body"; return 1; }
  done
  # 定数だけの欠け
  grep -v '^SRP_STAMP_NAME=' "${ROOT}/plugins/worktree/scripts/session-proc-reaper.sh" >"${WT}/session-proc-reaper.sh"
  hook '{}' "${WT}/session-proc-mark.sh"
  told worktree session-proc-mark session-proc-reaper.sh
}

@test "statusline-update-hook: a missing jq or hash command is told only when a copy is installed" {
  no_python
  local conf="${WORK}/conf" root="${WORK}/conf/plugins/cache/statusline" missing
  mkdir -p "${root}"
  cp -R "${ROOT}/plugins/statusline/scripts" "$root/"
  echo "{\"plugins\":{\"statusline@x\":[{\"installPath\":\"${root}\"}]}}" >"${conf}/plugins/installed_plugins.json"
  for missing in jq hash; do
    rm -f "${conf}/statusline.sh"
    case "$missing" in
      jq) rm "${NOPY}/jq" ;;
      hash) ln -s "$(command -v jq)" "${NOPY}/jq"; rm -f "${NOPY}/shasum" "${NOPY}/sha256sum" ;;
    esac
    hook '{}' env PATH="$NOPY" CLAUDE_CONFIG_DIR="$conf" CLAUDE_PLUGIN_ROOT="$root" "${root}/scripts/statusline-update-hook.sh"
    silent || { echo "no copy, $missing"; return 1; }
    cp "${root}/scripts/statusline.sh" "${conf}/statusline.sh"
    hook '{}' env PATH="$NOPY" CLAUDE_CONFIG_DIR="$conf" CLAUDE_PLUGIN_ROOT="$root" "${root}/scripts/statusline-update-hook.sh"
    told statusline statusline-update-hook "$([ "$missing" = jq ] && echo jq || echo shasum)"
  done
}

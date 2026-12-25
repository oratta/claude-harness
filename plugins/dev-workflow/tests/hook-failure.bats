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
  ! PATH="$NOPY" command -v python3 >/dev/null 2>&1
}

# explode <hook の .sh の写し> — 判定の本体の、落ちたときの知らせを仕掛けた直後に、想定外の例外を差し込む
explode() {
  awk '{print} /^sys\.excepthook = /{print "raise RuntimeError(\"boom\")"}' "$1" >"$1.new"
  grep -q 'RuntimeError("boom")' "$1.new" || { echo "no excepthook in $1"; return 1; }
  cat "$1.new" >"$1"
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
  hook "$AGENT" env PATH="$NOPY" "${DW}/scripts/agent-model-guard.sh"
  silent
}

# ===== 想定外の例外 =====

@test "unexpected exception: the first stderr line names the hook and the cause, and the action is not blocked" {
  copy_dw
  local h
  for h in agent-model-guard session-tripwires; do
    explode "${COPY}/scripts/${h}.sh"
    hook "$AGENT" env CLAUDE_PLUGIN_ROOT="$COPY" "${COPY}/scripts/${h}.sh"
    told dev-workflow "$h" "RuntimeError: boom"
  done
}

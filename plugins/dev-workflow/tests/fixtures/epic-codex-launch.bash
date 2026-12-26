# Synthetic process observation and rollout events for the terminal mocks.
codex_launch_fixture() {
  export CODEX_FIXTURE_HOME="$BATS_TEST_TMPDIR/codex-home" CODEX_FIXTURE_WT="$1"
  local comparison_dir="$BATS_TEST_TMPDIR/comparison"
  mkdir -p "$CODEX_FIXTURE_HOME/sessions" "$comparison_dir"
  comparison_dir="$(cd "$comparison_dir" && pwd -P)"
  export EPIC_TEST_COMPARISON="$comparison_dir/checkout 'with spaces"
  export EPIC_TEST_NOT_CHECKOUT="$comparison_dir/not-a-checkout"
  export EPIC_TEST_NO_ORIGIN="$comparison_dir/no-origin"
  mkdir -p "$EPIC_TEST_NOT_CHECKOUT"
  /usr/bin/git init -q "$EPIC_TEST_COMPARISON"
  /usr/bin/git -C "$EPIC_TEST_COMPARISON" remote add origin "$comparison_dir/remote"
  /usr/bin/git init -q "$EPIC_TEST_NO_ORIGIN"
  export CLAUDE_HARNESS_DEV_DIR="$EPIC_TEST_COMPARISON"
  cat > "$STUB_CFG/codex-child-shell" <<'SH'
while IFS= read -r name; do
  unset "$name"
done < <(compgen -e DEV_WORKFLOW_CODEX_)
unset CDX_DEFAULT_ARGS CLAUDE_HARNESS_DEV_DIR
if [ -n "${EPIC_TEST_CHILD_COMPARISON:-}" ]; then
  export CLAUDE_HARNESS_DEV_DIR="$EPIC_TEST_CHILD_COMPARISON"
fi
cd "$CODEX_FIXTURE_WT" || exit 1
case "$1" in
  "bash "*)
    printf '%s' "$1" > "$STUB_CFG/launch-line"
    python3 - "$1" <<'PYCODE' || exit 1
import os, shlex, stat, sys
from pathlib import Path
command, script = shlex.split(sys.argv[1])
path = Path(script)
assert command == "bash" and path.is_absolute()
assert stat.S_IMODE(path.stat().st_mode) == 0o600
assert stat.S_IMODE(path.parent.stat().st_mode) == 0o700
if os.environ.get("CODEX_TEST_MODEL"):
    assert len(path.read_bytes()) >= 1024
Path(os.environ["STUB_CFG"], "launch-path").write_text(script)
PYCODE
    ;;
esac
exec bash -c "$1"
SH
  cat > "$STUB_BIN/lsof" <<'EOF'
#!/bin/bash
if [ "$1" = "-a" ]; then
  printf 'p4321\nccodex\nfcwd\nn%s\n' "$CODEX_FIXTURE_WT"
  case "${CODEX_PROCESS_CASE:-}" in
    coexist|multiple|changed)
      printf 'p%s\nccodex\nfcwd\nn%s\n' 4500 "$CODEX_FIXTURE_WT" 4501 "$CODEX_FIXTURE_WT" 4601 "$CODEX_FIXTURE_WT"
      ;;
  esac
  if [ "${CODEX_PROCESS_CASE:-}" = multiple ]; then
    printf 'p4322\nccodex\nfcwd\nn%s\n' "$CODEX_FIXTURE_WT"
  fi
else
  printf 'p%s\n' "$2"
  if [ -e "$STUB_CFG/home-paths-after-send" ] && { [ -e "$STUB_CFG/first_enter" ] || [ -e "$STUB_CFG/sent_term-11" ]; }; then
    cat "$STUB_CFG/home-paths-after-send"
  fi
  if [ -e "$STUB_CFG/home-paths" ]; then
    cat "$STUB_CFG/home-paths"
    exit 0
  fi
  if [ "${CODEX_FIXTURE_DB-state_5.sqlite}" ]; then
    printf 'n%s/%s\n' "$CODEX_FIXTURE_HOME" "${CODEX_FIXTURE_DB-state_5.sqlite}"
  fi
  for path in "$CODEX_FIXTURE_HOME"/sessions/rollout-*.jsonl; do
    if [ -f "$path" ]; then printf 'n%s\n' "$path"; fi
  done
fi
exit 0
EOF
  cat > "$STUB_BIN/ps" <<'EOF'
#!/bin/bash
cat <<'PS'
4000 1 ttys001 /usr/bin/login
4100 4000 ttys001 /bin/zsh
4321 4100 ttys001 /bin/codex
PS
case "${CODEX_PROCESS_CASE:-}" in
  coexist|multiple|changed)
    cat <<'PS'
4500 4100 ttys001 /bin/codex app-server
4501 4500 ttys001 /bin/codex
4600 1 ttys002 /bin/zsh
4601 4600 ttys002 /bin/codex
PS
    ;;
esac
if [ "${CODEX_PROCESS_CASE:-}" = multiple ]; then
  echo '4322 4100 ttys001 /bin/codex'
fi
EOF
  chmod +x "$STUB_BIN/lsof" "$STUB_BIN/ps"
  cat > "$STUB_CFG/codex-input" <<'EOF'
#!/bin/bash
python3 - "$1" <<'PY'
from datetime import datetime, timezone
import json, os, sys
from pathlib import Path
home = Path(os.environ["CODEX_FIXTURE_HOME"])
cwd = os.environ["CODEX_FIXTURE_WT"]
thread = "12345678-1234-1234-1234-123456789abc"
path = home / "sessions" / ("rollout-fixture-" + thread + ".jsonl")
now = datetime.now(timezone.utc).isoformat()
turns = 0
if path.exists():
    turns = len(path.read_text().splitlines())
turn = f"turn-{turns}"
with path.open("a") as log:
    def write(kind, **payload):
        print(json.dumps(dict(type=kind, timestamp=now, payload=payload)), file=log)
    if not turns:
        write("session_meta", id=thread, cwd=cwd)
    write("event_msg", type="task_started", turn_id=turn)
    write("event_msg", type="item_completed", turn_id=turn, item={
        "type": "UserMessage", "id": "input-" + turn,
        "content": [{"type": "text", "text": sys.argv[1]}],
    })
    write("event_msg", type="task_complete", turn_id=turn)
PY
EOF
}

assert_codex_child_guards() {
  local plugin
  plugin="$(cd "$CODEX_FIXTURE_PLUGIN" && pwd -P)"
  diff -u <(printf '%s\n' "$plugin/scripts/unattended-ask-guard.sh" "$plugin/scripts/git-destructive-guard.sh" \
    "$plugin/hooks/codex" "${plugin%/*}/capability-registry/scripts/secret-guard.sh") \
    "$STUB_CFG/cdx-guards" || return 1
  diff -u "$STUB_CFG/cdx-guards" "$STUB_CFG/codex-guards" || return 1
  diff -u <(printf '%s\n' --model "${CODEX_TEST_MODEL:-test-model}" --dangerously-bypass-hook-trust) "$STUB_CFG/codex-args"
}

assert_codex_comparison() {
  [ "$(cat "$STUB_CFG/cdx-comparison")" = "$EPIC_TEST_COMPARISON" ] || return 1
  if [ "${1-}" = relaunch ]; then
    diff -u "$STUB_CFG/preflight-comparison" "$STUB_CFG/cdx-comparison" || return 1
    [ "$(cat "$STUB_CFG/preflight-home")" = "$(rec_get 11 codex_home)" ]
  fi
}


# Force the original command past the terminal limit while keeping the arguments observable.
long_codex_args() {
  local model
  printf -v model "%1100s" ""
  export CODEX_TEST_MODEL="${model// /x}'quoted'"
  export CDX_DEFAULT_ARGS="--model $CODEX_TEST_MODEL --dangerously-bypass-hook-trust"
}

assert_short_codex_launch() {
  local bytes path
  bytes="$(wc -c < "$STUB_CFG/launch-line")" || return 1
  [ "$((bytes + 1))" -lt 1024 ] || return 1
  path="$(cat "$STUB_CFG/launch-path")" || return 1
  [ ! -e "${path%/*}" ] || return 1
  [ "$(cat "$STUB_CFG/codex-cwd")" = "$CODEX_FIXTURE_WT" ]
}

# Reproduce the two status rows and the footer from an 80-column capture.
codex_wrapped_screen() {
  local state="${1:-warnings}" composer=$'\033[1m›\033[0m \033[2mAsk Codex to do anything\033[0m'
  local status=$'  \033[38;2;246;226;183mGPT-6.2-Sol default\033[39m · \033[38;2;171;223;167m~/Example/Workspace/Trials/rehearsal/codex-\033[39m'
  local continuation=$'  \033[38;2;171;223;167mtrial/.claude/worktrees/issue-11\033[39m'
  local footer=$'  \033[1m←\033[0m for agents · \033[1m?\033[0m for shortcuts'
  case "$state" in
    typed) composer='› unfinished input' ;;
    trust) printf '%s\n' 'Trust this folder?' ;;
    busy) printf '%s\n' '• Working (2s • esc to interrupt)' ;;
    history) composer=$'›\n\n• A reply in the conversation' ;;
    unknown) status='  text · unrelated' ;;
    missing-footer) footer='' ;;
    titled-single) status+="trial · 実装の題名"; continuation='' ;;
    titled) continuation+=' · 実装の題名' ;;
    titled-unindented) continuation+=$' · fix the\nesc to cancel' ;;
    titled-long) continuation+=$' · 実装の題名\n  折り返した 日本語の続き' ;;
  esac
  if [ "$state" != closed ] && [ -n "$footer" ]; then
    footer+=$'                      ⚠ \033[38;2;196;167;103m2 warnings\033[39m · \033[1mf2\033[0m to view'
  fi
  printf '%s\n' "$composer" '' "$status" "$continuation" "$footer"
}

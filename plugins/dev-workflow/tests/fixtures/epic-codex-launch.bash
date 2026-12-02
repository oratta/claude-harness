# Synthetic process observation and rollout events for the terminal mocks.
codex_launch_fixture() {
  export CODEX_FIXTURE_HOME="$BATS_TEST_TMPDIR/codex-home" CODEX_FIXTURE_WT="$1"
  mkdir -p "$CODEX_FIXTURE_HOME/sessions"
  cat > "$STUB_CFG/codex-child-shell" <<'SH'
unset DEV_WORKFLOW_CODEX_GUARD_DIR DEV_WORKFLOW_CODEX_GIT_GUARD
unset DEV_WORKFLOW_CODEX_SECRET_GUARD DEV_WORKFLOW_CODEX_ASK_GUARD CDX_DEFAULT_ARGS
exec bash -c "$1"
SH
  cat > "$STUB_BIN/lsof" <<'EOF'
#!/bin/bash
if [ "$1" = "-a" ]; then
  printf 'p4321\nccodex\nfcwd\nn%s\n' "$CODEX_FIXTURE_WT"
else
  printf 'p4321\nn%s/state_5.sqlite\n' "$CODEX_FIXTURE_HOME"
fi
EOF
  chmod +x "$STUB_BIN/lsof"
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
  diff -u <(printf '%s\n' "$plugin/hooks/codex" "$plugin/scripts/git-destructive-guard.sh" \
    "${plugin%/*}/capability-registry/scripts/secret-guard.sh" "$plugin/scripts/unattended-ask-guard.sh") \
    "$STUB_CFG/cdx-guards" || return 1
  diff -u "$STUB_CFG/cdx-guards" "$STUB_CFG/codex-guards" || return 1
  diff -u <(printf '%s\n' --model test-model --dangerously-bypass-hook-trust) "$STUB_CFG/codex-args"
}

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
  diff -u <(printf '%s\n' "$plugin/scripts/unattended-ask-guard.sh" "$plugin/scripts/git-destructive-guard.sh" \
    "$plugin/hooks/codex" "${plugin%/*}/capability-registry/scripts/secret-guard.sh") \
    "$STUB_CFG/cdx-guards" || return 1
  diff -u "$STUB_CFG/cdx-guards" "$STUB_CFG/codex-guards" || return 1
  diff -u <(printf '%s\n' --model test-model --dangerously-bypass-hook-trust) "$STUB_CFG/codex-args"
}

assert_codex_comparison() {
  [ "$(cat "$STUB_CFG/cdx-comparison")" = "$EPIC_TEST_COMPARISON" ] || return 1
  if [ "${1-}" = relaunch ]; then
    diff -u "$STUB_CFG/preflight-comparison" "$STUB_CFG/cdx-comparison" || return 1
    [ "$(cat "$STUB_CFG/preflight-home")" = "$(rec_get 11 codex_home)" ]
  fi
}

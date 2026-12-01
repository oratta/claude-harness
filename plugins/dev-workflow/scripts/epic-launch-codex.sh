#!/usr/bin/env bash
# Shared Codex observation and delivery checks for the two terminal launchers.
codex_check() {
  python3 -B "${BASH_SOURCE[0]%/*}/epic-launch-codex.py" "$@"
}

codex_send_time() {
  python3 -c 'from datetime import datetime, timezone; print(datetime.now(timezone.utc).isoformat())'
}

codex_confirm() {
  local wt="$1" since="$2" text="$3" pid="$4" i tries="${EPIC_DISPATCH_SUBMIT_WAIT:-30}"
  [ "$tries" -ge 1 ] 2>/dev/null || tries=1
  for (( i = 0; i < tries; i++ )); do
    codex_check delivered "$wt" "$since" "$text" "$pid" && return 0
    sleep 1
  done
  codex_check delivered "$wt" "$since" "$text" "$pid"
}

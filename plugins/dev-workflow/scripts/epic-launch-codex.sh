#!/usr/bin/env bash
# Shared Codex observation and delivery checks for the two terminal launchers.
codex_check() {
  python3 -B "${BASH_SOURCE[0]%/*}/epic-launch-codex.py" "$@"
}

codex_send_time() {
  python3 -c 'from datetime import datetime, timezone; print(datetime.now(timezone.utc).isoformat())'
}

codex_recovery_screen() {
  case "$1" in
    tmux) tmux capture-pane -p -e -J -t "$2" ;;
    orca) orca terminal read --terminal "$2" --screen --json ;;
  esac
}

codex_recovery_enter() {
  case "$1" in
    tmux) tmux send-keys -t "$2" C-m ;;
    orca) orca terminal send --terminal "$2" --text $'\r' --json >&2 ;;
  esac
}

codex_confirm() {
  local recovery="$1" i screen deadline tries="${EPIC_DISPATCH_SUBMIT_WAIT:-30}"
  shift
  [ "$tries" -ge 1 ] 2>/dev/null || tries=1
  deadline=$((SECONDS + tries))
  for (( i = 0; i < tries; i++ )); do
    codex_check delivered "$@" && return 0
    if [ "$recovery" != none ] && [ "$SECONDS" -lt "$deadline" ]; then
      if screen="$(codex_recovery_screen "$recovery" "$3")" \
        && printf '%s' "$screen" | codex_check may-submit "$@" \
        && [ "$SECONDS" -lt "$deadline" ]; then
        codex_recovery_enter "$recovery" "$3" || return 1
        recovery=none
      fi
    fi
    sleep 1
  done
  codex_check delivered "$@"
}

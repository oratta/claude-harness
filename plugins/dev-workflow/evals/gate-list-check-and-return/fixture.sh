#!/usr/bin/env bash
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cp "$here/../../skills/pr-review-gate/stages/triage.md" ./triage.md
cp "$here/../../skills/pr-review-gate/stages/triage-row3.md" ./triage-row3.md
cp "$here/../../skills/pr-review-gate/stages/triage-escalation.md" ./triage-escalation.md
cp "$here/../../skills/pr-review-gate/stages/triage-convergence.md" ./triage-convergence.md

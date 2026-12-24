#!/usr/bin/env bash
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cp "$here/../../skills/pr-review-gate/stages/pass.md" ./pass.md
cp "$here/../../skills/pr-review-gate/stages/hold.md" ./hold.md
cp "$here/../../skills/pr-review-gate/stages/hold-resume.md" ./hold-resume.md
cp "$here/../../skills/pr-review-gate/stages/triage.md" ./triage.md
cp "$here/../../skills/pr-review-gate/stages/triage-nonblocking.md" ./triage-nonblocking.md
cp "$here/../../skills/pr-review-gate/stages/triage-convergence.md" ./triage-convergence.md

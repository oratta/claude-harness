#!/usr/bin/env bash
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cp "$here/../../skills/pr-review-gate/stages/gate-triage.md" ./gate-triage.md
cp "$here/../../skills/pr-review-gate/stages/gate-triage-partitions.md" ./gate-triage-partitions.md
cp "$here/../../skills/pr-review-gate/stages/review-run.md" ./review-run.md
cp "$here/../../skills/pr-review-gate/stages/reviewer-brief.md" ./reviewer-brief.md
cp "$here/../../skills/pr-review-gate/stages/triage-nonblocking.md" ./triage-nonblocking.md

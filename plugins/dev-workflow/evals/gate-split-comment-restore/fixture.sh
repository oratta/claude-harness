#!/usr/bin/env bash
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cp "$here/../../skills/pr-review-gate/stages/comment-parts.md" ./comment-parts.md
cp "$here/../../skills/pr-review-gate/stages/gate-triage.md" ./gate-triage.md
cp "$here/../../skills/pr-review-gate/stages/triage-row3.md" ./triage-row3.md

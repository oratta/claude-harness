#!/usr/bin/env bash
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cp "$here/../../skills/pr-review-gate/stages/reviewer-brief.md" ./reviewer-brief.md

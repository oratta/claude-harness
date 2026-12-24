#!/usr/bin/env bash
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cp "$here/../../skills/pr-review-gate/stages/carryover-judge.md" ./carryover-judge.md
cp "$here/../../skills/pr-review-gate/stages/carryover.md" ./carryover.md

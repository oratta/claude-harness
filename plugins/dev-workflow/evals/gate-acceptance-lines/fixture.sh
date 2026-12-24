#!/usr/bin/env bash
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cp "$here/../../skills/pr-review-gate/stages/pass.md" ./pass.md
cp "$here/../../skills/pr-review-gate/declarations.md" ./declarations.md
cp "$here/../../skills/pr-review-gate/stages/carryover.md" ./carryover.md
cp "$here/../../skills/pr-review-gate/stages/issue-approved.md" ./issue-approved.md
cp "$here/../../skills/pr-review-gate/stages/no-point-check.md" ./no-point-check.md
cp "$here/../../skills/develop/references/epic-delegation.md" ./epic-delegation.md

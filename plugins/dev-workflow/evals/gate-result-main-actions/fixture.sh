#!/usr/bin/env bash
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cp "$here/../../skills/develop/references/gate-result.md" ./gate-result.md
cp "$here/../../skills/pr-review-gate/stages/carryover-judge.md" ./carryover-judge.md
cp "$here/../../skills/pr-review-gate/stages/no-point-check.md" ./no-point-check.md
cp "$here/../../skills/pr-review-gate/stages/pass.md" ./pass.md

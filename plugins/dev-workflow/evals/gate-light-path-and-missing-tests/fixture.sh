#!/usr/bin/env bash
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cp "$here/../../skills/pr-review-gate/stages/prepare-light.md" ./prepare-light.md
cp "$here/../../skills/pr-review-gate/stages/prepare-scenario.md" ./prepare-scenario.md
cp "$here/../../skills/pr-review-gate/stages/triage-convergence.md" ./triage-convergence.md

#!/usr/bin/env bash
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cp "$here/../../skills/pr-review-gate/stages/pass.md" ./pass.md
cp "$here/../../skills/pr-review-gate/stages/hold-resume.md" ./hold-resume.md
cp "$here/../../skills/pr-review-gate/stages/triage-row3.md" ./triage-row3.md

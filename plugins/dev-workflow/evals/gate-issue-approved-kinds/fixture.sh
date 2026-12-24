#!/usr/bin/env bash
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cp "$here/../../skills/pr-review-gate/stages/issue-approved.md" ./issue-approved.md
cp "$here/../../skills/pr-review-gate/declarations.md" ./declarations.md

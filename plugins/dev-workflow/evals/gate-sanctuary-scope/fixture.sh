#!/usr/bin/env bash
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cp "$here/../../skills/pr-review-gate/declarations.md" ./declarations.md
cp "$here/../../skills/develop/references/epic-delegation.md" ./epic-delegation.md

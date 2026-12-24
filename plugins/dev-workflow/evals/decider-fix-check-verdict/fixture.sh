#!/usr/bin/env bash
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cp "$here/../../skills/develop/references/fix-check.md" ./fix-check.md
cp "$here/../../agents/decider.md" ./decider.md

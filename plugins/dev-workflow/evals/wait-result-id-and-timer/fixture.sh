#!/usr/bin/env bash
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cp "$here/../../references/subagent-waiting.md" ./subagent-waiting.md
cp "$here/../../skills/develop/references/child-background-wait.md" ./child-background-wait.md

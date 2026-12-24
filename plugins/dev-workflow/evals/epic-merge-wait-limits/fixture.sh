#!/usr/bin/env bash
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cp "$here/../../skills/develop/references/epic-merge-wait.md" ./epic-merge-wait.md
cp "$here/../../skills/develop/references/parent-merge-criteria.md" ./parent-merge-criteria.md
cp "$here/../../skills/develop/references/epic-child-stop.md" ./epic-child-stop.md

#!/usr/bin/env bash
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cp "$here/../../skills/develop/references/epic-child-stop.md" ./epic-child-stop.md
cp "$here/../../skills/develop/references/parent-pass-criteria.md" ./parent-pass-criteria.md
cp "$here/../../skills/develop/references/epic-granularity.md" ./epic-granularity.md

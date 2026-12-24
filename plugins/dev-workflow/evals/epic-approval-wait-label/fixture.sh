#!/usr/bin/env bash
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cp "$here/../../skills/develop/references/epic.md" ./epic.md
cp "$here/../../skills/develop/references/epic-granularity.md" ./epic-granularity.md

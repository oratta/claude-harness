#!/usr/bin/env bash
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cp "$here/../../skills/develop/references/roles/worker/common.md" ./common.md
cp "$here/../../skills/develop/references/roles/worker/implement.md" ./implement.md

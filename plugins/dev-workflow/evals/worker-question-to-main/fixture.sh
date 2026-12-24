#!/usr/bin/env bash
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
src="$here/../../skills/develop"
cp "$src/references/roles/worker/common.md" ./common.md
cp "$src/references/roles/worker/spec.md" ./spec.md
cp "$src/SKILL.md" ./develop.md

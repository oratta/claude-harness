#!/usr/bin/env bash
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cp "$here/../../skills/develop/SKILL.md" ./develop-skill.md
cp "$here/../../references/develop-providers/claude.md" ./provider-claude.md

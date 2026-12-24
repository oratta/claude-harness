#!/usr/bin/env bash
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cp "$here/../../skills/casting/SKILL.md" ./SKILL.md
cp "$here/../../catalog/delegation.md" ./delegation.md

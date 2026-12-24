#!/usr/bin/env bash
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cp "$here/../../skills/develop/references/handover.md" ./handover.md
cp "$here/../../skills/develop/references/decision-criteria.md" ./decision-criteria.md

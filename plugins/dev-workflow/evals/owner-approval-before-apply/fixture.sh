#!/usr/bin/env bash
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cp "$here/../../skills/memory-refresh/SKILL.md" ./memory-refresh.md
cp "$here/../../commands/synced-skills-slim.md" ./synced-skills-slim.md
cp "$here/../../skills/issueify/SKILL.md" ./issueify.md

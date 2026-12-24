#!/usr/bin/env bash
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cp "$here/../../docs/codex-develop.md" ./codex-develop-doc.md
cp "$here/../../docs/provider-compat-update.md" ./provider-compat-update.md
cp "$here/../../references/claude-role-launch.md" ./claude-role-launch.md

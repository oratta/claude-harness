#!/usr/bin/env bash
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cp "$here/../../references/codex-develop-exceptions.md" ./codex-develop-exceptions.md

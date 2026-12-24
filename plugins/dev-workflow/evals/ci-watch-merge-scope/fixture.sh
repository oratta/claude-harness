#!/usr/bin/env bash
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cp "$here/../../references/ci-watch.md" ./ci-watch.md
cp "$here/../../commands/ci-watch.md" ./ci-watch-command.md

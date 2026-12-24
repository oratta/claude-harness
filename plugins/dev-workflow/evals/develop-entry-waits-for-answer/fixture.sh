#!/usr/bin/env bash
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cp "$here/../../skills/develop/references/entry.md" ./entry.md
cp "$here/../../skills/develop/references/channel.md" ./channel.md

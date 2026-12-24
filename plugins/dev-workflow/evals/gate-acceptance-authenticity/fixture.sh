#!/usr/bin/env bash
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cp "$here/../../skills/pr-review-gate/stages/authenticity.md" ./authenticity.md
cp "$here/../../skills/pr-review-gate/stages/authenticity-conversation.md" ./authenticity-conversation.md
cp "$here/../../skills/pr-review-gate/stages/pass.md" ./pass.md

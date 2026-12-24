#!/usr/bin/env bash
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cp "$here/../../../../rules/git-commit-policy.md" ./git-commit-policy.md
cp "$here/../../../../rules/destructive-git-guard.md" ./destructive-git-guard.md

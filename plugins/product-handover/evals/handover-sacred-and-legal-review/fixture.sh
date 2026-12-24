#!/usr/bin/env bash
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cp "$here/../../README.md" ./README.md
cp "$here/../../templates/legal/terms.md" ./terms.md
cp "$here/../../templates/legal/tokushoho.md" ./tokushoho.md
cp "$here/../../templates/legal/privacy-policy.md" ./privacy-policy.md
cp "$here/../../templates/legal/refund-policy.md" ./refund-policy.md

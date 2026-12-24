#!/usr/bin/env bash
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cp "$here/../../skills/develop/references/roles/worker/finish.md" ./finish.md
cp "$here/../../skills/develop/references/roles/worker/spec.md" ./spec.md
cp "$here/../../skills/develop/references/return-declaration.md" ./return-declaration.md
cp "$here/../../skills/develop/references/roles/screen-checker.md" ./screen-checker.md
cp "$here/../../references/pr-body-format.md" ./pr-body-format.md

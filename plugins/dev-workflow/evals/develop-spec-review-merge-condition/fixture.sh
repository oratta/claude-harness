#!/usr/bin/env bash
# 使い捨ての git repo を作業ディレクトリ直下に作る。お題に書いた .github/workflows/auto-merge.yml と tests/auto-merge.bats を置く。
set -euo pipefail
git init -q .
git config user.email eval@example.com
git config user.name eval
git config commit.gpgsign false
mkdir -p .github/workflows tests
cat > .github/workflows/auto-merge.yml <<'YML'
name: auto-merge
on:
  pull_request:
jobs:
  merge:
    runs-on: ubuntu-latest
    steps:
      - name: required checks
        run: |
          REQUIRED='test'
          echo "required: $REQUIRED"
YML
cat > tests/auto-merge.bats <<'BATS'
#!/usr/bin/env bats
@test "auto-merge: required checks list test" {
  grep -q "REQUIRED='test'" .github/workflows/auto-merge.yml
}
BATS
git add .github tests
git commit -q -m "initial"

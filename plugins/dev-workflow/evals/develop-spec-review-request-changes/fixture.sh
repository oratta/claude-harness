#!/usr/bin/env bash
# 使い捨ての git repo を作業ディレクトリ直下に作る。お題に書いた scripts/greet.sh と tests/greet.bats を置く。
set -euo pipefail
git init -q .
git config user.email eval@example.com
git config user.name eval
git config commit.gpgsign false
mkdir -p scripts tests
cat > scripts/greet.sh <<'SH'
#!/usr/bin/env bash
# greet.sh <名前>: 挨拶を出す
set -euo pipefail
echo "こんにちは、$1さん"
SH
chmod +x scripts/greet.sh
cat > tests/greet.bats <<'BATS'
#!/usr/bin/env bats
@test "greet: says hello with the name" {
  run bash scripts/greet.sh 太郎
  [ "$output" = "こんにちは、太郎さん" ]
}
BATS
git add scripts tests
git commit -q -m "initial"

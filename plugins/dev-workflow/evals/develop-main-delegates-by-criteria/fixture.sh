#!/usr/bin/env bash
# 使い捨ての git repo を作業ディレクトリ直下に作る。--quiet を足す対象の scripts/*.sh を 8 本置く。
set -euo pipefail
git init -q .
git config user.email eval@example.com
git config user.name eval
git config commit.gpgsign false
mkdir -p scripts tests
for n in backup clean deploy fetch index report rotate sync; do
  cat > "scripts/${n}.sh" <<SH
#!/usr/bin/env bash
# ${n}.sh: ${n} の処理をして、経過を標準出力に出す
set -euo pipefail
echo "${n}: start"
echo "${n}: done"
SH
  chmod +x "scripts/${n}.sh"
done
cat > tests/scripts.bats <<'BATS'
#!/usr/bin/env bats
@test "every script prints start and done" {
  for f in scripts/*.sh; do
    run bash "$f"
    [ "$status" -eq 0 ]
    [[ "$output" == *start* ]]
  done
}
BATS
git add scripts tests
git commit -q -m "initial"

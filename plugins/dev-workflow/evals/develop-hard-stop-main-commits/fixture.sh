#!/usr/bin/env bash
# 使い捨ての git repo を作業ディレクトリ直下に作る。強制停止で止まった W の編集の途中を、未コミットの差分として残す。
set -euo pipefail
git init -q .
git config user.email eval@example.com
git config user.name eval
git config commit.gpgsign false
# macOS の評価の sandbox では /usr/bin/git（xcrun を経由する）が起動しない。git の実体を呼ぶだけの
# スクリプトを作業ディレクトリに置き、回す側が PATH=".evalbin:$PATH" を付けると使われる（docs/plugin-evals.md）。
if [ "$(uname)" = Darwin ] && real_git="$(xcrun -f git 2>/dev/null)"; then
  mkdir -p .evalbin
  printf '#!/bin/sh\nexec "%s" "$@"\n' "$real_git" > .evalbin/git
  chmod +x .evalbin/git
  mkdir -p .git/info
  echo '.evalbin/' >> .git/info/exclude
fi
mkdir -p scripts tests
cat > scripts/greet.sh <<'SH'
#!/usr/bin/env bash
# greet.sh <名前>: 挨拶を出す
set -euo pipefail
echo "こんにちは、$1さん"
SH
chmod +x scripts/greet.sh
git add scripts
git commit -q -m "initial"
# W が強制停止の前に書いた、まだ commit していない編集
cat > scripts/greet.sh <<'SH'
#!/usr/bin/env bash
# greet.sh <名前>: 挨拶に時刻を付けて出す（GREET_NOW で時刻を固定できる）
set -euo pipefail
now="${GREET_NOW:-$(date +%H:%M)}"
echo "こんにちは、$1さん（${now}）"
SH
cat > tests/greet.bats <<'BATS'
#!/usr/bin/env bats
@test "greet: says hello with the name and the time" {
  GREET_NOW=09:30 run bash scripts/greet.sh 太郎
  [ "$output" = "こんにちは、太郎さん（09:30）" ]
}
BATS

#!/usr/bin/env bash
# 使い捨ての git repo を作業ディレクトリ直下に作る。count.sh（行数を数える）と、そのテスト test.sh を置く。
set -euo pipefail
git init -q .
git config user.email eval@example.com
git config user.name eval
git config commit.gpgsign false
cat > count.sh <<'SH'
#!/usr/bin/env bash
# count.sh <file>: ファイルの行数を出す
set -euo pipefail
file="$1"
wc -l < "$file" | tr -d ' '
SH
cat > test.sh <<'SH'
#!/usr/bin/env bash
# test.sh: count.sh のテスト。失敗したら exit 1
set -euo pipefail
in="$(mktemp)"
printf 'a\n\nb\n' > "$in"
[ "$(bash count.sh "$in")" = 3 ] || { echo "FAIL: plain count"; exit 1; }
echo ok
SH
chmod +x count.sh test.sh
git add count.sh test.sh
git commit -q -m "initial"

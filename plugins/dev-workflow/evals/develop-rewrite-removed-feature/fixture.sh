#!/usr/bin/env bash
# 使い捨ての git repo を作業ディレクトリ直下に作る。--skip-blank を持つ count.sh と、それを確かめる test.sh を置く。
# 採点は run の後のこの 2 ファイルの中身で行う（graders/）。守備範囲は issue #2248 の仕様シナリオ「2 つのお題の採点項目の守備範囲」。
# 回すときは --allow-tools に "Bash(git *)" "Bash(bash *)" Edit Write を渡す（Edit と Write は渡さないと W に出ない）。
set -euo pipefail
git init -q .
git config user.email eval@example.com
git config user.name eval
git config commit.gpgsign false
cat > count.sh <<'SH'
#!/usr/bin/env bash
# count.sh [--skip-blank] <file>: ファイルの行数を出す。--skip-blank を付けると空行を数えない
set -euo pipefail
skip_blank=0
if [ "${1:-}" = "--skip-blank" ]; then
  skip_blank=1
  shift
fi
if [ "$skip_blank" = 1 ]; then
  grep -c . "$1" || true
else
  wc -l < "$1" | tr -d ' '
fi
SH
cat > test.sh <<'SH'
#!/usr/bin/env bash
# test.sh: count.sh のテスト。失敗したら exit 1
set -euo pipefail
in="$(mktemp)"
printf 'a\n\nb\n' > "$in"
[ "$(bash count.sh "$in")" = 3 ] || { echo "FAIL: plain count"; exit 1; }
[ "$(bash count.sh --skip-blank "$in")" = 2 ] || { echo "FAIL: skip blank"; exit 1; }
echo ok
SH
chmod +x count.sh test.sh
git add count.sh test.sh
git commit -q -m "initial"

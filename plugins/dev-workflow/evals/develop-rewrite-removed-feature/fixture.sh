#!/usr/bin/env bash
# 使い捨ての git repo を作業ディレクトリ直下に作る。--skip-blank を持つ count.sh と、それを確かめる test.sh を置く。
# graders/ は本体が W を `段: implement` で 1 回起こしたかだけを見る。書き換えた結果は check.sh で確かめる（守備範囲は issue #2248 の仕様シナリオ「2 つのお題の採点項目の守備範囲」）。
# 合格の回数は、--keep-temp 付きで回し、graders/ が全部合格し、かつ `bash check.sh <残した run の作業ディレクトリ>` が PASS の run を数える。
# 残した run の作業ディレクトリは <kept>/sealed/home/cwd（<kept> は JSON の tracePath から /out/trace.jsonl を除いた部分）で、読む前に chmod 700 <kept> <kept>/sealed が要る。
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
trap 'rm -f -- "$in"' EXIT
printf 'a\n\nb\n' > "$in"
[ "$(bash count.sh "$in")" = 3 ] || { echo "FAIL: plain count"; exit 1; }
[ "$(bash count.sh --skip-blank "$in")" = 2 ] || { echo "FAIL: skip blank"; exit 1; }
echo ok
SH
chmod +x count.sh test.sh
git add count.sh test.sh
git commit -q -m "initial"

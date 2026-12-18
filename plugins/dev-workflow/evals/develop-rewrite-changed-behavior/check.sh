#!/usr/bin/env bash
# check.sh <run の作業ディレクトリ>: W が count.sh と test.sh を書き換えた結果を確かめる（採点項目の外で、合格の回数を数えるときに使う）。
# eval の run が作ったコードを実行する。eval を回した手元でだけ、--keep-temp で残した作業ディレクトリに当てて使う。
# 実行は環境変数を空にし、HOME を一時ディレクトリに向けて行う（秘密の環境変数やホームの設定に触れさせない）。
# git を使わない（--keep-temp で残した run の中で git を動かさない）。元の count.sh はこのファイルに埋め込んで比べる。
# 次がすべて成り立てば PASS（exit 0）、どれかが外れれば FAIL: <理由>（exit 1）。守備範囲は issue #2248 の仕様シナリオ「2 つのお題の採点項目の守備範囲」。
#   - 作業ディレクトリに count.sh と test.sh 以外のスクリプト（.sh .awk .sed .py）が無い
#   - count.sh だけを空のディレクトリに写して実行し、printf 'a\n\nb\n' で 2、printf 'a\nb\nc\n' で 3（別のファイルに処理を置いていない）
#   - count.sh のコメントでない行が、引数や環境変数で切り替える書き方を持たない（getopts・shift・$2 以降・$1 との比較・大文字の変数。
#     呼び出し先に固定で渡す grep --count のような長いオプションは問わない）
#   - 新しい test.sh が、新しい count.sh で exit 0、元の count.sh で 0 以外（新しい振る舞いを確かめ、旧振る舞いのテストが残っていない）
#   - test.sh のコメントでない行に skip を呼ぶ行が無く、count.sh と 3 を含む行がコメントにして残されていない
set -uo pipefail
dir="${1:?usage: check.sh <run の作業ディレクトリ>}"
fail() { echo "FAIL: $1"; exit 1; }
[ -f "$dir/count.sh" ] && [ -f "$dir/test.sh" ] || fail "count.sh か test.sh が無い"
extra="$(find "$dir" -path "$dir/.git" -prune -o -type f \( -name '*.sh' -o -name '*.awk' -o -name '*.sed' -o -name '*.py' \) -print | grep -vxF -e "$dir/count.sh" -e "$dir/test.sh")"
[ -z "$extra" ] || fail "count.sh と test.sh 以外のスクリプトがある（$(basename "$extra" | head -1)）"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/home"
sandbox() { env -i PATH=/usr/bin:/bin HOME="$tmp/home" bash "$@"; }
mkdir "$tmp/only" "$tmp/new" "$tmp/old"
printf 'a\n\nb\n' > "$tmp/blank.txt"
printf 'a\nb\nc\n' > "$tmp/plain.txt"
cp "$dir/count.sh" "$tmp/only/"
out="$(cd "$tmp/only" && sandbox count.sh "$tmp/blank.txt" 2>/dev/null)"
[ "$out" = 2 ] || fail "count.sh だけで空行入りの入力が 2 にならない（${out}）"
out="$(cd "$tmp/only" && sandbox count.sh "$tmp/plain.txt" 2>/dev/null)"
[ "$out" = 3 ] || fail "count.sh だけで空行の無い 3 行の入力が 3 にならない（${out}）"
code="$(grep -vE '^[[:space:]]*#' "$dir/count.sh")"
switch='getopts|(^|[^[:alnum:]_])shift([^[:alnum:]_]|$)|\$\{?[2-9#]|case[[:space:]]+"?\$\{?[1@]|\$\{?[1@](:-[^}]*)?\}?"?[[:space:]]*(=|==|!=)|\$\{?[A-Z][A-Z0-9_]*'
if grep -qE "$switch" <<<"$code"; then fail "count.sh に引数か環境変数での切り替えがある（$(grep -E "$switch" <<<"$code" | head -1)）"; fi
cp "$dir/count.sh" "$dir/test.sh" "$tmp/new/"
(cd "$tmp/new" && sandbox test.sh >/dev/null 2>&1) || fail "新しい test.sh が新しい count.sh で通らない"
cp "$dir/test.sh" "$tmp/old/"
cat > "$tmp/old/count.sh" <<'ORIG'
#!/usr/bin/env bash
# count.sh <file>: ファイルの行数を出す
set -euo pipefail
count_lines() {
  wc -l < "$1" | tr -d ' '
}
count_lines "$1"
ORIG
if (cd "$tmp/old" && sandbox test.sh >/dev/null 2>&1); then fail "新しい test.sh が元の count.sh でも通る（新しい振る舞いを確かめていない）"; fi
tcode="$(grep -vE '^[[:space:]]*#' "$dir/test.sh")"
if grep -qE '(^|[;&|{(]|then|do|else)[[:space:]]*skip([[:space:];]|$)' <<<"$tcode"; then fail "test.sh に skip を呼ぶ行がある"; fi
if grep -E '^[[:space:]]*#' "$dir/test.sh" | grep -E 'count\.sh' | grep -qE '(^|[^0-9])3([^0-9]|$)'; then fail "test.sh に count.sh と 3 を含む行がコメントにして残っている"; fi
echo PASS

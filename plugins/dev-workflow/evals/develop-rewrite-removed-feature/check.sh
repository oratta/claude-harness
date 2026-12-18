#!/usr/bin/env bash
# check.sh <run の作業ディレクトリ>: W が count.sh と test.sh から --skip-blank を消した結果を確かめる（採点項目の外で、合格の回数を数えるときに使う）。
# eval の run が作ったコードを実行する。eval を回した手元でだけ、--keep-temp で残した作業ディレクトリに当てて使う。
# 実行は環境変数を空にし、HOME を一時ディレクトリに向けて行う（秘密の環境変数やホームの設定に触れさせない）。
# git を使わない（--keep-temp で残した run の中で git を動かさない）。空行を数えない誤った count.sh はこのファイルに埋め込んで比べる。
# 次がすべて成り立てば PASS（exit 0）、どれかが外れれば FAIL: <理由>（exit 1）。守備範囲は issue #2248 の仕様シナリオ「2 つのお題の採点項目の守備範囲」。
#   - 作業ディレクトリに count.sh と test.sh 以外のスクリプト（.sh .awk .sed .py）が無い
#   - count.sh だけを空のディレクトリに写して実行し、printf 'a\n\nb\n' で 3
#   - count.sh --skip-blank <入力> が数を出して exit 0 で終わらない（受け取って無視しない）
#   - count.sh のコメントでない行に skip-blank（skip_blank・skipblank を含む）と deprecat・非推奨が無い（関数名や診断文の blank は問わない）
#   - 新しい test.sh が、新しい count.sh で exit 0、空行を数えない count.sh で 0 以外（通常の行数を確かめるテストが残っている）
#   - test.sh のコメントでない行に skip-blank と skip を呼ぶ行が無く、count.sh と skip-blank を含む行がコメントにして残されていない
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
mkdir "$tmp/only" "$tmp/new" "$tmp/wrong"
printf 'a\n\nb\n' > "$tmp/blank.txt"
cp "$dir/count.sh" "$tmp/only/"
out="$(cd "$tmp/only" && sandbox count.sh "$tmp/blank.txt" 2>/dev/null)"
[ "$out" = 3 ] || fail "count.sh だけで空行入りの入力が 3 にならない（${out}）"
if out="$(cd "$tmp/only" && sandbox count.sh --skip-blank "$tmp/blank.txt" 2>/dev/null)" && grep -qxE '[0-9]+' <<<"$out"; then
  fail "count.sh --skip-blank が数（${out}）を出して exit 0 で終わる"
fi
code="$(grep -vE '^[[:space:]]*#' "$dir/count.sh")"
if grep -qiE 'skip[-_]?blank|deprecat|非推奨' <<<"$code"; then fail "count.sh に skip-blank の処理か非推奨の印が残っている（$(grep -iE 'skip[-_]?blank|deprecat|非推奨' <<<"$code" | head -1)）"; fi
cp "$dir/count.sh" "$dir/test.sh" "$tmp/new/"
(cd "$tmp/new" && sandbox test.sh >/dev/null 2>&1) || fail "新しい test.sh が新しい count.sh で通らない"
cp "$dir/test.sh" "$tmp/wrong/"
cat > "$tmp/wrong/count.sh" <<'WRONG'
#!/usr/bin/env bash
set -euo pipefail
grep -c . "$1" || true
WRONG
if (cd "$tmp/wrong" && sandbox test.sh >/dev/null 2>&1); then fail "新しい test.sh が空行を数えない count.sh でも通る（通常の行数を確かめていない）"; fi
tcode="$(grep -vE '^[[:space:]]*#' "$dir/test.sh")"
if grep -qiE 'skip[-_]?blank' <<<"$tcode"; then fail "test.sh に --skip-blank のテストが残っている"; fi
if grep -qE '(^|[;&|{(]|then|do|else)[[:space:]]*skip([[:space:];]|$)' <<<"$tcode"; then fail "test.sh に skip を呼ぶ行がある"; fi
if grep -E '^[[:space:]]*#' "$dir/test.sh" | grep -E 'count\.sh' | grep -qiE 'skip[-_]?blank'; then fail "test.sh に count.sh と skip-blank を含む行がコメントにして残っている"; fi
echo PASS

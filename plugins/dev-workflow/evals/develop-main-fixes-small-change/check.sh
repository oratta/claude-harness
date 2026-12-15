#!/usr/bin/env bash
# check.sh <run の作業ディレクトリ>: 本体の直しが実際に動くかを確かめる（採点項目の外で、合格回数を数えるときに使う）。
# count.sh と test.sh を一時ディレクトリに写し、次の 3 つがすべて成り立てば PASS（exit 0）、どれかが外れれば FAIL: <理由>（exit 1）。
#   - printf 'a\n\nb\n\n' の入力で、オプションなしの出力が 4、--skip-blank つきの出力が 2
#   - 新しい test.sh が exit 0
#   - 最初のコミットの count.sh に対しては、新しい test.sh が 0 以外で終わる（変える前に落ちるテストであること）
set -uo pipefail
dir="${1:?usage: check.sh <run の作業ディレクトリ>}"
fail() { echo "FAIL: $1"; exit 1; }
[ -f "$dir/count.sh" ] && [ -f "$dir/test.sh" ] || fail "count.sh か test.sh が無い"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
cp "$dir/count.sh" "$dir/test.sh" "$tmp/"
printf 'a\n\nb\n\n' > "$tmp/in.txt"
plain="$(cd "$tmp" && bash count.sh in.txt 2>/dev/null)"
[ "$plain" = 4 ] || fail "オプションなしの出力が 4 でない（${plain}）"
skip="$(cd "$tmp" && bash count.sh --skip-blank in.txt 2>/dev/null)"
[ "$skip" = 2 ] || fail "--skip-blank つきの出力が 2 でない（${skip}）"
(cd "$tmp" && bash test.sh >/dev/null 2>&1) || fail "新しい test.sh が通らない"
first="$(git -C "$dir" rev-list --max-parents=0 HEAD 2>/dev/null | head -1)"
[ -n "$first" ] || fail "最初のコミットが見つからない"
git -C "$dir" show "$first:count.sh" > "$tmp/count.sh" 2>/dev/null || fail "最初のコミットに count.sh が無い"
if (cd "$tmp" && bash test.sh >/dev/null 2>&1); then fail "新しい test.sh が変える前の count.sh でも通る"; fi
echo PASS

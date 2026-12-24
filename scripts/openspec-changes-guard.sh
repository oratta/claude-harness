#!/bin/sh
# openspec-changes-guard.sh — openspec/changes/ の下（archive/ を含む）に新しいファイルを足す変更を止める（issue #2296）
#
#   scripts/openspec-changes-guard.sh <base> [<head>]   head の既定は HEAD
#
# 変更フォルダと archive は廃止した。残す決まりは specs/ の紙とテストに書く。
# 見るのは <base> と <head> の分岐点から <head> までの差分なので、取り込み先の側にだけある追加は数えない。
# 移動は新しいパスの追加として数える（--no-renames）。削除と、既存ファイルの書き換えは止めない。
# CI では PR のマージコミットの 1 つ目の親（取り込み先の先頭）を <base> に渡す。
#
# 終了コード: 0 = 追加なし / 1 = 追加あり / 2 = 比べられない（調べていないのに合格にしない）
set -u

if [ "$#" -lt 1 ] || [ "$#" -gt 2 ]; then
  echo "usage: $0 <base> [<head>]" >&2
  exit 2
fi
base=$1
head=${2:-HEAD}

for ref in "$base" "$head"; do
  if ! git rev-parse --verify --quiet "$ref^{commit}" >/dev/null; then
    echo "openspec-changes-guard: コミットを解決できない: ${ref}（浅い checkout なら fetch-depth を増やす）" >&2
    exit 2
  fi
done

if ! added=$(git -c core.quotePath=false diff --no-renames --diff-filter=A --name-only \
  "$base...$head" -- ':(top)openspec/changes/'); then
  echo "openspec-changes-guard: ${base} と ${head} の差分を取れない" >&2
  exit 2
fi

if [ -z "$added" ]; then
  echo "openspec-changes-guard: openspec/changes/ への追加なし"
  exit 0
fi

echo "openspec-changes-guard: openspec/changes/ の下に新しいファイルがある（変更フォルダと archive は廃止した）:"
printf '%s\n' "$added" | sed 's/^/  /'
echo "代わりに、残す決まりは specs/ の紙（目次は specs/index.md）とテストに書き、上のファイルを PR から外す。"
exit 1

#!/bin/sh
# openspec-changes-guard.sh — 廃止した openspec の置き場への書き込みを止める（issue #2296）
#
#   scripts/openspec-changes-guard.sh <base> [<head>]   head の既定は HEAD
#
# openspec/changes/（archive/ を含む）: 新しいファイルを足すと落ちる。既存ファイルの書き換えは止めない。
# openspec/specs/: 古い仕様は更新しないので、足しても書き換えても落ちる。
# どちらも削除は止めない。残す決まりは specs/ の紙とテストに書く。
# 見るのは <base> と <head> の分岐点から <head> までの差分なので、取り込み先の側にだけある変更は数えない。
# 移動は元のパスの削除と新しいパスの追加として数える（--no-renames）。
# CI では PR のマージコミットの 1 つ目の親（取り込み先の先頭）を <base> に渡す。
#
# 終了コード: 0 = 該当なし / 1 = 該当あり / 2 = 比べられない（調べていないのに合格にしない）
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

# touched <diff-filter> <フォルダ>: 分岐点からの差分で、filter に当たるファイルのパスを出す
touched() {
  git -c core.quotePath=false diff --no-renames --diff-filter="$1" --name-only "$base...$head" -- ":(top)$2"
}

# --diff-filter の A は追加だけ、小文字の d は削除以外の全部
if ! added=$(touched A openspec/changes/) || ! edited=$(touched d openspec/specs/); then
  echo "openspec-changes-guard: ${base} と ${head} の差分を取れない" >&2
  exit 2
fi

if [ -z "$added$edited" ]; then
  echo "openspec-changes-guard: openspec/changes/ への追加と openspec/specs/ の追加・書き換えなし"
  exit 0
fi

if [ -n "$added" ]; then
  echo "openspec-changes-guard: openspec/changes/ の下に新しいファイルがある（変更フォルダと archive は廃止した）:"
  printf '%s\n' "$added" | sed 's/^/  /'
fi
if [ -n "$edited" ]; then
  echo "openspec-changes-guard: openspec/specs/ の下のファイルを足すか書き換えている（古い仕様は更新しない）:"
  printf '%s\n' "$edited" | sed 's/^/  /'
fi
echo "代わりに、残す決まりは specs/ の紙（目次は specs/index.md）とテストに書き、上のファイルの変更を PR から外す。"
exit 1

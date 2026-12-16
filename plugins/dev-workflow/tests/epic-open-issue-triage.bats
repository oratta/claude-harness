#!/usr/bin/env bats
# #1373: 子を起動する前に、同じ問題を扱う開いた issue を探して振り分ける手順が epic.md にある。
# 守備範囲: 節の有無・位置・3 択・コメントの書式と例を拾う。手順の文の読み違えは PR レビューで見る。

setup() {
  EPIC="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)/skills/develop/references/epic.md"
  SECTION="$(awk '/^### 開いた issue の振り分け/{f=1; print; next} f && /^##+ /{exit} f' "$EPIC")"
}

has() { printf '%s\n' "$SECTION" | grep -qF -- "$1"; }

@test "epic.md: section exists as step 0 before launch" {
  [ -n "$SECTION" ]
  has '手順 0'
  has '手順 1'
  has '`launch`'
}

@test "epic.md: section precedes the reading table" {
  s=$(grep -n '^### 開いた issue の振り分け' "$EPIC" | cut -d: -f1)
  r=$(grep -n '^### 読むもの' "$EPIC" | cut -d: -f1)
  [ -n "$s" ] && [ "$s" -lt "$r" ]
}

@test "epic.md: runs on creation and on first run" {
  has 'エピックを作るとき'
  has '/develop <エピック番号>'
}

@test "epic.md: three dispositions" {
  has '子に加える'
  has '依存を張る'
  has '外す（理由つき）'
}

@test "epic.md: comment format headings" {
  printf '%s\n' "$SECTION" | grep -qx '開いた issue の振り分け:'
  printf '%s\n' "$SECTION" | grep -qx '加えた子:'
  printf '%s\n' "$SECTION" | grep -qx '依存:'
  printf '%s\n' "$SECTION" | grep -qx '外した:'
}

@test "epic.md: comment example has number and reason per category" {
  n=$(printf '%s\n' "$SECTION" | grep -cE '^- #[0-9]+.* — .+')
  [ "$n" -ge 3 ]
}

@test "epic.md: posted to epic and not redone on resume" {
  has 'エピックにコメント'
  has 'やり直さない'
}

@test "epic.md: open issue listing is not cut at the gh default of 30" {
  has 'gh issue list --state open --limit 1000'
}

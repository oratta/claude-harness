#!/usr/bin/env bats
# #1578: 子を launch する前に、同じ箇所を触る子どうしの順番を決める手順が epic.md にある。
# 守備範囲: 節の有無・基準・手順 3・4 と epic-loop.md からの接続を拾う。手順の文の読み違えは PR レビューで見る。

setup() {
  REF="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)/skills/develop/references"
  SECTION="$(awk '/^### 回し方: 同じ箇所を触る子の順番/{f=1; print; next} f && /^##+ /{exit} f' "$REF/epic.md")"
}

has() { printf '%s\n' "$SECTION" | grep -qF -- "$1"; }

@test "epic.md: section checks overlap before launch" {
  [ -n "$SECTION" ]
  has '`launch` に渡す前'
  has '重なる'
}

@test "epic.md: overlapping pair gets a dependency with evidence on the epic" {
  has 'blocked_by'
  has 'エピックにコメント'
  has 'どの箇所が重なるか'
}

@test "epic.md: different processing in the same file gets no dependency" {
  printf '%s\n' "$SECTION" | grep -F '別の処理' | grep -qF '依存を張らない'
}

@test "epic.md: relaunch in steps 3 and 4 goes through the check" {
  has '手順 3・4'
}

@test "epic-loop.md: start of the loop points at the check" {
  grep -qF '回し方: 同じ箇所を触る子の順番' "$REF/epic-loop.md"
}

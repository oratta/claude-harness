#!/usr/bin/env bats
# #2063: エピックは、配布版を別の確認機で確かめる子を最後に置き、確かめてから閉じる。
# 守備範囲: 作り方と完了条件の節に決まりの文があることを拾う。文の読み違えは PR レビューで見る。

setup() {
  REF="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)/skills/develop/references"
  MAKE="$(awk '/^### 作り方/{f=1; print; next} f && /^##+ /{exit} f' "$REF/epic.md")"
  DONE="$(awk '/^### 完了条件/{f=1; print; next} f && /^##+ /{exit} f' "$REF/epic.md")"
}

make_has() { printf '%s\n' "$MAKE" | grep -qF -- "$1"; }
done_has() { printf '%s\n' "$DONE" | grep -qF -- "$1"; }

@test "epic.md: creation requires a last child that verifies the release" {
  make_has '最後の子'
  make_has '開発機と別の確認機'
  make_has '子ごとの実機確認は開発機'
  make_has 'マイルストーン'
}

@test "epic.md: a missing last child is found by a check on the epic body" {
  make_has '`配布の確認の子: #N`'
  make_has 'どちらの行も無い'
  make_has '子の一覧にあるかも照らし'
}

@test "epic.md: exemption is written with a reason" {
  make_has '製品の配布を伴わないエピック'
  make_has '`配布の確認: 対象外 — <理由>`'
}

@test "epic.md: the epic is closed only after the release is verified" {
  done_has '配布版の確認'
  done_has '閉じない'
  done_has '全実装子の変更を含むか'
  done_has 'やり直す'
}

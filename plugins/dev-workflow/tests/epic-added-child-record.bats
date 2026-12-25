#!/usr/bin/env bats
# エピックの途中で足された子を、再開した親でも見分けるための記録と照合（#1785）

setup() {
  REF="$BATS_TEST_DIRNAME/../skills/develop/references"
  RECORD="$(grep -F '親が起動してよいのは、回し始めに挙がっていた子と主が起動を承認した子だけ' "$REF/epic.md")"
  CHECK="$(awk '/^\*\*足された子の記録との照合\*\*/{reading=1; print; next} reading && /^\*\*/{exit} reading' "$REF/epic-loop.md")"
}

has_all() {
  local text="$1" token; shift
  for token in "$@"; do
    grep -qF -- "$token" <<<"$text" || { echo "missing: $token"; return 1; }
  done
}

@test "epic.md records a waiting line for an added child before asking the owner" {
  has_all "$RECORD" '知った時点で、主に聞く前にエピックへ' '`起動待ち（主の判断待ち）: #<N>`'
}

@test "epic.md records the owner approval before launch" {
  has_all "$RECORD" '主の承認を受けたら' '`launch` の前に' '`起動の承認: #<N>`'
}

@test "epic-loop.md checks the record and the approval on resume and before launch" {
  has_all "$CHECK" '再開時・各 `launch`・W の起動前に' \
    '`起動待ち（主の判断待ち）: #<N>`' '`起動の承認: #<N>`' '`親の判断: 子 #<N> を起動した`' \
    'OWNER' 'MEMBER' 'COLLABORATOR' '`launch`・W の起動を保留する'
}

@test "epic-loop.md finds children the parent did not create and asks the owner" {
  has_all "$CHECK" 'sub_issues' 'ゲート役が作った子' '本文の子の一覧に無い' '`合流: 新しい子 #<N>`' '`起動待ち` を記録して主に聞く'
}

@test "epic-loop.md does not stop launched or initial children" {
  has_all "$CHECK" '起動済み・開始時の子は止めない'
}

@test "epic-multirepo.md qualifies the waiting and approval lines with the child repository" {
  local row
  row="$(grep -F '| エピックへのコメント `起動待ち（主の判断待ち）: #N`' "$REF/epic-multirepo.md")"
  has_all "$row" '`起動の承認: #N`' \
    '`起動待ち（主の判断待ち）: <owner>/<repo>#N`' '`起動の承認: <owner>/<repo>#N`' \
    '`親の判断: 子 <owner>/<repo>#N を起動した`' '`合流: 新しい子 <owner>/<repo>#N`' \
    '照合も `<owner>/<repo>#N` の形の行で行う' 'epic-loop.md' \
    '番号だけの `合流: 新しい子 #N` は、同じ番号の別のリポジトリの子にも当てる'
}

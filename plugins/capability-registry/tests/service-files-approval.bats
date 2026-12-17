#!/usr/bin/env bats
#
# サービス別ファイルの「ブラウザ必須の例外」は、購入・課金・OAuth 承認を
# ログインのあとも主の承認を得てから押すと書く（#2155）

@test "service files: exceptions section requires owner approval before purchases" {
  dir="${BATS_TEST_DIRNAME}/../skills/capability-registry"
  for f in github stripe supabase vercel; do
    run bash -c "grep -A3 '^## ブラウザ必須の例外' '$dir/$f.md' | grep '購入' | grep -q '承認'"
    [ "$status" -eq 0 ] || { echo "$f.md に購入と承認を含む行が無い"; return 1; }
  done
}

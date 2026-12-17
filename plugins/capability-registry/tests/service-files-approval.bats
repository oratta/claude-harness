#!/usr/bin/env bats
#
# サービス別ファイルの「ブラウザ必須の例外」は、購入・課金・OAuth 承認を
# ログインのあとも主の承認を得てから押すと、見出しの次の行に書く（#2155）

@test "service files: line right after the exceptions heading requires owner approval before purchases" {
  dir="${BATS_TEST_DIRNAME}/../skills/capability-registry"
  for f in github stripe supabase vercel; do
    line="$(grep -A1 '^## ブラウザ必須の例外' "$dir/$f.md" | tail -n 1)"
    case "$line" in *購入*) ;; *) echo "$f.md: 見出しの次の行に「購入」が無い"; return 1 ;; esac
    case "$line" in *"主の承認を得る"*) ;; *) echo "$f.md: 見出しの次の行に「主の承認を得る」が無い"; return 1 ;; esac
  done
}

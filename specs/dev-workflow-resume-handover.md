# dev-workflow の引き継ぎからの再開

## 目的

主の返事を待って止まった作業を、新しいセッションの本体が記録先の引き継ぎから続けるための決まり。

## 壊してはいけない決まり

- 再開した本体は、どの役割も起こす前に、起動アカウントの消費記録の印を付けた `develop 開始（引き継ぎから再開）` を記録先に投稿する（読み取り側が前のアカウントの消費として数えないため）。テスト: plugins/dev-workflow/tests/develop-handover.bats「resume (#1538): step 1 posts the develop start comment with the launching account before any role」

## 守らないもの

- 本体が手順どおり実際に投稿したか（手順書の文だけを検査する）

## 入口

- plugins/dev-workflow/skills/develop/references/handover.md

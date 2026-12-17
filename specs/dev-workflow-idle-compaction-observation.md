# dev-workflow の idle compaction の観測収集

## 目的

idle compaction の実機観測の結果を、確かめていない条件のまま `observed` と読まないための決まり。

## 壊してはいけない決まり

- idle の行区間が空（S と E が同じ）なら、他の条件が揃っていても unverified にする。テスト: plugins/dev-workflow/tests/idle-compaction-observation.bats「idle: an empty interval stays unverified」
- 開始時の会話量を判定に使うのは idle だけで、normal-compact は計測不能でも他の条件が揃えば observed にする。テスト: plugins/dev-workflow/tests/idle-compaction-observation.bats「normal-compact: start context is auxiliary and may be unmeasurable」 テスト: plugins/dev-workflow/tests/idle-compaction-observation.bats「context: no usage is unknown, never zero」
- 親の前後・反映方法と子の起動引数は補助申告で、判定に使わない。idle と config は実効値の確認結果で決め、normal-compact は実効値を判定に使わない。テスト: plugins/dev-workflow/tests/idle-compaction-observation.bats「auxiliary: child argument does not decide, effective value does」 テスト: plugins/dev-workflow/tests/idle-compaction-observation.bats「auxiliary: missing parent declarations do not block a confirmed config」
- 解析できない深さの入れ子の JSON は、traceback でなく固定原因（unreadable-metadata / invalid-transcript）で扱う。テスト: plugins/dev-workflow/tests/idle-compaction-observation.bats「failures: deeply nested metadata JSON uses the fixed error」 テスト: plugins/dev-workflow/tests/idle-compaction-observation.bats「failures: deeply nested transcript JSON is an invalid transcript」

## 守らないもの

- 実行者が申告した時刻・位置・実効値の真偽
- 指定されたログが実際に対象セッションのものか

## 入口

- plugins/dev-workflow/scripts/idle-compaction-observation.py
- plugins/dev-workflow/skills/develop/references/idle-compaction-observation.md

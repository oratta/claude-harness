## ADDED Requirements

### Requirement: thread/start の遅延を有限の期限で待つ
worker は thread/start の待ち時間を実測して上限と根拠を記録し、二十秒の応答を rpc_timeout にせず受け取れなければならない（MUST）。無応答では記録した有限上限で rpc_timeout として停止し、自動再送してはならない（MUST NOT）。既存の中断・終了・account 固定と他 RPC の期限を維持しなければならない（MUST）。

守備範囲: 入力元は thread/start の送信と応答の単調時刻、停止要求と既存の残り予算。遅い応答の早期打切りと無限待ちを防ぐ。上限内の遅延は通す。並行数を原因と断定せず、将来の全ての負荷を成功させることを完了条件にしない。

#### Scenario: 二十秒で応答する server
- **WHEN** fake app-server が thread/start へ二十秒後に応答し、後続の turn は正常終了する
- **THEN** worker は rpc_timeout を返さず完了し、要求と実効値・thread/turn と結果の既存契約を維持する

#### Scenario: 応答が無い server
- **WHEN** fake app-server が thread/start に応答しない
- **THEN** 記録した上限で rpc_timeout を返し、server を終了・回収する。同じ要求を自動で再送しない

#### Scenario: 待っている間に中断する
- **WHEN** thread/start の待機中に停止要求または呼出元の終了を受ける
- **THEN** 通常の停止猶予と残り時間を優先し、thread/start の延長を理由に process を残さない

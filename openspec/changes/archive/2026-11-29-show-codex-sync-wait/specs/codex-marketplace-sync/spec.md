## ADDED Requirements

### Requirement: Codex marketplace の待ちと終了を利用者に知らせる

`sync.sh` は、呼び出す Codex marketplace list / upgrade の待ちが始まる前に、Codex marketplace の更新対象確認中または更新中であること、配線はそのあとに始まること、止める操作は Ctrl-C であることを知らせなければならない（MUST）。通知は `[harness-sync]` 形式で stderr に出し、非端末でも省略してはならない（MUST NOT）。成功時は更新完了、対象なしは確認完了と更新省略、失敗時は既存警告で待ちの終了を伝えなければならない（MUST）。CLI 不在で list を呼ばない場合は待ち表示を出してはならない（MUST NOT）。

#### Scenario: list が返らない間も理由を知る
- **WHEN** CLI と jq があり manifest が有効で、list が結果を返さず待っている
- **THEN** list 開始前に stderr へ Codex marketplace の更新対象確認中、配線はそのあと、Ctrl-C で止められる旨が表示済みで、配線はまだ始まらない

#### Scenario: 対象の更新を待ってから完了を知る
- **WHEN** list が同名の Git 登録を返し、upgrade が待機後に有効な JSON と空の errors で成功する
- **THEN** upgrade 開始前に対象名付きの Codex marketplace 更新中、配線はそのあと、Ctrl-C の案内が stderr に出ている
- **AND** 成功結果の検証後に更新完了と配線へ進む旨が stderr に出て、既存の配線を行い終了コード 0 になる

#### Scenario: 対象が無い場合は確認だけを完了する
- **WHEN** list が同名の Git 登録を含まない（未登録、local のみ、他名の Git 登録を含む）
- **THEN** list 前の確認中と返却後の確認完了・更新対象なし・配線へ進む旨だけを通知し、upgrade は呼ばず、その更新中・更新完了表示も出さない
- **AND** 配線に別のエラーが無ければ警告なしで終了コード 0 になる

#### Scenario: CLI を呼ぶ前に省略または失敗する
- **WHEN** CLI が無い、jq が無い、または manifest の名前を取得できない
- **THEN** Codex の待ち表示は出ず、CLI 不在は静かに配線を続け、jq / manifest の失敗は従来の警告と非0終了を保つ

#### Scenario: 失敗を更新完了と表示しない
- **WHEN** list / upgrade が非0、list / upgrade の JSON が不正、または upgrade の errors が非空になる
- **THEN** 呼出前の待ち表示に続く既存警告で失敗と配線続行が分かり、更新完了表示は出ず、配線を続け非0で終える

#### Scenario: 非端末でも待ちの記録を残す
- **WHEN** stdout / stderr を別ファイルへリダイレクトし、対象 Git 登録への `sync.sh --no-pull` が成功する
- **THEN** 確認中・更新中・更新完了と案内は stderr の記録に残り、進捗通知は stdout に混ざらず、Codex 更新後に配線する順序を保つ

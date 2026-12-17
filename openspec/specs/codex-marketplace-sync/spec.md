# codex-marketplace-sync Specification

## Purpose
marketplace dir 側の sync.sh で Codex の Git marketplace と導入済みキャッシュを更新し、main 更新後も古い develop や変換済み command skill を読み続ける状態を解消する。

## Requirements

### Requirement: 登録済み Git marketplace の導入済みキャッシュを更新する

`scripts/sync.sh` は、実行元 manifest と同名の Codex Git marketplace が登録されている場合、その marketplace を更新し、設定済み dev-workflow のキャッシュも更新しなければならない（MUST）。既存の登録元・ref・プラグイン有効無効設定を保持し、未登録 marketplace の追加や未設定プラグインの有効化をしてはならない（MUST NOT）。Codex の格納先は `CODEX_HOME`、未設定なら `$HOME/.codex` に従う。

#### Scenario: 古い develop が main と一致する
- **WHEN** 同じリポジトリの main を指す Git 登録と enabled な dev-workflow の古いキャッシュがあり、main の更新後に marketplace dir 側の sync.sh を実行する
- **THEN** 終了コードは 0 で、snapshot とキャッシュの `skills/develop/SKILL.md` が更新後の main とバイト一致する

#### Scenario: 繰り返しても設定を変えない
- **WHEN** 更新済み状態で再実行する（対象と無関係な marketplace や disabled な設定も存在する）
- **THEN** 成功し、登録元・ref・有効無効設定が保たれ、無関係な marketplace を更新しない

### Requirement: 移行済み command skill も現行ソースから更新する

同期は `.codex-plugin/migrated-command-skills` を含む導入済み dev-workflow を現行ソースから再生成し、削除された command 由来の古い skill を残してはならない（MUST NOT）。キャッシュの version ディレクトリ名や plugin.json への version 追加を鮮度の根拠にしてはならない（MUST NOT）。

#### Scenario: command の変更と削除を反映する
- **WHEN** キャッシュに旧 command の移行スキルがあり、main でその command を削除し、別の command の本文を更新したあと sync.sh を実行する
- **THEN** 削除分の移行スキルは無く、残る command の移行スキルは更新後の本文を含み、native develop も main と一致する

### Requirement: 対象の選択と更新失敗を既存配線と両立する

CLI 未導入または対象の Git 登録が無い場合、Codex 更新を省略し既存配線を続けなければならない（MUST）。CLI がある場合の manifest/CLI JSON の読取・形式エラー、list/upgrade の失敗、upgrade 結果の errors 非空は警告し非0で終え、配線は可能な範囲で継続しなければならない（MUST）。`--no-pull` は実行元/overlay の pull を省略するが、Codex の別 snapshot の更新は省略しない（MUST）。

守備範囲: 入力は実行元 manifest と利用者が登録した marketplace を列挙・更新する CLI の JSON。拾う誤りは名前/種別の選択不能、JSON 不正と明示された更新失敗。正しい形式の local 登録や対象なしは省略として通す。Git ref の意図や skill 本文の意味は検査しない。入力のあらゆる穴を塞ぐことは完了条件にしない。

#### Scenario: Codex を使わない環境
- **WHEN** CLI が無い、または list が対象 Git 登録を含まない（local 登録だけの場合を含む）
- **THEN** Codex 設定やキャッシュを追加変更せず、配線に別のエラーが無ければ警告なしで終了コード 0

#### Scenario: 更新失敗を成功扱いしない
- **WHEN** list/upgrade が非0、JSON が不正、または upgrade が exit 0 でも errors が非空になる
- **THEN** 警告して終了コードを非0にし、公開 rules/output-styles の配線は行う

#### Scenario: pull 済みの呼出元からも Codex を更新する
- **WHEN** `sync.sh --no-pull` を対象 Git 登録がある環境で実行する
- **THEN** 実行元/overlay の git pull は呼ばず、Codex marketplace とキャッシュは更新する

### Requirement: main との一致を一時 HOME の bats で検証する

受け入れ検証は一時 HOME・CODEX_HOME・CLAUDE_CONFIG_DIR とローカル Git の main を用い、実ホームを書き換えてはならない（MUST NOT）。実 CLI で古いキャッシュを作ってから sync.sh を実行し、一致と移行スキル更新を確認しなければならない（MUST）。CLI が無く実 CLI 検証を skip した結果だけでは受け入れ完了としない（MUST NOT）。実ホームの一致の確認記録はマージ後に行う（MUST）。

#### Scenario: ネットワークも実ホームも不要な受け入れ検証
- **WHEN** 一時 HOME の Git 登録が指すローカル remote の main を進め、旧 snapshot/cache を残して、main を追う別 clone の sync.sh を実 CLI と実行する
- **THEN** main とのバイト一致と旧移行スキルの除去を確認でき、変更先は一時領域に収まる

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

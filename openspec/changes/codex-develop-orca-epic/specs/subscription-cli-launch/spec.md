## MODIFIED Requirements

### Requirement: README は登録から移行までと暫定状態を示す
README は Codex の登録・一覧・オン/オフ、各 home の認証・dev-workflow と hook の導入/信頼の手動確認、PATH・既定引数、旧エイリアス削除の順を説明しなければならない（SHALL）。版が古い/比較不能の home の自動除外、実機一件の指揮役 token・週次使用率・compact を根拠に選んだモデル/推論の既定を CDX_DEFAULT_ARGS で設定する手順、無人の暫定制限、候補なし時の直接起動を説明する（SHALL）。実行ファイルに個人のモデルやフラグを固定してはならない（MUST NOT）。既存結果は `changes/1851.md`、今回の残条件と実機証拠は `changes/1917.md` に対応付ける（SHALL）。

#### Scenario: 登録ゼロからエイリアスを移行する
- **WHEN** 利用者が README の順で旧 `cdx` エイリアスから移行する
- **THEN** 現在の home の登録と導入確認がエイリアス削除より先にある。未確認 home をオフにでき、登録だけでは最新版を保証しないことが分かる

#### Scenario: 候補なし時の手動起動
- **WHEN** 使用量更新に失敗して `cdx` が止まった利用者が README を読む
- **THEN** 確認済み home を `CODEX_HOME` に指定して `codex` を直接起動する例と、この経路には `CDX_DEFAULT_ARGS` が適用されず引数を直接渡す説明がある

#### Scenario: この PR の未達条件を誤認しない
- **WHEN** README と変更記録を読む
- **THEN** モデル既定の根拠と二アカウントの実機出力は #1917 の実測証拠へ結び付き、版検知は #1864 の内容比較を使った自動除外であると分かる。未取得の証拠は取得済みにしない。無人の Codex 制限は歯止めが整った後に外す条件とともに書かれる

#### Scenario: 実測から既定を設定する
- **WHEN** 利用者が README の推奨設定で Codex の指揮役を起動する
- **THEN** モデルと推論の既定、その測定 account/CLI/条件・token/週の percentage point/compact・選定理由を読め、個人の絶対パスや実認証をコピーせず CDX_DEFAULT_ARGS または明示した home の設定へ反映できる

## ADDED Requirements

### Requirement: 起動候補の Codex home の手順書が main に追いついていることを確かめる
cdx/sbscllm は登録済み Codex home の実際の読込版を既存の手順書の内容比較で origin/main と照合し、遅れ・未導入・比較不能の home を起動候補から除外しなければならない（MUST）。除外理由を秘密なしで示し、残る候補の選択と候補なしの既存契約、cld の動作を維持しなければならない（MUST）。

守備範囲: 入力元は明示登録 home の CLI 導入情報、実 cache、取得した origin/main と既存指紋。古い/不明な home の選択を防ぐ。SHA が異なっても対象内容が同一の home は通す。起動後の更新競合や全ファイルの一致を保証せず、穴を塞ぎ切ることを完了条件にしない。

#### Scenario: 最大の余裕でも古い home は選ばない
- **WHEN** Codex A の surplus が最大だが手順書は origin/main より遅れ、B は同じ内容で適格である
- **THEN** A を除外して B を選び、A の除外理由を起動前の診断へ含める。cdx/sbscllm の両方で確認できる

#### Scenario: 比較不能と同一内容を区別する
- **WHEN** 未導入、読込元不明、取得失敗の home と、commit は違うが既存対象集合の内容が main と同じ home がある
- **THEN** 前者だけを除外し、後者は他の既存適格条件を満たせば通す。全候補除外なら既定 home へ倒さず exit 1 で理由を出す

#### Scenario: 達成済みの起動条件を変えない
- **WHEN** 版の照合を追加した起動口の既存 PR #1886 の条件を検査する
- **THEN** リセット権なしの比較、更新失敗/オフの除外、引数/無人制限、account の設定、起動理由は従来どおりで、cld と develop の role 構成選択は変わらない

## MODIFIED Requirements

### Requirement: README は登録から移行までと暫定状態を示す
README は Codex の登録・一覧・オン/オフ、各 home の認証・dev-workflow と hook の導入/信頼の手動確認、PATH・既定引数、旧エイリアス削除の順を説明しなければならない（SHALL）。版が古い/比較不能の home の自動除外、起動元のシェルから比較用 checkout を指定する方法、実機一件の指揮役 token・週次使用率・compact を根拠に選んだモデル/推論の既定を CDX_DEFAULT_ARGS で設定する手順、無人の暫定制限、候補なし時の直接起動を説明する（SHALL）。実行ファイルに個人のモデルやフラグを固定してはならない（MUST NOT）。既存結果は `changes/1851.md`、今回の残条件と実機証拠は `changes/1917.md` に対応付ける（SHALL）。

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

#### Scenario: Claude の設定を読み込まない端末で比較元を設定する
- **WHEN** 利用者が通常の端末で `cdx`・`sbscllm` を使う、または Orca/tmux の Codex 子を起動する
- **THEN** 利用者が用意した比較用 checkout の絶対パスを起動元のシェルで `CLAUDE_HARNESS_DEV_DIR` として export する方法と、`procedure-comparison-unavailable` 時に設定・checkout・`origin/main` の取得を確認する方法が分かる。例には利用者自身のパスを指定できる

## ADDED Requirements

### Requirement: 起動候補の Codex home の手順書が main に追いついていることを確かめる
cdx/sbscllm は明示登録 home の実読込版を既存比較で「取得 main と同一→適格、有効な既存 mark-preview 印→適格、main 第一親の過去履歴一致→除外、判定不能→除外」の順で判定しなければならない（MUST）。未導入・由来不明も除外し、理由を秘密なしで示す。無効印は警告して通常判定へ戻し、印の存在だけで通してはならない（MUST NOT）。既存の選択・候補なし・cld・開始時検査の契約を維持する（MUST）。

守備範囲: 入力は登録 home の CLI 導入情報/local 登録元・実 cache・取得 main・既存指紋と6フィールドの印。古い/不明な home と無効印の採用を防ぐ。SHA が違う同一内容と有効印の候補版は通す。record の現在の作業との一致は準備と開始時に照合する。更新競合・対象外ファイル・品質を保証せず、全ての穴を塞ぐことを完了条件にしない。

#### Scenario: 最大の余裕でも古い home は選ばない
- **WHEN** Codex A の surplus が最大だが手順書は origin/main より遅れ、B は同じ内容で適格である
- **THEN** A を除外して B を選び、A の除外理由を起動前の診断へ含める。cdx/sbscllm の両方で確認できる

#### Scenario: 比較不能と同一内容を区別する
- **WHEN** 未導入、読込元不明、取得失敗の home と、commit は違うが既存対象集合の内容が main と同じ home がある
- **THEN** 前者だけを除外し、後者は他の既存適格条件を満たせば通す。全候補除外なら既定 home へ倒さず exit 1 で理由を出す

#### Scenario: 達成済みの起動条件を変えない
- **WHEN** 版の照合を追加した起動口の既存 PR #1886 の条件を検査する
- **THEN** リセット権なしの比較、更新失敗/オフの除外、引数/無人制限、account の設定、起動理由は従来どおりで、cld と develop の role 構成選択は変わらない

#### Scenario: 有効な候補版を試験用登録簿から選ぶ
- **WHEN** 一時 home の候補版が main と異なり、その cache/source/HEAD に対する既存 mark-preview の印が有効で、CLAUDE_ACCOUNTS_FILE はその home だけを登録している
- **THEN** cdx/sbscllm の Codex 候補として適格になり、通常 home は暗黙に追加されない。選んだ account/home と実読込 root/指紋、起動後の子 thread が対応する
- **THEN** 既存 CLAUDE_ACCOUNTS_FILE で一時 home だけの登録簿を指定し、親の CODEX_HOME だけで配布済みとしない。CLI の明示 local 登録元である元 linked worktree 専用 git-dir の記録先別の印を読む。schema/root/worktree/HEAD/三者指紋/正規化 record_url とそのファイルのキーが一致する有効印が一つ以上あれば適格とする。旧印は同じ URL の新ファイルが存在しない場合に限り全項目を照合する。他 home/cache/git-dir の探索や適格性 override は作らない
- **THEN** 起動口には現在の作業 issue を指定する入力が無いため record_url は印の出典として検証し、現在の記録先との一致は試験準備と各本体/子の開始時 check で独立して照合する。印を品質合格と扱わない

#### Scenario: 同じ候補の複数の記録先に印がある
- **WHEN** ある記録先の印は破損または別 cache のものだが、同じ登録元の別の記録先の印はこの実 cache に対し全項目で有効である
- **THEN** この home は起動選択で適格となる。各子の開始時 `check` は自身の URL の印で独立に判定する

#### Scenario: 古い版と無効な preview を除外する
- **WHEN** 有効印の無い過去 main の版、または main と異なる候補版に root/HEAD/指紋/record の破損した印や別 cache の印がある
- **THEN** 前者を古い版、後者を印無効の警告後の通常判定で除外する。全件不適格なら CLI を起動せず exit 1 となる。main と同一内容なら印無効でも最初の同一判定を優先する

# subscription-cli-launch Delta

## Purpose

Claude と Codex のサブスクリプションの余裕を同じ物差しで比べ、選ばれたアカウントの環境で指揮役の CLI を起動する。登録と使用量取得の成否を候補選択に反映し、起動理由と起動できない理由を利用者が確認できるようにする。

## ADDED Requirements

### Requirement: cdx は Codex の登録アカウントから起動先を選ぶ
プラグインは実行ファイル `plugins/dev-workflow/bin/cdx` を提供しなければならない（SHALL）。`cdx [codex-args...]` は `usage-account-registry` の Codex 明示登録のうち適格なものを、`dev-workflow-headroom` のリセット権を含めない起動用比較で選び、選択した `home` を `CODEX_HOME` に設定して PATH 上の `codex` を起動する（SHALL）。未登録ホームへの暗黙の縮退は禁止する（MUST NOT）。

#### Scenario: Codex 内の最大を選ぶ
- **WHEN** Codex `work` の起動用 surplus_pct が 20、`personal` が 40 で、どちらも適格である
- **THEN** `personal` の登録 home を `CODEX_HOME` に渡して指揮役の `codex` を一度起動する。親の `CODEX_HOME` は選択結果を上書きしない

#### Scenario: 登録ゼロは認証済みでも起動しない
- **WHEN** `codex.accounts` が不在または空で、親の `CODEX_HOME` または既定ホームには認証がある
- **THEN** `cdx` は登録が必要と stderr に出して exit 1 で終了し、指揮役 CLI も未登録ホームの使用量取得も呼ばない

#### Scenario: 既定ホームも明示登録できる
- **WHEN** 既定ホームを id `personal` で明示登録し、そのアカウントが選ばれる
- **THEN** 未登録 `current` ではなく `codex:personal` として扱い、登録した home を `CODEX_HOME` に設定する

### Requirement: sbscllm は Claude と Codex の最大を指揮役として起動する
プラグインは実行ファイル `plugins/dev-workflow/bin/sbscllm` を提供しなければならない（SHALL）。引数なしで、Claude の登録スロットと Codex の明示登録の適格な候補から、リセット権を含めない surplus_pct 最大のアカウントを選ぶ（SHALL）。Claude 選択時は登録 `securestorage` を `CLAUDE_SECURESTORAGE_CONFIG_DIR` に設定し、空なら unset して `claude` を起動する。Codex 選択時は登録 home を `CODEX_HOME` に渡す（SHALL）。

#### Scenario: 各 provider が最大ならその CLI が起動する
- **WHEN** Claude `a` と Codex `work` の起動用 surplus_pct をそれぞれ 40/20、20/40 にした二つの入力で実行する
- **THEN** 前者は `a` の securestorage で `claude`、後者は `work` の home で `codex` を一度起動する

#### Scenario: 既定 Claude の環境を解除する
- **WHEN** 親に `CLAUDE_SECURESTORAGE_CONFIG_DIR` があるが、選択された Claude スロットの securestorage は null または空である
- **THEN** 指揮役の `claude` では同環境変数が unset になり、共有の `CLAUDE_CONFIG_DIR` は保たれる

#### Scenario: Codex 登録ゼロでも Claude は起動できる
- **WHEN** Codex は未登録で、使用量が取れるオンの Claude スロットがある
- **THEN** `sbscllm` は Claude 内の最大を起動し、未登録の Codex `current` を補わない

#### Scenario: 起動後の工程選択は変えない
- **WHEN** `sbscllm` が指揮役の CLI を選んで起動する
- **THEN** develop の構成・工程ごとの投げ先の規則や margin の意味を上書きしない

### Requirement: 起動前に使用量を更新し Codex の失敗を除外する
新しい起動口は選択前に対象 provider の使用量更新を試みなければならない（SHALL）。Claude は既存 probe と実効値の規則を用いる。Codex はオンで対象となる各登録 home の取得成功と認証主体の一致を今回の起動で確認し、失敗した home は既存キャッシュがあっても選択から外す（SHALL）。Codex が対象外の起動ではその使用量を取得してはならない（MUST NOT）。

**守備範囲（更新成否の判定）。** 入力元は対象の登録 home に対する今回の Codex RPC の結果・認証主体と、Claude probe・セッション記録・snapshot から得る実効値である。防ぐ誤りは、Codex の RPC 失敗・タイムアウト・主体不一致を旧キャッシュで成功に読み替えることと、対象外の home を取得することである。Claude は更新に失敗しても既存規則で有効な旧観測値を通し、Codex の一件が失敗しても他の適格な候補は通す。両 provider の観測を一律に最新へ揃えることや、新たな失敗入力の穴を塞ぎ切ることをこの変更の完了条件にしない。

#### Scenario: リセットを過ぎた旧キャッシュを更新する
- **WHEN** Codex の旧キャッシュではリセット済みで使用率 0% に見えるが、今回の取得では高い使用率が返る
- **THEN** 旧キャッシュの余裕では選ばず、今回取得した使用量から比較する

#### Scenario: 更新失敗は旧キャッシュで代用しない
- **WHEN** Codex `work` に余裕の大きい旧キャッシュがあるが、今回の RPC が失敗・タイムアウト・主体不一致になる
- **THEN** `work` を取得失敗として除外する。他の適格な Codex または `sbscllm` の Claude 候補は選択できる

#### Scenario: オフのホームは取得もしない
- **WHEN** Codex の登録 home の一つが個別オフで、親の `CODEX_HOME` はその home と一致する
- **THEN** その home の起動用取得はゼロで、Claude probe に付随する `current` の取得としても復活しない

#### Scenario: Claude の更新に失敗しても実効値で比較する
- **WHEN** Claude probe が更新できないが、既存のセッション記録または snapshot から有効な週次の実効値を得られる
- **THEN** 既存の実効値の規則で比較する。Codex の更新失敗時の除外を Claude へ拡張しない

### Requirement: 候補が無ければ理由を出して exit 1 で止める
欠測・オフ・取得失敗・5 時間枠 90% 以上等によって候補がゼロなら、`cdx` と `sbscllm` は指揮役 CLI を起動せず exit 1 で終了しなければならない（SHALL）。stderr に候補なしと各アカウントの除外理由を出し、既定アカウントへの縮退を行ってはならない（MUST NOT）。既存 `cld` の縮退は維持する（SHALL）。

**守備範囲（候補なしの判定）。** 入力元は登録・更新成否と headroom の適格判定を反映した候補群、および既存 headroom 設定の検査結果である。防ぐ誤りは、候補ゼロで既定アカウントを起動すること、一部の除外だけで全候補なしとすること、設定不正の exit 2 を候補なしの exit 1 と混同することである。Codex が全件更新失敗でも適格な Claude は通し、未知の 5 時間使用率や surplus_pct が 0 の適格な行も通す。使用量が未知の部分をすべて解消することや、新たな入力の穴を塞ぎ切ることをこの変更の完了条件にしない。

#### Scenario: 全件除外の組み合わせ
- **WHEN** 対象アカウントが全件欠測、全件オフ、全件更新失敗、全件 5 時間枠 90% 以上、またはそれらの混在である
- **THEN** 終了コードは 1、stderr に候補なしと各除外理由が出る。使用量用 `codex app-server` と区別した指揮役の `claude` / `codex` 呼び出しはゼロである

#### Scenario: Codex が全件失敗しても適格な Claude が残る
- **WHEN** `sbscllm` で Codex がすべて更新失敗になり、Claude `a` は適格である
- **THEN** `a` を選んで `claude` を起動する

#### Scenario: 不正な headroom 設定を区別する
- **WHEN** `HEADROOM_7D_CAP_PCT` が数でない等、既存 headroom 設定が不正である
- **THEN** 新しい起動口は設定の理由を stderr に出して exit 2 で止まり、指揮役 CLI は起動しない

### Requirement: 既定引数と利用者の引数を安全に渡す
Codex 起動時は `CDX_DEFAULT_ARGS`、`sbscllm` の Claude 起動時は `CLD_DEFAULT_ARGS` を空白・タブ・改行で語分割して CLI の先頭引数に置く（SHALL）。eval・コマンド置換・グロブ展開は禁止する（MUST NOT）。`cdx` の利用者引数は境界を保って後置する（SHALL）。モデル・推論の強さ・sandbox/承認の解除・個人のフラグを実行ファイルに固定してはならない（MUST NOT）。

**守備範囲（引数の解析）。** 入力元は利用者の環境変数 `CDX_DEFAULT_ARGS`・`CLD_DEFAULT_ARGS` と `cdx` のコマンドライン引数である。防ぐ誤りは、既定引数をシェルとして評価すること、グロブ展開すること、利用者引数の境界や順序を壊すことである。`*`、引用符、コマンド置換を表す文字列は評価せず文字列として通し、`cdx --resume 'two words'` の `two words` は一つの引数として通す。各 CLI が受け付けるフラグの妥当性や引用構文まで検査せず、新たな入力の穴を塞ぎ切ることをこの変更の完了条件にしない。

#### Scenario: cdx の既定引数が先頭に来る
- **WHEN** `CDX_DEFAULT_ARGS='--foo --bar'` を設定し、`cdx --resume 'two words'` を実行する
- **THEN** 指揮役 `codex` の引数は `--foo`、`--bar`、`--resume`、`two words` の順で、最後は一つの引数になる

#### Scenario: 文字列をシェルとして評価しない
- **WHEN** 既定引数に `*`、引用符、コマンド置換を表す文字列を含める
- **THEN** 空白で区切った文字列として渡し、ファイル名展開も任意コマンドの実行も行わない。引用符で空白を含む一引数を表す構文としては解釈しない

#### Scenario: 選択した provider だけの既定引数を使う
- **WHEN** 両方の既定引数を設定して `sbscllm` を実行する
- **THEN** Claude 選択時は `CLD_DEFAULT_ARGS`、Codex 選択時は `CDX_DEFAULT_ARGS` だけが適用される。未設定または空なら引数を追加しない

### Requirement: sbscllm は引数を拒否する
`sbscllm` は一つでも引数があれば、CLI 間で引数の意味が違うため受け取れないと stderr に説明し、`cld` または `cdx` の使用を案内して exit 2 で終了しなければならない（SHALL）。このとき使用量更新も指揮役 CLI の起動も行ってはならない（MUST NOT）。

**守備範囲（sbscllm の引数拒否）。** 入力元は `sbscllm` に渡されたコマンドライン引数の配列である。防ぐ誤りは、`--help` のようなオプションや空文字の一引数を例外として通し、選ばれる CLI によって意味が変わる引数を転送することである。引数なしの呼び出しは通し、`CDX_DEFAULT_ARGS`・`CLD_DEFAULT_ARGS` の設定があっても、それを利用者のコマンドライン引数として拒否しない。環境変数の既定引数の意味までこの拒否で検査せず、新たな入力の穴を塞ぎ切ることをこの変更の完了条件にしない。

#### Scenario: オプションも空引数も拒否する
- **WHEN** `sbscllm --resume`、`sbscllm --help`、`sbscllm ''` をそれぞれ実行する
- **THEN** 各実行は案内と exit 2 で終わり、probe も指揮役 CLI も呼ばない

### Requirement: 無人の印があれば sbscllm は Codex を対象にしない
`sbscllm` は既存の無人の印 `DEV_WORKFLOW_UNATTENDED` を用い、前後の空白を除いて未設定・空・`0` 以外なら Codex の取得と選択を行ってはならない（MUST NOT）。適格な Claude があれば選び、無ければ候補なしの規則に従う（SHALL）。これは既存の無人判定を用いる暫定制限であり、新しい mode 引数を追加しない（SHALL）。

**守備範囲（無人の印の判定）。** 入力元は親プロセスから渡される環境変数 `DEV_WORKFLOW_UNATTENDED` である。防ぐ誤りは、無人の印があるのに Codex の取得・選択を行うことと、文字列を独自の真偽値として解釈して既存の判定を変えることである。未設定・空白のみ・` 0 ` は Codex を許す入力として通し、`false` は無人の印として扱うが適格な Claude の起動は通す。印が無い無人実行の推測は行わず、新たな入力の穴を塞ぎ切ることをこの変更の完了条件にしない。

#### Scenario: 値の表で無人の印を読む
- **WHEN** 印を未設定、空、空白のみ、`0`、` 0 `、`1`、` true `、`false` にして順に実行する
- **THEN** 最初の五つは Codex を許し、残りは Codex の使用量取得も指揮役起動もゼロになる

#### Scenario: 無人で Claude が欠測なら起動しない
- **WHEN** 無人の印があり、Claude はすべて欠測で、登録済み Codex は余裕最大である
- **THEN** Codex へ縮退せず exit 1 で止まり、Codex が無人の印で対象外であることも診断する

### Requirement: 起動理由を秘密なしの一行で示す
新しい起動口は指揮役 CLI を起動する前に、選んだ provider/id・最大の余裕による選択理由・各対象アカウントの起動用 surplus_pct または除外理由を stderr の一行に出さなければならない（SHALL）。比較は丸める前の値で行い、表示は小数点以下 2 桁とする（SHALL）。認証情報・メール・生の RPC 応答を診断へ含めてはならない（MUST NOT）。

#### Scenario: 両 provider と除外理由を区別する
- **WHEN** Claude `a` と Codex `a` がオンで余裕を取得でき、Codex `work` はオフである
- **THEN** 起動前の一行は provider と id を区別し、それぞれの余裕または off を示す。選択された id と理由も分かり、秘密は含まない

### Requirement: README は登録から移行までと暫定状態を示す
README は Codex の登録・一覧・オン/オフ、各 home の認証・dev-workflow と hook の導入/信頼の手動確認、PATH・既定引数、旧エイリアス削除の順を説明しなければならない（SHALL）。版の古い home も選ばれ得る間のオフ運用、モデル既定の未決、無人の暫定制限、候補なし時の直接起動を説明する（SHALL）。実装結果は `changes/1851.md` に記録する（SHALL）。

#### Scenario: 登録ゼロからエイリアスを移行する
- **WHEN** 利用者が README の順で旧 `cdx` エイリアスから移行する
- **THEN** 現在の home の登録と導入確認がエイリアス削除より先にある。未確認 home をオフにでき、登録だけでは最新版を保証しないことが分かる

#### Scenario: 候補なし時の手動起動
- **WHEN** 使用量更新に失敗して `cdx` が止まった利用者が README を読む
- **THEN** 確認済み home を `CODEX_HOME` に指定して `codex` を直接起動する例と、この経路には `CDX_DEFAULT_ARGS` が適用されず引数を直接渡す説明がある

#### Scenario: この PR の未達条件を誤認しない
- **WHEN** README と変更記録を読む
- **THEN** モデル既定と根拠は #1850、版検知と自動除外は #1860 / #1864 の後続で、2 アカウントの実機出力は配布後に主が行うと分かる。無人の Codex 制限は歯止めが整った後に外す条件とともに書かれる

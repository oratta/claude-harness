# subscription-cli-launch Specification

## Purpose
Claude と Codex のサブスクリプションの余裕を同じ物差しで比べ、選ばれたアカウントの環境で指揮役の CLI を起動する。登録と使用量取得の成否を候補選択に反映し、起動理由と起動できない理由を利用者が確認できるようにする。

## Requirements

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

**守備範囲。** 入力元は既定引数の環境変数と `cdx` の引数。シェル評価・展開と引数境界・順序の破壊を防ぐ。`*`・引用符・コマンド置換の文字列や一引数の `two words` はそのまま通す。CLI のフラグ自体は検査せず、新たな入力の穴を塞ぎ切ることを完了条件にしない。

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

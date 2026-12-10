# dev-workflow-execution-strategy Specification

## Purpose
TBD - created by archiving change dev-workflow-execution-strategy. Update Purpose after archive.

## Requirements

### Requirement: 残量モードによる閾値調整
役割のモデル選択は環境変数 `FABLE_BUDGET_MODE`（`abundant` / `conserve` / `reserve` / `exhausted`）を参照しなければならない（SHALL）。定義表は develop スキルの `plugins/dev-workflow/skills/develop/references/decision-criteria.md` に置く（SHALL）。未設定時は usage snapshot からの自動導出結果を用い、snapshot も無ければ `conserve` として扱う。明示的に設定された `FABLE_BUDGET_MODE` は自動導出より優先されなければならない（SHALL）。モードが変えるのは役割（W / R1 / G）の昇格上限のみであり、1 ループの構造・トリップワイヤーは変えない。`abundant` はどの役割の既定モデルも押し上げてはならない（MUST NOT）。Fable が使えるのは決める役（`dev-workflow:decider` として spawn される役）だけであり、実行役（W）の上限はどのモードでも `opus` である（SHALL）。`exhausted` は Fable 週次枠を実質使い切った状態を表し、`reserve` と異なり interactive を含む全経路で Fable をいかなる役割でも使わず、決める役も `opus` に落とす。Fable 残量モードは Fable と Opus のあいだで役割を付け替える装置であり総量を絞る装置ではないため、総量の下限は共有枠モード（別 Requirement）が決める。

#### Scenario: 未設定かつ snapshot 無しは conserve
- **WHEN** `FABLE_BUDGET_MODE` が未設定で usage snapshot も存在しないまま役割のモデルを決める
- **THEN** conserve（役割表の既定どおり。W = Sonnet、R1 = Opus、G = Sonnet。Fable は決める役の種別で spawn されるときだけ）として判定する

#### Scenario: 明示 env は自動導出より優先
- **WHEN** `FABLE_BUDGET_MODE` が明示設定されており、かつ usage snapshot も存在する
- **THEN** 自動導出結果を無視して明示された値を用いる

#### Scenario: abundant は既定を上げない
- **WHEN** `FABLE_BUDGET_MODE=abundant` で役割のモデルを決める
- **THEN** W / R1 / G の既定は役割表のまま（Fable は決める役の種別だけ）。結果が変わらない機械的な大量仕事（fan-out ワーカー・機械的編集）も安いモデルのまま

#### Scenario: exhausted は全経路で Fable を使わない
- **WHEN** `FABLE_BUDGET_MODE=exhausted`（明示または自動導出）のセッションで役割・昇格を判定する
- **THEN** interactive / unmanned を問わず Fable をいかなる役割でも使わず、決める役も `subagent_type: dev-workflow:decider` のまま `model: opus` に切り替える（種別は変えない）

#### Scenario: ガードは残量モードを見ない
- **WHEN** `FABLE_BUDGET_MODE=exhausted` の環境で `dev-workflow:decider` に `model: "fable"` を渡す
- **THEN** ガードは許可する（残量による抑制は develop 側の役割選択が行い、ガードは種別だけを見る）

### Requirement: reserve モードでは自動実行が Fable を使わない
`FABLE_BUDGET_MODE=reserve` のとき、自動実行（unmanned モード・cron・loop 経由の無人セッション）は Fable をいかなる役割（W / R1 / G）でも使ってはならない（MUST NOT）。無人時の昇格ラダーは Opus を上限とし、Opus でも解決しない問題は needs-approval で人間に返す。interactive セッションでは conserve と同じ扱いとし、人間の Fable 利用は妨げない。

#### Scenario: reserve 中の unmanned 昇格
- **WHEN** `FABLE_BUDGET_MODE=reserve` の unmanned サイクルで失敗ループのトリップワイヤーを踏む
- **THEN** W は Opus までしか昇格せず、Opus でも2連続失敗が続く場合は記録先に needs-approval を付けて経緯をコメントしサイクルを終了する

#### Scenario: reserve 中の interactive は制限されない
- **WHEN** `FABLE_BUDGET_MODE=reserve` の interactive セッションでユーザーが作業する
- **THEN** 判定は conserve と同一に振る舞い、ユーザー自身の Fable 利用（/model 切替等）を妨げる指示を出さない

### Requirement: Step B 基準の重心移動
develop スキルの `plugins/dev-workflow/skills/develop/references/spec-decision.md` の仕様化要否（Step B）は、「設計判断・トレードオフを含むか（= 意図と決定の記録価値があるか)」を一次基準としなければならない（SHALL）。受け入れ条件が記録先（issue または Draft PR 本文）に明記された機械的な振る舞い変更は、記録先とテストを記録として spec 化を省略できる。テスト作成の必須性は、軽い通し方（`dev-workflow-spec-review` の「些細な修正は軽い通し方で新しいテストと W の起動を省く」Requirement）を除くいかなる判定でも緩めてはならない（MUST NOT）。軽い通し方では、記録先に書いた既存のテストかチェックのコマンドを走らせることが新しいテストの代わりになる（SHALL）。unmanned モードの「迷ったら spec 化に倒す」は維持する。

この判定の守備範囲は次のとおりとする。①入力の出どころは、記録先の本文（受け入れ条件・機能単位。Draft PR が記録先なら PR 本文）と、W が投稿する仕様化判断のコメント（1 行目と理由）である。W は協力的だが、一次基準を甘く読み、設計判断を含む変更を「機械的な振る舞い変更」と読むことがある前提で扱う。②拾いたい誤りは、複数案からの選択を含む変更をコード直行にすること、軽い通し方以外の判定でテスト作成を省くこと、unmanned で判断がつかないのにコード直行にすることである。③次はこの判定を通ることを許す: 設計判断の有無の線引きが割れる変更で W がどちらかに倒したもの（「する」なら R1、「しない」なら PR レビューが見る）。理由の行が Step B のどの条件に当たるかを短く書いただけのもの。④ここに挙げた以外の通り方は見つけるたびに条件を足し、穴を塞ぎ切ることを完了条件にしない。

#### Scenario: 機械的な振る舞い変更は spec を省略できる
- **WHEN** 受け入れ条件が記録先に明記され、設計判断（トレードオフの選択）を含まない振る舞い変更を interactive で判定する
- **THEN** spec 化を省略してコード直行し、テストは必ず先に書く

#### Scenario: unmanned は安全側を維持
- **WHEN** unmanned モードで spec 化要否の判断がつかない
- **THEN** spec 化する側に倒す

#### Scenario: 軽い通し方だけが新しいテストを省く
- **WHEN** 記録先の最新の仕様化判断のコメントが `仕様化判断: しない` で `通し方: 軽い` の行を持つ
- **THEN** 新しいテストは書かず、`確かめ方:` の行のコマンドを走らせて確かめる。この行が無い判断では、どの判定でもテストを書く

### Requirement: usage snapshot からの残量モード自動導出
`FABLE_BUDGET_MODE` が明示設定されていないとき、残量モードは usage snapshot（`fable_weekly_pct` / `fable_active` / 週次リセット時刻を含む）から自動導出されなければならない（SHALL）。導出ルールは develop スキルの `plugins/dev-workflow/skills/develop/references/decision-criteria.md` に定義し、次の優先順位に従う: ① `fable_weekly_pct` が読めない/snapshot 無し → `conserve` ② `fable_weekly_pct > 90` → `exhausted` ③ `fable_weekly_pct <= 週経過%`（週次リセット時刻から算出）→ `abundant` ④ それ以外 → `conserve`。導出は「Fable の消費ペースが週の経過ペースを上回るか」のバーンレート比較であることを明記する。

#### Scenario: 消費が週経過より遅ければ abundant
- **WHEN** snapshot の `fable_weekly_pct` が週経過% 以下で、`FABLE_BUDGET_MODE` が未設定
- **THEN** 残量モードは abundant に導出される

#### Scenario: 消費が週経過を上回れば conserve
- **WHEN** snapshot の `fable_weekly_pct` が週経過% を超え、かつ 90 以下で、`FABLE_BUDGET_MODE` が未設定
- **THEN** 残量モードは conserve に導出される

#### Scenario: 90% 超は exhausted
- **WHEN** snapshot の `fable_weekly_pct` が 90 を超え、`FABLE_BUDGET_MODE` が未設定
- **THEN** 残量モードは exhausted に導出される

### Requirement: 共有枠モードが役割の既定モデルの下限を決める
共有枠モード `SHARED_BUDGET_MODE` は active スロットの週次の実効値（`usage-session-records` の規則でセッション記録と snapshot から求めた `weekly_all_pct`。全モデル共通の週次枠の消化率）から導出し、`scripts/session-tripwires.sh` が Fable 残量モードと並べてセッション文脈に注入しなければならない（SHALL）。導出の式は `scripts/usage_view.py` の 1 か所にだけ置く（SHALL）。導出の優先順位: ① 明示 env `SHARED_BUDGET_MODE` ② 明示 env が無く、セッション記録と snapshot の双方から週次の実効値が求まらない → `ok` ③ 週次の実効値 `weekly_all_pct > 90` → `depleted` ④ `weekly_all_pct` が週経過%（週次リセット時刻から算出）より大きい → `throttled` ⑤ それ以外 → `ok`。効果は `plugins/dev-workflow/skills/develop/references/decision-criteria.md` の表に置く（SHALL）: `ok` は制約なし、`throttled` は W / R1 / G の既定を Sonnet に落とし昇格上限 Opus・`abundant` の押し上げ無効、`depleted` は最安の役（explore と summarize）はそのまま、それ以外の役は中位（Sonnet）が上限・昇格なし（事前分類に当たっても Fable / Opus を使わない）。Fable 残量モードと共有枠モードが食い違うときは共有枠モードの下限が勝たなければならない（MUST）。導出は Fable 残量モードの導出を変えてはならない（MUST NOT）。Fable 残量モードの既定 `conserve` に倒れるのは、明示 env が無く、active スロットの実効値の `fable_weekly_pct` が求まらないとき（Fable 週次はセッション記録に無く snapshot だけから求めるので、snapshot が無い・その値かリセット時刻が無いとき）である。

守備範囲: 残量モードの導出の入力の出どころ・拾いたい誤り・通してよい入力・完了条件は、`dev-workflow-escalation-tripwires` の要件「SessionStart で残量モードを自動導出注入」の守備範囲の段落に従う（式が 1 か所なので守備範囲も 1 か所に置く）。

#### Scenario: Fable が余っていても全モデル枠が速く減っていれば throttled
- **WHEN** active スロットの実効値の `fable_weekly_pct` が週経過% 以下（abundant）で、週次の実効値 `weekly_all_pct` が週経過% より大きく 90 以下
- **THEN** `FABLE_BUDGET_MODE` は abundant、`SHARED_BUDGET_MODE` は throttled と注入され、役割の既定は Sonnet 起点になる

#### Scenario: 全モデル枠 90% 超は depleted
- **WHEN** 週次の実効値 `weekly_all_pct` が 90 を超え、`SHARED_BUDGET_MODE` が未設定
- **THEN** 共有枠モードは depleted に導出される

#### Scenario: データが無ければ ok
- **WHEN** `SHARED_BUDGET_MODE` と `FABLE_BUDGET_MODE` が未設定で、active スロットのセッション記録も snapshot も無い（週次の実効値も Fable 週次も求まらない）
- **THEN** 共有枠モードは ok（制約なし）に導出され、Fable 残量モードの導出は従来どおり conserve に倒れる

#### Scenario: snapshot が無くてもセッション記録の週次で depleted
- **WHEN** snapshot が無く、active スロットの鍵のセッション記録に週次 95% があり、`SHARED_BUDGET_MODE` が未設定
- **THEN** 共有枠モードは depleted に導出される（ok にならない）

#### Scenario: depleted でも最安の役は上げない
- **WHEN** `SHARED_BUDGET_MODE=depleted` の状態で decision-criteria の残量モードと共有枠モードの優先順位の表の共有枠モードの行と、表の下の `haiku` の役割の行と、`session-tripwires.sh` が注入する `depleted` の効果の文を読む
- **THEN** どちらも explore と summarize を最安のまま残し、それ以外の役の上限を中位とする。「全役割 Sonnet 固定」の語を含まない

### Requirement: サブエージェントのコンテキスト上限と手渡し
`plugins/dev-workflow/scripts/subagent-context.sh` は、対象のトランスクリプトの最後の assistant レコードの usage から `input_tokens + cache_creation_input_tokens + cache_read_input_tokens` を読み、1 行 JSON（`agent` / `file` / `context_tokens` / `calls` / `cap` / `over_cap`）を出力しなければならない（SHALL）。対象の指定は次の 2 通りとする（SHALL）: `--file <path>` はそのファイルを直接測る（`agent` はファイル名から導く）。`<agent-name>` は `${CLAUDE_PROJECTS_DIR:-${CLAUDE_CONFIG_DIR:-$HOME/.claude}/projects}/*/*/subagents/` 内の `agent-<id>.meta.json` の `name` が指定名と完全一致する場合、対応する実在の `agent-<id>.jsonl` を候補に加え、従来の名前 glob（`agent-*<name>-*.jsonl` と `agent-*<name>.jsonl`）による候補と統合して重複を除かなければならない（SHALL）。同名が複数あれば最初のレコードの `cwd` が現在のディレクトリと一致するものを優先し、その中でログの更新時刻が新しいものを選び、一致するものが無ければ全候補で最新のログを選ばなければならない（SHALL）。metadata が無い・`name` が一致しない・壊れている場合も従来のファイル名探索にフォールバックし、候補が無ければ `transcript not found` を含む JSON を出力して exit 1 としなければならない（SHALL）。上限は計測に採用した assistant レコードの `message.model` を使って共通処理から解決した `context_cap` とし、`--cap` > `DEV_WORKFLOW_CONTEXT_CAP` > モデル別既定値 / fallback（初期値 150000）の順に適用しなければならない（SHALL）。モデル入力・上書き・診断の契約は dev-workflow-token-thresholds の文脈計測の要件に従う（MUST）。上限超なら exit 2、上限以内なら exit 0、トランスクリプトが無い・usage が無い・読めないとき、または共通処理を解決できないときは `error` を持つ 1 行 JSON と exit 1 にし、exit 1 は作業を止めない（fail-open。SHALL）。fallback・再検証と解決失敗の理由は stderr に出し、stdout の 1 行 JSON を保つ（MUST）。develop の本体は W / G を SendMessage で再開する前に毎回これを実行し、exit 2 なら再開せず、前回の return（編集済みファイル・通ったテスト・判明した事実・埋めた決定・残作業）と記録先を渡して新しい W / G を spawn しなければならない（MUST。モデルは変えない）。W は工程の終わりに必ず return し、手渡しで起こされた W は前任の return と記録先・ファイルの現状から再出発して前任の埋めた決定を再発明してはならない（MUST NOT）。昇格トリップワイヤーの一覧（`templates/escalation-tripwires.md`）は【コンテキスト上限 → 手渡し】を 4 として含み、rate-limit 実エラーの reactive 降格を 5 とする（SHALL）。

守備範囲: 名前探索で扱う入力は、Claude Code が生成するローカルの metadata（`agent-<id>.meta.json`）とトランスクリプト（JSONL）である。防ぐのは、metadata の `name` の部分一致による誤採用、候補を統合せず cwd 一致優先・ログの更新時刻順を適用しないことによる誤選択、metadata の破損による探索停止である。metadata の `name` が指定名と不一致でも、従来のファイル名 glob に一致するログは候補として採用してよい。未知の入力による穴をすべて塞ぐことは、この要件の完了条件にしない（MUST NOT）。探索先は 1 か所で、別の設定フォルダの下の会話記録は探さない（そのセッションの W は `transcript not found` の exit 1 になる）。

#### Scenario: 上限超のサブエージェントは exit 2
- **WHEN** トランスクリプトの最後の assistant usage の合算が `DEV_WORKFLOW_CONTEXT_CAP` を超える
- **THEN** `over_cap: true` の JSON を出力して exit 2 で終わる

#### Scenario: 上限超なら再開せず手渡す
- **WHEN** 本体が W を SendMessage で再開しようとして `subagent-context.sh` が exit 2 を返す
- **THEN** 本体は SendMessage を送らず、前回の return と記録先を渡して新しい W を同じモデルで spawn する

#### Scenario: トランスクリプトが無くても作業は止まらない
- **WHEN** `subagent-context.sh` が対象のトランスクリプトを見つけられない
- **THEN** `error` を含む JSON を出力して exit 1 で終わり、本体は従来どおり再開してよい（上限判定が効かないだけ）

#### Scenario: --file で直接測る
- **WHEN** `subagent-context.sh --file <トランスクリプトのパス>` を実行する
- **THEN** 名前 glob を使わずにそのファイルを測り、上限超なら exit 2・上限以内なら exit 0・読めなければ exit 1 を返す

#### Scenario: 名前指定の既存の挙動は変わらない
- **WHEN** `subagent-context.sh <agent-name>` を従来どおり実行する
- **THEN** 出力する JSON のフィールドと exit code は `--file` 追加の前後で変わらない

#### Scenario: ファイル名に名前が無くても metadata の名前で見つかる
- **GIVEN** `agent-a123.jsonl` に上限内の assistant usage があり、隣の `agent-a123.meta.json` の `name` が `W-590` である
- **WHEN** `subagent-context.sh W-590` を実行する
- **THEN** `file` は `agent-a123.jsonl` を指し、その usage の計測値を出力して exit 0 で終わる

#### Scenario: 従来のファイル名だけでも見つかる
- **GIVEN** `agent-aW-590-abcd.jsonl` に上限内の assistant usage があり、metadata が無い
- **WHEN** `subagent-context.sh W-590` を実行する
- **THEN** そのログの計測値を出力して exit 0 で終わる

#### Scenario: 探索元が異なっても cwd 一致を優先する
- **GIVEN** metadata の `name` が `W-590` と一致する新しいログの cwd が別ディレクトリであり、従来のファイル名で一致する古いログの cwd が現在のディレクトリである
- **WHEN** `subagent-context.sh W-590` を実行する
- **THEN** cwd が一致する古いログが選ばれる

#### Scenario: 同じ cwd の同名ログでは最新を選ぶ
- **GIVEN** 異なるセッションに `name` が `W-590` と完全一致する metadata と対応ログがあり、両ログの cwd が現在のディレクトリである
- **WHEN** `subagent-context.sh W-590` を実行する
- **THEN** ログ自体の更新時刻が新しい方が選ばれる

#### Scenario: cwd 一致が無ければ同名ログの最新を選ぶ
- **GIVEN** 異なるセッションに `name` が `W-590` と完全一致する metadata と対応ログがあり、どのログの cwd も現在のディレクトリと一致しない
- **WHEN** `subagent-context.sh W-590` を実行する
- **THEN** ログ自体の更新時刻が新しい方が選ばれる

#### Scenario: metadata の欠落・不一致・破損はファイル名探索を妨げない
- **GIVEN** 従来のファイル名で見つかる上限内のログがあり、metadata が無い、`name` が別名、または壊れた JSON である
- **WHEN** 各ケースで `subagent-context.sh W-590` を実行する
- **THEN** 従来のファイル名のログを測り、exit 0 で終わる

#### Scenario: metadata でもファイル名でも候補が無ければ従来のエラーになる
- **GIVEN** metadata が無い、`name` が別名、壊れた JSON、または一致する metadata の対応ログが存在しない
- **AND** 従来のファイル名でも一致するログが無い
- **WHEN** 各ケースで `subagent-context.sh W-590` を実行する
- **THEN** `transcript not found` を含む JSON を出力して exit 1 で終わる

#### Scenario: metadata の名前は完全一致で判定する
- **GIVEN** ファイル名に `W-590` を含まないログの metadata の `name` が `W-590-extra` であり、他に候補が無い
- **WHEN** `subagent-context.sh W-590` を実行する
- **THEN** `transcript not found` を含む JSON を出力して exit 1 で終わる

#### Scenario: CLAUDE_CONFIG_DIR の下の会話記録を見つける
- **GIVEN** `CLAUDE_PROJECTS_DIR` が未設定で、`CLAUDE_CONFIG_DIR` が指す一時ディレクトリの `projects/*/*/subagents/` に `W-590` のトランスクリプトがあり、`HOME` の下には無い
- **WHEN** `subagent-context.sh W-590` を `--projects` なしで実行する
- **THEN** `file` はそのトランスクリプトを指し、その usage の計測値を出力して exit 0 で終わる

#### Scenario: CLAUDE_PROJECTS_DIR は CLAUDE_CONFIG_DIR より優先される
- **GIVEN** `CLAUDE_PROJECTS_DIR` と `CLAUDE_CONFIG_DIR` がどちらも設定され、それぞれの下に同名で usage の異なるトランスクリプトがある
- **WHEN** `subagent-context.sh <agent-name>` を `--projects` なしで実行する
- **THEN** `CLAUDE_PROJECTS_DIR` の下のトランスクリプトを測る

#### Scenario: どちらも未設定なら ~/.claude の下を探す
- **GIVEN** `CLAUDE_PROJECTS_DIR` と `CLAUDE_CONFIG_DIR` がどちらも未設定で、`$HOME/.claude/projects/*/*/subagents/` に対象のトランスクリプトがある
- **WHEN** `subagent-context.sh <agent-name>` を `--projects` なしで実行する
- **THEN** そのトランスクリプトを測る

### Requirement: model 未指定の Agent spawn は hook が拒否する
`hooks/hooks.json` は PreToolUse（matcher: `Agent`）に `scripts/agent-model-guard.sh` を登録しなければならない（MUST）。hook は stdin の payload（`tool_name` / `tool_input`）を読み、`tool_name` が `Agent` 以外なら何もしない。`tool_input.subagent_type` が `fork` なら `model` の有無にかかわらず共有枠モード（明示 env `SHARED_BUDGET_MODE`、無ければ `scripts/usage_view.py` が求める active スロットの全体週次枠の実効値 `weekly_all_pct` から導出。実効値はセッション記録と usage snapshot を突き合わせた値で、規則の正本は usage-session-records の「記録と snapshot から実効値を求める」。90 超は `depleted`、週経過% 超は `throttled`）が `ok` のときだけ許可し、それ以外は拒否する（MUST。fork は model パラメータを無視して親モデルで動くため）。共有枠モードは guard 自身の場所の `scripts/usage_view.py` から得なければならない（MUST）。導出の規則（明示 env の優先・データ無しは `ok`・90 超・週経過との比較）は要件「共有枠モードが役割の既定モデルの下限を決める」のとおりで、式は `usage_view.py` の 1 か所にだけ置き、`agent-model-guard.sh` は閾値の比較も週経過の計算も明示 env の優先の判定も自分で行ってはならない（MUST NOT）。判定に使う現在時刻は環境変数 `USAGE_PROBE_NOW`（整数）があればその値、無ければ現在時刻である。

fork 以外で `model` が Fable（エイリアス `fable`、または `claude-fable-*` の完全 ID。大文字小文字と前後の空白を無視して判定する）を指す場合は、`subagent_type` が決める役の allowlist（`dev-workflow:decider`。将来増えたらスクリプト内の allowlist に足す）に載っているときだけ許可し、それ以外（`general-purpose` / `Explore` / `Plan` / 未指定 / 他のプラグイン種別）は拒否しなければならない（MUST）。拒否理由には決める役の種別名 `dev-workflow:decider` と、実行役の代替（`sonnet` / `opus`）と、規範（`rules/subagent-model-selection.md`）を含める（SHALL）。この判定はセッションの種類（対話 / 住人 / cron / loop）で変えてはならない（MUST NOT）。Fable 判定は残量（`FABLE_BUDGET_MODE` / `SHARED_BUDGET_MODE` / セッション記録 / usage snapshot）をいっさい参照してはならない（MUST NOT。ガードは「誰が Fable になりうるか」の構造上の上限を見る層で、「今 Fable を使ってよいか」の助言は従来どおり develop 側の残量モードが担う。ガードが snapshot を読むと判定が鮮度と fail-open に依存してしまう）。既存の `fork` 判定が `SHARED_BUDGET_MODE` を見ることと、全解除の `DEV_WORKFLOW_MODEL_GUARD=off` はこの制限の対象外で、従来どおり残す（SHALL）。

Fable 以外の `model` は、要件「実行役の種別は対応表の上限を超える格で起こせない」で拒否されない限り許可し、定義側に model を持つエージェント種別（`plugin:agent` 形式・casting 系）も許可する。`subagent_type` が空・`general-purpose`・`Explore`・`Plan`・`claude`・`claude-code-guide`・`statusline-setup` で `model` が無ければ拒否する（MUST）。拒否は `{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":...}}` を stdout に出して exit 0 とし、理由に規範（rules/subagent-model-selection.md）と選ぶべきティアを含める（SHALL）。`model` 未指定の拒否理由に列挙するティアは `haiku`（機械的）/ `sonnet`（通常実装・調査）/ `opus`（設計・レビュー）とし、`fable` は決める役の種別でだけ使えることを添える（SHALL）。payload は環境変数や引数に載せず stdin から読む（MUST。長い prompt で ARG_MAX を超えると hook が非 0 で落ちて素通りになるため）。python3 が無い・stdin が JSON として読めない（空の stdin を含む）・payload がオブジェクトでないときは fail-open（exit 0・無出力）とする（SHALL）。`tool_input` は、真とみなされるオブジェクト以外の値（空でない配列・空でない文字列・0 以外の数値・`true`）のときだけ fail-open（exit 0・無出力）とし、無い・`null`・空配列・空文字列・`0`・`false` のときは空のオブジェクトとして扱って `model` 未指定の判定へ進む（`subagent_type` も空になるので拒否される）（SHALL）。`subagent_type` が文字列でないときは空として扱い、`model` が文字列でないときは `model` 無しとして扱う（SHALL）。`fork` の共有枠判定では、`SHARED_BUDGET_MODE` が未設定で、セッション記録と snapshot のどちらからも active スロットの全体週次枠の値が求まらないとき、共有枠モードを `ok` とみなして許可する（SHALL。fail-open）。この fail-open は `fork` の共有枠判定に限り、`fork` 以外の判定（model 未指定・Fable）はセッション記録も snapshot も読まないので、snapshot が読めなくても結果は変わらない（SHALL）。`DEV_WORKFLOW_MODEL_GUARD=off` で全許可できる（SHALL）。

守備範囲: この要件が受け取る入力は次の 4 つに限る。1 つ目は、Claude Code が PreToolUse で hook の stdin に渡す Agent 呼び出しの payload（`tool_name` と、`tool_input` の `subagent_type` / `model`）で、`subagent_type` と `model` はエージェント（本体やサブエージェント）が書く値である。2 つ目は、利用者が自分で設定する環境変数 `DEV_WORKFLOW_MODEL_GUARD` と `SHARED_BUDGET_MODE` である。3 つ目は、`subagent_type` が `fork` で `SHARED_BUDGET_MODE` が未設定のときだけ `scripts/usage_view.py` を通じて読む、アカウント一覧（`accounts.json`）・active スロットのセッション記録（`.usage-sessions/<鍵>.json`。ステータスラインが書く）・usage snapshot（使用量の取得処理が書く）である。この 3 つ目の置き場所・active スロットの選び方・判定に使う現在時刻は、環境変数（`CLAUDE_CONFIG_DIR` / `CLAUDE_ACCOUNTS_FILE` / `USAGE_SESSIONS_DIR` / `USAGE_SNAPSHOT` / `CLAUDE_SECURESTORAGE_CONFIG_DIR` / `USAGE_PROBE_NOW`）で差し替わる。`fork` 以外の判定は 3 つ目を読まない。4 つ目は、`subagent_type` が `dev-workflow:worker` か `dev-workflow:gate-runner` のときだけ読む、リポジトリ同梱の `plugins/dev-workflow/references/model-tier-map.json` である（置き場所は guard 自身の場所から決まり、環境変数で差し替わらない）。拾いたい誤りは、`model` を省いた `general-purpose` / `Explore` / `Plan` などの呼び出しが親セッションのモデルを継承すること、決める役の種別以外が `model: "fable"`（または `claude-fable-*`）で起こされること、共有枠モードが `ok` でないときに `fork` が起こされること、実行役の種別が対応表の上限を超える格のモデルで起こされることの 4 つである。次の入力は通ることを許す: `general-purpose` に `model: "opus"` / `"sonnet"` / `"haiku"` を付けた呼び出し（実行役の通常の形）／Fable を指さない `model` の文字列は、実行役の種別で対応表の上限を超える場合を除き、実在するモデル名かどうかを確かめずに通す（例: 綴りを誤った `model: "fabel"`、`model: "opus-typo"`）／`model` が文字列でない payload は `model` 無しとして扱う（`subagent_type` が文字列でないときは空として扱うので、`model` が無ければ拒否される）／上に列挙していない `subagent_type`（`plugin:agent` 形式、casting 系、将来増える組み込みの種別。列挙との照合は大文字小文字を区別するので `explore` も含む）は、定義側に model があるかを確かめずに `model` 無しで通す／python3 が無い・stdin が JSON として読めない・payload がオブジェクトでないとき、および `tool_input` が真とみなされるオブジェクト以外の値（空でない配列・空でない文字列・0 以外の数値・`true`）のときは判定せずに通す（fail-open）。`tool_input` が無い・`null`・空配列・空文字列・`0`・`false` のときは通さず、空のオブジェクトとして `model` 未指定の判定へ進むので拒否される／`fork` は、`SHARED_BUDGET_MODE` が未設定で、セッション記録と snapshot のどちらからも active スロットの全体週次枠の値が求まらない（どちらも無い・読めない・値が範囲外など）ときは `ok` とみなして通す（fail-open）。`usage_view.py` を読み込めない（ファイルが無い・import で例外を出す）ときは、明示 env `SHARED_BUDGET_MODE` も読まず `ok` とみなして通す（fail-open。明示 env の優先の判定も式の一部で、guard に写しを残さないため）。明示 env があるときは、セッション記録や snapshot が読めなくても明示値で判定する。snapshot だけが読めないときはセッション記録の値で判定する。`fork` 以外の判定はこの fail-open の対象外で、snapshot が読めなくても model 未指定の呼び出しと決める役以外の Fable は拒否する／`DEV_WORKFLOW_MODEL_GUARD=off` のときはすべて通す。これらの穴を見つかるたびに塞ぎ切ることは、この要件の完了条件にしない。

#### Scenario: model 無しの general-purpose は拒否される
- **WHEN** `{"tool_name":"Agent","tool_input":{"subagent_type":"general-purpose","prompt":"x"}}` を hook に渡す
- **THEN** `permissionDecision: deny` の JSON が出力され、理由に `subagent-model-selection` と `sonnet` が含まれる

#### Scenario: general-purpose への fable は拒否される
- **WHEN** `{"tool_name":"Agent","tool_input":{"subagent_type":"general-purpose","model":"fable"}}` を hook に渡す
- **THEN** `permissionDecision: deny` の JSON が出力され、理由に `dev-workflow:decider` と `sonnet` / `opus` の代替が含まれる

#### Scenario: 完全 ID の Fable も同じ扱い
- **WHEN** `model` が `claude-fable-5-1` の `general-purpose` 呼び出しを渡す
- **THEN** エイリアス `fable` と同じく拒否される

#### Scenario: subagent_type 未指定・Explore・Plan・他プラグイン種別への fable も拒否される
- **WHEN** `subagent_type` を省いた、あるいは `Explore` / `Plan` / `casting:casting-arbiter` を指定した `model: "fable"` の呼び出しを渡す
- **THEN** いずれも拒否される

#### Scenario: 決める役の種別への fable は通る
- **WHEN** `{"tool_name":"Agent","tool_input":{"subagent_type":"dev-workflow:decider","model":"fable"}}` を渡す
- **THEN** 無出力・exit 0 で許可される

#### Scenario: 実行役のモデルは従来どおり通る
- **WHEN** `general-purpose` に `model` が `opus` / `sonnet` / `haiku` の呼び出しを渡す
- **THEN** いずれも無出力・exit 0 で許可される

#### Scenario: fork は共有枠モードで決まり model を渡しても変わらない
- **WHEN** `SHARED_BUDGET_MODE=depleted` で `{"tool_name":"Agent","tool_input":{"subagent_type":"fork","model":"sonnet"}}` を渡す
- **THEN** 拒否される。`SHARED_BUDGET_MODE` 未設定で、セッション記録も snapshot も無ければ許可される

#### Scenario: snapshot が無くてもセッション記録から fork を止める
- **WHEN** `SHARED_BUDGET_MODE` 未設定・snapshot 無しで、active スロットのセッション記録の `weekly_all_pct` が 95（リセット前）のまま `{"tool_name":"Agent","tool_input":{"subagent_type":"fork"}}` を渡す
- **THEN** 拒否され、理由に `depleted` が含まれる

#### Scenario: fork の共有枠モードを usage_view.py から得る
- **WHEN** 共有枠モードを固定値（`throttled`）で返す偽の `usage_view.py` を置いた scripts ディレクトリから、`SHARED_BUDGET_MODE` 未設定・セッション記録も snapshot も無い状態で `agent-model-guard.sh` に `{"tool_name":"Agent","tool_input":{"subagent_type":"fork"}}` を渡す
- **THEN** 拒否され、理由に `throttled` が含まれる（guard が自分の式で導けば `ok` になって通る）

#### Scenario: usage_view.py を読み込めなければ明示 env も読まずに fork を通す
- **WHEN** `usage_view.py` の無い（または import で例外を出す）scripts ディレクトリから、`SHARED_BUDGET_MODE=depleted` で `agent-model-guard.sh` に `{"tool_name":"Agent","tool_input":{"subagent_type":"fork"}}` を渡す
- **THEN** 無出力・exit 0 で許可される

#### Scenario: guard に共有枠モードの式が無い
- **WHEN** `scripts/agent-model-guard.sh` を読む
- **THEN** 週経過率の計算（`7 * 86400` などの週の秒数）と、週次使用率をしきい値 90 や週経過率と比べる式が無い

#### Scenario: snapshot もセッション記録も無くても model 無しは拒否される
- **WHEN** snapshot もセッション記録も無い状態で `{"tool_name":"Agent","tool_input":{"subagent_type":"general-purpose","prompt":"x"}}` を渡す
- **THEN** `permissionDecision: deny` の JSON が出力される（fail-open にならない）

#### Scenario: 3MB の prompt でも判定される
- **WHEN** `prompt` が 3,000,000 文字の model 無し payload を stdin から渡す
- **THEN** exit 0 で拒否の JSON が出る（ARG_MAX で落ちない）

#### Scenario: 全解除は従来どおり効く
- **WHEN** `DEV_WORKFLOW_MODEL_GUARD=off` で `general-purpose` への `model: "fable"` を渡す
- **THEN** 無出力・exit 0 で許可される

#### Scenario: hooks.json に配線されている
- **WHEN** `hooks/hooks.json` を読む
- **THEN** `PreToolUse` に matcher `Agent` のエントリがあり、その command は `${CLAUDE_PLUGIN_ROOT}/scripts/agent-model-guard.sh` を二重引用符で囲んだ文字列（`"${CLAUDE_PLUGIN_ROOT}/scripts/agent-model-guard.sh"`）である

### Requirement: コンテキスト量の計測の式は 1 つに定める

サブエージェントのコンテキスト量は、対象のトランスクリプト（JSONL）に現れる**最後の `assistant` レコードの `usage`** から `input_tokens + cache_creation_input_tokens + cache_read_input_tokens` を合算した値とする（MUST）。`plugins/dev-workflow/scripts/subagent-context.sh` と `plugins/dev-workflow/scripts/context-tripwire.sh` はこの同じ式で計測しなければならない（MUST）。

両者は**計測ロジックを共有ファイルに抽出してはならない**（MUST NOT）。`subagent-context.sh` は全行走査で本体の再開前チェックに使い、`context-tripwire.sh` は末尾固定バイトの読み取りで毎ツール呼び出しに使うため、実装上の制約が異なる。共有するのは式であって実装ではない。

#### Scenario: 2 本のスクリプトが同じトランスクリプトに同じ値を返す

- **WHEN** **末尾 256KB に最後の `assistant` usage が含まれる**トランスクリプトを、`subagent-context.sh --file <path>` と `context-tripwire.sh`（導出先が同じになる payload）の両方で測る
- **THEN** どちらも同じ `context_tokens` を計測結果として扱う（`context-tripwire.sh` は上限内だと無音なので、比較は `DEV_WORKFLOW_CONTEXT_CAP` を小さくして `additionalContext` 中の計測値を読む形で行う）

### Requirement: 起動の途中でコンテキストを測る hook

`plugins/dev-workflow/hooks/hooks.json` は、PostToolUse（全ツール）と PreToolUse（`Edit|Write|NotebookEdit|Bash`）に途中計測の hook スクリプト（`${CLAUDE_PLUGIN_ROOT}/scripts/context-tripwire.sh`）を登録しなければならない（MUST）。hook は stdin の payload から `hook_event_name` / `session_id` / `transcript_path` / `agent_id` / `tool_name` / `tool_input` を読む（SHALL）。

有効な `agent_id`（空でない文字列）がある場合、`DEVELOP_ROLE` の有無によらず従来のサブエージェント経路を優先する（MUST）。この場合の計測対象は payload の `transcript_path` そのものではなく、`transcript_path` の親ディレクトリ・`session_id`・`agent_id` から `<transcript_path の親ディレクトリ>/<session_id>/subagents/agent-<agent_id>.jsonl` として導出しなければならない（MUST）。`transcript_path` は hook が発火したセッションのトランスクリプトを指し、サブエージェントの中で発火した場合も親セッションのものを指すためである。

導出したパスが存在しないときは `<transcript_path の親ディレクトリ>/<session_id>/subagents/` 以下を**深さ 3 段まで**（`subagents/` 直下を 1 段目と数える）`agent-<agent_id>.jsonl` で探してよい（MAY。入れ子のサブエージェント）。この探索は毎ツール呼び出しのコストになるため上限を設けなければならず（MUST）、走査したディレクトリエントリが 200 件を超えるか探索が 20ms を超えたら打ち切って何も出力せず exit 0 とする（SHALL）。

有効な `agent_id` がなく、環境変数 `DEVELOP_ROLE` が空でない場合をマーカー付き役とする（SHALL。役名の列挙では制限しない）。この場合は payload の `transcript_path` 自身だけを測らなければならない（MUST）。`agent_transcript_path` や subagents 以下へ代替してはならず、`agent_id` を捏造してはならない（MUST NOT）。`DEVELOP_ROLE` は hook の起動環境からだけ読み、payload やツール本文の同名文字列を印として採用しない（MUST NOT）。通知・強制停止の閾値、比較、JSON 出力、return 宣言と診断はサブエージェントと同じ要件を適用する（MUST）。

読み取りはファイル末尾の固定 256KB だけを対象とし、そこに現れる最後の `assistant` レコードの usage を合算する（MUST）。しきい値はこの計測レコードの `message.model` を使って共通処理から取得した `context_cap` / `context_hard_cap` とし、モデル入力・上書き・正数条件・診断は dev-workflow-token-thresholds の文脈計測の要件に従わなければならない（MUST）。この 256KB は環境変数で上書きできる形にしてはならない（MUST NOT。小さすぎる値を与えられると静かに fail-open して途中計測が全体で無効になるため。変更は仕様変更として扱う）。トランスクリプトが 5MB でも hook 1 回の実行時間は 100ms 未満でなければならない（MUST）。

`DEV_WORKFLOW_CONTEXT_TRIPWIRE` が `off` である・`python3` が無い・`DEVELOP_ROLE` が未設定か空で、読み込んだ stdin が**メインスレッドからの呼び出しであることを JSON をパースせずに判定できる**のいずれかは、**python3 を起動する前に判定して** exit 0 しなければならない（MUST）。この hook は install 先の全ユーザーの全ツール呼び出しで走り、大多数がメインスレッドであるため、そこに python3 の起動コストを課してはならない（MUST NOT）。

パースせずに行うこの判定は、**JSON 意味論的に `agent_id` キーを持つ payload を早期 exit させてはならない**（MUST NOT）。JSON のキーは Unicode エスケープ（`\uXXXX`）でも書けるため、生文字列 `"agent_id"` の有無だけを見る判定では、同値な表記（`"\u0061gent_id"` など）の payload が無音で素通りする。判定は次の必要条件で行う（SHALL）: 生文字列 `"agent_id"` を含む、または 4 文字の並び `\u00` を含む payload は python3 に渡す。それ以外でも `DEVELOP_ROLE` が空でなければ python3 に渡し、印もなければ早期 exit する。

この必要条件が成り立つ根拠は 2 つある。第一に、`\uXXXX` 以外の JSON 文字列エスケープが生む文字（`"` `\` `/` とバックスペース・改頁・改行・復帰・タブ）は `agent_id` を構成できないため、生表記でないキーは必ず `\uXXXX` を含む。第二に、`agent_id` の 8 文字はすべて U+005F〜U+0074 の範囲にあり、その `\uXXXX` 表記は上位 2 桁が必ず `00` になる（16 進の大文字小文字の揺れは下位 2 桁にしか現れない）。したがって前置は `\u00` に絞ってよい。

判定は必要条件であって十分条件ではなく、`agent_id` を持たない payload が python3 に渡ってよい（MAY）。その場合はパース後に有効な `agent_id` が無く、マーカー付き役でもないと判定されれば、何も出力せず exit 0 する。この向きの外し方が起きる頻度は payload の内容に依存する（PostToolUse の payload は `tool_response` を含むため、Read が読んだファイル内容・Bash の出力・Grep の結果にこの並びがあれば起動する。JSON シリアライザが `\b \f \n \r \t` 以外の制御文字を 4 桁 16 進で綴った出力も同じ）。判定を誤ってよいのはこの向き（余計に起動して無音で終わる）だけであり、逆向き（`agent_id` を持つ payload の早期 exit）は許されない（MUST NOT）。

次のいずれかに当たるときは何も出力せず exit 0 で終わらなければならない（MUST。fail-open）: 上の 3 つ ／ stdin が読めない・JSON でない ／ 導出したトランスクリプトが無い・usage が読めない ／ 探索の上限に達した。しきい値解決の失敗（共通処理の API 欠損・呼出し時の通常例外を含む）・解決値の正数条件違反は stdout 空・exit 0 とし、理由を stderr に出さなければならない（MUST）。再検証通知が無い閾値以内は stdout 空・exit 0 とし、fallback・再検証が必要なら stderr に診断を出す（MUST）。再検証通知があるときは、閾値以内でも stderr の診断に加えて、診断だけの単一 JSON（`hookSpecificOutput` の `hookEventName` と `additionalContext` のみ）を stdout に出して exit 0 とし、本人への通知経路とする（MUST）。出力の形・文面・決定フィールドを付けない規則は dev-workflow-token-thresholds の文脈計測の診断の要件に従う。共通処理の正常な fallback だけを理由に判定を無効にしてはならない（MUST NOT）。ただし PostToolUse で経過時間の通知が出る条件（要件「サブエージェントに最初の起動からの経過時間を 10 分ごとに見せる」）を満たすときは、usage が読めない・しきい値解決の失敗（正数条件違反を含む）・再検証通知が無い閾値以内のいずれでも、経過時間の通知だけの単一 JSON（`hookSpecificOutput` の `hookEventName` と `additionalContext` のみ）を stdout に出して exit 0 とし、stderr の診断は上のとおり出す（MUST）。それ以外（経過時間の通知の条件を満たさない、または PreToolUse）の空出力の規則は変えない。

守備範囲は、同梱表・共通処理の結果と payload・ログ・hook の起動環境の `DEVELOP_ROLE` を入力元とし、閾値以内の無音を理由に再検証の必要が本人に届かない誤りと、診断だけでツールを止める誤りを拾う。通知の到達は出力検査と公式の配送規則を根拠とし、実機観測や入力の穴の完全封鎖を完了条件にしない。通してよい入力の例は、根拠に含まれる既知モデルで閾値以内の呼出し（stdout も stderr も空で通す。PostToolUse で経過時間の通知が出る条件を満たすときの stdout は経過時間の通知だけ）と、`DEVELOP_ROLE` が無く、`agent_id` を持たないが `\u00` を含む payload（python3 を起動したうえで無音で通す）である。主の起動環境へ空でない `DEVELOP_ROLE` が誤継承され、有効な agent_id がなければ、その主も役として自身ログの計測と二段制約を受けることを許容する。起動環境の印の認証や誤継承の完全防止を完了条件にしない。

#### Scenario: agent_id が無い呼び出しは python3 を起動せず無音

- **WHEN** `DEVELOP_ROLE` が未設定または空で、`agent_id` を含まず、`\u00` も含まない PostToolUse payload を hook に渡す
- **THEN** python3 を起動せずに、何も出力せず exit 0 で終わる

#### Scenario: Unicode エスケープ表記の agent_id でも早期 exit しない

- **WHEN** `agent_id` キーを `"\u0061gent_id"` のように Unicode エスケープで書いた（`json.loads` すると `agent_id` になる）payload を、強制停止の閾値を超えたトランスクリプトを指す形で PreToolUse / `Bash` として渡す
- **THEN** 早期 exit せず、生表記の payload と同じ deny（`permissionDecision: "deny"`）を出す

#### Scenario: エスケープを含むだけの呼び出しは無音で終わる

- **WHEN** `DEVELOP_ROLE` が未設定または空で、`agent_id` を持たないが `\u00` を含む（`tool_response` の中身など）PostToolUse payload を渡す
- **THEN** python3 は起動してよいが、何も出力せず exit 0 で終わる

#### Scenario: 上限内では無音

- **WHEN** 導出したトランスクリプトの最後の usage 合算が解決した `context_cap` 以内である
- **THEN** 根拠に含まれる既知モデルなら stdout も stderr も空・exit 0 で終わる。fallback・再検証が必要なモデルなら stderr に診断が出ると同時に、stdout は `additionalContext` だけの再検証通知 JSON（拒否・締めの決定フィールドなし）になり、exit 0 で終わる
- **AND** PostToolUse で経過時間の通知が出る条件を満たすときは、stdout はそれを含む単一 JSON になる（再検証通知があれば経過時間の通知のあとに別段落で並ぶ）

#### Scenario: 測れないときは止めない

- **WHEN** 導出したトランスクリプトが存在しない、または usage を持つ assistant レコードが末尾に無い
- **THEN** 何も出力せず exit 0 で終わる。ただし usage が無いだけでトランスクリプトがあり、PostToolUse で経過時間の通知が出る条件を満たすときは、経過時間の通知だけの単一 JSON を出して exit 0 で終わる

#### Scenario: 入れ子のサブエージェントは深さ 3 段まで探す

- **WHEN** `<session_id>/subagents/` の 2 段目のサブディレクトリに `agent-<agent_id>.jsonl` が置かれている payload を渡す
- **THEN** そのファイルを計測対象として特定する

#### Scenario: 探索の上限に達したら打ち切る

- **WHEN** `<session_id>/subagents/` 以下に 200 件を超えるエントリがあり、目的のファイルが見つからない
- **THEN** 探索を打ち切り、何も出力せず exit 0 で終わる

#### Scenario: 5MB のトランスクリプトでも 100ms 未満

- **WHEN** 5MB のトランスクリプトを対象に hook を 1 回実行する
- **THEN** 実行時間が 100ms 未満で、stdout は閾値判定の結果と、必要な経過時間の通知（PostToolUse だけ）・再検証通知だけであり、必要なモデル診断は stderr にも出る

#### Scenario: 全解除できる

- **WHEN** `DEV_WORKFLOW_CONTEXT_TRIPWIRE=off` を設定して閾値超の payload を渡す
- **THEN** 何も出力せず exit 0 で終わる

#### Scenario: マーカー付き役は自身のログで二段の制約を受ける

- **WHEN** `DEVELOP_ROLE=worker` で有効な `agent_id` が無い payload を渡し、`transcript_path` の最新 assistant usage 合算を cap 以下、cap と同値、cap 超、hard と同値、hard 超に変える
- **THEN** cap 超の PostToolUse は計測値・上限・締めの指示と return 宣言の書き分けを含む `hookSpecificOutput.additionalContext` を exit 0 で返す。cap 以下は締めを通知しない
- **AND** hard 超の PreToolUse は Edit / Write / NotebookEdit と内容によらない全 Bash を deny し、理由に計測値・hard・cwd・編集済みファイル一覧を return に書く指示・本体が commit する旨・`工程中断:` を含む。hard 以下と Read / Grep / Glob は拒否しない

#### Scenario: 別ログや印の本文を取り違えない

- **WHEN** 自身のログと subagents のログを逆の閾値側に置き、有効な `agent_id` がないマーカー付き役の payload に別の `agent_transcript_path` も指定する
- **THEN** 判定とモデル別閾値の根拠は `transcript_path` の最新 assistant usage と model だけである
- **AND** 環境の印を外し、payload や `tool_input` にだけ `DEVELOP_ROLE=worker` を書いた呼び出しは計測対象にならない

#### Scenario: マーカー付き役でも欠測はゼロとみなさない

- **WHEN** マーカー付き役の自身ログが欠落・読めない・末尾に usage がない、または payload が壊れている
- **THEN** 既存の fail-open と同様に stdout 空・exit 0 であり（自身ログがあって usage だけが無く、PostToolUse で経過時間の通知が出る条件を満たすときは、経過時間の通知だけの単一 JSON）、他のログを探さず、計測値ゼロや品質成功を出力しない
- **AND** `DEV_WORKFLOW_CONTEXT_TRIPWIRE=off`、不正閾値、hard <= cap、モデルの fallback / 再検証通知も既存の規則どおり扱う

#### Scenario: マーカーがあっても有効な agent_id を優先する

- **WHEN** 有効な `agent_id` がある同じ payload を `DEVELOP_ROLE` ありとなしで渡し、自身ログと導出した subagent ログを逆の閾値側に置く
- **THEN** 両方とも既存の導出・上限つき探索で subagent ログを測り、出力と終了コードが一致する

### Requirement: 上限超は PostToolUse の additionalContext で締めを通知する

PostToolUse で計測値が `DEV_WORKFLOW_CONTEXT_CAP`（既定 150000）を超えていたら、hook は `{"hookSpecificOutput":{"hookEventName":"PostToolUse","additionalContext":"…"}}` を stdout に出して exit 0 で終わらなければならない（MUST）。素の文字列を stdout に出して exit 0 とする形にしてはならない（MUST NOT）— PostToolUse の exit 0 の stdout はトランスクリプト表示（ctrl+o）にしか出ずモデルには届かないため、その形では通知が永久に無音になる。

`additionalContext` は次をすべて含まなければならない（MUST）: 計測値と `DEV_WORKFLOW_CONTEXT_CAP` の値 ／ 強制停止の線の状態（`DEV_WORKFLOW_CONTEXT_HARD_CAP` が `DEV_WORKFLOW_CONTEXT_CAP` より大きいときは、その値と強制停止の線までの残りのトークン数。計測値が hard 以上なら残りは 0 ／ hard 以下の設定では強制停止が働かない旨だけを書き、残りの数字と拒否の予告を書かない）／ 残りで今の工程を終えられるかを判断し、終えられるならそのまま続けて工程の終わりで return し、足りなければ今の工程を締め、成果（編集済みファイル・通ったテスト・判明した事実・埋めた決定・残作業）を列挙して return せよという指示 ／ **return の 1 行目の書き分け**（そのとき進めていた tasks グループの項目がすべて済んでいれば `工程完了:`、1 つでも残っていれば `工程中断:`）。この通知は役割で出し分けないため、`tasks.md` を持たない受け手にも届く。したがって「tasks グループ」の指すものを本文の中で一意にしなければならない（MUST）: **`tasks.md` が無い場合は本体から渡された作業項目、G は pr-review-gate の手順 1〜5 を 1 グループとみなす**。

編集のツールと Bash が拒否されることの予告は、`DEV_WORKFLOW_CONTEXT_HARD_CAP` が `DEV_WORKFLOW_CONTEXT_CAP` より大きく、かつ計測値が `DEV_WORKFLOW_CONTEXT_HARD_CAP` を超えるときだけ書かなければならない（MUST）。計測値が hard と同じときは残り 0 と書き、拒否の予告は書かない（拒否の境界は下の要件のとおり「超えたとき」のまま変えない）。

利用する文脈指標の再検証通知がある場合は、この `additionalContext` の既存本文を変えずに保ち、別段落で再検証通知を追記してよい（MAY。本文の保持は MUST）。同じ PostToolUse で経過時間の通知も出るときは、上限超の通知 → 経過時間の通知 → 再検証通知の順に空行を挟んで並べ、どの本文も経過時間の通知が無い場合と同じに保つ（MUST）。再検証通知の文面・出力規則は dev-workflow-token-thresholds の文脈計測の診断の要件に従う。

役割（W / R1 / G / decider）による出し分けをしてはならない（MUST NOT。全サブエージェント一律）。出力は 1 回あたり数行（経過時間の通知と再検証通知の段落を除く）に抑え、ツールの実行結果を書き換えてはならない（MUST NOT）。

守備範囲は、締め通知の本文・書式を入力元の計測値と上限から作る誤りと、再検証通知の追記で既存の締め指示が消える誤りを拾う。追記の文面の細部や入力の穴の完全封鎖は完了条件にしない。通してよい入力の例は、cap 以下の PostToolUse（締め通知は出さない。経過時間の通知と再検証通知だけは付きうる）と、`agent_type` の違う payload（同じ本文を出す）である。

#### Scenario: 上限超で締めの指示が additionalContext に出る

- **WHEN** 計測値が `DEV_WORKFLOW_CONTEXT_CAP` を超える状態で PostToolUse payload を渡す
- **THEN** stdout が JSON として解析でき、`hookSpecificOutput.hookEventName` が `PostToolUse`、`additionalContext` に締めて return せよという指示と計測値・上限が含まれ、exit 0 で終わる

#### Scenario: 通知は return の 1 行目の書き分けを含む

- **WHEN** 同じ payload で `additionalContext` を読む
- **THEN** tasks グループが全部済んでいれば `工程完了:`、1 つでも残っていれば `工程中断:` を 1 行目にする旨と、`tasks.md` が無い場合に何を 1 グループとみなすか（本体から渡された作業項目、G は pr-review-gate の手順 1〜5）が含まれる

#### Scenario: 再検証通知は既存の締め通知を消さず別段落で足される

- **WHEN** 再検証通知が出る未知モデルで、計測値が `DEV_WORKFLOW_CONTEXT_CAP` を超える PostToolUse payload を渡し、出力を解析する
- **THEN** `additionalContext` は再検証通知が無い場合の本文をそのまま含み、そのあとの別段落に再検証通知を持つ（経過時間の通知も出るときは、その 2 つの段落のあいだに経過時間の通知の段落が入る）。単一 JSON・exit 0

#### Scenario: 通知は強制停止の線までの残りを数字で見せる

- **WHEN** `DEV_WORKFLOW_CONTEXT_CAP=150000`・`DEV_WORKFLOW_CONTEXT_HARD_CAP=220000` で、計測値 160000 の PostToolUse payload を渡す
- **THEN** `additionalContext` に 160000・150000・220000 と残り 60000 tokens が数字で入り、今の工程を終えられるかを判断する指示を含み、拒否の予告は含まない。計測値が 220000 ちょうどなら残り 0 で拒否の予告なし、220001 なら残り 0 と拒否の予告が入る。hard が cap 以下の設定では強制停止が働かない旨だけが入り、残りの数字と拒否の予告は入らない

#### Scenario: 役割で出し分けない

- **WHEN** 同じ計測値で `agent_type` が異なる payload を渡す
- **THEN** どちらも同じ `additionalContext` が出る

### Requirement: サブエージェントに最初の起動からの経過時間を 10 分ごとに見せる

途中計測の hook は PostToolUse で、計測対象のトランスクリプトの先頭のレコードの `timestamp` を最初の起動の時刻とし、そこから 10 分の区切り（10 分・20 分・30 分…）をまたいで、その区切りをまだ見せていなければ `additionalContext` に経過時間の通知を出さなければならない（MUST）。通知は `[dev-workflow 経過時間]` で始まり、最初の起動の時刻（UTC）と経過の分数を数字で含み、「残りの作業をこの進み方で終えられるかを見て進め方を決める。この通知だけを理由に今の作業を止めない」を含む 2 行以内とする（MUST）。10 分は定数で、環境変数にしてはならない（MUST NOT）。時間の目安（上限）は置かない。

見せた区切りは `TMPDIR` の下の記録（`dev-workflow-context-tripwire/elapsed-<session_id>-<agent_id、役なら role>.json`、中身は開始時刻と区切り）に書く（MUST）。記録の確認から書き込みまでは、同じセッションと agent の中で排他にする（MUST。並んだ PostToolUse が同じ区切りを二度見せない）。排他は待たずに取り、取れなければ経過時間の通知だけを見送る（MUST。hook を待たせない）。記録の置き場のディレクトリは持ち主だけが使える権限で作り、自分の持ち物の本物のディレクトリでなければ（symlink を含む）、またロックのファイルが symlink なら、経過時間の通知を見送る（MUST）。読めた記録が開始時刻と区切りを持つオブジェクトで（`null` などオブジェクトでない値も読めない記録）、開始時刻が解釈できる時刻で、区切りが正の整数であることを、比べる前に確かめる（MUST。満たさなければ読めない記録として扱う）。`TMPDIR` が環境にあれば（空文字を含む）その下だけを使い、空文字・存在しないパス・ディレクトリでない・記録を作れないときは、別の一時領域に移らず経過時間の通知だけを見送る（MUST）。既定の一時領域を選ぶのは `TMPDIR` が未設定のときだけとする（MUST）。記録のファイルが無い（初回として扱うのはこのときだけ）、または記録の開始時刻がトランスクリプトの先頭と違うときは初回として扱う。いくつかの区切りを一度にまたいだら今の分数で 1 回だけ出す。10 分未満・同じ区切りの中では出さない。経過時間は開始時刻と区切りの記録だけで決め、使用量と閾値に頼らない（MUST）。

経過時間の通知はツールを拒否してはならず（MUST NOT。`permissionDecision` を付けない）、PreToolUse では出さない。先頭のレコードに `timestamp` が無い・解釈できない・今より未来、または区切りの記録はあるが読めない・解釈できない、または記録を書けないときは経過時間の通知だけを出さず（読めない記録は上書きしない）、上限超の通知・強制停止・再検証通知・stderr・終了コードは変えない（MUST。fail-open）。メインスレッド（有効な `agent_id` が無く `DEVELOP_ROLE` も空）には出さない。

守備範囲は、Claude Code が書く対象トランスクリプトの先頭の `timestamp` と、この hook が書く区切りの記録を入力元とし、10 分未満で見せる・分数がずれる・同じ区切りで二度出す誤りと、経過時間の判定が他の通知・拒否を消したり変えたりする誤りを拾う。通してよい入力の例は、`timestamp` の欠けた古いトランスクリプト（経過時間は見せず、既存の判定は続ける）と、再開されて待ち時間を含むサブエージェント（最初の起動からの分数として見せる）である。記録を他のプロセスが書き換える・時計が戻る・トランスクリプトの先頭が実際の起動と違う入力の穴を塞ぎ切ることは完了条件にしない。

#### Scenario: 10 分の区切りごとに一度だけ見せる

- **WHEN** 先頭のレコードの `timestamp` が 25 分 30 秒前のサブエージェントのトランスクリプトで、区切りの記録が無い状態で PostToolUse を 2 回渡す
- **THEN** 1 回目は経過の分数 25 を含む経過時間の通知を出して区切りを記録し、2 回目は経過時間の通知を出さない

#### Scenario: 使用量や閾値が得られなくても見せる

- **WHEN** 経過時間の通知が出る条件を満たし、トランスクリプトに usage が無い、またはしきい値の解決に失敗した
- **THEN** 経過時間の通知だけの単一 JSON を出して exit 0。stderr の診断は今までどおり出る

#### Scenario: 開始時刻や記録が読めなければ経過時間だけを見せない

- **WHEN** 先頭のレコードに `timestamp` が無い・解釈できない・未来、または区切りの記録が読めない・書けない
- **THEN** 経過時間の通知は出さず、上限超の通知・強制停止の拒否は今までどおり出る

### Requirement: 強制停止の閾値を超えたら PreToolUse が編集を拒否する

PreToolUse で計測値が `DEV_WORKFLOW_CONTEXT_HARD_CAP`（既定 220000）を超えていたら、hook は `Edit` / `Write` / `NotebookEdit` を拒否しなければならない（MUST）。読み取り系ツール（Read / Grep / Glob）を拒否してはならない（MUST NOT）。

`Bash` は**コマンド内容によらず拒否しなければならない**（MUST）。コマンド文字列を解析して一部の形だけを通す判定を置いてはならない（MUST NOT）。理由: 判定はこのプロセスの中でコマンド文字列をトークン化するが、実際に実行するのは別プロセスのシェル（zsh または bash）で、両者のトークン化は一致を保証できない。実際に、シェル側にだけ意味を持つ記法（zsh の ANSI-C クォート `$'…'`、シェルのブレース展開 `{a,b}` 等）を判定側が「危険でない 1 トークン」と誤認し、実行側では任意コマンドの引数に展開される迂回が 2 度にわたって実機で再現した（`git -c` の値読み飛ばし、および `git push $'--receive-pack=/tmp/x' origin main`）。受理する経路が 1 つでも残る限り、この種の迂回は形を変えて再発するため、`Bash` は内容を一切見ず全件拒否する構造に閉じる。

拒否は `{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":...}}` を stdout に出して exit 0 とする（SHALL）。`permissionDecisionReason` は次をすべて含まなければならない（MUST）: 計測値と `DEV_WORKFLOW_CONTEXT_HARD_CAP` の値 ／ `Bash` はコマンド内容によらず一切通らないこと ／ payload の `cwd`（＝そのサブエージェントの作業ツリーのパス）／ 編集済みファイルの一覧と、その作業ツリーのパス（`cwd`）を return に書けという指示 ／ commit は本体が行うという指示（サブエージェント自身は commit できないため）／ **return の 1 行目は `工程中断:` にすること**（強制停止で止まった時点で予定していた作業が残っているため、常に中断とする）。`-C <path>` や `-c <k=v>` といった、通る形についての案内を含めてはならない（MUST NOT）— 通る形は存在しないため。利用する文脈指標の再検証通知がある場合は、`permissionDecision` と `permissionDecisionReason` を変更せず、同じ `hookSpecificOutput` に再検証の `additionalContext` を追加してよい（MAY。既存の拒否の保持は MUST）。

`DEV_WORKFLOW_CONTEXT_HARD_CAP` は `DEV_WORKFLOW_CONTEXT_CAP` より大きくなければならず、小さいか等しい場合は PreToolUse で拒否しない（MUST）。この場合の PreToolUse の stdout は、再検証通知が無ければ空、あれば診断だけの JSON とし、exit 0 とする。必要なモデル診断はこの場合も stderr に出さなければならない（MUST）。

守備範囲は、閾値と対象ツールの判定を入力元とする拒否・非拒否の境界の誤りを拾う。再検証通知は拒否の条件を変えず、診断だけで拒否・締めを起こさない。入力の穴の完全封鎖は完了条件にしない。通してよい入力の例は、Read・Grep・Glob、cap 超かつ hard 以内の Edit・Bash、`hard <= cap` の設定での全ツールで、いずれも拒否しない（再検証通知の JSON は付きうる）。ここでの環境変数名は共通処理で解決した値を指し、モデル別既定値も同じ比較に使う。

#### Scenario: 強制停止の閾値超で Edit が拒否される

- **WHEN** 計測値が `DEV_WORKFLOW_CONTEXT_HARD_CAP` を超える状態で `tool_name: "Edit"` の PreToolUse payload を渡す
- **THEN** `permissionDecision: deny` の JSON を出力し、理由に計測値と「commit は本体が行う」と `工程中断:` が含まれる

#### Scenario: 再検証通知があっても拒否の本文は変わらない

- **WHEN** 再検証通知が出るモデルで、計測値が `DEV_WORKFLOW_CONTEXT_HARD_CAP` を超える `Edit` と `Bash` の PreToolUse payload を渡し、出力を解析する
- **THEN** `permissionDecision` は `deny`、`permissionDecisionReason` は再検証通知が無い場合と同じ本文で、同じ `hookSpecificOutput` に再検証の `additionalContext` が加わる。exit 0

#### Scenario: Bash はどんな形でも拒否される

- **WHEN** 同じ状態で `tool_name: "Bash"` の PreToolUse payload を、`command` に次のいずれかを入れて渡す: 旧設計で許可していた形（`"git status"` / `"git -C /path/to/worktree commit -m x"` / `"git push -u origin br"`）、報告された迂回（`"git -c 'diff.external=sh -c \"touch /tmp/x\"' diff HEAD^ HEAD"`、zsh の ANSI-C クォートを使う `"git push $'--receive-pack=/tmp/x' origin main"`）、`$` を使わないブレース展開の変種（`"git push {--receive-pack=/tmp/x,origin} main"`）、複合コマンド（`"git status && rm -rf build"`）、空文字列・`command` キー欠落・非文字列
- **THEN** いずれも `permissionDecision: deny` の JSON を出力する（内容を判定してから通す経路が無いことを検査する）

#### Scenario: 拒否理由に cwd と本体が commit する旨が含まれる

- **WHEN** 同じ状態で `cwd: "/path/to/worktree"`・`tool_name: "Bash"`・`command: "git status"` の payload を渡す
- **THEN** 理由に `/path/to/worktree` と「commit は本体が行う」が含まれ、`-C` や `-c` の文言は含まれない

#### Scenario: 通知の閾値と強制停止の閾値の間では拒否しない

- **WHEN** 計測値が `DEV_WORKFLOW_CONTEXT_CAP` 超・`DEV_WORKFLOW_CONTEXT_HARD_CAP` 以内の状態で `tool_name: "Edit"` または `tool_name: "Bash"`（`command: "git status"`）の PreToolUse payload を渡す
- **THEN** どちらも拒否されず exit 0 で終わる（編集も Bash も通る）。stdout は再検証通知が無ければ空、あれば `additionalContext` だけの診断 JSON（`permissionDecision` なし）。必要なモデル診断は stderr にも出る

#### Scenario: 閾値の大小が逆なら何もしない

- **WHEN** `DEV_WORKFLOW_CONTEXT_HARD_CAP` が `DEV_WORKFLOW_CONTEXT_CAP` 以下に設定されている
- **THEN** PreToolUse は拒否せず exit 0 で終わる。PreToolUse の stdout は再検証通知が無ければ空、あれば診断だけの JSON。必要なモデル診断は stderr にも出る

### Requirement: worktree 隔離のサブエージェントでも途中計測が効く

`isolation: "worktree"` で起こした名前付きサブエージェントのトランスクリプトは、非隔離のものと同じ `<projects>/<slug>/<親セッション ID>/subagents/` に置かれ、ファイル名だけが名前を含まない（`agent-<agentId>.jsonl`）。途中計測 hook は名前ではなく `agent_id` で対象を決めるため、隔離の有無で挙動が変わってはならない（MUST NOT）。

実セッションでの確認（小さい閾値を与えてサブエージェントを起こし、通知・拒否が出ることをトランスクリプトで見る）は、**worktree 隔離されていないセッションから実行しなければならない**（MUST）。隔離エージェントからは `claude` の起動そのものがガードに拒否されるためである。確認の証拠には、観測した `agent_id` の実値と実ファイル名の対を含めなければならない（MUST）。

#### Scenario: 名前を含まないファイル名でも測れる

- **WHEN** `agent-a<16 桁 hex>.jsonl` という名前のトランスクリプトを対象に、その `agent_id` を含む payload を渡す
- **THEN** 名前 glob を使わずに対象を特定し、閾値超なら通知・拒否が出る

#### Scenario: 実地確認の証拠に agent_id とファイル名の対が含まれる

- **WHEN** 実セッションでの確認の証拠を読む
- **THEN** payload で観測した `agent_id` の実値と、それに対応するトランスクリプトの実ファイル名が対で記録されている

### Requirement: サブエージェントのコンテキスト量の母集団集計

`plugins/dev-workflow/scripts/subagent-context-audit.sh` は、直近 N 日（`--days`、既定 14）のサブエージェントのトランスクリプトを走査し、母集団の統計を 1 行 JSON で標準出力に出さなければならない（SHALL）。JSON は次のキーを含む（SHALL）: `count`（対象件数）/ `first_median` / `first_max`（初回コンテキストの中央値・最大）/ `last_median` / `last_max`（最終コンテキストの中央値・最大）/ `over_cap_pct`（最終コンテキストが上限を超えた件数の割合、0〜100）/ `cap` / `days` / `sources` / `generated_at`。

`sources` は隔離の有無で分けた統計であり、`isolated`（`isolation: "worktree"` で起こしたもの）と `non_isolated` のそれぞれが `count` / `first_median` / `last_median` / `over_cap_pct` を持たなければならない（MUST）。件数だけの内訳にしてはならない（MUST NOT。隔離の有無は役割と相関して母集団の性質が異なるため、構成比が動いただけの変化と固定分そのものの増加を読み手が後から切り分けられる必要がある）。傾向判断の主系列は全体の `first_median` とし、`sources` はその切り分けに使う。

集計の母数は 2 種類あり、一致しない場合がある。`sources.isolated.count` と `sources.non_isolated.count` の合計は全体の `count` と一致しなければならない（MUST。分類できない件も母集団から落とさず `non_isolated` に寄せるため）。一方で `last_median` / `last_max` / `over_cap_pct` は**最終コンテキストが見つかった件だけ**を母数とし（窓を上限まで広げても `usage` 付きレコードが見つからない件は最終側の集計から除くため）、その母数は全体の `count` 以下になる（SHALL）。

1 体のコンテキスト量の定義は `subagent-context.sh` と同一で、assistant レコードの `input_tokens + cache_creation_input_tokens + cache_read_input_tokens` でなければならない（MUST）。初回はファイル先頭から最初に現れた `usage` 付き assistant レコード、最終は末尾から遡って最初に見つかる同レコードとする（SHALL）。上限は `--cap` または `DEV_WORKFLOW_CONTEXT_CAP`（既定 150000）を用いる（SHALL）。中央値は偶数件のとき中央 2 値の平均を四捨五入した整数とする（SHALL）。

走査対象は projects ディレクトリ（既定 `${CLAUDE_PROJECTS_DIR:-${CLAUDE_CONFIG_DIR:-~/.claude}/projects}`。`--projects DIR` で差し替えられる）配下の `*/*/subagents/agent-*.jsonl` の 1 経路に限らなければならない（MUST）。`isolation: "worktree"` で起こしたサブエージェントも同じ場所に置かれ、隔離によって変わるのはファイル名だけである（隔離ありは名前が載らず `agent-<agentId>.jsonl`、隔離なしは `agent-a<name>-<hash>.jsonl`）。したがってこの 1 経路で隔離エージェントも自然に含まれる。`subagents/` の外にあるトランスクリプト（メインセッション、および worktree の中から起動された入れ子の `claude` セッション。project ディレクトリ名が `*--claude-worktrees-agent-*` に一致するものを含む）は、サブエージェントではないので集計に含めてはならない（MUST NOT）。Workflow 経由で起こしたサブエージェント（`subagents/workflows/<wf-id>/agent-*.jsonl`）は `subagents/` の内側にあるが、固定深さのこの 1 経路に当たらないので母集団に含めない（MUST NOT）。

隔離の有無の分類は、同じディレクトリの `agent-<id>.meta.json` の `spawnedWithWorktree` が `true` かどうかで行う（SHALL）。meta.json が無い・読めない場合は `non_isolated` に数える（SHALL。ファイル名からの推定は行わない）。分類できないことを理由にその 1 件を全体の `count` から落としてはならない（MUST NOT）。

対象期間の判定はファイルの mtime で行う（SHALL。レコード内のタイムスタンプは見ない）。

トランスクリプトの全文を読んではならない（MUST NOT）。**ただし `--by-role` を指定した場合を除く**（この場合は「担当分類の優先順位」「`docs_median`」「`reread_pct`」の算出に加え、全体キー・`sources`・担当別の初回および最終コンテキストの判定にも全文走査の値を使う（SHALL）。部分読みである既定呼び出しの値とは僅かにずれうる）。`--by-role` を指定しない場合、初回は最初の `usage` 付きレコードで読み取りを打ち切り、最終は末尾から固定サイズの窓（既定 256 KiB）を読んで見つからなければ上限（4 MiB）まで窓を倍加し、それでも見つからない 1 件は最終側の集計から除く（SHALL）。

集計結果は `${SUBAGENT_CONTEXT_AUDIT_CACHE:-${CLAUDE_CONFIG_DIR:-~/.claude}/.subagent-context-audit}` に 1 行 JSON で保存しなければならない（MUST）。**ただし `--cache` を明示しない場合、`--by-role` を指定したときは既定パスに `.by-role` サフィックスを足したパス（`${SUBAGENT_CONTEXT_AUDIT_CACHE:-${CLAUDE_CONFIG_DIR:-~/.claude}/.subagent-context-audit}.by-role`）に保存する（SHALL。既定呼び出しと `--by-role` の集計内容が異なるため、同じキャッシュファイルを共有すると TTL 内でどちらかの結果が誤って返るのを避ける）。`--cache` を明示した場合はそのパスにそのまま保存する（`--by-role` の有無でサフィックスを足さない。呼び出し側が衝突を自分で管理する前提）。** キャッシュの mtime が `SUBAGENT_CONTEXT_AUDIT_TTL`（秒、既定 21600）以内なら、トランスクリプトを走査せずキャッシュの内容をそのまま出力する（SHALL）。`--refresh` は TTL を無視して再走査する（SHALL）。

この集計は観測専用であり、閾値に基づいてセッション・ツール・エージェントの実行を止めてはならない（MUST NOT。強制停止は別の仕組みが担う）。引数エラー以外はすべて exit 0 とし、トランスクリプトが 1 件も無い・projects ディレクトリが無い・`python3` が無い場合は `count` が 0 の結果を出して exit 0 で終わらなければならない（MUST。fail-open）。個々のレコードの JSON が壊れていても、その行を飛ばして他の件の集計を続けなければならない（MUST）。

この集計の守備範囲は次のとおりとする（SHALL）。①入力の出どころ: 対象は利用者の `${CLAUDE_PROJECTS_DIR:-${CLAUDE_CONFIG_DIR:-~/.claude}/projects}/*/*/subagents/agent-*.jsonl` と、同じ場所の `agent-<id>.meta.json`（Claude Code が書く）で、中身は Claude Code の出力形式に従う。②拾いたい誤り: サブエージェント以外のトランスクリプトや対象期間外の個体を数えること、壊れたレコードや `meta.json` の欠落で集計全体が落ちること、分類できない個体が母集団の合計から落ちること。③通ることを許す入力の具体例: `meta.json` が無い・読めない個体は隔離なしとして `non_isolated` に数えてよく、`--by-role` の全文走査と既定の部分読みで全体キーが僅かにずれてよい。④未知の形式のトランスクリプトを見つけるたびに規則を足して塞ぎ切ることは、この要件の完了条件にしない。

#### Scenario: 直近 14 日の集計が 1 行 JSON で出る

- **WHEN** 対象期間内に名前付きサブエージェントのトランスクリプトが複数存在する状態で `subagent-context-audit.sh` を実行する
- **THEN** `count` / `first_median` / `first_max` / `last_median` / `last_max` / `over_cap_pct` / `cap` / `days` / `sources` / `generated_at` を含む 1 行 JSON が出力され、exit 0 になる

#### Scenario: worktree 隔離のエージェントが集計に含まれる

- **WHEN** `subagents/` に、隔離ありのトランスクリプト（`agent-<agentId>.jsonl` と `spawnedWithWorktree: true` を持つ meta.json）と隔離なしのトランスクリプト（`agent-a<name>-<hash>.jsonl`）が混在している
- **THEN** 両方とも `count` に含まれ、前者は `sources.isolated`、後者は `sources.non_isolated` の `count` / `first_median` / `last_median` / `over_cap_pct` に反映される

#### Scenario: サブエージェント以外のトランスクリプトは数えない

- **WHEN** project ディレクトリ名が `--claude-worktrees-agent-<hash>` で終わるディレクトリの直下に `<uuid>.jsonl`（worktree の中から起動された入れ子の `claude` セッション）がある
- **THEN** そのファイルは `count` にも `sources` のどちらにも含まれない

#### Scenario: meta.json が無くても集計は落ちない

- **WHEN** 対象トランスクリプトの隣に meta.json が無い、またはその中身が壊れている
- **THEN** そのファイルは全体の `count` に含まれたまま `sources.non_isolated` に数えられ、`sources.isolated.count` と `sources.non_isolated.count` の合計は全体の `count` と一致する

#### Scenario: `--by-role` 指定時のみ全文走査が許される

- **WHEN** `--by-role` を付けて `subagent-context-audit.sh` を実行する
- **THEN** 担当分類・`docs_median`・`reread_pct` の算出のためにトランスクリプトの全文が前方から走査され、全体キー・`sources`・担当別の初回および最終コンテキストの判定にもその値が使われる。既定呼び出しの部分読みとは値が僅かにずれうる

#### Scenario: 既定と `--by-role` でキャッシュファイルが分かれる

- **GIVEN** `--cache` と `SUBAGENT_CONTEXT_AUDIT_CACHE` を指定せずに `subagent-context-audit.sh` と `subagent-context-audit.sh --by-role` を同じ環境で実行する（キャッシュの基点 `${CLAUDE_CONFIG_DIR:-~/.claude}` を <基点> と呼ぶ）
- **WHEN** それぞれの実行後にキャッシュファイルを見る
- **THEN** 既定の実行は `<基点>/.subagent-context-audit` に、`--by-role` の実行は `<基点>/.subagent-context-audit.by-role` に、それぞれ別ファイルとして結果が保存される

#### Scenario: 対象期間外のトランスクリプトは数えない

- **WHEN** mtime が `--days` の窓より古いトランスクリプトが projects ディレクトリにある
- **THEN** そのファイルは `count` にも `sources` のどちらの経路にも含まれない

#### Scenario: トランスクリプトが 1 件も無い環境

- **WHEN** projects ディレクトリが空、または存在しない状態で実行する
- **THEN** `count` が 0 の結果を出力して exit 0 で終わる（エラー終了しない）

#### Scenario: 一部のレコードが壊れていても集計が続く

- **WHEN** 対象トランスクリプトの一部に JSON として解釈できない行が混ざっている
- **THEN** その行は無視され、残りのレコードと他のファイルから統計が算出され、exit 0 になる

#### Scenario: 上限超の割合が出る

- **WHEN** 対象のうち最終コンテキストが `cap` を超えるものがある
- **THEN** `over_cap_pct` がその割合（0〜100）として出力される

#### Scenario: TTL 内はキャッシュを返す

- **WHEN** キャッシュファイルの mtime が `SUBAGENT_CONTEXT_AUDIT_TTL` 以内の状態で集計を実行する
- **THEN** トランスクリプトを走査せずキャッシュの内容をそのまま出力する。`--refresh` を付けた場合は TTL を無視して再走査し、キャッシュを更新する

#### Scenario: CLAUDE_CONFIG_DIR の下の会話記録を集計する
- **GIVEN** `CLAUDE_PROJECTS_DIR` が未設定で、`CLAUDE_CONFIG_DIR` が指す一時ディレクトリの `projects/<project>/<session>/subagents/agent-*.jsonl`（対象期間内）に usage 付きのトランスクリプトがあり、`HOME` の下には無い。キャッシュは `--refresh` を付けて無効化する
- **WHEN** `subagent-context-audit.sh --refresh` を `--projects` なしで実行する
- **THEN** `CLAUDE_CONFIG_DIR` の下のトランスクリプトを走査し、`count` が 1 以上になる

#### Scenario: キャッシュの既定が CLAUDE_CONFIG_DIR の下になる
- **GIVEN** `SUBAGENT_CONTEXT_AUDIT_CACHE` と `--cache` が未指定で、`CLAUDE_CONFIG_DIR` が一時ディレクトリを指す
- **WHEN** `subagent-context-audit.sh` を実行する
- **THEN** 集計結果は `<CLAUDE_CONFIG_DIR>/.subagent-context-audit` に保存され、`HOME` の下には作られない

### Requirement: 集計結果の永続化と監査手順の文書

サブエージェントのコンテキスト量の監査手順は `plugins/dev-workflow/docs/usage-audit.md` を正本としなければならない（SHALL）。この文書は次を含む（SHALL）: ① 集計スクリプト `subagent-context-audit.sh` の実行コマンド（`--days` / `--cap` / `--refresh` の使い方を含む）② 出力キーの意味（`first_median` / `last_median` / `over_cap_pct` / `sources` の隔離別統計）③ 何を見たら固定分が増えたと判断するか（全体の `first_median` の推移を主系列とし、動いたときは `sources` で母集団の構成変化と切り分ける）④ 集計結果が残るキャッシュファイルの場所。

この監査の出力先を SessionStart hook（`scripts/session-tripwires.sh`）の注入内容に足してはならない（MUST NOT）。SessionStart への注入は全セッション・全サブエージェントの起動時固定分を増やす側の変更であり、固定分の増加を止めるという目的に反するため、観測の経路はキャッシュファイルと文書にとどめる。既存の残量モード導出・共有枠モード導出・`subagent-context.sh` の要件は変更しない（MUST NOT）。

#### Scenario: 監査手順が文書からたどれる

- **WHEN** 固定分が増えていないかを確認したい人が `plugins/dev-workflow/docs/usage-audit.md` を読む
- **THEN** 実行コマンド・出力キーの意味・増加と判断する基準・キャッシュファイルの場所が揃っており、他のファイルを見ずに監査を 1 回回せる

#### Scenario: 集計結果が機械可読な形で残る

- **WHEN** 集計を 1 回実行したあとにキャッシュファイルを読む
- **THEN** 直近の集計結果が 1 行 JSON として残っており、そのまま別のツールに渡せる

#### Scenario: SessionStart の注入内容は増えない

- **WHEN** この change の実装後にセッションを開始する
- **THEN** `session-tripwires.sh` が注入する内容は従来どおりで、集計に由来する行は 1 行も増えていない

### Requirement: `--by-role` による担当別集計の出力

`subagent-context-audit.sh` は `--by-role` フラグを受け付けなければならない（MUST）。`--by-role` を付けない既定の呼び出しは、この要件の追加前と完全に同じ出力（既存キーの形・値）にならなければならない（MUST。走査コストも変えない）。

`--by-role` を付けた場合、出力 JSON のトップレベルに `by_role` キーを追加しなければならない（SHALL）。`by_role` は常に 6 個の担当名（`W` / `R1` / `G` / `Reviewer` / `decider` / `unknown`）をキーに持ち、該当する件が 0 件の担当でもキー自体は省略しない（SHALL。集計対象がどの担当を含むかを呼び出し側が知っている必要がないようにするため）。各値は `count` / `first_median` / `docs_median` / `last_median` / `over_cap_pct` を持ち（SHALL）、担当 `W` の値だけは追加で `reread_pct` を持たなければならない（SHALL）。

各担当の `first_median` / `last_median` / `over_cap_pct` の定義・母数（1 体のコンテキスト量の定義、初回・最終の判定方法、中央値の丸め方、`last_median` / `over_cap_pct` は最終コンテキストが見つかった件だけを母数にする点）は、全体の同名キーに使う既存 Requirement「サブエージェントのコンテキスト量の母集団集計」の定義と同一とし、担当ごとの部分母集団に適用したものでなければならない（MUST）。ただし `--by-role` 指定時は全体キー・`sources`・担当別の初回および最終コンテキストの判定に全文走査の値を使う（SHALL）。既定呼び出しは部分読みのため、全体キーや最終判定の値が僅かにずれうる。`count` が 0 の担当は `first_median` / `docs_median` / `last_median` を `null`、`over_cap_pct` を `0.0` とする（SHALL。`sources.isolated` / `sources.non_isolated` が 0 件のときと同じ扱い）。`W` の `reread_pct` は、算出対象（Requirement「`reread_pct`」参照）が 1 件も無い場合に `null` とする（SHALL）。

`by_role` の各担当の `count` の合計は、全体の `count` と一致しなければならない（MUST。分類できない件も `unknown` に含めて母集団から落とさないため）。

`--by-role` 指定時に `python3` が使えず既存の fail-open（固定文字列での `count: 0` 応答）に落ちる場合、`by_role` キーは出力しない（SHALL NOT。分類・集計そのものが `python3` を前提とするため）。この場合の応答は既存の fail-open 応答と同一のままとする。`python3` は使えるがトランスクリプトが 0 件の場合は、`by_role` の 6 キーそれぞれを `count: 0` の形（前段落のとおり）で出す（SHALL。fail-open ではなく正常系の 0 件応答のため）。

#### Scenario: 既定呼び出しは出力が変わらない

- **WHEN** `--by-role` を付けずに `subagent-context-audit.sh` を実行する
- **THEN** 出力 JSON に `by_role` キーは含まれず、既存キー（`count` / `first_median` / `first_max` / `last_median` / `last_max` / `over_cap_pct` / `cap` / `days` / `sources` / `generated_at`）の値はこの要件の追加前と同じになる

#### Scenario: `--by-role` で担当別の内訳が出る

- **WHEN** 対象期間内に `W` / `R1` / `G` の名前付きサブエージェントのトランスクリプトが混在する状態で `--by-role` を付けて実行する
- **THEN** 出力 JSON に `by_role` キーが追加され、`W` / `R1` / `G` / `Reviewer` / `decider` / `unknown` の 6 キー全部に `count` / `first_median` / `docs_median` / `last_median` / `over_cap_pct` が入る
- **AND** `by_role.W` にだけ `reread_pct` が入る

#### Scenario: 担当別の合計が全体件数と一致する

- **GIVEN** `--by-role` 指定の実行で `W` / `R1` / `G` / `Reviewer` / `decider` / `unknown` のいずれかに分類された件が混在する
- **WHEN** 各担当の `count` を合計する
- **THEN** その合計は全体の `count` と一致する

#### Scenario: 該当 0 件の担当は null / 0.0 で埋まる

- **GIVEN** `--by-role` 指定の実行で `Reviewer` に分類される件が 1 件も無い
- **WHEN** 出力 JSON を見る
- **THEN** `by_role.Reviewer.count` は `0`、`first_median` / `docs_median` / `last_median` は `null`、`over_cap_pct` は `0.0` になる

#### Scenario: python3 が無いときは by_role を出さない

- **GIVEN** 実行環境に `python3` が無い
- **WHEN** `--by-role` を付けて `subagent-context-audit.sh` を実行する
- **THEN** 出力は既存の fail-open 応答（`count: 0` の固定文字列）と同一で、`by_role` キーは含まれない

### Requirement: 担当分類の優先順位

`--by-role` の担当分類は、対象トランスクリプトの隣にある `agent-<id>.meta.json` を次の優先順位で判定しなければならない（SHALL）。

1. `agentType` が `dev-workflow:decider` と一致する場合、`description` の内容に関わらず常に `decider` に分類する
2. 1 に当たらず、`agentType` が `dev-workflow:reviewer` と一致する場合、`description` の内容に関わらず常に `Reviewer` に分類する
3. 1 にも 2 にも当たらない場合、`description` の先頭コロン区切りトークン（例: `W: #552 ...` の `W`）が正規表現 `^(W|R1|G|Reviewer)\d*$` に完全一致すれば、グループ1の担当名に分類する（末尾の数字は手渡し番号として扱う。`R1` 自体は担当名であり、`R12` は担当 `R1` と番号 `2` に分ける）
4. 1〜3 のどれにも当たらない（`description` が無い・コロンが無い・未知のトークン・`meta.json` が無い/読めない）場合は `unknown` に分類する

分類できない件（`unknown`）も `by_role` の合計・母集団の `count` から落としてはならない（MUST NOT）。

この分類は `agent-<id>.meta.json` の `agentType` / `description` という自由記述を解釈する要件であり、次の 4 点を守備範囲とする。①入力の出どころ: `description` は develop 本体が `plugins/dev-workflow/skills/develop/SKILL.md` の紐付け規約（役割を問わず記録先番号を `#N` の形で入れる。例: `W: impl for #288`、`G: gate for PR #400 (#288)`）に沿って書く。`agentType` は Agent 呼び出しの `subagent_type` がそのまま入る。②拾いたい誤り: develop の担当を別の担当に数えること、分類できない件が母集団の合計から落ちること。③通ることを許す入力の具体例: develop 以外の経路で起こした `G: ...` のような `description` も先頭トークン一致で `G` に数えてよい。`W2:` / `R12:` / `G3:` / `Reviewer1:` のような手渡し番号付き接頭辞はそれぞれ `W` / `R1` / `G` / `Reviewer` に分類する。`w:`（小文字）や `Reviewer-1:` のような規則外の接頭辞は `unknown` に落ちてよい（規約外の書式まで拾い切ることを目的にしない）。`general-purpose` で起こした古いレビュアーは `description` の先頭トークンだけで判定し、`Reviewer:` または `Reviewer1:` のような番号付き接頭辞で始まらなければ `unknown` に落ちてよい。④新しい書き方が見つかるたびに規則を足して塞ぎ切ることを完了条件にしない。

`Reviewer` は「G のレビュアー」に割り当てる担当名である。`dev-workflow:reviewer` で起こしたレビュアーは `agentType` で `Reviewer` に数えられる。新種別より前に `general-purpose` で起こしたレビュアーは `description` の先頭トークンで判定し、`Reviewer:` または `Reviewer1:` のような番号付き接頭辞で始まらなければ `unknown` に落ちうる（想定内の挙動とする）。事前分類で `dev-workflow:decider` で起こしたレビュアーは、1 の規則で `decider` に数える。

#### Scenario: `agentType` が `description` の見た目より優先される

- **WHEN** `agent-<id>.meta.json` の `agentType` が `dev-workflow:decider` で、同じファイルの `description` が `R1: 仕様レビュー` のように別役割の体裁を取っている
- **THEN** その件は `decider` に分類される

#### Scenario: レビュアーの種別は description に頼らず Reviewer に数えられる

- **WHEN** `agent-<id>.meta.json` の `agentType` が `dev-workflow:reviewer` で、`description` が `code review for PR #12` のように `Reviewer:` で始まっていない
- **THEN** その件は `Reviewer` に分類される

#### Scenario: `description` の先頭トークンで分類される

- **WHEN** `agentType` が `dev-workflow:decider` でも `dev-workflow:reviewer` でもなく、`description` が `G: #552 のマージ前検査` のように先頭コロン区切りトークンが `G` と完全一致する
- **THEN** その件は `G` に分類される

#### Scenario: 手渡し番号付き接頭辞は担当名に分類される

- **GIVEN** `agentType` による優先分類に当たらない
- **WHEN** description の先頭トークンが `W2:` / `R1:` / `R12:` / `G3:` / `Reviewer1:` である
- **THEN** それぞれ `W` / `R1` / `R1` / `G` / `Reviewer` に分類される

#### Scenario: どちらにも当たらない件は unknown に寄せられる

- **WHEN** `meta.json` が無い、または `agentType` が `dev-workflow:decider` でも `dev-workflow:reviewer` でもなく、`description` の先頭トークンが担当名と任意の手渡し番号の正規表現に一致しない
- **THEN** その件は `unknown` に分類され、全体の `count` には含まれたまま `by_role` の合計にも数えられる

### Requirement: `docs_median`（指示書の読み込み量の中央値）

`--by-role` は担当ごとに `docs_median` を算出しなければならない（SHALL）。算出対象のホップは、`Read` ツール呼び出し（`file_path` が harness の指示書格納パス `plugins/cache/oratta-claude-harness/` 配下の `.md` に一致するもの）または `Skill` ツール呼び出しを含む assistant ターンから、対応する `tool_result` を経て次に `usage` を持つ assistant レコードまでの 1 区間とする（SHALL）。各ホップの計上値は、次ホップの `usage` と現在の `usage` の差分とする（SHALL）。差分が負になった場合（コンパクション等でコンテキストが縮んだ場合）は 0 として計上する（SHALL）。1 ホップに複数の `tool_use` が混在する場合は、ホップ全体を docs 側の計上に丸める（SHALL。指示書以外の呼び出しコストと厳密に分離しない近似）。

`docs_median` は次の 2 段階で集約する（SHALL）。① 個体（1 トランスクリプト）ごとに、上記ホップの計上値をすべて合計し、その個体の「指示書読み込み量」とする。該当ホップが 1 つも無い個体は 0 とする（母数から除外しない）。② 担当内の全個体の①の値を中央値に集約したものを `docs_median` とする（偶数件のときは中央 2 値の平均を四捨五入した整数。既存の中央値の丸め方と同一）。

`docs_median` の算出はトランスクリプトの全文を前方から走査する必要があり、`--by-role` を指定したときにのみ行う（SHALL。既定呼び出しの走査コストは変えない）。`claude --plugin-dir` で開発用 clone から指示書を読んだ場合、パスが `plugins/cache/oratta-claude-harness/` に一致しないため docs 側の計上対象に含まれない（既知の制約とし、この change では対応しない）。

#### Scenario: 個体ごとのホップ差分が合計され担当内の中央値になる

- **GIVEN** 担当 `W` の個体 A に、`docs_median` の対象ホップが 2 つあり、その差分が 3000 と 2000 である（合計 5000）
- **AND** 同じ担当の個体 B には対象ホップが 1 つも無い（合計 0）
- **WHEN** `--by-role` を実行する
- **THEN** `by_role.W.docs_median` は個体 A の 5000 と個体 B の 0 の中央値である 2500 になる

#### Scenario: 指示書 Read を含むホップが docs_median に計上される

- **WHEN** ある担当のトランスクリプトに、`file_path` が `plugins/cache/oratta-claude-harness/` 配下の `.md` に一致する `Read` の `tool_use` を含む assistant ターンがあり、対応する `tool_result` の次に `usage` 付き assistant レコードが続く
- **THEN** その区間の `usage` 差分が、その個体の指示書読み込み量の合計に含まれる

#### Scenario: Skill 呼び出しも docs_median に計上される

- **WHEN** ある担当のトランスクリプトに `Skill` ツール呼び出しを含む assistant ターンがある
- **THEN** そのホップの `usage` 差分も同じ個体の指示書読み込み量の合計に含まれる

### Requirement: `reread_pct`（作業担当 W の読み直し割合）

`--by-role` は担当 `W` についてのみ `reread_pct` を算出しなければならない（SHALL）。単位は既存の `over_cap_pct` と同様に 0〜100 のパーセントとする（SHALL。0〜1 の比率にしない）。算出手順は次のとおり。

1. トランスクリプトパス `<projects>/<slug>/<sess>/subagents/agent-*.jsonl` の `<slug>` をプロジェクト識別子とし、各 `W` の `description` に含まれる `#N`（記録先の issue/PR 番号）との組で、同じ記録先を担当した `W` を `timestamp`（トランスクリプトの最初のレコードのもの）の開始順にグループ化する（SHALL）。`description` に `#N` が複数出現する場合は、最も左（最初）に出現するものを記録先番号として使う（SHALL）。同じ `#N` でも異なる `<slug>` は別グループとし、同じ `<slug>` と `#N` ならセッションが異なっても同じグループにする（SHALL）
2. 各グループの 2 番目以降の `W` について、そのグループ内で自分より前に開始した全 `W` が読んだファイルの和集合に対し、自分が読み直したファイルの割合（0〜100）を求める（SHALL）。「読んだファイル」は、`Read` ツールの `file_path` に加え、`Bash` ツールの `command` に含まれる `sed -n` / `cat` / `head` / `tail` の引数のファイルとする（SHALL。前任・後任の両方に同じ定義を使う）。一致判定はファイルの末尾のファイル名（ベースネーム）で行い、フルパス一致では判定しない（SHALL。worktree ごとに絶対パスの先頭が変わるため、同名の別ディレクトリ配下のファイルも読み直しとして数えてよい）
3. 各グループの最初の `W`（先行が存在しない個体）は、この中央値の母数から除く（MUST。分母が定義できないため）
4. `description` から `#N` が取れない `W` は `reread_pct` の対象から除く（MUST。グルーピングできない個体を母数に含めない）
5. 2 で求めた割合を担当 `W` 内で中央値に集約し `reread_pct` とする（SHALL）。対象が 1 件も無い場合は `null` とする（SHALL）

`Bash` の `command` からのファイルの取り出しは次の規則に従う（SHALL）。`|` `;` `&&` `||` 改行で区間に分け、先頭語が `sed`（`-n` を含むものだけ）・`cat`・`head`・`tail` の区間を対象にする。オプション、リダイレクト記号とその直後の語、標準入力を表す `-`、`head` / `tail` の `-n` / `-c` の値、`sed` のスクリプト（`-e` / `-f` が無いときの最初の非オプション語、および `-e` / `-f` の値）は、ファイルとして数えない。グロブ（`*` `?` `[`）やシェル変数（`$`）を含む語は、実ファイルが決まらないので数えない。字句分割できない区間は読み飛ばす。`grep` / `awk` など他のコマンドは対象外とする。

`sed` の「`-n` を含む」は、単独の `-n` オプションが付いた形だけを指す（SHALL）。`-ne` のようなまとめ書きは含めない（数えずに通してよい入力として扱う）。リダイレクトが語にくっついた形（`2>/dev/null`、`2>&1`、`>out.txt`、`<in.txt`）は、`>` か `<` を含む語を数えない規則で除外する（SHALL）。

この取り出しの守備範囲は次のとおりとする（SHALL）。
- 入力の出どころ: `W` のトランスクリプトに残った `Bash` の `command` 文字列だけ。実際のシェルの展開結果や実行結果は見ない
- 拾いたい誤り: `sed` のスクリプト、オプションの値、リダイレクト先、`echo` の引数を、読んだファイルとして数える過大計上
- 数えずに通してよい入力（取りこぼしを許容する）: `sed -n '1p;5p' f` のようにスクリプト内に `;` を含む形、`sed -ne ...` のまとめ書き、`cat "$F"` のような変数、`cat *.md` のようなグロブ、`xargs cat`、`grep` / `awk` / `less` による読み、heredoc の本文の行を改行で区間に分けたときの誤計上
- 取りこぼしや誤計上が新しく見つかるたびに塞ぎ切ることを、この Requirement の完了条件にしない（MUST NOT。近似であることを前提にする）

#### Scenario: 同一記録先の後続 W の読み直し割合が算出される

- **GIVEN** `#552` を記録先とする `W` が 2 体（先行・後続の順で開始）存在し、先行が `fileA.md` と `fileB.md` を読み、後続が `fileA.md` を読み直した
- **WHEN** `--by-role` を実行する
- **THEN** 後続の `W` の読み直し割合 `50.0`（2 ファイル中 1 ファイル）が `reread_pct` の算出対象に含まれる

#### Scenario: 先行が Read、後続が Bash の sed -n で読んだ同じファイルを数える

- **GIVEN** `#552` を記録先とする `W` が 2 体存在し、先行が `Read` で `fileA.md` を読み、後続が `Bash` の `sed -n '10,20p' /path/to/fileA.md` で同じファイルを読んだ
- **WHEN** `--by-role` を実行する
- **THEN** `reread_pct` は `0.0` ではなく、その 1 件を数えた値（`100.0`）になる

#### Scenario: cat / head / tail の各形でも数える

- **GIVEN** 先行が `Read` で `fileA.md` を読み、後続が `cat fileA.md`、`head -n 5 fileA.md`、`tail -n 5 fileA.md` のいずれかで同じファイルを読んだ
- **WHEN** `--by-role` を実行する
- **THEN** いずれの形でも、`reread_pct` はそのファイルを読み直しとして数えた値になる

#### Scenario: Read だけのトランスクリプトでは値が変わらない

- **GIVEN** 先行・後続とも `Bash` の読みを含まず `Read` だけでファイルを読んでいる
- **WHEN** `--by-role` を実行する
- **THEN** `reread_pct` はこの変更の前と同じ値になる

#### Scenario: スクリプト・オプション値・リダイレクトはファイルとして数えない

- **GIVEN** 後続が `sed -n '10,20p' fileA.md`、`head -n 20 fileA.md`、`cat fileA.md > out.txt`、`cat fileA.md 2>/dev/null` を実行した
- **WHEN** `reads` を集める
- **THEN** 数えられるのは `fileA.md` だけで、`10,20p` `20` `out.txt` `2>/dev/null` は含まれない

#### Scenario: グループ最初の W は母数から除かれる

- **GIVEN** `#552` を記録先とする `W` が 1 体だけ存在する（先行なし）
- **WHEN** `--by-role` を実行する
- **THEN** その `W` は `reread_pct` の中央値の母数に含まれない

#### Scenario: 記録先番号が取れない W は対象から除かれる

- **WHEN** ある `W` の `description` に `#N` の形式の記録先番号が含まれない
- **THEN** その `W` は `reread_pct` の算出対象から除かれる

#### Scenario: 記録先番号が複数出現する場合は最初のものを使う

- **GIVEN** ある `W` の `description` が `W: gate for PR #400 (#288)` のように `#N` を 2 つ含む
- **WHEN** グループ化のための記録先番号を決める
- **THEN** 最も左に出現する `#400` が使われる

#### Scenario: 別プロジェクトの同じ記録先番号は混ざらない

- **GIVEN** 異なる `<slug>` の下に同じ `#564` を記録先とする `W` が 1 体ずつ存在する
- **WHEN** `--by-role` を実行する
- **THEN** それぞれ別グループの最初の個体となり、`reread_pct` は `null` になる

#### Scenario: 同じプロジェクトの別セッションは同じ記録先に集計する

- **GIVEN** 同じ `<slug>` の異なるセッションに同じ `#564` の `W` が 2 体あり、先行・後続が同じ 1 ファイルを読む
- **WHEN** `--by-role` を実行する
- **THEN** 同じグループの後続個体として `reread_pct` は `100.0` になる

### Requirement: `usage-audit.md` への `--by-role` の追記

`plugins/dev-workflow/docs/usage-audit.md` は `--by-role` の使い方を追記しなければならない（SHALL）。追記内容は次を含む（SHALL）: ① `--by-role` の実行コマンド例 ② `by_role` 配下の出力キー（`count` / `first_median` / `docs_median` / `last_median` / `over_cap_pct` / `W` のみの `reread_pct`）の意味 ③ 担当分類の優先順位（`agentType` → `description` 先頭トークン → `unknown`）と `Reviewer` の接頭辞が規約に未確定である旨 ④ `reread_pct` の母数の注意（グループ最初の個体・記録先番号が取れない個体を除く、ベースネーム一致）。

#### Scenario: `--by-role` の読み方が文書からたどれる

- **WHEN** 担当別の傾向を確認したい人が `plugins/dev-workflow/docs/usage-audit.md` を読む
- **THEN** `--by-role` の実行コマンド・出力キーの意味・分類規則・`reread_pct` の母数の注意が揃っており、他のファイルを見ずに担当別監査を 1 回回せる

### Requirement: 実行役の種別は対応表の上限を超える格で起こせない

`scripts/agent-model-guard.sh` は、`subagent_type` が `dev-workflow:worker`（役 spec-write・implement）または `dev-workflow:gate-runner`（役 implement）で `model` があるとき、`plugins/dev-workflow/references/model-tier-map.json` の claude の列で `model` を格に戻し（照合の規則は `model-tier-resolution` の要件「上限の判定を Claude と Codex で共有する」）、その格が `role_caps` にあるその種別の役の上限（役が複数なら、そのうちいちばん低い上限）を超えるなら拒否しなければならない（MUST）。種別と役の対応は guard の中に置き、環境変数で足せる形にしてはならない（MUST NOT）。守備範囲は `model-tier-resolution` の要件「上限の判定の守備範囲」に従う。

#### Scenario: ゲート実行者の種別の完全 ID は拒否される

- **WHEN** `subagent_type: dev-workflow:gate-runner`・`model: claude-fable-5-1` の Agent 呼び出しをガードに通す
- **THEN** `permissionDecision` が `deny` になる

#### Scenario: 上限以下の格は通る

- **WHEN** `subagent_type: dev-workflow:worker` で `model: haiku`・`sonnet`・`opus` の呼び出しをそれぞれガードに通す
- **THEN** どれも無出力・終了コード 0 で通る

### Requirement: 上限の拒否理由は役と格を名指す

前の要件で拒否するとき、拒否理由は役・要求された格・その役の上限の格を含み、続けて決める役の種別名 `dev-workflow:decider`・実行役の代替（`sonnet` / `opus`）・規範（`rules/subagent-model-selection.md`）を含めなければならない（MUST）。

#### Scenario: 作業者の種別に最上位の格を付ける

- **WHEN** `subagent_type: dev-workflow:worker`・`model: fable` の Agent 呼び出しをガードに通す
- **THEN** `permissionDecision` が `deny` になり、理由に `spec-write`・`implement`・`最上位`・`上位`・`dev-workflow:decider` を含む

### Requirement: 上限の判定の対象外

上限の判定は、格に戻せない `model` と、`model` の省略（定義の `model` が使われる）を拒否してはならない（MUST NOT）。`dev-workflow:worker`・`dev-workflow:gate-runner` 以外の種別（`dev-workflow:reviewer`・`dev-workflow:decider`・`general-purpose` など）は上限の判定の対象外とし、従来の判定だけを受ける（SHALL）。`DEV_WORKFLOW_MODEL_GUARD=off` は上限の判定も解除する（SHALL）。

#### Scenario: 格に戻せない名前と省略は通る

- **WHEN** `subagent_type: dev-workflow:worker` で `model: fabel` の呼び出しと、`model` を省いた呼び出しをガードに通す
- **THEN** どちらも無出力・終了コード 0 で通る

### Requirement: 表が読めないときは Fable 判定に任せる

対応表が読めない・JSON として壊れている・claude の列か `role_caps` が欠けているとき、guard は上限の判定を飛ばし、要件「model 未指定の Agent spawn は hook が拒否する」の Fable 判定に任せなければならない（MUST。決める役以外の Fable は表が壊れていても拒否される）。

#### Scenario: 表が壊れていても Fable は止まる

- **WHEN** guard と表の一時コピーで表を壊し、`subagent_type: dev-workflow:worker`・`model: fable` の呼び出しをコピーの guard に通す
- **THEN** `permissionDecision` が `deny` になる

#### Scenario: 表が壊れていれば opus は通る

- **WHEN** 同じ壊れた表のコピーで、`subagent_type: dev-workflow:worker`・`model: opus` の呼び出しをコピーの guard に通す
- **THEN** 無出力・終了コード 0 で通る

### Requirement: 残量モードと共有枠モードの優先順位の表は 1 か所に置く

Fable 残量モード（`FABLE_BUDGET_MODE`）と共有枠モード（`SHARED_BUDGET_MODE`）の値ごとの効果と、両者と事前分類が重なったときの優先順位（①共有枠モード ②その範囲内で事前分類による決める役 ③Fable 残量モード）は、`plugins/dev-workflow/skills/develop/references/decision-criteria.md` の 1 つの表に置かなければならない（MUST）。この表と同じ形の表を他のファイルに置いてはならない（MUST NOT）。値ごとの効果の文は、`scripts/session-tripwires.sh` が注入する効果の文と食い違ってはならない（MUST NOT）。

#### Scenario: 表は decision-criteria.md だけにある

- **WHEN** develop 配下の手順書と `plugins/dev-workflow/references/model-tiers.md` から、残量モードと共有枠モードの値ごとの効果を表の行で並べた箇所を探す
- **THEN** `decision-criteria.md` の 1 つの表だけが見つかる

### Requirement: 他のファイルは残量モードと共有枠モードの優先順位を 1 行で指す

`skills/develop/references/pre-classification.md`・`skills/develop/references/roles/spec-reviewer.md`・`skills/develop/references/roles/worker/common.md`・`plugins/dev-workflow/references/model-tiers.md` は、優先順位を言い換えて書いてはならず（MUST NOT）、適用は `codex-develop.py request` が行うことと、表が `decision-criteria.md` にあることを 1 行で指さなければならない（MUST）。`skills/develop/references/roles/gate-runner.md` の本文にある同じ言い換えはこの要件の対象外とする（`gate-runner.md` の本文はゲートの手順書を割る別の変更が直す。この変更では参照先のパスだけを直す）。

#### Scenario: 他のファイルは 1 行で指す

- **WHEN** `pre-classification.md`・`spec-reviewer.md`・`worker/common.md`・`model-tiers.md` を読む
- **THEN** 優先順位の言い換えが無く、`request` が適用することと `decision-criteria.md` の表への参照が 1 行で書かれている

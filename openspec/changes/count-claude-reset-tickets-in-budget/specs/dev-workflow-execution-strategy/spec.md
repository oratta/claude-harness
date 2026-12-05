## MODIFIED Requirements

### Requirement: 共有枠モードが役割の既定モデルの下限を決める
共有枠モード `SHARED_BUDGET_MODE` は active スロットの週次の実効値（`usage-session-records` の規則でセッション記録と snapshot から求めた `weekly_all_pct`。全モデル共通の週次枠の消化率）と、その実効値に付いた容量 `capacity_pct`（`dev-workflow-headroom` の要件「Claude はリセット権 1 枚ごとに使える量を足す」の `claude_capacity_pct` で数えた `100 + 100 × 次の週次リセットより前に切れるリセット権の枚数`。付いていない・数でない・100 未満なら 100 として読む）から導出し、`scripts/session-tripwires.sh` が Fable 残量モードと並べてセッション文脈に注入しなければならない（SHALL）。導出の式は `scripts/usage_view.py` の 1 か所にだけ置く（SHALL）。導出の優先順位: ① 明示 env `SHARED_BUDGET_MODE` ② 明示 env が無く、セッション記録と snapshot の双方から週次の実効値が求まらない → `ok` ③ 容量に対する割合 `100 × weekly_all_pct ÷ capacity_pct > 90` → `depleted` ④ `weekly_all_pct − (capacity_pct − 100)` が週経過%（週次リセット時刻から算出）より大きい → `throttled` ⑤ それ以外 → `ok`。リセット権を数えないとき（`capacity_pct` が 100）は ③ が `weekly_all_pct > 90`、④ が `weekly_all_pct` が週経過% より大きい、になる。④ の境目は `dev-workflow-headroom` の行の `margin` が負になる境目と同じである。効果は `plugins/dev-workflow/skills/develop/references/decision-criteria.md` の表に置く（SHALL）: `ok` は制約なし、`throttled` は W / R1 / G の既定を Sonnet に落とし昇格上限 Opus・`abundant` の押し上げ無効、`depleted` は最安の役（explore と summarize）はそのまま、それ以外の役は中位（Sonnet）が上限・昇格なし（事前分類に当たっても Fable / Opus を使わない）。Fable 残量モードと共有枠モードが食い違うときは共有枠モードの下限が勝たなければならない（MUST）。導出は Fable 残量モードの導出を変えてはならない（MUST NOT）。Fable 残量モードの既定 `conserve` に倒れるのは、明示 env が無く、active スロットの実効値の `fable_weekly_pct` が求まらないとき（Fable 週次はセッション記録に無く snapshot だけから求めるので、snapshot が無い・その値かリセット時刻が無いとき）である。

守備範囲: 残量モードの導出の入力の出どころ・拾いたい誤り・通してよい入力・完了条件は、`dev-workflow-escalation-tripwires` の要件「SessionStart で残量モードを自動導出注入」の守備範囲の段落に従う（式が 1 か所なので守備範囲も 1 か所に置く）。

#### Scenario: Fable が余っていても全モデル枠が速く減っていれば throttled
- **WHEN** active スロットの実効値の `fable_weekly_pct` が週経過% 以下（abundant）で、週次の実効値 `weekly_all_pct` が週経過% より大きく 90 以下で、数えるリセット権が無い
- **THEN** `FABLE_BUDGET_MODE` は abundant、`SHARED_BUDGET_MODE` は throttled と注入され、役割の既定は Sonnet 起点になる

#### Scenario: 全モデル枠 90% 超は depleted
- **WHEN** 週次の実効値 `weekly_all_pct` が 90 を超え、数えるリセット権が無く、`SHARED_BUDGET_MODE` が未設定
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

#### Scenario: 今週中に切れるリセット権があれば容量に対して判定する
- **WHEN** `SHARED_BUDGET_MODE` が未設定で、active スロットの週次の実効値が使用 3%・週経過 1.2% で、そのスロットに次の週次リセットより前に切れるリセット権 1 枚がある（容量 200%）
- **THEN** 共有枠モードは `ok` に導出される（リセット権が無ければ `throttled`）

#### Scenario: リセット権があれば 90% を超えても容量に対しては depleted にならない
- **WHEN** `SHARED_BUDGET_MODE` が未設定で、active スロットの週次の実効値が 95% で、次の週次リセットより前に切れるリセット権 1 枚がある（容量 200%）
- **THEN** 共有枠モードは `depleted` にならない

#### Scenario: 週次リセットより後に切れるリセット権は数えない
- **WHEN** `SHARED_BUDGET_MODE` が未設定で、active スロットの週次の実効値が使用 3%・週経過 1.2% で、リセット権が次の週次リセットより後に切れる 1 枚だけ
- **THEN** 共有枠モードはリセット権の無いときと同じ `throttled` に導出される

#### Scenario: 容量を数えられなければ今の判定になる
- **WHEN** `headroom.py` を読み込めない scripts ディレクトリで、active スロットに次の週次リセットより前に切れるリセット権 1 枚・使用 3%・週経過 1.2% がある
- **THEN** 共有枠モードは容量 100 として `throttled` に導出され、例外で止まらない

### Requirement: model 未指定の Agent spawn は hook が拒否する
`hooks/hooks.json` は PreToolUse（matcher: `Agent`）に `scripts/agent-model-guard.sh` を登録しなければならない（MUST）。hook は stdin の payload（`tool_name` / `tool_input`）を読み、`tool_name` が `Agent` 以外なら何もしない。`tool_input.subagent_type` が `fork` なら `model` の有無にかかわらず共有枠モード（明示 env `SHARED_BUDGET_MODE`、無ければ `scripts/usage_view.py` が求める active スロットの全体週次枠の実効値 `weekly_all_pct` から導出。実効値はセッション記録と usage snapshot を突き合わせた値で、規則の正本は usage-session-records の「記録と snapshot から実効値を求める」。実効値に付いた容量 `capacity_pct` に対する割合で 90 超は `depleted`、`weekly_all_pct − (capacity_pct − 100)` が週経過% 超は `throttled`）が `ok` のときだけ許可し、それ以外は拒否する（MUST。fork は model パラメータを無視して親モデルで動くため）。共有枠モードは guard 自身の場所の `scripts/usage_view.py` から得なければならない（MUST）。導出の規則（明示 env の優先・データ無しは `ok`・90 超・週経過との比較）は要件「共有枠モードが役割の既定モデルの下限を決める」のとおりで、式は `usage_view.py` の 1 か所にだけ置き、`agent-model-guard.sh` は閾値の比較も週経過の計算も明示 env の優先の判定も自分で行ってはならない（MUST NOT）。判定に使う現在時刻は環境変数 `USAGE_PROBE_NOW`（整数）があればその値、無ければ現在時刻である。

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

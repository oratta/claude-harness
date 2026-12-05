## MODIFIED Requirements

### Requirement: Claude はリセット権 1 枚ごとに使える量を足す
headroom は Claude の各スロットについて、次の週次リセットより前に切れるリセット権（失効が `now` より後かつ週次リセットより前のもの。停止中・残り 0 を除く）を数え、その枚数を `rocket.count` に、最短の失効を `rocket.earliest_expiry` に出さなければならない（SHALL。無ければ `rocket` は null）。`capacity_pct` は `100 + 100 × rocket.count`、`left_pct` は `(100 − used_pct) + 100 × rocket.count` でなければならない（SHALL）。`deadline_at` は週次リセット、`deadline_reason` は `weekly_reset` でなければならない（SHALL）。

`surplus_pct` は flatmate の `account_allocation.py` の `evaluate_accounts` と同じ数え方でなければならない（SHALL）: 最初に切れる数えるリセット権の失効（無ければ週次リセット）までの区間の余り `max(0, to_cap − rate × 区間の時間)` に、数えるリセット権 1 枚ごとに天井の値を足す。`to_cap = (100 − used_pct) − (100 − 天井)`、`rate` は通常の消費ペースの上書きがあればそれ、無ければ `used_pct ÷ max(週の経過時間, 24 時間)`。

枚数は束ごとの `resets_left` の和で数えなければならない（SHALL。`resets_left: 2` の束は 2 枚）。`ends_at` が null の束は `tickets.count` に入れ、失効が分からないので `rocket` には入れない（SHALL）。

`reset_grants` の欄が無い・形が読めないときは、リセット権 0 枚と同じ数を出し、`tickets` を null にしなければならない（SHALL）。

headroom は、残量モードの導出（`usage_view.build_view`）が同じ数え方の容量を得るための関数 `claude_capacity_pct(grants, now, reset_at)` を持たなければならない（SHALL）。引数は 1 スロットの `reset_grants` の値（欄が無ければ `None`）・現在時刻・週次リセットの epoch 秒で、戻り値は行の `capacity_pct` と同じ `100 + 100 × 数えるリセット権の枚数` でなければならない（SHALL。読めない・無いときは 100）。この関数はファイルを読まず、設定（`HEADROOM_*`）も読んではならない（MUST NOT。設定の誤りで残量モードの導出を止めないため）。Claude の行の `capacity_pct`・`left_pct`・`rocket` とこの関数は、同じ数え方の 1 か所から求めなければならない（SHALL）。

#### Scenario: リセット権の枚数で使える量が変わる
- **WHEN** 週次の使用率 40%・週次リセットまで 24 時間の Claude のスロットに、リセット権が無い／12 時間後に切れる 1 枚／6 時間後と 12 時間後に切れる 2 枚／30 時間後に切れる 1 枚、の snapshot を入れる
- **THEN** `capacity_pct` が順に 100・200・300・100、`rocket.count` が順に null（`rocket` 自体が null）・1・2・null になる

#### Scenario: flatmate と同じ余りを出す
- **WHEN** flatmate の `test_account_allocation.py` の `Surplus` と `TicketSurplus` の Claude のケースと同じ使用率・週次リセット・リセット権・天井・ペースを入れる
- **THEN** `surplus_pct` が同じ値になる（例: 使用率 40%・残り 24 時間・リセット権なしで 43.3、12 時間後に切れる 1 枚で 136.7、6 時間後と 12 時間後で 228.3）

#### Scenario: 容量の関数は行と同じ数を返す
- **WHEN** 上の「リセット権の枚数で使える量が変わる」と同じ 4 通りのリセット権・使用率・週次リセットで、`claude_capacity_pct` と `claude_rows` の行の `capacity_pct` を比べる
- **THEN** 4 通りとも同じ値（100・200・300・100）になる。`HEADROOM_7D_CAP_PCT` が `abc` でも `claude_capacity_pct` は例外を出さない

### Requirement: アカウントごとの項目と status
`accounts` の各行は `provider`・`account`・`label`・`status`・`observed_at`・`five_hour_pct`・`used_pct`・`elapsed_pct`・`weekly_reset_at`・`rocket`・`tickets`・`capacity_pct`・`left_pct`・`deadline_at`・`deadline_reason`・`forecast`・`surplus_pct`・`margin` のキーを必ず持たなければならない（SHALL。値が分からないときは null）。並びは Claude（レジストリの宣言順）→ Codex でなければならない（SHALL）。数は丸めずに出す（SHALL）。

`status` は次の 4 つのどれかでなければならない（SHALL）:
- `ok`: 週次の実効値（使用率とリセット時刻）が読める。取得の古さと、リセットを過ぎて 0% に読み替えたことでは `ok` から外さない
- `stale`: 週次の値はあるが、取得時刻が今より 60 秒を超えて未来。`observed_at`・`five_hour_pct`・`used_pct`・`elapsed_pct`・`weekly_reset_at` は出し、余りの項目（`rocket` から `margin` まで）は null
- `missing`: 週次の値が読めない。数の項目は null
- `off`: レジストリでオフ（Claude はスロットの `enabled: false`、Codex はレジストリの `codex.enabled: false`）。数の項目は null で、Codex の取得もしない

`tickets` は持っているリセット権（停止中・残り 0・失効済みを除く）の `{count, earliest_expiry}`、`margin` は `週次の経過率 − used_pct + (capacity_pct − 100)`（期限ではなく週次で測る。リセット権の分は `capacity_pct` を通して足し、Codex と、数えるリセット権の無い Claude の行では `週次の経過率 − used_pct` と同じ値になる）、`forecast` は期限までに通常のペースで使った見込み `left_pct − rate × 期限までの時間` が 0 以上なら `{kind: "spare", pct}`、負なら `{kind: "exhaust", at}`（尽きる見込みの epoch 秒）でなければならない（SHALL）。

`observed_at` は、Claude では `usage_view.build_view` の `observed_at`、Codex ではキャッシュの `fetched_at` でなければならない（SHALL）。`five_hour_pct` は、Claude では `build_view` の `five_hour_pct`（実効値。リセット後は 0、無ければ null）、Codex ではキャッシュの `minutes` が 300 の窓の `used_percent`（`reset_at` を過ぎていれば 0、窓が無ければ null）でなければならない（SHALL）。`used_pct`・`elapsed_pct`・`weekly_reset_at`・`capacity_pct`・`left_pct`・`deadline_at`・`deadline_reason` の定義は、この要件と上の Claude・Codex の要件に書いたもののほか、design.md の決定 3 の表を正本とする。

**守備範囲**: 入力は、レジストリ `accounts.json`、`.usage-snapshot`（`reset_grants` を含む）、ステータスラインのセッション記録（`build_view` 経由）、Codex のキャッシュ `codex-usage/<hash>.json`、環境変数 `HEADROOM_7D_CAP_PCT`・`HEADROOM_NORMAL_RATE_PCT_PER_DAY` だけである。拾いたい誤りは、数でない・0〜100 の外の設定値（例外。CLI は終了コード 2）、形が読めない `reset_grants`・`resets`（リセット権 0 枚として数え `tickets` を null）、週次の値が読めない行（`missing`）、今より 60 秒を超えて未来の取得時刻（`stale`）である。通してよい入力は、取得から何日もたった値、週次リセットを過ぎて 0% に読み替えた値、`ends_at` が null の束、入力の中の未知のキー、今より 60 秒以内の未来の取得時刻（時計の小さなずれ）である。この検査は入力の穴が見つかるたびに塞ぎ切ることを完了条件にしない。

#### Scenario: 古い取得値も ok で数える
- **WHEN** 非 active の Claude のスロットの snapshot の値が 2 日前の取得で、週次リセットはまだ先
- **THEN** そのスロットは `status: ok` で、前回の使用率を下限として数える

#### Scenario: オフのスロット
- **WHEN** レジストリでスロット b が `enabled: false`
- **THEN** b の行は `status: off` で数の項目が null になり、`best` の候補にならない

#### Scenario: margin はリセット権の分を足す
- **WHEN** 週次の使用率 3%・週の経過率 1.2% の Claude のスロットに、リセット権が無い／週次リセットより前に切れる 1 枚／週次リセットより後に切れる 1 枚、の snapshot を入れる
- **THEN** `margin` が順に −1.8・98.2・−1.8 になる

#### Scenario: Codex の margin はリセット権で変わらない
- **WHEN** 週次の使用率 40%・週次リセットまで 24 時間の Codex の account のキャッシュに、6 時間後に切れるリセット権 1 枚がある
- **THEN** `margin` はリセット権の無いときと同じ `週次の経過率 − 40` になる

# dev-workflow-headroom Specification

## Purpose
TBD - created by archiving change add-headroom-calculation. Update Purpose after archive.

## Requirements

### Requirement: 余りの計算を headroom.py の 1 か所に置く
dev-workflow プラグインは `plugins/dev-workflow/scripts/headroom.py` を配布し、Claude の各スロットと Codex の account について「いつまでに、どれだけ余るか」を数える計算をこのファイルだけに置かなければならない（SHALL）。関数 `compute(now)` は引数 `now`（epoch 秒）だけを取り、`schema`・`computed_at`・`settings`・`best`・`best_by_provider`・`accounts` を持つ辞書を返さなければならない（SHALL）。`compute` はファイルを書かず、Codex の使用量を取得してはならない（MUST NOT）。

`compute` が読み込む入力は次の 3 つに限る（SHALL）: Claude の各スロットの実効値（`usage_view.build_view` と、オン・オフを `usage_view.read_slots`）、Claude のリセット権（`.usage-snapshot` の `accounts.<id>.reset_grants`）、Codex の `current` account の使用量とリセット権（`codex-develop.py` が書く `codex-usage/<hash>.json`）。Codex のオン・オフ（`codex.enabled`）は `usage_view.read_codex_enabled` 経由で読まなければならない（SHALL。レジストリの読み手を増やさない）。`.statusline-codex` を入力にしてはならない（MUST NOT）。

`compute` が列挙し、キャッシュのファイルを読む Codex の account は、`codex-develop.py` の自動選択の既定の対応（`CODEX_HOME`、未設定なら `~/.codex` が既存の絶対ディレクトリのときの `current`）だけでなければならない（SHALL）。`compute` がその cache を行に使うのは、Codex がオン（`codex.enabled` が `false` でない）で、cache の認証の主体（`identity`）がその home の主体と一致したときだけで、それ以外は `current` の行を `off` か `missing` にする。この `current` だけの限定は `compute` の列挙とファイルの読み込みにかかるもので、下の公開関数 `codex_row` にはかからない（`codex_row` は呼び手が主体を照合済みの任意の account の cache を受ける）。

headroom は、`compute` 以外の読む側（`codex-develop.py` の構成選択）が同じ数え方の行を得るために、行を返す公開関数を 2 つ持たなければならない（SHALL）。`compute` の行もこの 2 つから作り、同じ入力なら `compute` の `accounts` の行と一致しなければならない（SHALL）。

- `claude_rows(now, snapshot_path=None)`: Claude の各スロットの行をレジストリの宣言順に返す。`snapshot_path` を渡したときは、実効値（`build_view`）とリセット権の読み出しにそのファイルを使い、渡さないときは `compute` と同じ既定（`usage_view.default_paths`）を使う
- `codex_row(account, cache, now)`: 読み込み済みの Codex の cache 1 件（`read_codex_usages` の戻り値の値。`None` や形の合わない値も受ける）から、`provider` が `codex`・`account` が引数の名前の行を返す。`account` は `current` に限らず、呼び手が渡した任意の名前を受ける。認証の主体の照合と Codex のオン・オフの判定はしない（呼び手が済ませる。`codex-develop.py` では `read_codex_usages` が主体の食い違う cache を `None` にし、オフのときは呼ばない）。週次の値が読めないときは `status: missing` の行を返す

どちらの関数も天井とペースを引数で受けてはならず（MUST NOT）、要件「設定は headroom の中で 1 か所から解決する」の設定を中で読む（設定が不正なら `compute` と同じ例外を出す）。

**守備範囲（公開関数 `claude_rows`・`codex_row` が行の `status` を決める判定）**: ①入力の出どころは、`claude_rows` では `snapshot_path`（無ければ既定の `.usage-snapshot`）・レジストリ・ステータスラインのセッション記録から `build_view` が作る Claude の実効値とリセット権、`codex_row` では呼び手が渡す cache 1 件（`codex-develop.py` の `read_codex_usages` の値。cache ファイルの破損や手書きで形が崩れていることがある）、両方に共通して環境変数 `HEADROOM_7D_CAP_PCT`・`HEADROOM_NORMAL_RATE_PCT_PER_DAY` である。認証の主体の食い違いとオン・オフは呼び手の責任で、ここでは拾わない。②拾いたい誤りは、`None`・辞書でない cache・`fetched_at` やリセット時刻が整数でない・週次の使用率が有限の 0〜100 でない・週次窓（`minutes` が 10080）が無い値（`status: missing`）、週次の実効値の `observed_at`（Codex は `fetched_at`）が今より 60 秒を超えて未来の値（`status: stale`）、数でない・0〜100 の外の設定値（`compute` と同じ例外）である。③通してよい入力は、取得から何日もたった値でリセット時刻がまだ先のもの（下限として数える）、リセット時刻を過ぎた値（0% に読み替える）、リセット時刻が 7 日より先の値（`margin` が負になるだけ）、今より 60 秒以内の未来の取得時刻、5 時間窓が無い cache（`five_hour_pct` が null）、`resets` の無い cache、入力の中の未知のキー、`current` 以外の account 名である。④この判定は入力の穴が見つかるたびに塞ぎ切ることを完了条件にしない。

#### Scenario: compute は now だけを取る
- **WHEN** `compute` の引数を調べる
- **THEN** `now` 以外の引数（天井・ペース・入力のパス）を持たない

#### Scenario: Codex の既定 home が無い
- **WHEN** `CODEX_HOME` が未設定で `~/.codex` が存在しない
- **THEN** `accounts` に Codex の行を出さず、Claude の行だけを数える

#### Scenario: 公開関数の行は compute の行と一致する
- **WHEN** Codex がオンで、既定の home（`CODEX_HOME`）が実在する絶対ディレクトリであり、その `current` の cache の認証の主体が home の主体と一致する（`compute` がその cache を行に使う）状態で、同じ snapshot・レジストリ・cache について `compute(now)` と、`claude_rows(now)` と `codex_row('current', <その cache>, now)` を呼ぶ
- **THEN** Claude の行と Codex の行がそれぞれ `compute` の `accounts` の行と一致する

#### Scenario: codex_row は current 以外の account も数える
- **WHEN** `codex_row('work', <週次窓の揃った cache>, now)` を呼ぶ
- **THEN** `provider` が `codex`・`account` が `work` の `status: ok` の行を返し、`margin` と `surplus_pct` は同じ cache を `current` として数えた行と同じ値になる

#### Scenario: codex_row は形の崩れた cache を missing にする
- **WHEN** `codex_row` に `None`、辞書でない値、週次窓の無い cache を順に渡す
- **THEN** どれも例外を出さず `status: missing` の行を返す

#### Scenario: codex_row は 60 秒を超えて未来の取得時刻を stale にする
- **WHEN** `fetched_at` が現在より 60 秒後・61 秒後の cache を `codex_row` に渡す
- **THEN** 60 秒後は `status: ok`、61 秒後は `status: stale` の行になる

#### Scenario: 公開関数は天井を受けない
- **WHEN** `claude_rows` と `codex_row` の引数を調べる
- **THEN** 天井・ペースの引数を持たない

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

### Requirement: Codex はリセット権の失効を期限にする
headroom は Codex の account（`compute` では `current`、`codex_row` では呼び手が渡した account）について、リセット権で使える量を足してはならない（MUST NOT。`capacity_pct` は 100、`left_pct` は `100 − used_pct`）。次の週次リセットより前に切れるリセット権があれば、`deadline_at` をその最短の失効、`deadline_reason` を `ticket_expiry` にし、`elapsed_pct` を週の始まり（週次リセットの 7 日前）から期限までに対する経過率にしなければならない（SHALL）。無ければ `deadline_at` は週次リセット、`deadline_reason` は `weekly_reset` でなければならない（SHALL）。`surplus_pct` は `max(0, to_cap − rate × (deadline_at − now) / 3600)` でなければならない（SHALL）。キャッシュに `resets` が無いときは、リセット権 0 枚と同じ数を出し、`tickets` を null にしなければならない（SHALL）。Codex の `tickets.count` は `resets.available_count` から、`resets.expires_at` のうち整数で `now` 以前のもの（取得後に失効したリセット権）の数を引いた値（0 未満にしない）、`tickets.earliest_expiry` と `rocket` は `resets.expires_at` のうち整数で `now` より後のものから数えなければならない（SHALL。null の失効は `rocket` に入れない）。

Codex の週次の使用率は次の規則で読まなければならない（SHALL）: 7 日窓（`minutes` が 10080）を使い、リセットを過ぎた値は 0% として読んでリセットを週単位で先へ送り、取得時刻の古さでは外さない。未来の取得時刻の扱いは要件「アカウントごとの項目と status」の 60 秒の規則に従う。`codex-develop.py` の構成選択はこの規則で数えた行の `margin` を使う（`codex-role-profiles` capability）。

#### Scenario: リセット権が週次リセットより前に切れる
- **WHEN** 週次の使用率 40%・週次リセットまで 24 時間の Codex の account のキャッシュに、6 時間後に切れるリセット権 1 枚がある
- **THEN** `capacity_pct` が 100、`deadline_reason` が `ticket_expiry`、`deadline_at` がそのリセット権の失効時刻、`surplus_pct` が flatmate と同じ 48.3 になる

#### Scenario: 週次リセットより後に切れるリセット権は期限を変えない
- **WHEN** Codex の account のリセット権が週次リセットより後に切れる
- **THEN** `deadline_reason` が `weekly_reset`、`rocket` が null、`surplus_pct` がリセット権の無いときと同じになる

### Requirement: 設定は headroom の中で 1 か所から解決する
headroom は天井 `HEADROOM_7D_CAP_PCT`（既定 90、0 以上 100 以下）と通常の消費ペースの上書き `HEADROOM_NORMAL_RATE_PCT_PER_DAY`（既定なし、0 以上 100 以下。%/日）を `compute` の中で環境変数から読み、解決した値を出力の `settings`（`cap_7d_pct`・`normal_rate_pct_per_day`）に載せなければならない（SHALL）。呼び手が天井やペースを渡す引数・CLI オプションを持ってはならない（MUST NOT）。値が数でない・範囲外のときは既定値に倒さず、`compute` は例外を出し、CLI は終了コード 2 で何も書かず、標準出力に何も出さない（SHALL。理由は標準エラーに出す）。

#### Scenario: 天井を変えると余りと best が変わる
- **WHEN** 2 つの Claude のスロットのうち、`HEADROOM_7D_CAP_PCT` が既定のときは一方が、下げたときは他方が `surplus_pct` 最大になる snapshot を入れて、天井を変えて 2 回数える
- **THEN** `surplus_pct` と `best` が天井に応じて変わり、`settings.cap_7d_pct` が使った値になる

#### Scenario: 天井を呼び手から渡せない
- **WHEN** `headroom.py --json --cap 80` のように天井を引数で渡す
- **THEN** 終了コード 2 で拒否し、標準出力に何も出さない（理由は標準エラーに出す）

#### Scenario: 不正な設定値
- **WHEN** `HEADROOM_7D_CAP_PCT` が `abc` か `120`
- **THEN** `headroom.py write` は終了コード 2 で `.headroom.json` を書かない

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

### Requirement: 一番余っているアカウント（best）を選ぶ
`best` は、`status` が `ok` で `surplus_pct` が数で、5 時間の使用率が 90% 未満（分からないときは候補に残す）のアカウントのうち、`surplus_pct` が最大のものの `{provider, account}` でなければならない（SHALL。候補が無ければ null）。同点は Claude を Codex より先に、同じ provider の中は宣言順で先のものを選ばなければならない（SHALL）。`best_by_provider` は `claude`・`codex` のキーを持ち、それぞれ同じ規則をその provider の中だけで当てた結果でなければならない（SHALL）。

#### Scenario: 5 時間の使用率が高いアカウントは外す
- **WHEN** `surplus_pct` 最大の Claude のスロットの 5 時間の使用率が 92%
- **THEN** `best` はそのスロットではなく、次に `surplus_pct` が大きい候補になる

#### Scenario: Codex が一番余るときも Claude の最大を出す
- **WHEN** Codex の `current` の `surplus_pct` が全 Claude のスロットより大きい
- **THEN** `best` は Codex の `current`、`best_by_provider.claude` は Claude のスロットの中の最大になる

### Requirement: .headroom.json を schema 1 で書く
`headroom.py write` は `compute(now)` の結果を `${CLAUDE_CONFIG_DIR:-~/.claude}/.headroom.json` に、同じディレクトリの一時ファイルへ書いてから rename で置き換えなければならない（SHALL）。トップレベルは `schema`（整数 1）・`computed_at`（epoch 秒）・`settings`・`best`・`best_by_provider`・`accounts` でなければならない（SHALL）。キーを消す・意味を変えるときは `schema` を上げなければならない（MUST。キーを足すだけなら上げない）。`--refresh-codex` を付けたときは、書く前に `codex-develop.py` の `read_codex_usages` で Codex の使用量を取り直さなければならない（SHALL。Codex がオフ・既定の home が無いときは取り直さない）。`headroom.py --json` は書かずに同じ内容を標準出力に 1 行で出す（SHALL）。

#### Scenario: 書き込みは原子的
- **WHEN** `headroom.py write` を走らせる
- **THEN** `.headroom.json` は前の内容か新しい内容のどちらかで、途中まで書かれた状態にならない

### Requirement: usage-probe が snapshot を書いた直後に headroom を書く
`usage-probe.sh` は `.usage-snapshot` の置き換えに成功した直後に、同じディレクトリの `headroom.py write --refresh-codex` を呼ばなければならない（SHALL）。ただし、新しい起動口が `USAGE_PROBE_SKIP_CODEX_REFRESH=1` を渡した場合だけ `--refresh-codex` を付けずに呼ぶ（SHALL。起動口自身が Codex 明示登録の取得と成否判定を担い、未登録・オフ・無人で対象外の `current` を付随取得しないため）。headroom の出力と終了コードを probe の結果に伝えてはならない（MUST NOT。probe は今までどおり終了コード 0 で終わる）。呼ぶかどうかは snapshot を書いたかどうかだけで決め（SHALL。全スロットが失敗しても `reset_grants` を除くために snapshot を書き直す既存の経路では呼ぶ）、テスト経路（`USAGE_PROBE_RESPONSE_FILE` か `USAGE_PROBE_RESPONSE_FILE_<ID>` を設定した実行）ではそれに加えて `USAGE_PROBE_HEADROOM` が空でないときだけ呼び（SHALL。それを設定しないテストが本物の `~/.claude/.headroom.json` と `~/.codex` の cache に触れないため）、snapshot を書かなかった実行（全スロットの失敗で書き直す欄も無かったとき・取得の間隔内・ロックを取れない）では headroom を呼んではならない（MUST NOT）。

**守備範囲（Codex 更新の抑止判定）。** 入力元は新しい起動口から probe に渡す環境変数 `USAGE_PROBE_SKIP_CODEX_REFRESH` であり、headroom を呼ぶ前提となる snapshot の書き込み結果と既存のテスト用環境変数の判定は維持する。防ぐ誤りは、起動口自身の取得に加えて未登録・オフ・無人で対象外の `current` を付随取得することと、抑止時に headroom の書き込みまで止めることである。抑止変数が未設定の通常 probe は従来どおり更新を通し、`1` を渡す新しい起動口は headroom の書き込みを通す。この変数で呼び手の真正性まで保証せず、新たな入力の穴を塞ぎ切ることをこの変更の完了条件にしない。

#### Scenario: probe のあとに .headroom.json ができる
- **WHEN** テスト用の応答ファイルで `usage-probe.sh` を走らせ、snapshot が書かれる（Codex はオフか既定の home が無い）
- **THEN** `${CLAUDE_CONFIG_DIR}/.headroom.json` が `schema: 1` で書かれ、Claude のスロットの行が `status: ok` で並ぶ

#### Scenario: headroom が失敗しても probe は成功する
- **WHEN** `HEADROOM_7D_CAP_PCT` が不正な値で `usage-probe.sh` を走らせる
- **THEN** snapshot は書かれ、probe は終了コード 0 で終わり、`.headroom.json` は書かれない

#### Scenario: 新しい起動口は付随する current の取得を止める
- **WHEN** `USAGE_PROBE_SKIP_CODEX_REFRESH=1` を指定して probe が snapshot を書く
- **THEN** headroom は書くが Codex の使用量取得は呼ばない。未設定なら従来どおり `--refresh-codex` を付ける

### Requirement: 起動用の比較は両 provider のリセット権を含めない
headroom は新しい起動口用にリセット権を含めない比較の口を提供しなければならない（SHALL）。各行の surplus_pct は `max(0, cap - used_pct - rate_per_hour * hours_left)` とし、hours_left は週次リセットまでの時間、rate は既存の通常ペース、cap は既存の天井設定とする（SHALL）。リセット権の枚数を加算せず、失効時刻によって期限も短縮しない（MUST NOT）。計算を起動スクリプトに複製してはならない（MUST NOT）。

#### Scenario: Claude のリセット権を加算しない
- **WHEN** 天井 90%、通常ペース 0、Claude は週次使用率 60% と週次リセット前に失効する有効なリセット権 1 枚、Codex は使用率 40% である
- **THEN** 起動用 surplus_pct は Claude 30、Codex 50 となり Codex を選ぶ。同じ入力の既存 compute と cld は従来どおりリセット権を含む Claude を選ぶ

#### Scenario: Codex の失効時刻を比較期限にしない
- **WHEN** Codex は週次使用率 40%、週次リセットまで 24 時間で、週次リセットより前に切れるリセット権がある
- **THEN** 通常ペースの自動推定では `max(0, 90 - 40 - (40 / 144) * 24)` に一致する。リセット権が無い場合も同じ余裕で、既存 codex_row の期限と surplus_pct は従来の結果を保つ

#### Scenario: 通常ペースと天井を共通の設定から読む
- **WHEN** `HEADROOM_7D_CAP_PCT=80`、`HEADROOM_NORMAL_RATE_PCT_PER_DAY=12`、使用率 40%、週次リセットまで 24 時間を与える
- **THEN** 起動用 surplus_pct は両 provider とも 28 となる。設定を省略した場合の rate は `used_pct / max(168 - hours_left, 24)` で、呼び手が別の天井やペースを渡す口は作らない

### Requirement: 起動用比較の適格条件と同点順序を共通にする
起動用比較は、オンで status が ok、surplus_pct が有限の数、5 時間使用率が 90% 未満の行を選択対象としなければならない（SHALL）。5 時間使用率が未知なら候補に残す。Codex は起動口が今回の更新成功と主体一致を確認した入力だけを比較する（SHALL）。同点は Claude を先、provider 内は登録宣言順とし、候補なしは選択なしを返す（SHALL）。

**守備範囲。** 入力元は Claude 実効値と今回更新・主体照合済みの Codex 使用量から作る行。不適格な行や Codex の旧キャッシュの選択を防ぐ。未知の 5 時間使用率、余裕 0 の適格行、有効な Claude の旧観測値は通す。未知値の全解消や新たな入力の穴を塞ぎ切ることは完了条件にしない。

#### Scenario: 短期枠の境界と未知値
- **WHEN** 同じ起動用 surplus_pct のアカウントで 5 時間使用率がそれぞれ 89.9%、90%、未知である
- **THEN** 90% の行だけを外し、残る二つは宣言順で選ぶ。surplus_pct が 0 の適格な行も候補に残る

#### Scenario: 同点は provider と宣言順で決める
- **WHEN** Claude `a`、Claude `b`、Codex `work`、Codex `personal` の余裕が等しい
- **THEN** 全体比較は Claude `a`、Codex 内の比較は `work` を選ぶ

#### Scenario: 欠測と未来の観測は比較しない
- **WHEN** off、missing、今より 60 秒を超えて未来の観測による stale の行だけを与える
- **THEN** 選択なしとなる。60 秒以内の未来は既存の時計ずれ許容に従い、Codex の更新失敗を過去キャッシュの ok に読み替えない

### Requirement: 起動用比較を追加しても既存の読み手の意味を保つ
新しい起動用比較を追加しても、`compute(now)`・`claude_rows`・`codex_row` の既存出力、`.headroom.json` の schema と best、`cld` の選択・縮退・診断、develop の margin による構成選択、statusline の Codex current の列挙は変えてはならない（MUST NOT）。Codex 登録簿を既存 compute の列挙へ流し込まず、通常 probe の Codex 更新も維持する（SHALL）。

#### Scenario: 起動用比較の後も既存出力が変わらない
- **WHEN** 同じ入力で既存 compute の結果を取り、起動用比較を行った後、再び compute を呼ぶ
- **THEN** 元の行やキャッシュは起動用比較に書き換えられず、compute の結果は一致する

#### Scenario: Codex 登録を足しても既存 current は増えない
- **WHEN** `codex.accounts` に二つの home を登録する
- **THEN** 新しい起動口は二つを比較できるが、既存 compute・develop・statusline の自動列挙は従来の current のままである

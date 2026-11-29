# dev-workflow-headroom Delta

## MODIFIED Requirements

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

## ADDED Requirements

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

**守備範囲（起動用候補の適格判定）。** 入力元は既存の Claude 実効値と、起動口が今回の更新成功・主体一致を確認した Codex 使用量から headroom が作る行である。防ぐ誤りは、off・missing・stale、有限でない surplus_pct、5 時間使用率 90% 以上の行や、更新に失敗した Codex の旧キャッシュを選択することである。未知の 5 時間使用率、surplus_pct が 0 の適格な行、既存規則で有効な Claude の旧観測値は通し、60 秒以内の未来の観測も既存の時計ずれ許容に従う。未知値の全解消や観測の完全な鮮度は保証せず、新たな入力の穴を塞ぎ切ることをこの変更の完了条件にしない。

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

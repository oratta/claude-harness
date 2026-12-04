## MODIFIED Requirements
### Requirement: `.headroom.json` の値を使えるアカウントを決める
`plugins/statusline/scripts/statusline.sh` は、`${CLAUDE_CONFIG_DIR:-~/.claude}/.headroom.json`（oratta/claude-harness#1300 の `headroom.py` が書く schema 1）を読み、表示するアカウントごとに、その値を使えるかどうかを決めなければならない（SHALL）。statusline は値を読むだけで、余り・使える量・期限を数え直してはならず（MUST NOT）、headroom.py を含む他プラグインのスクリプトを実行時に呼んではならない（MUST NOT）。

入れ物の形は #1300 の schema 1 の確定版に従う。この要件を書いた時点の仮の形は change の design.md「D1. 仮に置いた JSON の形」で、トップレベルの `accounts` 配列の要素が `provider`（`"claude"` / `"codex"`）と `account` を持ち、Claude の要素は `account` が登録簿のスロットの `id`（登録簿が無いときは `default`）、Codex の要素は `account` が `current` のものが statusline の Codex の行に当たるとする。時刻（`computed_at`・`weekly_reset_at`・`earliest_expiry`）は epoch 秒の整数と、ISO 8601 の `Z` か `±HH:MM` の時差付きの文字列（小数秒は落とす）の両方を読む。

アカウントの値を使えるのは、次のすべてを満たすときだけでなければならない（SHALL）:

1. ファイルがあり、トップレベルがオブジェクトで、`schema` が数値の 1
2. `computed_at` が読め、現在時刻との差（現在 − `computed_at`）が 21600 秒未満
3. そのアカウントに当たる要素がちょうど 1 つあり、その `status` が文字列の `"ok"`
4. 要素の `weekly_reset_at` が読め、statusline がそのアカウントの行に描く週次のリセット時刻（Claude は `7d All` の行のリセット時刻、Codex は `windowDurationMins` が 10080 の窓のリセット時刻）との差が 3600 秒以内。描く行に週次のリセット時刻が無ければ満たさない
5. `rocket` が null か、`count` が 1 以上の整数で `earliest_expiry` が読めて現在より後のオブジェクト
6. `tickets` が null か、`count` が 0 以上の整数のオブジェクトで、その `earliest_expiry` が null・欠落、または読めて現在より後
7. Claude で `rocket` が null でないとき、`capacity_pct` が 100 より大きい数値

1 つでも外れたアカウントは、この要件を足す前の描き方で描かなければならない（SHALL。ただし要件「ロケットモードのための列を空ける」の空白は除く）。使える項目だけを拾って一部を描いてはならない（MUST NOT）。どのアカウントの値も使えないとき、レートリミット表示はこの要件を足す前とバイト単位で同一でなければならない（SHALL。ただし 1 スロットで Codex の行が出るときの Claude の行の名前の列（要件「Codex の行の名前は Codex とアカウント名にする」）は除く）。

statusline が読む項目は `schema`・`computed_at`・各要素の `provider`・`account`・`status`・`weekly_reset_at`・`rocket`・`tickets`・`capacity_pct` だけとする。バーの使った量は今と同じ出どころ（active は stdin のライブ値、非 active は snapshot とセッション記録から選んだ値、Codex は `.statusline-codex`）から取り、要素の `used_pct` で置き換えてはならない（MUST NOT）。

ファイルは全アカウント分を jq 1 回で読まなければならない（SHALL）。ファイルが無いときは jq を起動してはならない（MUST NOT）。

**既知の制約（意図して直さない）**: `usage-probe.sh` は週次リセットをまたいでも、取り直しの間隔（`USAGE_PROBE_INTERVAL` / `USAGE_PROBE_STALE`、既定 10800 秒）が経つまで `.usage-snapshot` と `.headroom.json` を取り直さない。そのため Claude の週次リセット直後の最大 3 時間ほど、`.headroom.json` の `weekly_reset_at` はリセット前の時刻のまま残り、条件 4 の差が 3600 秒を超えて値を使えず、ロケットモードを描かない。リセット権の失効が新しい週の中に入りロケットモードの条件を満たしていても同じである。この間は普通の表示になるだけで、誤った値は描かない。これを直す変更（リセット時刻を過ぎたら取り直す・古い `weekly_reset_at` を読み替える等）はこの要件に含めない。手で回避するときは `usage-probe.sh --refresh` で取り直す。

**守備範囲**（この要件の `.headroom.json` の読み取りに限る）
- 入力の出どころ: 同じマシンの dev-workflow の `headroom.py`（oratta/claude-harness#1300）が書く自分のファイル。外部の第三者が作る入力ではない。probe が止まれば古いまま残り、#1300 の版が変われば形が変わりうる
- 拾う誤り: 条件 1〜7 の外れ（JSON として読めない・`schema` が 1 でない・`accounts` が配列でない・`computed_at` が古い・当たる要素が 0 個か 2 個以上・`status` が `ok` でない・`weekly_reset_at` が描く値とずれる・`rocket` / `tickets` / `capacity_pct` の型崩れ・失効を過ぎた `earliest_expiry`）。どれもそのアカウントを「使えない」に倒し、今の描き方に戻す
- 意図的に通す入力: 未知のキー、読まない項目（`used_pct`・`elapsed_pct`・`deadline_at`・`deadline_reason`・`forecast`・`surplus_pct`・`margin`・`best`・`label`）の欠落や型崩れ、`tickets.earliest_expiry` の null・欠落、時刻の epoch 秒と ISO 8601 の混在、`capacity_pct` の小数（整数に丸める）、他のアカウントの要素の崩れ（そのアカウントだけ使えなくなり、他は使える）
- 未知の穴を塞ぎ切ることを完了条件にしない。想定外の形はそのアカウントを使えないに倒し、行の他の部分は変えない

#### Scenario: ファイルが無ければ今と同じ
- **WHEN** `.headroom.json` が無く、Codex の行が出ない状態で、この要件を足す前と同じ stdin・snapshot・登録簿で statusline を実行する
- **THEN** 出力は足す前とバイト単位で一致する

#### Scenario: status が ok でなければ今と同じ
- **WHEN** 当たる要素の `status` が `stale`・`missing`・`off` のいずれかで、`rocket` と `tickets` を持つ `.headroom.json` を置いて statusline を実行する
- **THEN** 出力は `.headroom.json` が無いときとバイト単位で一致する

#### Scenario: 古いファイルは使わない
- **WHEN** `computed_at` が現在より 21600 秒前の `.headroom.json` を置いて statusline を実行する
- **THEN** 出力は `.headroom.json` が無いときとバイト単位で一致する

#### Scenario: 読めない形は使わない
- **WHEN** `.headroom.json` が JSON として読めない、`schema` が 2、`accounts` が配列でない、のいずれかの状態で statusline を実行する
- **THEN** 出力は `.headroom.json` が無いときとバイト単位で一致する

#### Scenario: 失効を過ぎたリセット権を持つ値は使わない
- **WHEN** 当たる要素の `rocket.earliest_expiry` が現在より前の `.headroom.json` を置いて statusline を実行する
- **THEN** そのアカウントの行は `.headroom.json` が無いときと同じに描かれ、🚀 は出ない

#### Scenario: 週次の窓が違えば使わない
- **WHEN** Codex の要素の `weekly_reset_at` が、`.statusline-codex` の週次の窓のリセット時刻と 2 時間違う
- **THEN** Codex の行は、要件「ロケットモードのための列を空ける」の空白を除いて、`.headroom.json` が無いときと同じ中身で描かれる

#### Scenario: 使えるアカウントだけが変わる
- **WHEN** 2 スロットの登録簿で、スロット `a` の要素は使える条件を満たし、スロット `b` の要素は `status` が `stale` の `.headroom.json` を置く
- **THEN** `a` の行だけがロケットモードの描き方（要件「Claude のロケットモードを描く」）になり、`b` の行の中身（バー・数字・右端の区画）は、要件「ロケットモードのための列を空ける」の空白を除いて、`.headroom.json` が無いときと同じになる

#### Scenario: jq はファイルがあれば 1 回、無ければ起動しない
- **WHEN** jq の起動のうち引数に `.headroom.json` を含むものを数えるスタブを PATH の先頭に置き、2 スロットの登録簿と Codex の行が出る状態で、`.headroom.json` を置いたときと置かないときにそれぞれ statusline を実行する
- **THEN** 置いたときの数は 1、置かないときの数は 0 になる

## MODIFIED Requirements

### Requirement: 起動アカウントを headroom の余りから自動選択する
`plugins/dev-workflow/scripts/select-account.sh` は、引数が無いときに `dev-workflow-headroom` capability の `headroom.compute(now)` を呼び、その `best_by_provider.claude` が指すスロットを選ばなければならない（SHALL）。`now` は環境変数 `SELECT_ACCOUNT_NOW` があればその値、無ければ現在時刻とする。`best`（provider をまたいだ最大）を選択に使ってはならない（MUST NOT。Codex を指すことがあるため）。余り（`surplus_pct`）の数え方・候補の条件・同点の決め方は headroom の要件「一番余っているアカウント（best）を選ぶ」に従い、`select-account.sh` は経過率と使用率から余裕や余りを数え直してはならない（MUST NOT）。`.headroom.json` を読んで選んではならない（MUST NOT。probe が書かなかった実行で古い計算を使わないため）。選択は起動時の 1 回だけであり、起動済みセッションのアカウントを変更してはならない（MUST NOT）。どのスロットを候補に通し、どれを落とすかの守備範囲は、要件「古い・欠測・短期枠逼迫のスロットを候補から外す」の守備範囲の段落に従う。

#### Scenario: リセット権を持つスロットを margin より余りで選ぶ
- **WHEN** 2 スロットのうち `a` は週次 10%・リセット権なし、`b` は週次 40%・次の週次リセットより前に切れるリセット権 1 枚を持ち、`surplus_pct` では `b` が大きい
- **THEN** selector は `b` の `securestorage` を出力し、理由行は `selected=b reason=max-surplus` と、`a` と `b` の margin を小数点以下 2 桁で含む。`b` の margin はリセット権の分（100）を含む（`dev-workflow-headroom` の `margin` の定義）

#### Scenario: margin が大きくても余りの大きいスロットを選ぶ
- **WHEN** 2 スロットのうち `a` は週次 0%・週次リセットまで 6 日、`b` は週次 50%・週次リセットまで 12 時間で、どちらもリセット権が無く、margin では `b` が大きく、`surplus_pct` では `a` が大きい
- **THEN** selector は `a` の `securestorage` を出力し、理由行は `selected=a reason=max-surplus` を含む

#### Scenario: Codex が一番余っていても Claude のスロットを選ぶ
- **WHEN** headroom の `best` が Codex の `current` を指し、`best_by_provider.claude` がスロット `a` を指す
- **THEN** selector は `a` の `securestorage` を出力する

#### Scenario: 同点は宣言順で決める
- **WHEN** 利用可能な 2 スロットの `surplus_pct` が等しい（どちらも 0 の場合を含む）
- **THEN** selector は `accounts.json` で先に宣言されたスロットを選ぶ

#### Scenario: 使用量 API を叩かずにセッション記録だけで選ぶ
- **WHEN** usage snapshot が無く、A と B それぞれの鍵のセッション記録だけがあり、`surplus_pct` が `a < b` である
- **THEN** selector は `b` の `securestorage` を出力し、理由行に `a` と `b` の margin を含める

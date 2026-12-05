## ADDED Requirements

### Requirement: 作業役は項目を単独でマージできる順に進め、項目ごとに commit を区切る

develop の作業役（W）の実装の手順（`skills/develop/references/roles/worker/implement.md`）は、次を規定しなければならない（MUST）。項目は、仕様化した場合は `tasks.md` の番号付きの節、仕様化しない場合は return に書いた作業項目とする。

- 項目を、先に入れても残りが壊れない順（単独でマージできる順）に並べて進める（SHALL）
- 1 項目を終え、その項目のテストが通ったら、その項目の最後の commit のメッセージに `区切り: 項目 <番号>` の行を書いて commit を区切る（MUST）。項目の途中の変更を、`区切り:` の行のある commit に混ぜてはならない（MUST NOT）
- 作業役は PR を自分で分けない（MUST NOT）。区切りの PR を出すかは本体が決める

#### Scenario: 手順書に書いてある
- **WHEN** `roles/worker/implement.md` を読む
- **THEN** 単独でマージできる順に進めること、項目ごとに `区切り:` の行で commit を区切ること、区切りごとに `pr-split-check.sh` を走らせること、exit 2 で返すときの 2 行が書かれている

### Requirement: 作業役は区切りごとにきっかけを測り、当たったら (3a) を終える

develop の作業役（W）の実装の手順（`skills/develop/references/roles/worker/implement.md`）は、次を規定しなければならない（MUST）。

- commit を区切るたびに `scripts/pr-split-check.sh` を走らせる（MUST）。exit 2 なら次の項目に進まず、(3a) をそこで終えて return し、return に `区切り: <HEAD の 40 桁>` と `区切りのきっかけ: <出力の triggers の語を読点で>` の行を書く（MUST）。exit 1 なら区切らずに続け、測れなかったことを return に書く（SHALL）
- 実装の途中で主の返事・承認・実機の確認が要ると分かったとき、終えた項目の区切りがあれば、作業ツリーをその区切りの状態のまま変えずに返せる場合だけ `区切りのきっかけ: 待ち` で返す（SHALL）。項目の途中なら今までどおり返し、区切りの行は書かない

#### Scenario: 項目の区切りで測って、当たらなければ続ける
- **WHEN** W が項目 1 を終えてテストが通り、`区切り: 項目 1` の行を書いて commit し、`pr-split-check.sh` が exit 0 を返した
- **THEN** W は項目 2 に進み、return はしない

#### Scenario: 当たったら (3a) をそこで終える
- **WHEN** W が項目 2 の区切りで `pr-split-check.sh` を走らせ、exit 2 で triggers に `impl_lines` が出た
- **THEN** W は項目 3 に進まず、1 行目 `工程完了: 実装＋verify` の return に `区切り: <HEAD>` と `区切りのきっかけ: impl_lines` の行を書いて返す

### Requirement: 区切りのきっかけを 1 つのコマンドで測る

`plugins/dev-workflow/scripts/pr-split-check.sh` は、作業ツリーで次を測り、1 行 JSON を stdout に出さなければならない（MUST）。

- `impl_lines`: `git merge-base HEAD <base>`（既定の base は `origin/main`、`--base <ref>` で変える）から HEAD までの `git diff --numstat` の追加＋削除のうち、設定ファイルの除外パターンに当たるパスを除いた合計。バイナリ（`-`）は数えない
- `impl_lines_limit`・`config_version`・`config_source`: 設定ファイルから読んだ上限・版・出典
- `triggers`: 当たったきっかけの語の配列。`impl_lines` が上限を超えたら `impl_lines` を入れる（`main_touched` の語は次の要件）

#### Scenario: 上限を超えた実装の差分
- **WHEN** 上限 10 の設定ファイルを `--config` で渡し、merge-base から HEAD までに `src/a.sh` を 8 行足し `tests/a.bats` を 30 行足した作業ツリーで実行し、次に `src/b.sh` を 5 行足して実行する
- **THEN** 1 回目は `impl_lines` が 8 で exit 0、2 回目は `impl_lines` が 13、`triggers` が `["impl_lines"]` で exit 2

#### Scenario: openspec と変更の記録は数えない
- **WHEN** merge-base から HEAD までに `openspec/changes/x/tasks.md` と `plugins/dev-workflow/changes/1958.md` だけを変えた作業ツリーで実行する
- **THEN** `impl_lines` は 0 で exit 0

### Requirement: 区切りのきっかけのコマンドは main 側の変更と区切りの commit も出す

`pr-split-check.sh` の 1 行 JSON は、次も出さなければならない（MUST）。

- `main_touched`: merge-base から HEAD までに変えたファイルと、merge-base から base までに変わったファイルの共通部分（パスの配列。並びはバイト順）。空でなければ `triggers` に `main_touched` を入れる
- `head_is_boundary`: HEAD の commit メッセージに `^区切り: ` の行があり、作業ツリーに未コミットの変更が無いか

#### Scenario: 触っているファイルを main の側でも変えた
- **WHEN** 作業ブランチが `src/a.sh` を変え、base の側でも分岐のあとに `src/a.sh` と `src/c.sh` を変えた commit が入っている
- **THEN** `main_touched` は `["src/a.sh"]`、`triggers` に `main_touched` が入り exit 2

#### Scenario: 区切りの commit かどうか
- **WHEN** HEAD の commit メッセージに `区切り: 項目 2` の行があり作業ツリーがきれいな場合と、同じ HEAD で未コミットの変更がある場合に実行する
- **THEN** `head_is_boundary` は前者で true、後者で false

### Requirement: pr-split-check.sh の終了コードと守備範囲

`plugins/dev-workflow/scripts/pr-split-check.sh` の終了コードは 0（`triggers` が空）・2（`triggers` が空でない）・1（測れない: リポジトリの外、base が解決できない、設定ファイルが読めないか不正、`git` の失敗）とする（MUST）。exit 1 のときは stdout に `{"error": ...}` を出す。base の取得のため、既定では `git fetch origin <base のブランチ>` を 1 回行い、`--no-fetch` で省ける（SHALL）。このスクリプトは GitHub を読まず、PR も作らない（MUST NOT）。

**守備範囲**: 入力は作業ツリーの git の履歴と設定ファイルだけである。拾う誤りは、上限を超えた差分に気づかずに 1 本の PR で続けること、触っているファイルへの main 側の変更に気づかずに続けることである。除外パターンがテストを完全に見分けること、rename を 1 件として数えることは完了条件にしない。

#### Scenario: 測れない
- **WHEN** 設定ファイルの上限が数でない、または base が存在しない
- **THEN** stdout は `{"error": ...}` で exit 1

### Requirement: 実装の差分の上限は設定ファイルに出典つきで 1 か所だけに置く

実装の差分の上限の値は `plugins/dev-workflow/references/pr-split-thresholds.json` にだけ置かなければならない（MUST）。ファイルは `version`・`source`（測定のコメントの URL）・`impl_lines_limit`（正の整数）・`basis`（値の根拠）・`revisit`（決め直す条件）・`exclude`（除外パターンの配列）・`exclude_source` を持つ（MUST）。手順の本文（develop の SKILL.md・`references/` の下の文書・作業役の指示書・テンプレート）には上限の数値を書かず、設定ファイルを指さなければならない（MUST NOT 数値を書く）。`pr-split-check.sh` は `--config <path>` で別の設定ファイルを読める（SHALL）。

#### Scenario: 手順の本文に数値が無い
- **WHEN** 設定ファイルの `impl_lines_limit` の値を、develop の SKILL.md と `skills/develop/references/` の下・`templates/escalation-tripwires.md` の本文で探す
- **THEN** 区切りのきっかけの文脈でその数値は現れず、`pr-split-thresholds.json` への参照がある

#### Scenario: 出典の欠けた設定は使わない
- **WHEN** `source` か `impl_lines_limit` の無い設定ファイルを `--config` で渡す
- **THEN** `pr-split-check.sh` は exit 1

### Requirement: 本体は 4 つのきっかけで区切りの PR を出す

develop の本体は、次の 4 つのきっかけのどれかに当たり、切れる区切り（`pr-split-check.sh` の `head_is_boundary` が true、`impl_lines` が 0 より大きい、残りの項目がある）があるとき、終えた項目までを区切りの PR にしなければならない（MUST）。

1. 待ち: 主の返事・承認・実機の確認を待って止まることになった（待つ前に区切りの PR を出す）
2. 実装の差分: `pr-split-check.sh` の `triggers` に `impl_lines` がある
3. main の変更: `pr-split-check.sh` の `triggers` に `main_touched` がある
4. PR トークン上限: `pr-token-measure.sh` が exit 2 を返した（上限を上げる前に見る）

#### Scenario: 待つ前に終えた分を出す
- **WHEN** (3a) の return が `画面確認: 要る` で、W の return に `区切り:` の行があり、HEAD が区切りで残りの項目がある
- **THEN** 本体は画面確認を待つ前に、終えた項目までを区切りの PR にしてゲートに通す

### Requirement: 本体は区切りを確かめて出させ、上限を上げるのは区切りが無いときだけにする

本体は W の return に `区切り:` の行があったら、`pr-split-check.sh` を自分で走らせ直して確かめる（MUST）。区切りの PR は `段: finish` の W に、再開指示に `区切りの PR: <k> 本目` の行を書いて作らせる（SHALL）。PR トークン上限を上げるのは、切れる区切りが無いときだけとする（MUST）。子を作る時点で書かれた段の切れ目（別 issue で足すと記録先に書かれたもの、段の関係の記録）では、きっかけが無くても区切りの PR を出す（MUST）。

#### Scenario: 区切りが無ければ上限を上げる経路へ
- **WHEN** `pr-token-measure.sh` が exit 2 を返し、`pr-split-check.sh` の `head_is_boundary` が false である
- **THEN** 本体は区切りの PR を出さず、今までどおり上限の問い（エピックの子は親の権限）に進む

#### Scenario: SKILL.md に 4 つのきっかけと確かめ方がある
- **WHEN** develop の SKILL.md と `references/epic-granularity.md`「計画の記録と増分」を読む
- **THEN** 4 つのきっかけ、`pr-split-check.sh` のコマンド、切れる区切りの条件、上限を上げるのは区切りが無いときだけであること、段の切れ目では必ず出すことが書かれている

### Requirement: 区切りの PR は Refs で issue を閉じず、最後の PR だけが Closes で閉じる

区切りの PR の本文は、最初に現れる issue 参照を `Refs #<issue>` にし、`Closes`・`Fixes` を書いてはならない（MUST NOT）。本文には `## この PR で満たす受け入れ条件` の節を置き、記録先の受け入れ条件のうちこの PR で満たすものを原文のまま写す（MUST）。区切りの PR では `openspec archive` を行わない（MUST NOT）。最後の PR は今までどおり `Closes #<issue>` とし、archive を行う（MUST）。`references/pr-body-format.md` と `roles/worker/finish.md` にこの書き分けを書く（MUST）。

#### Scenario: 1 本目は Refs、2 本目は Closes
- **WHEN** 1 本の子が区切りの PR 1 本と最後の PR 1 本に分かれる
- **THEN** 1 本目の本文は `Refs #<issue>` と「この PR で満たす受け入れ条件」の節を持ち archive を含まず、2 本目の本文は `Closes #<issue>` を持ち archive を含む

### Requirement: ゲートは区切りの PR を写した受け入れ条件だけで判定する

pr-review-gate は、本文で最初に現れる issue 参照が `Refs` で `## この PR で満たす受け入れ条件` の節がある PR を区切りの PR とし、節に写した条件と、既存のテスト・検査が壊れていないことだけで判定しなければならない（MUST）。節に写した条件が記録先の受け入れ条件の原文に無ければ不合格とする（MUST）。区切りの PR の仕様宣言は `仕様: 更新した — change <change-name>（未 archive。区切りの PR）／仕様レビュー: APPROVE（<URL>）` の形を使い、合格処理はこの形を区切りの PR にだけ認める（MUST）。区切りの PR では、`openspec/` の差分が無くても change が base に未 archive で在れば、仕様の差分の条件を満たすとする（SHALL）。`skills/pr-review-gate/stages/prepare.md`・`stages/pass.md`・`declarations.md` にこれを書く（MUST）。

#### Scenario: 写した条件だけで合格
- **WHEN** 区切りの PR が、記録先の受け入れ条件 4 つのうち 2 つを節に写し、その 2 つを満たし、既存のテストが通る
- **THEN** ゲートは残りの 2 つが未達であることを理由に不合格にしない

#### Scenario: 原文に無い条件を写した
- **WHEN** 区切りの PR の節に、記録先の受け入れ条件の原文に無い文が写されている
- **THEN** ゲートは不合格にする

#### Scenario: Closes の PR は今までどおり全部で判定
- **WHEN** 本文の最初の参照が `Closes #<issue>` の PR をゲートに通す
- **THEN** 記録先の受け入れ条件の全部で判定し、区切りの PR 用の仕様宣言の形を認めない

### Requirement: 区切りの PR は作業ブランチから出し、マージ後は origin/main をマージして続ける

区切りの PR の head は作業ブランチとし、区切りの commit が HEAD のときに作らなければならない（MUST）。本体は区切りの PR のゲートが passed になってから W を残りの項目へ再開してよい（SHALL）。区切りの PR がマージされるか閉じられるまで、作業ブランチを push してはならない（MUST NOT）。マージを確かめたら、`git fetch origin` のあと `git merge origin/main` を作業ブランチに入れてから push し、次の PR を同じブランチから作る（MUST）。作業ブランチを rebase・reset・force-push で付け直してはならない（MUST NOT）。区切りの PR がゲートで不合格になったら、W はその PR の上で直し、区切りの先の項目には進まない（MUST）。区切りの PR がマージされずに閉じられたら、残りの PR がその分を含み、記録先に経緯をコメントする（SHALL）。

#### Scenario: マージのあとの差分は残りの分だけ
- **WHEN** 区切りの PR が squash でマージされ、本体が作業ブランチに `origin/main` をマージして次の項目の commit を足す
- **THEN** 次の PR の差分には、区切りの PR に入った変更が現れない

#### Scenario: 開いている区切りの PR に混ぜない
- **WHEN** 区切りの PR が passed でマージ待ちのあいだに、W が次の項目の commit を作った
- **THEN** 作業ブランチは push されず、区切りの PR の head は区切りの commit のままである

### Requirement: 区切りのたびに PR トークン上限の基準を移す

区切りの PR を出すたびに、本体は記録先に次の 5 行のコメントを投稿し、以後この記録先の計測に `--cap <基準＋幅>` を渡さなければならない（MUST）。基準はその時点の `pr-token-measure.sh` の `total_tokens`、幅は直前の上限から直前の基準（最初の区切りでは 0）を引いた値とする。幅を広げてはならない（MUST NOT）。

```
PR トークン上限: <基準＋幅>
決めた人: 区切りの PR を出した本体（幅は変えない）
基準: <区切りの時点の合計>
幅: <幅>
区切り: <PR の区切りのコメントの URL>
```

`skills/develop/references/pr-token-budget.md` にこの書式と、主に問う前に切れる区切りを見ることを書く（MUST）。

#### Scenario: 2 本目も同じ幅を使う
- **WHEN** 上限 30,000,000 の記録先で、合計 31,000,000 のときに上限の確認が入り、切れる区切りがあって区切りの PR を出した
- **THEN** 本体は `PR トークン上限: 61000000`・`基準: 31000000`・`幅: 30000000` のコメントを投稿し、以後 `--cap 61000000` で測る

### Requirement: 区切りのきっかけと回数を記録先に残す

区切りの PR を出すたびに、本体は記録先に 1 行目が `PR の区切り: <k> 本目` のコメントを投稿しなければならない（MUST。k は 1 から数える）。2 行目以降に `PR: <URL>`・`きっかけ: <待ち|実装の差分|main の変更|PR トークン上限|段の切れ目>`（複数なら読点）・`区切りの commit: <40 桁>`・`実装の差分: <行数>（上限 <値>。設定 <version>）` の行を書く（MUST）。最後の PR には書かない（SHALL）。集計はこの change の範囲外とする。

#### Scenario: 1 本目の区切りの記録
- **WHEN** 実装の差分のきっかけで 1 本目の区切りの PR を出した
- **THEN** 記録先に `PR の区切り: 1 本目` で始まり、`きっかけ: 実装の差分` の行を持つコメントが 1 件ある

### Requirement: 親の進捗は issue 単位で 1 回だけ数える

エピックの親は、子の区切りの PR のマージを子の完了や進捗に数えてはならない（MUST NOT）。`epic-dispatch.sh` は子の issue の状態で数え続け（SHALL）、区切りの PR がマージされても子の issue が open の間は、`wait` は `closed` を出さず、`launch` はその子を枠を使っている子として数え、`reap` は片付けない。`references/epic-loop.md` に、区切りの PR のマージでは `子 #N マージ → 残り k 件` を書かないことを書く（MUST）。`tests/epic-dispatch.bats` と `tests/epic-status.bats` に、1 本の子が区切りの PR と最後の PR の 2 本に分かれる例で、起動・閉じ方・進捗の期待値を確かめるテストを置く（MUST）。

#### Scenario: 区切りの PR がマージされただけでは閉じたと数えない
- **WHEN** 子 #11 の issue が open のまま（区切りの PR だけがマージ済み）で `epic-dispatch.sh wait --interval 0 --timeout <短い秒> 11` を実行する
- **THEN** stdout に `closed 11` は出ない

#### Scenario: 区切りの PR がマージ済みでも枠を使う
- **WHEN** 上限 1 の環境で、区切りの PR だけがマージ済みで issue が open の子 #11 の記録があり、`launch` に別の子 #12 を渡す
- **THEN** #12 は `deferred` になる

#### Scenario: 最後の PR で 1 回だけ数える
- **WHEN** 子 #11 の issue が最後の PR のマージで completed で閉じた
- **THEN** `wait` は `closed 11` を 1 回出し、`epic-status.sh` の #11 は「なし（完了）」になる

# dev-workflow-pr-split Specification

## Purpose
TBD - created by archiving change split-pr-on-growth. Update Purpose after archive.

## Requirements

### Requirement: 作業役は項目を単独でマージできる順に進め、項目ごとに commit を区切る

develop の作業役（W）の実装の手順（`skills/develop/references/roles/worker/implement.md`）は、次を規定しなければならない（MUST）。項目は、仕様化した場合は `tasks.md` の番号付きの節、仕様化しない場合は return に書いた作業項目とする。

- 項目を、先に入れても残りが壊れない順（単独でマージできる順）に並べて進める（SHALL）
- 1 項目を終え、その項目のテストが通ったら、その項目の最後の commit のメッセージに `区切り: 項目 <番号>` の行を書いて commit を区切る（MUST）。項目の途中の変更を、`区切り:` の行のある commit に混ぜてはならない（MUST NOT）
- 作業役は PR を自分で分けない（MUST NOT）。区切りの PR を出すかは本体が決める

#### Scenario: 手順書に書いてある
- **WHEN** `roles/worker/implement.md` を読む
- **THEN** 単独でマージできる順に進めること、項目ごとに `区切り:` の行で commit を区切ること、区切りごとに `pr-split-check.sh` を走らせること、exit 2 で返すときの 2 行、段の切れ目の印のある項目で返すことが書かれている

### Requirement: 段の切れ目は作業役が項目に印を付けて見分ける

記録先の本文に段の切れ目（子を作る時点で、ここで別の段に分かれると書かれた区切り。別 issue で足すと書かれたもの、段の関係の記録）が書かれているとき、作業役（W）は仕様づくりのときにそれを写し、その切れ目で終わる `tasks.md` の番号付きの節の見出しの末尾に `（段の切れ目）` と書かなければならない（MUST）。仕様化しない経路では、return に書く作業項目のうち切れ目で終わる項目の末尾に同じ印を書く（MUST）。`skills/develop/references/roles/worker/spec.md` にこれを書く（MUST）。子を作る側が段の切れ目を記録先にどう書くかは、この要件では決めない（#1939 の範囲）。

#### Scenario: 記録先に段の切れ目が無ければ印を付けない
- **WHEN** 記録先の本文に段の切れ目が書かれていない子を仕様化する
- **THEN** `tasks.md` のどの節の見出しにも `（段の切れ目）` は無い

### Requirement: 作業役は段の切れ目の印のある項目を終えたら返す

作業役（W）は、実装の途中で `（段の切れ目）` の印のある項目を終えて `区切り: 項目 <番号>` の commit を作り、残りの項目があるときは、`pr-split-check.sh` の結果によらず次の項目に進まず、(3a) をそこで終えて `区切り: <HEAD の 40 桁>` と `区切りのきっかけ: 段の切れ目` の行を書いて返さなければならない（MUST。`pr-split-check.sh` も当たっていれば、その語を読点で続ける）。残りの項目が無ければ、印があっても今までどおり (3a) を終える。`roles/worker/implement.md` にこれを書く（MUST）。

#### Scenario: 段の切れ目の印のある節を終えたら返す
- **WHEN** `tasks.md` の節 2 の見出しが `## 2. 〜（段の切れ目）` で、W が節 2 を終えて `区切り: 項目 2` の commit を作り、`pr-split-check.sh` が exit 0 を返し、節 3 が残っている
- **THEN** W は節 3 に進まず、`区切り: <HEAD>` と `区切りのきっかけ: 段の切れ目` の行を書いた return で (3a) を終える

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

- `impl_lines`: `git merge-base HEAD <base>`（既定の base は `origin/main`、`--base <ref>` で変える）から HEAD までの `git diff --numstat --no-renames` の追加＋削除のうち、設定ファイルの除外パターンに当たるパスを除いた合計。バイナリ（`-`）は数えない
- `impl_lines_limit`・`config_version`・`config_source`: 設定ファイルから読んだ上限・版・出典
- `triggers`: 当たったきっかけの語の配列。`impl_lines` が上限を超えたら `impl_lines` を入れる（`main_touched` の語は「区切りのきっかけのコマンドは main 側の変更と区切りの commit も出す」）

#### Scenario: 上限を超えた実装の差分
- **WHEN** 上限 10 の設定ファイルを `--config` で渡し、merge-base から HEAD までに `src/a.sh` を 8 行足し `tests/a.bats` を 30 行足した作業ツリーで実行し、次に `src/b.sh` を 5 行足して実行する
- **THEN** 1 回目は `impl_lines` が 8 で exit 0、2 回目は `impl_lines` が 13、`triggers` が `["impl_lines"]` で exit 2

### Requirement: 除外パターンは ERE でパス全体に照らす

設定ファイルの `exclude` の各要素は POSIX の拡張正規表現（ERE。`grep -E` で照らす）とし、`pr-split-check.sh` は `git diff --numstat --no-renames` が出すリポジトリ相対のパス全体に照らして、どれか 1 つに当たれば数えない（MUST）。照らし方は部分一致で、先頭や末尾に合わせるときはパターンに `^`・`$` を書く（SHALL）。

#### Scenario: openspec と変更の記録は数えない
- **WHEN** 除外パターンが `^openspec/` と `^plugins/[^/]+/changes/` の設定で、merge-base から HEAD までに `openspec/changes/x/tasks.md` と `plugins/dev-workflow/changes/1958.md` だけを変えた作業ツリーで実行する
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

**守備範囲**: 入力は作業ツリーの git の履歴と設定ファイルだけである。拾う誤りは、上限を超えた差分に気づかずに 1 本の PR で続けること、触っているファイルへの main 側の変更に気づかずに続けることである。通してよい例: `tests/` の外に置いたテスト（例えば `src/a_test.sh`）は除外パターンに当たらず実装として数えられ、そのまま通る。rename は `--no-renames` で元のパスの削除と新しいパスの追加として数えられ、そのまま通る。どちらも区切りが早めに来るだけで、区切りの PR はゲートを通る。穴をすべて塞ぐことを完了条件にしない。

#### Scenario: 測れない
- **WHEN** 設定ファイルの上限が数でない、または base が存在しない
- **THEN** stdout は `{"error": ...}` で exit 1

### Requirement: 実装の差分の上限は設定ファイルに出典つきで 1 か所だけに置く

実装の差分の上限の値は `plugins/dev-workflow/references/pr-split-thresholds.json` にだけ置かなければならない（MUST）。ファイルは `version`・`source`（測定のコメントの URL）・`impl_lines_limit`（正の整数）・`basis`（値の根拠）・`revisit`（決め直す条件）・`exclude`（除外パターンの配列。各要素は ERE で、照らし方は「除外パターンは ERE でパス全体に照らす」）・`exclude_source` を持つ（MUST）。手順の本文（develop の SKILL.md・`references/` の下の文書・作業役の指示書・テンプレート）には上限の数値を書かず、設定ファイルを指さなければならない（MUST NOT 数値を書く）。`pr-split-check.sh` は `--config <path>` で別の設定ファイルを読める（SHALL）。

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
- **WHEN** W の return が `区切りのきっかけ: 待ち`（主の返事が要る）で、`区切り:` の行があり、HEAD が区切りで、残りの項目がある
- **THEN** 本体は主に問う前に、終えた項目までを区切りの PR にしてゲートに通す
- **AND** きっかけが `待ち` のときは、区切りの PR をゲートに通したあと、W の return の問いを今までどおり主に問い、引き継ぎはその問いの場面で 1 件だけ書いて区切りの PR の URL を添え、残りの項目への再開はマージと主の答えの両方がそろってから行う

#### Scenario: 画面確認だけでは区切らない
- **WHEN** (3a) の return が `画面確認: 要る` で、`区切りのきっかけ:` の行が無い
- **THEN** 本体は区切りの PR を出さず、今までどおり画面確認に進む

### Requirement: 文言合わせと軽い通し方では区切らない

文言合わせの通し方（記録先の最新の仕様化判断のコメントに `通し方: 文言合わせ` の行がある）と軽い通し方の記録先、および記録先が Draft PR のとき（Draft PR を記録先にする依頼）は、本体は区切りの PR を出してはならない（MUST NOT）。段の切れ目の印や W の return の `区切りのきっかけ:` の行があっても、この規定が優先する。本体は、きっかけが `待ち` なら区切らずに今までどおり主に問い、それ以外なら区切らずに W を残りの項目へ進める（MUST）。ゲートの文言合わせの照合は archive 済みの差分を見るので、archive しない区切りの PR と合わないため。記録先が Draft PR のときは、`Refs #<issue>` を書く issue が無く、同じブランチから 2 本目の PR も作れないため。

#### Scenario: 文言合わせの通し方では区切らない
- **WHEN** 記録先の最新の仕様化判断のコメントに `通し方: 文言合わせ` の行がある
- **THEN** 本体は 4 つのきっかけのどれに当たっても区切りの PR を出さない

#### Scenario: 文言合わせの通し方で待ちが返ったら主に問う
- **WHEN** 記録先の最新の仕様化判断のコメントに `通し方: 文言合わせ` の行があり、W の return が `区切りのきっかけ: 待ち` である
- **THEN** 本体は区切りの PR を出さず、W を残りの項目へも進めず、今までどおり主に問う

#### Scenario: 記録先が Draft PR なら区切らない
- **WHEN** 記録先が Draft PR で、W の return が `区切りのきっかけ: impl_lines` である
- **THEN** 本体は区切りの PR を出さず、W を残りの項目へ進める

### Requirement: 本体は区切りを確かめて出させ、上限を上げるのは区切りが無いときだけにする

本体は W の return に `区切り:` の行があったら、`pr-split-check.sh` を自分で走らせ直して確かめる（MUST）。区切りの PR は `段: finish` の W に、再開指示に `区切りの PR: <k> 本目` の行を書いて作らせる（SHALL）。PR トークン上限を上げるのは、切れる区切りが無いときだけとする（MUST）。W の return の `区切りのきっかけ:` に `段の切れ目`（見分け方は「段の切れ目は作業役が項目に印を付けて見分ける」）があれば、ほかのきっかけが無くても区切りの PR を出す（MUST。切れる区切りの条件は同じ）。

#### Scenario: 区切りが無ければ上限を上げる経路へ
- **WHEN** `pr-token-measure.sh` が exit 2 を返し、`pr-split-check.sh` の `head_is_boundary` が false である
- **THEN** 本体は区切りの PR を出さず、今までどおり上限の問い（エピックの子は親の権限）に進む

#### Scenario: SKILL.md に 4 つのきっかけと確かめ方がある
- **WHEN** develop の SKILL.md と `references/epic-granularity.md`「計画の記録と増分」を読む
- **THEN** 4 つのきっかけ、`pr-split-check.sh` のコマンド、切れる区切りの条件、上限を上げるのは区切りが無いときだけであること、`区切りのきっかけ: 段の切れ目` では必ず出すこと、文言合わせ・軽い通し方では区切らないことが書かれている

#### Scenario: 段の切れ目で返ってきたら出す
- **WHEN** W の return が `区切りのきっかけ: 段の切れ目` で、本体が走らせ直した `pr-split-check.sh` が exit 0 で `head_is_boundary` が true、残りの項目がある
- **THEN** 本体は終えた項目までを区切りの PR にする

### Requirement: 区切りの PR は Refs で issue を閉じず、最後の PR だけが Closes で閉じる

区切りの PR の本文は、最初に現れる issue 参照を `Refs #<issue>` にし、`Closes`・`Fixes` を書いてはならない（MUST NOT）。本文には `## この PR で満たす受け入れ条件` の節を置き、記録先の受け入れ条件のうちこの PR で満たすものを原文のまま写す（MUST）。区切りの PR では `openspec archive` を行わない（MUST NOT）。最後の PR は今までどおり `Closes #<issue>` とし、archive を行う（MUST）。`references/pr-body-format.md` と `roles/worker/finish.md` にこの書き分けを書く（MUST）。

#### Scenario: 1 本目は Refs、2 本目は Closes
- **WHEN** 1 本の子が区切りの PR 1 本と最後の PR 1 本に分かれる
- **THEN** 1 本目の本文は `Refs #<issue>` と「この PR で満たす受け入れ条件」の節を持ち archive を含まず、2 本目の本文は `Closes #<issue>` を持ち archive を含む

### Requirement: ゲートは区切りの PR を写した受け入れ条件だけで判定する

pr-review-gate は、本文で最初に現れる issue 参照が `Refs` で `## この PR で満たす受け入れ条件` の節がある PR を区切りの PR とし、節に写した条件と、既存のテスト・検査が壊れていないことだけで判定しなければならない（MUST）。節に写した条件が記録先の受け入れ条件の原文に無ければ不合格とする（MUST）。区切りの PR の仕様宣言は `仕様: 更新した — change <change-name>（未 archive。区切りの PR）／仕様レビュー: APPROVE（<URL>）` の形を使い、合格処理はこの形を区切りの PR にだけ認める（MUST）。区切りの PR では、`openspec/` の差分が無くても change が base に未 archive で在れば、仕様の差分の条件を満たすとする（SHALL）。`skills/pr-review-gate/stages/prepare.md`・`stages/pass.md`・`declarations.md` にこれを書く（MUST）。`stages/reviewer-brief.md` のレビュアーの依頼文では節に写した条件だけを受け入れ条件として渡し、`stages/triage.md` の止める判定と止める指摘の仕分け表の順 2 では根拠の引用元が節に写した条件のときだけ受け入れ条件の中とする（MUST）。

**守備範囲**: 入力は区切りの PR の本文（最初の issue 参照と `## この PR で満たす受け入れ条件` の節）と、記録先の受け入れ条件の原文である。拾う誤りは、原文に無い条件を節に写して通すこと、最初の参照が `Closes`（または `Fixes`）の PR が区切りの PR 用の仕様宣言の形で通ること、区切りの PR が節に写していない条件の未達で落ちることである。通してよい例: 写した条件を満たしているかの深さは通常のレビューに任せる。写す条件の選び方が粗くても（この PR で満たせる条件を写し漏らしても）、最後の PR が全部の受け入れ条件で判定するので通す。穴をすべて塞ぐことを完了条件にしない。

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

区切りの PR の head は作業ブランチとし、区切りの commit が HEAD のときに作らなければならない（MUST）。最初の参照が `Refs` の区切りの PR のマージを見届けたら、本体はループを終えず、`epic-dispatch.sh mark` も呼ばず、`git fetch origin` のあと `git merge origin/main` を作業ブランチに入れ、W を `段: implement` で残りの項目へ再開する（MUST）。次の PR は同じブランチから作る（MUST）。作業ブランチを rebase・reset・force-push で付け直してはならない（MUST NOT）。区切りの PR がマージされずに閉じられたら、残りの PR がその分を含み、記録先に経緯をコメントしてから W を残りの項目へ再開する（SHALL）。

#### Scenario: マージのあとの差分は残りの分だけ
- **WHEN** 区切りの PR が squash でマージされ、本体が作業ブランチに `origin/main` をマージして次の項目の commit を足す
- **THEN** 次の PR の差分には、区切りの PR に入った変更が現れない

#### Scenario: マージを見届けたら残りの項目へ進む
- **WHEN** 最初の参照が `Refs #<issue>` の区切りの PR がマージされたのを本体が見届けた
- **THEN** 本体は `epic-dispatch.sh mark` を呼ばず、`git fetch origin` と `git merge origin/main` のあと W を `段: implement` で残りの項目へ再開する

### Requirement: 区切りの PR が開いているあいだ W を残りの項目へ再開しない

本体は、区切りの PR がマージされるか閉じられるまで、W を残りの項目へ再開してはならない（MUST NOT）。そのあいだ作業ブランチに積んでよいのは、その区切りの PR の直し（ゲートの不合格の直し、CI の見張りの直し、ゲートの取り直しのための `origin/main` のマージ）だけとする（MUST）。区切りの PR がゲートで不合格になったら、W はその PR の上で直す（MUST）。ゲートが passed になったあとは、今までの流れ（`references/ci-watch.md` の CI の見張り、マージ待ち、エピックの子なら親のマージ判断）をそのまま通す（SHALL）。`references/gate-result.md` の「passed」と `references/ci-watch.md` にこの扱いを書く（MUST）。

#### Scenario: 区切りの PR が開いているあいだ W を再開しない
- **WHEN** 区切りの PR のゲートが passed で、CI の見張りかマージ待ちのあいだに、CI の見張りの直しが作業ブランチに commit を積んで push する
- **THEN** 本体は W を残りの項目へ再開しておらず、作業ブランチの区切りの commit より後の commit はその区切りの PR の直しだけで、区切りの PR に次の項目の変更は混ざらない

### Requirement: 区切りの PR のマージを主に頼むときは、引き継ぎを書いて合図を頼む

区切りの PR のマージを待って止まるとき（ラベルで人が押すと決まったマージ・自動マージの仕組みが無い・マージ待ちの見張りの打ち切り・エピックの子が親のマージ判断を待つとき）、本体は止まる前に `references/handover.md` の引き継ぎを記録先に書かなければならない（MUST）。引き継ぎの待ち理由は `区切りの PR のマージ`、ラベルの付け先は `なし`、「次に起こす役割」は「区切りの PR #<P> のマージ後、`git fetch origin` と `git merge origin/main` のあと W を `段: implement` で残りの項目へ進める」とする（MUST）。主にマージを頼む文のアクションの行には、エピックの子でないセッションは「マージしたら、このタブで『続けて』と打つ」と書く（MUST）。エピックの子の頼み方は次の要件「エピックの子は区切りの PR のマージ待ちを記録に残して止まる」に従う。

#### Scenario: 親のマージ判断を待つ子も引き継ぎを書く
- **WHEN** エピックの子の区切りの PR に `human-merge` だけが付き、base の `auto-merge.yml` に `parent-merge-approved` があり、子が `止まった理由: PR のマージ待ち（human-merge）` で止まる
- **THEN** 子は止まる前に、待ち理由 `区切りの PR のマージ`・ラベルの付け先 `なし`・「次に起こす役割」が W（`段: implement`）の引き継ぎを記録先に書き、`mark split-wait` を呼んでいる

### Requirement: エピックの子は区切りの PR のマージ待ちを記録に残して止まる

エピックの子（`route` が `nested`）が区切りの PR のマージを待って止まるときは、ターンの送り手（主・親・起動時の指示）によらず止まる前に `epic-dispatch.sh mark split-wait <記録先の番号> <区切りの PR の URL>` を呼んで自分の記録に `split_wait`（PR の URL と今の `turn_input` の組）を残し、主に頼む文のアクションの行に「マージしたら子のタブは放っておいてよい。親がマージを見て子に続きを送る」と書かなければならない（MUST）。「このタブで『続けて』と打つ」とは書かない（MUST NOT）。区切りの PR のマージでは記録先が閉じないので、親の `wait --watch-stopped` が PR のマージを見て `split-merged <N>` で起き、`reply --as parent` で続きを送る（`specs/dev-workflow-epic-dispatch.md` の決まり）。

#### Scenario: エピックの子が区切りの PR のマージを頼んで止まる
- **WHEN** エピックの子が区切りの PR のマージを主に頼んでループを終える
- **THEN** 子は止まる前に `mark split-wait` を呼び、アクションの行は「マージしたら子のタブは放っておいてよい。親がマージを見て子に続きを送る」である

### Requirement: 親のマージ判断を待つ子の引き継ぎは、主への依頼を出さない

エピックの子が区切りの PR について親のマージ判断を待って止まるときは主に依頼を出さないので、引き継ぎの「主への依頼」は `なし（親のマージ判断待ち）` と区切りの PR の URL にしなければならない（MUST）。`references/handover.md` の投稿の順序の①（依頼のコメントを先に投稿する）を飛ばしてよい例外として書く（MUST）。新しいセッションでの再開で PR の state が OPEN のとき、この値なら本体は区切りの PR の URL と、親の判断か主のマージを待っていることを主に報告し、W を起こさない（MUST）。

#### Scenario: 親のマージ判断を待つ引き継ぎで PR が開いている
- **WHEN** 引き継ぎの「主への依頼」が `なし（親のマージ判断待ち）` で、`gh pr view` の state が OPEN
- **THEN** 本体は W を起こさず、区切りの PR の URL と、親の判断か主のマージを待っていることを主に報告する

### Requirement: 区切りの PR のマージの引き継ぎは、PR の状態で再開を分ける

`references/handover.md` は、場面の一覧と待ち理由に `区切りの PR のマージ` を持ち（MUST）、「新しいセッションでの再開」で待ち理由がこの値なら手順 2・3 を飛ばし、`gh pr view <P> --json state,mergeCommit` で次のとおり分けなければならない（MUST）。

- MERGED: `git merge-base --is-ancestor <mergeCommit> HEAD` が成功すれば W を起こさず、記録先のコメントから状態を組み立て直して主に報告する。失敗すれば `git fetch origin` と `git merge origin/main` のあと、手順 4 の前任 W の扱いで W を `段: implement` で起こす
- CLOSED: 経緯を記録先にコメントして、W を `段: implement` で残りの項目へ起こす
- OPEN: 引き継ぎの「主への依頼」を主に見せ直し、W を起こさない（値が `なし` のときは別の要件）

#### Scenario: 新しいセッションから残りへ進む
- **WHEN** 主が区切りの PR をマージし、新しいセッションで `/develop <記録先>` を打ち、記録先の最新の引き継ぎの待ち理由が `区切りの PR のマージ` で、マージ commit が作業ブランチに入っていない
- **THEN** 本体は手順 2・3 を飛ばし、`origin/main` をマージして W を `段: implement` で残りの項目へ起こす

#### Scenario: まだマージされていなければ依頼を見せ直す
- **WHEN** 同じ引き継ぎで `gh pr view` の state が OPEN
- **THEN** 本体は W を起こさず、主への依頼を見せ直す

#### Scenario: マージ commit が既に入っていれば二重に再開しない
- **WHEN** 同じ引き継ぎで state が MERGED で、`git merge-base --is-ancestor <mergeCommit> HEAD` が成功する
- **THEN** 本体は W を起こさず、記録先のコメントから状態を組み立て直して主に報告する

### Requirement: 区切りの PR のマージの分岐の守備範囲を handover.md に書く

`references/handover.md` の「新しいセッションでの再開」の守備範囲は、区切りの PR のマージの分岐について次を書かなければならない（MUST）。入力は `gh pr view <P> --json state,mergeCommit` の state と mergeCommit、ローカルの作業ブランチの HEAD である。拾いたい誤りは、区切りの PR が開いているのに W を残りの項目へ再開すること、古い引き継ぎから二重に再開すること（マージ commit が既に入っているのに、もう一度 W を起こすこと）である。通してよいこと: この分岐では主の返事と、HEAD が引き継ぎと同じかを確かめない（マージ前に CI の直しが積まれて HEAD が動くのは正常）。穴をすべて塞ぐことを完了条件にしない。

#### Scenario: 守備範囲に区切りの PR の分岐がある
- **WHEN** `references/handover.md` の「新しいセッションでの再開」の守備範囲を読む
- **THEN** 区切りの PR のマージの分岐の入力・拾いたい誤り 2 つ・主の返事と HEAD を確かめないことを通してよいこと・穴をすべて塞ぐことを完了条件にしないことが書かれている

### Requirement: 同じセッションの「続けて」も、区切りの PR のマージの引き継ぎと同じ分岐を通す

区切りの PR のマージの引き継ぎを書いて止まったセッションで主が「続けて」と打ったときも、本体は「区切りの PR のマージの引き継ぎは、PR の状態で再開を分ける」と同じ分岐（MERGED・CLOSED・OPEN と、マージ commit が既に入っているかの確かめ）を通さなければならない（MUST）。develop の SKILL.md にこれを 1 文で書く（MUST）。

#### Scenario: 同じセッションの「続けて」も同じ分岐
- **WHEN** 区切りの PR のマージの引き継ぎを書いて止まったセッションで、主が「続けて」と打つ
- **THEN** 本体は新しいセッションでの再開と同じく、PR の state で分けてから進む

### Requirement: 親が子の区切りの PR を主に上げるときは、子のタブを放っておいてよいと伝える

`skills/develop/references/epic-merge-wait.md`「マージ待ちの子」は、子の PR の本文の最初の参照が `Refs` で、親が主に上げるとき（親の判断が否・不足・迷いのときを含む）、主への報告のアクションの行に「マージしたら子 #N のタブは放っておいてよい。親がマージを見て子に続きを送る」と書くことを規定しなければならない（MUST）。子は止まる前に `mark split-wait` で PR を記録に残しているので、マージされれば親の `wait --watch-stopped` が `split-merged <N>` で起き、`references/epic-loop.md` の手順で子に続きを送る。

#### Scenario: 親の判断が可でない区切りの PR
- **WHEN** 子 #N の区切りの PR（最初の参照が `Refs`）について、親の判断が否で主に上げる
- **THEN** 親の報告のアクションの行に「マージしたら子 #N のタブは放っておいてよい。親がマージを見て子に続きを送る」があり、「子 #N のタブで『続けて』と打つ」は無い

### Requirement: 区切りの PR のマージの合図は、マージ後の連絡を頼まない決まりの例外にする

エピックの子がマージ後の連絡を主に頼まない決まり（develop の SKILL.md「ループの終わり」と `references/ci-watch.md`）は、マージを頼む PR が区切りの PR（本文の最初の参照が `Refs`）のときは当てず、「区切りの PR のマージを主に頼むときは、引き継ぎを書いて合図を頼む」のとおり引き継ぎを書き、エピックの子は `mark split-wait` を呼んで頼まなければならない（MUST）。親の `epic-dispatch.sh wait --watch-stopped` は、子が `mark split-wait` で記録に残した PR がマージされ、その組が今の `turn_input` の組と同じときだけ `split-merged <N>` を出す。印の無い子のマージ済みの `Refs` の PR を見て子を起こしたり完了にしたりはしない（MUST NOT。`gh pr` を呼ばない）。

#### Scenario: 区切りの PR のマージを主に頼む
- **WHEN** エピックの子で、区切りの PR に `human-merge` が付き、本体が主にマージを頼んで止まる
- **THEN** 記録先に「次に起こす役割」が残りの項目への W（`段: implement`）の引き継ぎがあり、子は `mark split-wait` を呼び、頼む文のアクションの行に「マージしたら子のタブは放っておいてよい。親がマージを見て子に続きを送る」があり、「記録先が閉じれば」の文と「子のタブで『続けて』と打つ」は書かない

### Requirement: 区切りのたびに PR トークン上限の基準を移す

区切りの PR を出すたびに、本体は記録先に次の 5 行のコメントを投稿し、以後この記録先の計測に `--cap <基準＋幅>` を渡さなければならない（MUST）。基準はその時点の `pr-token-measure.sh` の `total_tokens`、幅は直前の上限から直前の基準を引いた値とする。直前の上限と直前の基準の決め方は「直前の上限と直前の基準は記録先のコメントから決める」。幅を広げてはならない（MUST NOT）。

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

### Requirement: 直前の上限と直前の基準は記録先のコメントから決める

直前の上限は、直前の計測で上限に使った値（`pr-token-measure.sh` の出力の `cap`）としなければならない（MUST）。直前の基準は、`基準:` の行を持つ `PR トークン上限:` のコメントのうち最新の 1 件の `基準:` の値とし、そのようなコメントが無ければ 0 とする（MUST）。主の「続ける」や親の権限で書かれたコメントには `基準:` の行が無いので、直前の基準にならない。`skills/develop/references/pr-token-budget.md` にこの決め方を書く（MUST）。

#### Scenario: 基準の無い上限のコメントのあとで区切る
- **WHEN** 記録先の `PR トークン上限:` のコメントが、主の「続ける」で書かれた `PR トークン上限: 60000000`（`基準:` の行なし）の 1 件だけで、直前の計測の `cap` が 60,000,000、合計 62,000,000 のときに上限の確認が入り、区切りの PR を出した
- **THEN** 直前の基準は 0、幅は 60,000,000 で、本体は `PR トークン上限: 122000000`・`基準: 62000000`・`幅: 60000000` のコメントを投稿する

### Requirement: 基準を移すことは上限を上げることに数えず、親の権限は累計に掛ける

区切りで基準を移すことは、上限を上げることに数えない。エピックの親が持つ子 1 件あたりの PR トークンの権限は、今までどおり記録先の累計（`total_tokens`）に掛けなければならない（MUST）。基準を移したあとの上限が権限の値以上の子で、切れる区切りの無い exit 2 が来たときは、親の権限で上限を上げず、主に問う（MUST。権限の内に上げる先が無いため）。`skills/develop/references/pr-token-budget.md`「記録先がエピックの子のとき」と `references/epic-stop.md` の「PR トークン上限の子」にこれを書く（MUST）。

#### Scenario: 基準を移した上限が権限を超えた子は主に問う
- **WHEN** 子 1 件あたりの権限が 60,000,000 のエピックの子で、記録先の最新の上限のコメントが `PR トークン上限: 61000000`・`基準: 31000000` であり、切れる区切りの無いまま `pr-token-measure.sh` が exit 2 を返した
- **THEN** 本体は親の権限で上限を上げず（権限が今の上限より小さいため）、主に「続けるか、範囲外として閉じるか」を問う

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

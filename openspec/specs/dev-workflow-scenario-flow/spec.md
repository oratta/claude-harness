# dev-workflow-scenario-flow Specification

## Purpose
develop と pr-review-gate の「シナリオの流れ」を定める。仕様は実装前に記録先のシナリオで確かめ、あとに残すのは地図・領域ごとの紙の短い決まりとテストだけにし、openspec の変更フォルダと archive を使わない。

シナリオの流れの前提は `gh`・`git`・`python3` で、openspec CLI は使わない。仕様化経路の有無を `openspec --version` で決める既存の規則は、`spec-flow.sh` が `FLOW=openspec` を返した変更にだけ当てる。

## Requirements

### Requirement: 流れは記録先とリポジトリの状態から決める
dev-workflow は `scripts/spec-flow.sh <owner/repo> <記録先番号>` を持たなければならない（MUST）。スクリプトは記録先のコメントを全ページ読み、`通し方: シナリオ` の行を持たない `仕様化判断: する` のコメントが 1 件でもあれば `FLOW=openspec`、リポジトリの根に `specs/index.md` が無ければ `FLOW=openspec`、それ以外は `FLOW=scenario` を出し、理由を `REASON=` の行に出して 0 で終わる（MUST）。取得失敗と引数不足は 1 で終わる（MUST）。

#### Scenario: いままでの流れの判断が既にある
- **WHEN** 記録先に 1 行目 `仕様化判断: する` で `通し方: シナリオ` の行を持たないコメントがあり、`specs/index.md` がある
- **THEN** `FLOW=openspec` と `REASON=既存の判断` を出して 0 で終わる

#### Scenario: 判断がまだ無く地図がある
- **WHEN** 記録先に `仕様化判断:` のコメントが無く、`specs/index.md` がある
- **THEN** `FLOW=scenario` と `REASON=判断なし` を出して 0 で終わる

#### Scenario: シナリオの流れの判断がある
- **WHEN** 記録先の `仕様化判断: する` のコメントがすべて `通し方: シナリオ` の行を持ち、`specs/index.md` がある
- **THEN** `FLOW=scenario` と `REASON=シナリオの判断` を出して 0 で終わる

#### Scenario: 地図が無いリポジトリ
- **WHEN** 記録先に `仕様化判断:` のコメントが無く、`specs/index.md` が無い
- **THEN** `FLOW=openspec` と `REASON=地図なし` を出して 0 で終わる

### Requirement: 流れの決め方の守備範囲
`spec-flow.sh` の冒頭のコメントに守備範囲を書かなければならない（MUST）。入力は記録先のコメント（W と本体が書く）と、作業ツリーの根に地図があるかどうか。拾いたい誤りは、進行中の変更が途中で流れを変えることと、地図の無いリポジトリが新しい流れに入ること。通ることを許す入力は、OWNER など以外が書いた判断のコメント（投稿者で絞らない）と、地図の無い古い base から切った worktree（地図なしとしていままでの流れになる）。穴を塞ぎ切ることを完了条件にしない。

#### Scenario: 流れの決め方の守備範囲が書かれている
- **WHEN** `spec-flow.sh` の冒頭のコメントを読む
- **THEN** 想定する入力の出どころ・拾いたい誤り・通ることを許す入力の例・塞ぎ切ることを完了条件にしないことの 4 つが書かれている

### Requirement: シナリオの流れの判断は通し方の行で記録する
W は、流れが `scenario` で仕様化すると判定したとき、`仕様化判断: する` のコメントの 2 行目以降に `^通し方: シナリオ$` に完全一致する 1 行を置かなければならない（MUST）。同じコメントに `通し方: 文言合わせ` と `通し方: 軽い` を置いてはならない（MUST NOT）。流れが `openspec` のときは `通し方: シナリオ` の行を置いてはならない（MUST NOT）。

#### Scenario: 手順書に通し方の行の書き方がある
- **WHEN** `skills/develop/references/roles/worker/spec.md` と `skills/develop/references/roles/spec-reviewer.md` の「判断記録の契約」を読む
- **THEN** `spec-flow.sh` を判断の投稿の前に走らせること、`scenario` なら `通し方: シナリオ` の行を置くこと、その行の正規表現 `^通し方: シナリオ$` が書かれている

### Requirement: 軽い通し方から戻るときも流れを決める
軽い通し方を途中で外れて W が起こされたとき、G の failed（`原因: 軽い通し方の条件外`、または条件内を通ったあとに修正を求める failed）から W が起こされたとき、軽い通し方の PR の CI の失敗から W が起こされて通常の通し方に戻るときも、W は判断を投稿し直す前に `spec-flow.sh` で流れを決め、`scenario` で「する」なら `通し方: シナリオ` の行を置く（MUST）。既存の手順と要件が求める「`通し方:` の行の無い仕様化判断」は、この場合「`通し方: 軽い` と `通し方: 文言合わせ` の行の無い仕様化判断」と読み替える（MUST）。

#### Scenario: 軽い通し方から戻るときも流れを決める
- **WHEN** `skills/develop/references/light-path.md` の途中で外れたとき・G の failed からの戻し方・CI 見張りの fix からの戻し方の 3 節と、`worker/spec.md` の「CI fix から起きた場合の先行確認」を読む
- **THEN** 判断を投稿し直す前に `spec-flow.sh` を走らせ、`scenario` で「する」なら `通し方: シナリオ` を置くこと、「`通し方:` の行の無い」を「`通し方: 軽い` と `通し方: 文言合わせ` の行の無い」と読み替えることが書かれている

### Requirement: シナリオの流れでは変更フォルダを作らず記録先にシナリオを書く
流れが `scenario` のとき、W は `openspec new change` を実行してはならず、`openspec/changes/` にファイルを作ってはならない（MUST NOT）。W は 1 行目が `^仕様シナリオ$` に完全一致するコメントを記録先に投稿し、変わるシナリオ（見出しと WHEN / THEN の行）と、既存のテストを書き換えるなら `変えるテスト:` の行を書かなければならない（MUST）。作業項目と `触る範囲:` は return に書く（MUST）。

#### Scenario: 手順書が変更フォルダを作らない
- **WHEN** `skills/develop/references/roles/worker/spec.md` のシナリオの流れの節を読む
- **THEN** `openspec new change` を実行しないこと、`openspec/changes/` にファイルを作らないこと、1 行目 `仕様シナリオ` のコメントを記録先に投稿すること、作業項目と `触る範囲:` を return に書くことが書かれている

#### Scenario: 直すときは全文を投稿し直す
- **WHEN** R1 の REQUEST_CHANGES かゲートの戻しでシナリオを直す
- **THEN** 手順書は、直した全文を新しい `仕様シナリオ` のコメントとして投稿し直し、照合は最新の 1 件を読むと書いている

### Requirement: 変えるテストの行の書式
`変えるテスト:` の行は `変えるテスト: <テストファイルのリポジトリ相対パス>「<テスト名>」— <振る舞いがどう変わるか>` の形で 1 件 1 行とする（MUST）。テスト名は bats の `@test` の名前か python の `def test_…` の関数名とし、テストの外の行を変えるときは `共通部分` とする（MUST）。

#### Scenario: 書式が手順書にある
- **WHEN** `skills/develop/references/roles/worker/spec.md` を読む
- **THEN** `変えるテスト: <パス>「<テスト名>」— <振る舞いがどう変わるか>` の書式と、テストの外の行は `共通部分` と書くことが書かれている

### Requirement: シナリオの流れの仕様レビューはシナリオと変えるテストの行を読む
流れが `scenario` のとき、R1 は記録先の受け入れ条件・最新の `仕様シナリオ` のコメント・`変えるテスト:` の行が指すテストの書き換える前の本文を読まなければならない（MUST）。既存 spec との整合と artifact の相互整合の観点は当てない（MUST NOT）。`変えるテスト:` の行ごとに、書き換える前のテストと並べ、受け入れ条件から書き換えが必要と言えるかを見て、言えない行を BLOCKER にする（MUST）。

#### Scenario: R1 の指示書にシナリオの流れの入力と観点がある
- **WHEN** `skills/develop/references/roles/spec-reviewer.md` を読む
- **THEN** シナリオの流れの入力（受け入れ条件・最新の `仕様シナリオ` のコメント・書き換える前のテスト）と、`変えるテスト:` の行の要否を受け入れ条件から見る観点と、既存 spec との整合を探さないことが書かれている

### Requirement: シナリオの流れの実装はシナリオをテストにする
流れが `scenario` のとき、W は `仕様シナリオ` のコメントのシナリオをテストにしてから実装しなければならない（MUST）。`openspec validate` は実行せず、(3a) の return にはその旨を書く（MUST）。

#### Scenario: 実装の手順書にシナリオの流れがある
- **WHEN** `skills/develop/references/roles/worker/implement.md` を読む
- **THEN** シナリオの流れでは、シナリオをテストにすること・`openspec validate` を実行しないこと・`changed-tests-check.py` を手元で走らせることが書かれている

### Requirement: シナリオの流れの仕上げは紙に決まりを足し archive しない
流れが `scenario` のとき、W は (3b) で、変更が足したり変えたりした壊してはいけない決まりを領域ごとの紙に足し、`spec-sheets-lint.sh` を通さなければならない（MUST）。`openspec archive` を実行してはならない（MUST NOT）。仕様宣言はシナリオの流れの形で書く（MUST）。

#### Scenario: 仕上げの手順書にシナリオの流れがある
- **WHEN** `skills/develop/references/roles/worker/finish.md` を読む
- **THEN** シナリオの流れでは紙に決まりを足すこと・`spec-sheets-lint.sh` を走らせること・`openspec archive` を実行しないこと・仕様宣言のシナリオの形が書かれている

### Requirement: 地図と領域ごとの紙の形
残す文書は地図 `specs/index.md` と領域ごとの紙 `specs/<領域>.md` とする（MUST）。地図は領域ごとの紙を指し、200 行以内とする（MUST）。紙は節 `## 目的`・`## 壊してはいけない決まり`・`## 守らないもの`・`## 入口` を持ち、200 行以内とする（MUST）。決まりの箇条はそれぞれ `テスト: <パス>「<テスト名>」` を 1 つ以上含む（MUST）。シナリオ・経緯・実装の説明・手順書の文言を定める決まりは紙に書かない（MUST NOT）。

#### Scenario: harness に地図と紙がある
- **WHEN** リポジトリの `specs/index.md` と `specs/dev-workflow-spec-flow.md` を読む
- **THEN** 地図が紙を指し、紙に 4 つの節があり、決まりの箇条ごとに `テスト:` がある

### Requirement: 地図と紙の形を lint で確かめる
dev-workflow は `scripts/spec-sheets-lint.sh [<リポジトリの根>]` を持たなければならない（MUST）。地図が無ければ検査を飛ばして 0 で終わる（MUST）。地図があれば、地図か紙が 200 行を超える・地図に無い紙がある・地図が指す紙が無い・決まりの箇条に `テスト:` が無い・`テスト:` のファイルかテストが実在しない、のどれかで違反を 1 行 1 件で出して 1 で終わる（MUST）。`scripts/lint.sh` は引数が無いときこれを走らせる（MUST）。

#### Scenario: 形が正しい
- **WHEN** 地図と紙が形を満たし、決まりの `テスト:` が実在する bats の `@test` を指す
- **THEN** 0 で終わる

#### Scenario: 紙が 200 行を超える
- **WHEN** 紙が 201 行ある
- **THEN** 違反を出して 1 で終わる

#### Scenario: 決まりのテストが無い
- **WHEN** 決まりの箇条の `テスト:` が、ファイルにない名前のテストを指す
- **THEN** その箇条を違反として出して 1 で終わる

#### Scenario: 決まりにテストの参照が無い
- **WHEN** 決まりの箇条に `テスト:` が無い
- **THEN** 違反を出して 1 で終わる

#### Scenario: 地図が無いリポジトリ
- **WHEN** `specs/index.md` が無い
- **THEN** 検査を飛ばした旨を出して 0 で終わる

#### Scenario: lint.sh から走る
- **WHEN** `scripts/lint.sh` を読む
- **THEN** 引数が無いときに `spec-sheets-lint.sh` を走らせ、その失敗で 0 以外になる

### Requirement: 地図と紙の lint の守備範囲
`spec-sheets-lint.sh` の冒頭のコメント に守備範囲を書かなければならない（MUST）。入力は W が書く地図と紙。拾いたい誤りは、長すぎる地図や紙と、テストに裏付けられない決まり。通ることを許す入力は、シナリオや経緯を書いた箇条（形は満たすもの）、名前だけが合うテスト、決まりと中身の合わないテストで、これらは仕上げの手順と R1・G のレビューで見る。穴を塞ぎ切ることを完了条件にしない。

#### Scenario: 地図と紙の lint の守備範囲が書かれている
- **WHEN** `spec-sheets-lint.sh` の冒頭のコメントを読む
- **THEN** 想定する入力の出どころ・拾いたい誤り・通ることを許す入力の例・塞ぎ切ることを完了条件にしないことの 4 つが書かれている

### Requirement: 既存のテストの書き換えを変えるテストの行と突き合わせる
dev-workflow は `scripts/changed-tests-check.py` を持たなければならない（MUST）。テストファイル（仕様書の `テスト:` の行が指すファイルか、パスに `test` か `spec` を含むファイル。`.md` は前者だけ）に base から削除の行があるか、既存のブロックの中への行の追加があり、そのパスが記録先の最新の `仕様シナリオ` の `変えるテスト:` の行に無ければ、`漏れ: <パス>` の行を出して 1 で終わる（MUST）。既存のブロックの中への追加は、言語の書き方を読まず字下げで決める: 足した最初の行が字下げされ、足した行にそれより深い行が無く、直後の base の行（空行は飛ばす）の字下げがそれ以上。全部あるか、それ以外の追加だけなら 0、入力の失敗と想定外の例外は 2 で終わる（MUST）。終了コード 1 は「漏れあり」だけを意味し、バイナリの差分と非 ASCII のパスは例外にせず判定する（MUST）。

#### Scenario: 既存のテストを書き換えて行が無い
- **WHEN** base にあるテストファイルの行を変え、`仕様シナリオ` に `変えるテスト:` の行が無い
- **THEN** `漏れ: <パス>` を出して 1 で終わる

#### Scenario: 行があれば通る
- **WHEN** 同じ書き換えで、`仕様シナリオ` に `変えるテスト: <パス>` の行がある
- **THEN** 0 で終わる

#### Scenario: 新しいテストの追加だけなら通る
- **WHEN** 既存のテストファイルに字下げしない新しいテストを足すだけで、削除の行が無い
- **THEN** 0 で終わる

#### Scenario: 既存のテストの中に行を足す
- **WHEN** base にある bats の `@test` の先頭に `skip` を 1 行足し、`変えるテスト:` の行が無い
- **THEN** `漏れ: <パス>` を出して 1 で終わる

#### Scenario: バイナリを足すだけ
- **WHEN** テストファイルでないバイナリを足す
- **THEN** 0 で終わる

#### Scenario: 想定外の例外
- **WHEN** `--scenario-file` が UTF-8 で読めない
- **THEN** `漏れ:` の行を出さず 2 で終わる

### Requirement: 突き合わせの守備範囲
`changed-tests-check.py` の守備範囲を手順書に書かなければならない（MUST）。想定する入力は PR の差分と記録先のコメントで、どちらも W が書く。拾う誤りは、既存のテストを黙って書き換え・削除・無効化して、既存のテストで止める仕組みを抜けること。通ることを許す入力は、テストの閉じ括弧の直前に足した行、深い字下げを伴う複数行の追加、字下げしない行の追加、名前と仕様書のどちらにも当たらないテスト、行の説明と書き換えの食い違い。穴を塞ぎ切ることを完了条件にしない。

#### Scenario: 守備範囲が手順書にある
- **WHEN** `skills/pr-review-gate/stages/prepare-scenario.md` を読む
- **THEN** 想定する入力の出どころ・拾いたい誤り・通ることを許す入力の例・塞ぎ切ることを完了条件にしないことの 4 つが書かれている

### Requirement: ゲートは突き合わせが通らなければレビュアーを起こさず戻す
pr-review-gate は、最新の仕様化判断に `通し方: シナリオ` の行がある PR で、対象 HEAD を固定したあと `changed-tests-check.py` を走らせ、結果を 1 行目 `^変えるテストの確認: (一致|漏れあり)$`・2 行目 `対象 HEAD: <40 桁>` の PR コメントに残さなければならない（MUST）。1 で終わったら、レビュアーを起こさず `agent-review:failed` を付け、`原因: 変えるテストの記録漏れ` で W に戻さなければならない（MUST）。この failed はレビューの周に数えない（MUST NOT）。2 なら合格にも failed にもせず止める（MUST）。前提確認と重さ判定の段が返しうる Status に failed（変えるテストの記録漏れ）を足し、W の修正後の再レビュー（周回に 1 を足す扱い）から `原因: 変えるテストの記録漏れ` を除かなければならない（MUST）。

#### Scenario: 漏れがあるとレビュアーを起こさない
- **WHEN** `skills/pr-review-gate/stages/prepare.md` と `stages/prepare-scenario.md` を読む
- **THEN** シナリオの流れの PR で `changed-tests-check.py` が 1 のとき、レビュアーを起こさず `原因: 変えるテストの記録漏れ` で failed にし、周に数えないことが書かれている

#### Scenario: しないと軽い通し方の PR には確認を走らせない
- **WHEN** `skills/pr-review-gate/stages/prepare.md` の手順 1 の 7 と `stages/prepare-scenario.md` の入口を読む
- **THEN** 確認を走らせる条件が最新の仕様化判断の `通し方: シナリオ` の行（`stages/pass.md` の `SCN` と同じ）で、`spec-flow.sh` の `FLOW=scenario` ではない（地図があれば `FLOW=scenario` を返す `仕様化判断: しない` と軽い通し方の PR には当てない）。手順 1 の 6 は、`通し方: 軽い` の行が無ければ手順 1 の 7 へ進む

#### Scenario: 本体は W を仕様の段で再開する
- **WHEN** `skills/develop/references/roles/gate-runner.md` と develop の SKILL.md を読む
- **THEN** `原因: 変えるテストの記録漏れ` の failed では W を `段: spec` で再開し、R1 に足した行だけを見させ、APPROVE のあとゲートを始めから起こすことが書かれている

#### Scenario: 段の表と再レビューの除外に新しい原因がある
- **WHEN** `skills/develop/references/roles/gate-runner.md` の段の表と `skills/pr-review-gate/stages/prepare.md` の「G として動くとき（develop）」を読む
- **THEN** 前提確認と重さ判定の段が返しうる Status に failed（変えるテストの記録漏れ）があり、W の修正後の再レビューの条件から `原因: 変えるテストの記録漏れ` が除かれている

### Requirement: シナリオの流れの PR は openspec の差分が無いことで落とさない
pr-review-gate の合格判定は、最新の仕様化判断が `通し方: シナリオ` を持つ PR で、`openspec/` の差分が無いことを不合格の理由にしてはならない（MUST NOT）。合格には、最新の `仕様レビュー:` が APPROVE であること・仕様宣言がシナリオの形であること・今の HEAD の `変えるテストの確認: 一致` のコメントがあることを要する（MUST）。`spec-touch-check.sh` は `--flow scenario` のとき `SPEC_FLOW=scenario` と `SHEET_DIFF=yes|no` を出し、終了コード 2 を返してはならない（MUST NOT）。整合表の既存の「する」の行（`openspec/` の差分を求める行）は、最新の判断に `通し方: シナリオ` の行がある PR に当ててはならない（MUST NOT）。

#### Scenario: 合格の表にシナリオの行がある
- **WHEN** `skills/pr-review-gate/stages/pass.md` の手順 5 を読む
- **THEN** 整合表に `通し方: シナリオ` の行があり、`openspec/` の差分を求めず、仕様レビューの APPROVE・シナリオの形の仕様宣言・今の HEAD の `変えるテストの確認: 一致` を求めている。既存の「する」の行の条件は `通し方:` の行の無い判断に限られ、`通し方: シナリオ` の PR に当たらない

#### Scenario: spec-touch-check がシナリオの流れで 2 を返さない
- **WHEN** `SPEC_TOUCH_FILES` に `scripts/a.sh` だけを渡し `--flow scenario` で実行する
- **THEN** `SPEC_FLOW=scenario` と `SHEET_DIFF=no` を出して 0 で終わる

#### Scenario: いままでの流れは変わらない
- **WHEN** `SPEC_TOUCH_FILES` に `scripts/a.sh` だけを渡し `--flow` を付けずに実行する
- **THEN** これまでどおり `OPENSPEC_DIFF=no` を出して 2 で終わる

### Requirement: シナリオの流れの合格判定の守備範囲
`skills/pr-review-gate/stages/pass.md` に守備範囲を書かなければならない（MUST）。入力は記録先と PR のコメント（W・R1・G が書く）。拾いたい誤りは、R1 の APPROVE か今の HEAD の `変えるテストの確認: 一致` が無いまま通すこと。通ることを許す入力は、`足す決まりなし` の理由の妥当性と、宣言の紙の一覧と実際の差分の一致で、これらはレビュアーが読む。穴を塞ぎ切ることを完了条件にしない。

#### Scenario: シナリオの流れの合格判定の守備範囲が書かれている
- **WHEN** `skills/pr-review-gate/stages/pass.md` を読む
- **THEN** 想定する入力の出どころ・拾いたい誤り・通ることを許す入力の例・塞ぎ切ることを完了条件にしないことの 4 つが書かれている

### Requirement: シナリオの流れの仕様宣言
pr-review-gate の仕様宣言は、シナリオの流れの PR のための形 `仕様: シナリオの流れ — 紙 <紙のパスの一覧>（決まりを足した | 足す決まりなし — 理由: <理由>）／仕様レビュー: APPROVE（<コメントの URL>）` を持たなければならない（MUST）。この形を使ってよいのは、最新の仕様化判断に `通し方: シナリオ` の行がある PR だけとする（MUST）。

#### Scenario: 宣言の形が declarations.md にある
- **WHEN** `skills/pr-review-gate/declarations.md` の 3-b を読む
- **THEN** `仕様: シナリオの流れ — 紙` で始まる形と、それを使ってよい条件が書かれている

### Requirement: 止める指摘の引用元にシナリオと紙を入れる
マージを止める指摘の根拠として引用してよい原文は、受け入れ条件と PR が触れる openspec の spec に加えて、記録先の最新の `仕様シナリオ` のコメントのシナリオと、PR が触れる領域の紙の `## 壊してはいけない決まり` の箇条とする（MUST）。ゲートの仕分けの手順とレビュアーへの指示書の両方に書く（MUST）。

#### Scenario: 仕分けと指示書の両方に引用元がある
- **WHEN** `skills/pr-review-gate/stages/triage.md` と `stages/reviewer-brief.md` を読む
- **THEN** どちらにも、引用元として `仕様シナリオ` のコメントと領域の紙が書かれている

### Requirement: openspec の仕様はシナリオの流れからは更新しない
`openspec/specs/README.md` は、シナリオの流れの変更からは `openspec/specs/` を更新しないこと、シナリオの流れの正は領域ごとの紙とテストであること、地図の場所を書かなければならない（MUST）。

#### Scenario: README に書かれている
- **WHEN** `openspec/specs/README.md` を読む
- **THEN** シナリオの流れの変更から更新しないこと・正は紙とテストであること・`specs/index.md` の場所が書かれている

### Requirement: シナリオの流れには既存の openspec 前提の要件を当てない
最新の仕様化判断に `通し方: シナリオ` の行がある変更には、既存の要件のうち変更フォルダ・delta spec・archive・`openspec/` の差分・既存 spec との整合を前提にする文を当てず、この capability の要件を当てる（MUST）。当てない要件と読み替える要件は、分けて名前で `openspec/specs/README.md` に列挙する（MUST）。

#### Scenario: 当てない要件の一覧が README にある
- **WHEN** `openspec/specs/README.md` を読む
- **THEN** この優先の要件の場所と、当てない要件と読み替える要件が分けて列挙されている。当てない要件（openspec の変更フォルダ・delta spec・archive・差分・既存 spec との整合を前提にする文を当てない）は `dev-workflow-develop` の「1 ループは W→R1→W→G の順で回る」「W の (3) は 2 回の return に分かれる」「W の仕様化経路は openspec CLI だけで進める」「G は段ごとに新しく起こし、SendMessage で再開しない」「G が passed を返したら本体が CI を見張る」、`dev-workflow-spec-review` の「書いた仕様は実装前に別コンテキストがレビューする」「仕様レビューの観点は既存 spec との整合と受け入れ条件の一意性を含む」「軽い通し方を途中で外れたら W を起こして通常の通し方に戻す」、`dev-workflow-pr-review-gate` の「仕様宣言を通過の必須点に加える」「合格処理は仕様宣言の実在と issue 記録との整合を実測する」「spec-touch-check スクリプトが規範パス接触と openspec 差分を報告する」「マージを止めるかの判定は全周共通にする」「2 周目終了時に残った指摘を違反文の引用で仕分ける」、`dev-workflow-develop` の「(1) で作業項目ごとに触る範囲を書く」（tasks.md に `触る範囲:` を書く文を当てない。シナリオの流れでは作業項目と `触る範囲:` を return に書く）の 14 個の名前。読み替える要件は 2 種類で、軽い通し方から戻す文（「`通し方:` の行の無い仕様化判断」を「`通し方: 軽い` と `通し方: 文言合わせ` の行の無い仕様化判断」と読む）は `dev-workflow-develop` の「1 ループは W→R1→W→G の順で回る」「G が passed を返したら本体が CI を見張る」、`dev-workflow-spec-review` の「軽い通し方を途中で外れたら W を起こして通常の通し方に戻す」の 3 個、止める指摘の引用元と要否の印の文（「delta spec」を「記録先の最新の `仕様シナリオ` のコメントのシナリオと、PR が触れる領域の紙の `## 壊してはいけない決まり`」と読む）は `dev-workflow-pr-review-gate` の「レビュアーの指摘に固定書式を課す」「指摘を受け取った G は仕分け表の順に当てる」「止めない指摘は振り分け表に上から当てる」「レビュアーに受け入れ条件を渡し、指摘ごとに要否の印を付けさせる」の 4 個で、あわせて 7 個の名前

#### Scenario: いままでの流れの変更には既存の要件が当たる
- **WHEN** 最新の仕様化判断に `通し方: シナリオ` の行が無い `仕様化判断: する` の変更を進める
- **THEN** 変更フォルダ・R1 の 6 観点・archive・合格表の「する」の行がこれまでどおり当たる

#### Scenario: 地図の無いリポジトリではいままでの流れのまま
- **WHEN** `specs/index.md` の無いリポジトリで、記録先に判断が無い変更を develop で進める
- **THEN** `spec-flow.sh` が `FLOW=openspec` を返し、W はこれまでどおり変更フォルダを作る

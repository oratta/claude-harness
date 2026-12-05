# Tasks

節は単独でマージできる順に並べる。前の節だけが入った状態でも、膨らまない子の動きは今と同じになる（区切りの commit を作るのは節 5 の作業役の手順だけで、それまで本体の新しい経路は通らない）。手順書の bytes の予算（`tests/develop-startup-budget.txt`・`develop-orchestrator-reference-budget.txt`・`develop-worker-stage-budget.txt`・`develop-epic-scene-budget.txt`・`gate-reading-budget.txt`）を超えるときは、その節で値を直し、PR 本文に理由（何を足して、なぜその値か）を書く。各節の最後に、その節で触ったテストを走らせて通ることを確かめる。

## 1. 区切りのきっかけを測るコマンドと設定ファイル

- [ ] 1.1 設定ファイルを作る。`version`・`source`（https://github.com/oratta/claude-harness/issues/1959#issuecomment-7428155548 ）・`impl_lines_limit`（800）・`basis`・`revisit`・`exclude`（テスト・`openspec/` の下・`plugins/*/changes/` の変更の記録）・`exclude_source` を持つ。確かめ方: `jq -e '.source and (.impl_lines_limit|type=="number" and .>0) and (.exclude|type=="array")'` が exit 0。触る範囲: plugins/dev-workflow/references/pr-split-thresholds.json（新規）。書き方の手本: plugins/dev-workflow/references/epic-granularity-coefficients.json
- [ ] 1.2 先に bats を書く（spec「区切りのきっかけを 1 つのコマンドで測る」「区切りのきっかけのコマンドは main 側の変更と区切りの commit も出す」「pr-split-check.sh の終了コードと守備範囲」「実装の差分の上限は設定ファイルに出典つきで 1 か所だけに置く」の全シナリオ。ただし「手順の本文に数値が無い」は 4.6: 上限を超えた実装の差分・openspec と変更の記録は数えない・触っているファイルを main の側でも変えた・区切りの commit かどうか・測れない・出典の欠けた設定）。テストごとの一時ディレクトリ（`$BATS_TEST_TMPDIR`）に作る一時 repo と bare の origin で、`--config`・`--base`・`--no-fetch` を使う。確かめ方: 1.3 の前に落ちることを見る。触る範囲: plugins/dev-workflow/tests/pr-split-check.bats（新規）。手本: plugins/dev-workflow/tests/pr-token-budget.bats
- [ ] 1.3 `pr-split-check.sh` を実装する（`impl_lines`・`impl_lines_limit`・`config_version`・`config_source`・`main_touched`・`head_is_boundary`・`triggers` の 1 行 JSON、exit 0/2/1、exit 1 は `{"error": ...}`、既定で `git fetch origin <base のブランチ>` を 1 回、GitHub を読まない）。確かめ方: `bats plugins/dev-workflow/tests/pr-split-check.bats` が全部通る。触る範囲: plugins/dev-workflow/scripts/pr-split-check.sh（新規）。終了コードの並びの手本: plugins/dev-workflow/scripts/pr-token-budget.sh
- [ ] 1.4 変更の記録を作り、この節の内容を書く（以降の節でも同じファイルに追記する）。確かめ方: ファイルがあり、#1958 と設定ファイルの出典が書いてある。触る範囲: plugins/dev-workflow/changes/1958.md（新規）

## 2. 親の進捗を issue 単位で 1 回だけ数える

- [ ] 2.1 `epic-status.bats` に、spec「待っている相手は決まった順で最初に当たったものにする」の 2 つの新しいシナリオ（`Refs #7` のマージ済みの PR だけの子は「子／作業中」・`Refs` の後に `Closes #7` のマージ済みの PR がある子は「なし（完了）」）のテストを足し、落ちることを見る。既存の「merged beats stopped」のテストは PR 本文が `Closes` で作られていることを確かめ、違えば `Closes` にする。触る範囲: plugins/dev-workflow/tests/epic-status.bats:222-229 とその周辺の `pr` ヘルパー
- [ ] 2.2 `epic-status.sh` の完了判定を「issue が閉じている、または選んだ PR がマージ済みで本文の最初の参照が `Closes`／`Fixes`」に直し、マージ済みの `Refs` の PR だけの子は「子／区切りの PR #P はマージ済み・残りを作業中」と出す。確かめ方: `bats plugins/dev-workflow/tests/epic-status.bats` が通る。触る範囲: plugins/dev-workflow/scripts/epic-status.sh:79-86（`pick_pr`）、:127（待ちの判定の 1 行目）
- [ ] 2.3 `epic-dispatch.bats` に、1 本の子が区切りの PR と最後の PR の 2 本に分かれる例のテストを足す（spec「親の進捗は issue 単位で 1 回だけ数える」の 3 シナリオ: issue が open のままなら `wait` は `closed 11` を出さない・上限 1 で区切りの PR だけマージ済みの子 #11 があれば `launch` の #12 は `deferred`・最後の PR で completed に閉じたら `wait` が `closed 11` を 1 回だけ出す）。`epic-dispatch.sh` は変えない。確かめ方: `bats plugins/dev-workflow/tests/epic-dispatch.bats` が通る。触る範囲: plugins/dev-workflow/tests/epic-dispatch.bats（`wait`・`launch` の既存テストの近くに追加。偽の `gh` の書き方は既存テストに合わせる）
- [ ] 2.4 変更の記録に追記する。触る範囲: plugins/dev-workflow/changes/1958.md

## 3. 区切りの PR の本文・作り方とゲートの判定

- [ ] 3.1 PR 本文の型に、区切りの PR は最初の参照を `Refs #<番号>` にし `Closes`・`Fixes` を書かないこと、`## この PR で満たす受け入れ条件` の節に記録先の受け入れ条件を原文のまま写すこと、最後の PR だけ `Closes` にすることを書く。確かめ方: 文言を確かめる bats（既存の pr-body-format のテストがあればそこ、無ければ develop-roles.bats）が通る。触る範囲: plugins/dev-workflow/references/pr-body-format.md:60 とその前後
- [ ] 3.2 (3b) の手順に、再開指示に `区切りの PR: <k> 本目` の行があるときの分岐を書く（archive しない・`tasks.md` の未完了を理由に止まらない・本文は 3.1 の区切りの PR の型・仕様宣言は区切りの PR 用の形・作業ブランチから作る）。確かめ方: develop-roles.bats に文言のテストを足して通る。触る範囲: plugins/dev-workflow/skills/develop/references/roles/worker/finish.md:9-13
- [ ] 3.3 ゲートの準備の段に、最初の参照が `Refs` で `## この PR で満たす受け入れ条件` の節がある PR を区切りの PR とし、節に写した条件（記録先の原文に無ければ不合格）と既存のテスト・検査だけで判定することを書く。`Closes` の PR は今までどおり全部で判定する。確かめ方: ゲートの文言を確かめる bats に足して通る。触る範囲: plugins/dev-workflow/skills/pr-review-gate/stages/prepare.md:34-37
- [ ] 3.4 仕様宣言の書式に区切りの PR 用の形 `仕様: 更新した — change <change-name>（未 archive。区切りの PR）／仕様レビュー: APPROVE（<URL>）` を足し、合格処理でこの形を最初の参照が `Refs` の PR にだけ認め、`openspec/` の差分が無くても change が base に未 archive で在れば仕様の差分の条件を満たすとする。確かめ方: 合格処理の照合のテスト（区切りの PR で通る・`Closes` の PR では区切りの形を拒む）を足して通る。触る範囲: plugins/dev-workflow/skills/pr-review-gate/declarations.md:75-108、plugins/dev-workflow/skills/pr-review-gate/stages/pass.md:103-130
- [ ] 3.5 `bats tests/gate-reading-budget.bats` と `bats tests/develop-worker-stage-budget.bats` を走らせ、超えたら予算の値を直す。変更の記録に追記する。触る範囲: tests/gate-reading-budget.txt、tests/develop-worker-stage-budget.txt（超えたときだけ）、plugins/dev-workflow/changes/1958.md

## 4. 本体が 4 つのきっかけで区切りの PR を出す

- [ ] 4.1 基準の表の「理由にしないもの」の行を、issue を分ける理由の話に限り、同じ issue の中の PR の区切りは「計画の記録と増分」に従うと書く。行の既存の語（作業者の文脈・PR トークンの上限・ファイルや受け入れ条件の数・聖域）は残す。「計画の記録と増分」の「同じ PR で続け」「上限を広げない」を「同じ issue で続け、PR の区切りは本体が決める」に直し、4 つのきっかけ・`pr-split-check.sh` のコマンド・切れる区切りの条件（`head_is_boundary` が true・`impl_lines` が 0 より大きい・残りの項目がある）・上限を上げるのは区切りが無いときだけ・子を作る時点で書かれた段の切れ目では必ず出すことを書く。上限の数値は書かず `references/pr-split-thresholds.json` を指す。確かめ方: `bats plugins/dev-workflow/tests/epic-granularity-workflow.bats`（:64 の語の確認）と `bats plugins/dev-workflow/tests/epic-dispatch.bats`（:5047,:5064 の語の確認）が通り、新しい文言のテストを足して通る。触る範囲: plugins/dev-workflow/skills/develop/references/epic-granularity.md:9-19、:95-99
- [ ] 4.2 SKILL.md の 1 ループに、W の return に `区切り:` の行があったら本体が `pr-split-check.sh` を走らせ直して確かめること、4 つのきっかけ、`段: finish` の W を `区切りの PR: <k> 本目` の行で再開して区切りの PR を作らせること、区切りの PR のゲートが passed なら W を残りの項目へ再開してよいこと、区切りの PR がマージされるか閉じられるまで作業ブランチを push しないこと、マージを確かめたら `git fetch origin` → `git merge origin/main` → push で次の PR を同じブランチから作ること（rebase・reset・force-push をしない）、不合格ならその PR の上で直すこと、閉じられたら残りの PR が含み経緯をコメントすること、区切りのたびに記録先へ `PR の区切り: <k> 本目` のコメント（`PR:`・`きっかけ:`・`区切りの commit:`・`実装の差分:`）を投稿すること（最後の PR には書かない）、画面確認や主の返事を待つ前に区切りの PR を出すことを書く。詳細が長くなるなら epic-granularity.md の節に置き SKILL.md からは読む場所だけを指す。確かめ方: develop-skill.bats に spec「SKILL.md に 4 つのきっかけと確かめ方がある」「1 本目の区切りの記録」の文言のテストを足して通る。触る範囲: plugins/dev-workflow/skills/develop/SKILL.md:111-150、:202-214
- [ ] 4.3 SKILL.md「ループの終わり」で、`epic-dispatch.sh mark` を呼ぶのは記録先を閉じる PR（本文の最初の参照が `Closes` か `Fixes`）がマージ済みのときだけにし、区切りの PR のマージでは呼ばず残りの項目へ進むことを書く。確かめ方: develop-skill.bats の「ループの終わり」のテストに区切りの PR の文言を足して通る。触る範囲: plugins/dev-workflow/skills/develop/SKILL.md:188-196
- [ ] 4.4 PR トークン上限の手順に、exit 2 で主に問う前に `pr-split-check.sh` で切れる区切りがあるかを見て、あれば区切りの PR を出し、5 行の `PR トークン上限:` のコメント（`決めた人:`・`基準:`・`幅:`・`区切り:`。幅は直前の上限から直前の基準を引いた値で広げない）を投稿して以後 `--cap <基準＋幅>` で測り主に問わずに続けること、無いときだけ今までどおり問う（エピックの子は親の権限）ことを書く。確かめ方: pr-token-budget.bats か develop-skill.bats に spec「2 本目も同じ幅を使う」「切れる区切りがあれば問わずに区切る」「切れる区切りが無ければ今までどおり問う」の文言のテストを足して通る。触る範囲: plugins/dev-workflow/skills/develop/references/pr-token-budget.md:29-45
- [ ] 4.5 エピックのループに、子の区切りの PR のマージでは `子 #N マージ → 残り k 件` を書かず、子の完了は issue の closed（completed）で 1 回だけ数えることを書く。確かめ方: 文言のテスト（epic-dispatch.bats か develop-skill.bats の epic-loop の確認）を足して通る。触る範囲: plugins/dev-workflow/skills/develop/references/epic-loop.md:46、:82
- [ ] 4.6 手順の本文に上限の数値が無いことを確かめるテストを足す（設定ファイルの `impl_lines_limit` を jq で読み、develop の SKILL.md・`skills/develop/references/` の下・`templates/escalation-tripwires.md` で、区切りのきっかけの文脈にその数値が無く、`pr-split-thresholds.json` への参照があることを見る）。確かめ方: そのテストが通る。触る範囲: plugins/dev-workflow/tests/pr-split-check.bats
- [ ] 4.7 `bats tests/develop-startup-budget.bats tests/develop-orchestrator-reference-budget.bats tests/develop-epic-scene-budget.bats` を走らせ、超えたら予算の値を直す。変更の記録に追記する。触る範囲: tests/develop-startup-budget.txt、tests/develop-orchestrator-reference-budget.txt、tests/develop-epic-scene-budget.txt（超えたときだけ）、plugins/dev-workflow/changes/1958.md

## 5. 作業役が項目の区切りで測って返す

- [ ] 5.1 (3a) の手順に、項目（仕様化した場合は `tasks.md` の番号付きの節、しない場合は return に書いた作業項目）を単独でマージできる順に進めること、1 項目を終えてテストが通ったらその項目の最後の commit のメッセージに `区切り: 項目 <番号>` の行を書くこと（項目の途中の変更を混ぜない）、区切るたびに `pr-split-check.sh` を走らせること、exit 2 なら次の項目に進まず return に `区切り: <HEAD の 40 桁>` と `区切りのきっかけ: <triggers の語を読点で>` を書くこと、exit 1 なら続けて測れなかったことを書くこと、主の返事・承認・実機の確認が要ると分かったら区切りがあり作業ツリーを変えずに返せる場合だけ `区切りのきっかけ: 待ち` で返すこと、PR を自分で分けないことを書く。「作業の節目ごとに commit → push」は、開いている区切りの PR があるあいだは push しないと直す。確かめ方: develop-roles.bats に spec「手順書に書いてある」の文言のテストを足して通る。触る範囲: plugins/dev-workflow/skills/develop/references/roles/worker/implement.md:5-46
- [ ] 5.2 規模超過のトリップワイヤーの「容量では止めず同じ PR で続け」を「同じ issue で続け、PR の区切りは本体が決める（区切りのきっかけに当たったら `区切り:`・`区切りのきっかけ:` の行で返す）」に直す。確かめ方: tripwire の文言を確かめる既存の bats（develop-roles.bats・tripwire-hook.bats・prompt-tripwires-refresh.bats・subagent-start-context.bats のうち該当するもの）を直して通り、`bats tests/injection-budget.bats` が通る。触る範囲: plugins/dev-workflow/skills/develop/references/roles/worker/common.md:29、plugins/dev-workflow/templates/escalation-tripwires.md:34-38
- [ ] 5.3 `bats tests/develop-worker-stage-budget.bats` を走らせ、超えたら予算の値を直す。変更の記録に追記する。触る範囲: tests/develop-worker-stage-budget.txt（超えたときだけ）、plugins/dev-workflow/changes/1958.md

## 6. 全体の確認

- [ ] 6.1 `openspec validate split-pr-on-growth --type change --strict` が exit 0。触る範囲: openspec/changes/split-pr-on-growth/
- [ ] 6.2 `./scripts/test.sh` と `./scripts/lint.sh` がどちらも exit 0。触る範囲: なし（落ちたら落ちたテストの節に戻って直す）

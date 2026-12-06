# dev-workflow の関係するテストの選び方

## 目的

作業役が実装の途中で全件のテストを回して待たずに、変えたファイルに関係する bats だけを回し、全件は CI に任せるための決まり。

## 壊してはいけない決まり

- 変えたファイルの名前が本文に出る bats を選ぶ。テスト: plugins/dev-workflow/tests/related-tests.bats「a changed file named in a bats selects that bats」 テスト: plugins/dev-workflow/tests/related-tests.bats「several changed files give the sorted union」
- 変えた `.bats` は、他の bats に名前が出なくても全件に倒さず、そのまま選ぶ。テスト: plugins/dev-workflow/tests/related-tests.bats「a changed bats that no other bats names is selected without falling back to all」 テスト: plugins/dev-workflow/tests/related-tests.bats「a changed bats joins the union with a named file」
- 削除した `.bats` は出さず、名前の検索に回す（引けなければ全件）。全件には作業ツリーに無い bats を含めない。テスト: plugins/dev-workflow/tests/related-tests.bats「a deleted bats is not printed and falls back to all bats」 テスト: plugins/dev-workflow/tests/related-tests.bats「a bats deleted only from the working tree is left out of all bats」
- どのテストにも名前が出ないファイルが 1 つでもあれば、全件（`_longruns/` を除く）を出し、理由を stderr に書く。テスト: plugins/dev-workflow/tests/related-tests.bats「a file named by no bats falls back to all bats and says why on stderr」 テスト: plugins/dev-workflow/tests/related-tests.bats「one unresolved file makes it all even with a changed bats in the list」 テスト: plugins/dev-workflow/tests/related-tests.bats「all bats exclude _longruns」
- 共通の補助と CI の設定は、名前で引けても全件に倒す。パターンは実在するものだけにする。テスト: plugins/dev-workflow/tests/related-tests.bats「a common file falls back to all even when a bats names it」 テスト: plugins/dev-workflow/tests/related-tests.bats「a CI config falls back to all even when a bats names it」 テスト: plugins/dev-workflow/tests/related-tests.bats「every common-path pattern matches a tracked file in this repository」
- 一覧が空か変更記録だけなら、何も出さず 0 で終わる。変更記録は他のファイルの選び方を妨げない。テスト: plugins/dev-workflow/tests/related-tests.bats「an empty list prints nothing and exits 0」 テスト: plugins/dev-workflow/tests/related-tests.bats「only a change record prints nothing and exits 0」 テスト: plugins/dev-workflow/tests/related-tests.bats「a change record does not cancel the selection of other files」
- 作業役の手順は、選んだ一覧だけを `scripts/test.sh` に渡し、出力が空なら `scripts/test.sh` を呼ばない。テスト: plugins/dev-workflow/tests/related-tests.bats「implement.md tells the worker to use related-tests.sh and not to call test.sh on empty output」

## 守らないもの

- 補助を経由して間接に読むテスト、bats の外の python のテスト（CI が拾う）
- 部分一致で余分に選ばれるテスト

## 入口

- plugins/dev-workflow/scripts/related-tests.sh
- plugins/dev-workflow/skills/develop/references/roles/worker/implement.md

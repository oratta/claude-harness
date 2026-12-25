# dev-workflow のリポジトリローカルの pre-push の例

## 目的

`.githooks/` を有効にした clone ではグローバルの pre-push が走らなくなる。push-guard-setup が載せる例のフックをそのまま置けば、main への直接 push の拒否とグローバルのフックの両方が働くようにする。

## 壊してはいけない決まり

- 例のフックは main への直接 push を拒否し、そのときグローバルのフックを呼ばない。 テスト: plugins/dev-workflow/tests/push-guard-setup.bats「local hook example: rejects a direct push to main without calling the global hook」
- main 以外では、グローバルのフックに同じ引数と標準入力を渡し、その終了コードで終わる。 テスト: plugins/dev-workflow/tests/push-guard-setup.bats「local hook example: hands the same args and stdin to the global hook」
- グローバルの設定が例のフック自身の場所を指すときは（symlink 経由を含む）自分を呼ばずに 0 で終わる。 テスト: plugins/dev-workflow/tests/push-guard-setup.bats「local hook example: does not call itself when the global path is its own directory」

## 守らないもの

- 各リポジトリが実際に置いている `.githooks/pre-push` が例と同じかの検査
- 標準入力の取得の失敗、include 経由のグローバル設定など、例の残りの改善（https://github.com/oratta/claude-harness/issues/631 ）

## 入口

- plugins/dev-workflow/skills/push-guard-setup/SKILL.md

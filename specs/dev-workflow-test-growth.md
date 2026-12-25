# テストの増えすぎを止める検査

## 目的

直しのたびにテストと置き場のデータが増え続けないよう、手順書の文を確かめるだけのテストと、判定に要らない大きさのテスト用データを、足した PR の CI で止める。

## 壊してはいけない決まり

- PR が手順書（`.md`）の文を grep などで確かめる行をテストに足すと CI が落ち、該当の行・代わりのやり方・通し方が出る。テスト: tests/test-growth-guard.bats「an added grep of a doc fails and shows the line, what to do instead and how to mark it」 テスト: tests/test-growth-guard.bats「the usual shell ways to look for a phrase in a doc fail」 テスト: tests/test-growth-guard.bats「Python tests that look for a phrase in a doc fail, and ones on temp files or script output pass」
- スクリプトの出力や一時の `.md`、手順書から抜き出したコマンドの実行結果を見る行では落ちない。テスト: tests/test-growth-guard.bats「lines that check behavior pass」
- 誤って拾われた行は `# 文言テストではない: <理由>` があれば通って一覧に出て、理由が空なら落ちる。テスト: tests/test-growth-guard.bats「a mark with a reason passes and is listed, and a mark without one fails」
- 既存の行の移動・削除と、取り込み先の側だけの追加では落ちない。動かした行より多く足した分は落ちる。テスト: tests/test-growth-guard.bats「moving a line, with or without its file or a new indent, and deleting one pass」 テスト: tests/test-growth-guard.bats「one moved line does not cover two added copies」 テスト: tests/test-growth-guard.bats「an addition only on the base side passes, before and after the branch takes it in」
- `tests/` の下のコード以外のファイルを、目安（`scripts/test-growth-guard.sh` の `LIMIT_BYTES`）より大きく足すか、超えるまで（超えていればさらに）大きくすると CI が落ちる。テスト: tests/test-growth-guard.bats「test data over the limit fails when added or grown past it, and shows sizes and what to do」 テスト: tests/test-growth-guard.bats「data already over the limit fails only when it grows」 テスト: tests/test-growth-guard.bats「data at the limit, big test code and big files outside tests pass」
- 大きなデータは `tests/large-test-data.txt` に許す大きさと理由の行があれば、その大きさまで通る。テスト: tests/test-growth-guard.bats「listed data passes up to its own size with a reason, and fails without one or beyond it」
- 比べられないときは合格にせず 2 で終わる。テスト: tests/test-growth-guard.bats「commits or a list that cannot be read exit 2 instead of passing」 テスト: tests/test-growth-guard.bats「on a shallow checkout of the PR merge commit, depth 2 judges and depth 1 exits 2」
- 検査は、PR のときに必須チェックの shellcheck のジョブで走る。テスト: tests/test-growth-guard.bats「ci.yml runs the guard on pull requests in the required shellcheck job with the parents fetched」
- Claude に解かせるお題（`claude plugin eval` で回すもの）をリポジトリに置かず、CI からも呼ばない。テスト: tests/plugin-eval-pass-count.bats「no eval case is kept in the repository and no CI workflow runs plugin eval」

## 守らないもの

- 変数を何段も経由する、別の補助関数やファイルに隠す、awk・sed・複数行にまたがる比較で書いた文言テストと、テストの置き場の外に置いた大きなデータ（PR のレビューが見る。すり抜ける書き方を塞ぎ切ることを完了条件にしない）
- 印や一覧に書いた理由の中身の当否、直すときに先に元のテストを探したか（PR のレビューが見る）
- テストの本数の合計（上限を作らない。必要なテストが止まるため）

## 入口

- scripts/test-growth-guard.sh
- tests/large-test-data.txt

# dev-workflow の PR トークン上限の判断

## 目的

PR のトークン上限（記録先の計測が exit 2）を超えた子が、トークンの量を理由に主へ聞かず、1 つの基準で自分で続けるか閉じるかを決めるための決まり。主に聞くのは、方針の選び直しが要るときと、エピックの外の子が実装の差分 800 行を超えて区切れないときだけにする。基準は 1 か所に置き、子・親・主が同じ節を指す。

## 壊してはいけない決まり

- PR トークン上限は、合計が上限を超えると exit 2 で知らせ、使った上限の値は `--cap`、環境変数、モデルごとの表の順で決まる。テスト: plugins/dev-workflow/tests/pr-token-budget.bats「cap: over the --cap exits 2 with over_cap true」 テスト: plugins/dev-workflow/tests/pr-token-budget.bats「cap: DEV_WORKFLOW_PR_TOKEN_CAP is used, and --cap overrides it」 テスト: plugins/dev-workflow/tests/test_token_thresholds.py「test_override_diagnostics_environment_default_and_authority」
- 実装の差分の上限（`pr-split-thresholds.json` の `impl_lines_limit`）を超えると、`pr-split-check.sh` が行数と一緒に exit 2 を返す。テストと変更の記録は行数に入れない。テスト: plugins/dev-workflow/tests/pr-split-check.bats「spec over-limit impl diff: tests are not counted, exit 2 once over the limit」 テスト: plugins/dev-workflow/tests/pr-split-check.bats「spec openspec and change records are not counted: excluded paths give 0」

## 守らないもの

- 基準の当てはめ。入力は子の記録先の G の仕分け欄・`pr-split-check.sh` の出力・子の発言で、拾いたい誤りは、収束していないのに上げ続けること、受け入れ条件の外の指摘に引かれて続けること、基準を満たすのに閉じること。子が実物を読み違えて続けること（親と主の実物の突き合わせが拾う）、子が自分で閉じた判定の誤り（親は照らし直さず、満たさなかった条件を主への報告に載せる）と、「同じ型」の判定のずれは通ることを許す。判定の誤りが 1 件も無いことを完了条件にしない
- 手順書の文だけが定める動き: 判断の基準を `parent-pass-criteria.md` の節「PR トークン上限の判断基準」1 か所に置き、子・親・主が同じ 4 条件（条件外の指摘を切り出したうえで、止める指摘が周ごとに減っている・同じ型を繰り返していない・切り出しが記録先に書かれている・残りの工程を具体的に言える）を使うこと、満たせば子が上限を書き直して続け、満たさなければ範囲外として閉じること、子が親か主の返事を待って止まるのは、実装の差分が上限を超えて切れる区切りが無く `続ける` の返事がまだ無いときだけで、PR トークン上限の計測の結果によらないこと、基準を満たさず閉じたエピックの子は `上限の判断基準で範囲外として閉じた` の行と `主の返事待ち` の状態行で終え、親は返事を送らずにその子を見張りから外し、以後起動にも終了前確認の停止にも数えないこと、親が実物で照らして返すこと、親が子の終了を実物の行と突き合わせること、子ごとのトークン権限や委任中の引き上げを持たないこと（テストを持たず、PR のレビューが見る）

## 入口

- plugins/dev-workflow/skills/develop/references/parent-pass-criteria.md
- plugins/dev-workflow/skills/develop/references/pr-token-budget.md

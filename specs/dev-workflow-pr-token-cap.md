# dev-workflow の PR トークン上限の判断

## 目的

PR のトークン上限（記録先の計測が exit 2）を超えた子が、トークンの量を理由に主へ聞かず、1 つの基準で自分で続けるか閉じるかを決めるための決まり。主に聞くのは、方針の選び直しが要るときと、エピックの外の子が実装の差分 800 行を超えて区切れないときだけにする。基準は 1 か所に置き、子・親・主が同じ節を指す。

## 壊してはいけない決まり

- 基準は `skills/develop/references/parent-pass-criteria.md` の節「PR トークン上限の判断基準」に 1 つだけ置く。条件は、先に受け入れ条件の外の指摘を全件切り出したうえでの、止める指摘が周ごとに減っている・同じ型を繰り返していない・条件外の指摘の切り出しが記録先に書かれている・残りの工程を具体的に言える、の 4 つで、子・親・主はこの節を同じ基準として指す。子の判断（`pr-token-budget.md` の exit 2）・親の判断・主への報告に別の条件を持たない。テスト: plugins/dev-workflow/tests/develop-skill.bats「token budget: the cap decision has one criteria section that child, parent and owner point to, and no per-child authority」 テスト: plugins/dev-workflow/tests/epic-dispatch.bats「criteria: the file states the nine conditions, the examples and the output form」
- exit 2 で切れる区切りが無く、`triggers` に `impl_lines` が無い（または同じ子に対する親か主の `続ける` が既にある）ときは、子の本体が基準を実物で照らす。満たせば `needs-approval` を付けず `PR トークン上限: <その時点の合計 ＋ 直前の計測で上限に使った値>` を、`止める指摘の数（周ごと）:`・`テスト:`・`実装の差分の行数:`・`残りの工程:` の行と一緒に投稿して続ける。満たさなければ上限を上げず、残りの工程を記録先に書いて範囲外として閉じ、親か主の返事を待たない。エピックの子かどうか・方式・禁止の一覧のプリセット・全モデル週次枠の残りで分かれない。テスト: plugins/dev-workflow/tests/develop-skill.bats「token budget: the cap decision has one criteria section that child, parent and owner point to, and no per-child authority」
- 実装の差分が 800 行（`pr-split-thresholds.json` の `impl_lines_limit`）を超え、切れる区切りが無く、同じ子に対する親か主の `続ける` がまだ無いときだけ、子は `止まった理由: 実装の差分の上限（<行数> / 上限 <値>）: 続けるか、範囲外として閉じるか` で止まる。この止まりは判断のモデル（`stop-judge.sh`）に通さず、起こされた親が基準を実物（G の周ごとの止める指摘の数・テスト結果・`pr-split-check.sh` の行数）で照らし、満たせば `続ける`、満たさなければ `範囲外として閉じる` を返す。禁止の一覧の確認はしない。`続ける` の返事は子の記録先の `親の判断:` の行に残し、その子の次の exit 2 は 800 行の止まりを再び出さず基準で決める。テスト: plugins/dev-workflow/tests/epic-dispatch.bats「skill: step 8 routes an implementation-diff cap stop to the parent's criteria before the merge-wait routing」 テスト: plugins/dev-workflow/tests/epic-dispatch.bats「skill: the implementation-diff cap child paragraph checks the criteria on real evidence and replies as parent」 テスト: plugins/dev-workflow/tests/epic-dispatch.bats「skill: an epic child stops only at the implementation-diff cap and takes the parent's answer without re-asking」
- 親は子の終了を照合するとき、子の要約や見込みでなく、最新の `PR トークン上限:` のコメントの実物の行を G の仕分け欄と `pr-split-check.sh` の出力に突き合わせる。満たしていなければ、子が動いていれば `範囲外として閉じる` を返し、終わっていれば食い違いの実物を `親の判断:` の行と主への報告に載せ、主に判断は求めない。エピックの外では、主への報告に同じ実物の行を載せる。テスト: plugins/dev-workflow/tests/develop-skill.bats「token budget: the cap decision has one criteria section that child, parent and owner point to, and no per-child authority」
- 子の PR トークン権限（`子の PR トークン権限:` のコメント・既定値の投稿・(a)(b) の照らし）・委任中の引き上げ（`pr-token-delegated.md`・`epic-cap-raise.sh`・倍率）・禁止事項 `token-cap`・指標 `epic_child_token_cap` は持たない。テスト: plugins/dev-workflow/tests/develop-skill.bats「token budget: the cap decision has one criteria section that child, parent and owner point to, and no per-child authority」 テスト: plugins/dev-workflow/tests/epic-dispatch.bats「skill: the epic parent has no per-child PR token authority comment, and the route paragraph does not post one」 テスト: plugins/dev-workflow/tests/test_token_thresholds.py「test_override_diagnostics_environment_default_and_authority」
- 上限の止まりで引き継ぎのラベルを置くのは、800 行で止まって主か親の返事を待つときだけで、基準を満たさずに閉じる子は置かない。テスト: plugins/dev-workflow/tests/develop-handover.bats「loop: the implementation-diff cap stop puts the label where the handover's label target says (PR if any, else the record), and a criteria-failing child closes without the label」

## 守らないもの

- 基準の当てはめ。入力は子の記録先の G の仕分け欄・`pr-split-check.sh` の出力・子の発言で、拾いたい誤りは、収束していないのに上げ続けること、受け入れ条件の外の指摘に引かれて続けること、基準を満たすのに閉じること。子が実物を読み違えて続けること（親と主の実物の突き合わせが拾う）と、「同じ型」の判定のずれは通ることを許す。判定の誤りが 1 件も無いことを完了条件にしない

## 入口

- plugins/dev-workflow/skills/develop/references/parent-pass-criteria.md
- plugins/dev-workflow/skills/develop/references/pr-token-budget.md
- plugins/dev-workflow/skills/develop/references/epic-stop.md
- plugins/dev-workflow/skills/develop/references/epic-child-stop.md

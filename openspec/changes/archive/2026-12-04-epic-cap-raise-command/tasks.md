## 1. スクリプト

- [x] 1.1 `epic-cap-raise.sh` を書く（引数解析（`--to` は持たない・`--decider` 必須・`--codex-home` と `--session-records` は省略可で再計測へそのまま渡す。上限コメントが無い子と比べる既定値 30000000 は直書きせず、token-thresholds.md / `DEV_WORKFLOW_PR_TOKEN_CAP` の解決に任せる）・権限の読み取り・天井と引き上げの検査・4 行コメント投稿・再計測・ラベル外し）。触る範囲: plugins/dev-workflow/scripts/epic-cap-raise.sh（新規。pr-token-measure.sh:1-60 の引数解析の形に合わせる）
- [x] 1.2 bats を書く（上の全シナリオ。スタブの `pr-token-measure.sh` で `--codex-home`・`--session-records` の受け渡しも確かめる。`needs-approval` が付いていない番号からラベルを外そうとしたときの挙動も確かめる。`gh` と `pr-token-measure.sh` をスタブ）。触る範囲: plugins/dev-workflow/tests/epic-cap-raise.bats（新規。tests/pr-token-measure.bats:1-50 のスタブの形に合わせる）

## 2. 文書

- [x] 2.1 `pr-token-budget.md` の「記録先がエピックの子のとき」に、権限が天井であること・前もって許す書き方・スクリプトの呼び方（`--codex-home`・`--session-records` を含む）・天井超は主に聞くことを足す。主が権限を広げずに「続ける」とだけ答えた経路（合計＋直前の上限）はこのスクリプトを使わない、の 1 文も足す。触る範囲: plugins/dev-workflow/skills/develop/references/pr-token-budget.md:34-39
- [x] 2.2 変更の記録を書く。触る範囲: plugins/dev-workflow/changes/1941.md（新規。changes/1245.md の形に合わせる）

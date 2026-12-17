## 1. 回帰検査を先に書く

- [x] 1.1 `plugins/dev-workflow/tests/develop-skill.bats` に検査を 1 件足す: `plugins/dev-workflow/skills/` 配下の Markdown にある `/` を含むパスで `ci-watch.md` を指す参照（Markdown リンクの行き先とバッククォートのパス）を集め、その文書の場所からかリポジトリの根から実在の `plugins/dev-workflow/references/ci-watch.md` に解決しない参照が 1 件でもあれば、その文書のパスを出して落ちる。パスを持たない裸の言及（「`ci-watch.md` の 2」）は集めない。確認: 直す前の木で `bats plugins/dev-workflow/tests/develop-skill.bats -f ci-watch` が落ち、落ちた出力に `epic-child-stop.md` と `pr-review-gate/stages/pass.md` が出る。触る範囲: plugins/dev-workflow/tests/develop-skill.bats:715-725（ci-watch.md を照合している既存の検査の近く）
- [x] 1.2 同じ bats に検査を 1 件足す: `references/develop-providers/codex.md` に CI の見張りの待ち方の節があり、`ci-watch.sh wait`・実行 handle・同じターンで回収する旨と ci-watch.md へのリンクが書かれていること、nested の子の通常ターンのマージを頼む文が見張りと `ready` を先に置いていること。確認: 直す前の木で落ちる。触る範囲: plugins/dev-workflow/tests/develop-skill.bats:1280-1290（codex.md を読む既存の検査の近く）

## 2. 合格後の順序と参照パスを直す

- [x] 2.1 `codex.md` の nested の子の通常ターンの「ゲート合格後に主へマージを頼むときは…」の文を、先に ci-watch.md の見張りを始めて `ready` を受けてからマージ待ちの案内をたどる順序に書き換え、ci-watch.md へ相対リンクを置く。確認: 1.2 の順序の部分が通る。触る範囲: plugins/dev-workflow/references/develop-providers/codex.md:5-13
- [x] 2.2 `epic-child-stop.md` の「マージ依頼の直前に…」の文に、マージ依頼の前に ci-watch.md の見張りで `ready` を受けていることを条件として足す。同じ文書の `references/ci-watch.md` の参照（マージ待ちと CI の見張りの行）を相対リンク（その文書のディレクトリから。リポジトリ相対の `plugins/dev-workflow/...` は使わない）に直す。確認: 1.1 の該当分が通る。触る範囲: plugins/dev-workflow/skills/develop/references/epic-child-stop.md:23、plugins/dev-workflow/skills/develop/references/epic-child-stop.md:52-55
- [x] 2.3 `skills/` 配下の残りの `references/ci-watch.md` の参照を相対リンクに直す。下の触る範囲は仕様づくりの時点で見つけた分で、1.1 の検査が落とした残りの文書（`handover.md`・`light-path.md` などに出たもの）もすべて相対リンクに直す。確認: 1.1 が通る。触る範囲: plugins/dev-workflow/skills/develop/references/parent-pass-criteria.md:49、plugins/dev-workflow/skills/develop/references/epic-merge-wait.md:5、plugins/dev-workflow/skills/pr-review-gate/stages/pass.md:191、plugins/dev-workflow/skills/pr-review-gate/stages/pass.md:203

## 3. 待ち方を本体の種類ごとに書く

- [x] 3.1 `ci-watch.md` の「3. 待ち方」を spec の MODIFIED の 3 のとおり書き分ける（Claude 本体は `run_in_background` と完了通知、Codex 本体は `codex.md` の節を指す）。「`ready` を受けたあと」の `wait --until-merged` を `run_in_background` で起動する文も 3 の待ち方を指す形にする。切れた見張りの再開の節（122 行目付近）の `run_in_background` の記述は Claude 本体の場合として残すか、両方に当てはまる形にする。確認: spec の Scenario「reference が見張りの手順を持つ」の語（`run_in_background` を含む）が残り、「待ち方を本体の種類ごとに書く」を満たす。触る範囲: plugins/dev-workflow/references/ci-watch.md:36-41、plugins/dev-workflow/references/ci-watch.md:93、plugins/dev-workflow/references/ci-watch.md:120-125
- [x] 3.2 `codex.md` に `## op:` で始まらない節「CI の見張りの待ち方」を足す（`op:epic-watch` の書き方にそろえる: 実行 handle の保存、同じ handle で stdout の 1 行・stderr・終了コードまで同じターンで回収、途中経過を出さない、2 つ目の `wait` を起動しない、回収できないときは PR の URL・handle・理由を記録先に残して `CI 見張り終了:` を投稿せず工程中断）。確認: 1.2 が通り、`python3 plugins/dev-workflow/scripts/check-develop-operations.py` が通る。触る範囲: plugins/dev-workflow/references/develop-providers/codex.md:14-15（nested の子の通常ターンのあと、`## op:role-start` の前）（新しい節）

## 4. 既定・試験手順・記録

- [x] 4.1 `changes/1917.md` に節「指揮役（Codex 本体）の消費の記録」を足し、#1917 の記録先コメント https://github.com/oratta/claude-harness/issues/1917#issuecomment-7452577407 の同名の表（4 件の本体の thread・モデル・total_tokens・週の使用率・1 回の入力の最大・コンパクトの回数）と表の下の注記を写し、コメントの URL を添える。確認: `changes/1917.md` に見出し「指揮役（Codex 本体）の消費の記録」と `gpt-6.2-sol` が現れる。触る範囲: plugins/dev-workflow/changes/1917.md:79（末尾）
- [x] 4.2 README の「指揮役のモデル・推論の推奨設定は…実機で確認後に #1917 に記録する」を、指揮役の Codex の既定（`gpt-6.2-sol`、推論の強さは既定）と根拠（4.1 で足した `changes/1917.md` の節へのリンク。入力の最大が窓の 3 割未満・コンパクト 0 回）に置き換える。二つの実アカウントでの選択結果は未確認のまま残す旨を保つ。確認: README に `gpt-6.2-sol` と `changes/1917.md` の節へのリンクがあり、リンク先の見出しが実在し、「実機で確認後に #1917 に記録する」が無い。触る範囲: plugins/dev-workflow/README.md:129
- [x] 4.3 `docs/codex-develop.md` の試験の準備（一時 home の `config.toml` に信頼を登録する段落の近く）に、自動コンパクトを起こす試行のときだけ一時 home の `config.toml` に `model_auto_compact_token_limit` を入れる段落を足す。値は試行のときに直近の記録（4.1 の節）の 1 回の入力の最大を見て、それより小さく決める（今の記録では約 12 万未満）。コンパクトの回数とコンパクトのあと手順書を読み直して続けられたかを記録すること、通常の home の設定は変えないことを書く。確認: 該当段落があり、`model_auto_compact_token_limit` が現れる。文書を照合している既存の検査（`plugins/dev-workflow/tests/test_codex_worktree_docs.py` など）が通る。触る範囲: plugins/dev-workflow/docs/codex-develop.md:393-405
- [x] 4.4 `changes/1917.md` に 4 本目の分（原因 3 つと直した箇所、README の既定、試験手順の追記、自動コンパクトの試行と Codex 本体の CI 見張りの並びは本体がマージ後の実機で確かめること）を足す。確認: 節が増えている。触る範囲: plugins/dev-workflow/changes/1917.md（4.1 のあとの末尾）

## 5. 検証

- [x] 5.1 変えた文を照合している既存の検査を通す: `bats plugins/dev-workflow/tests/develop-skill.bats plugins/dev-workflow/tests/develop-operations.bats plugins/dev-workflow/tests/child-background-wait.bats plugins/dev-workflow/tests/epic-dispatch.bats plugins/dev-workflow/tests/develop-trivial-light-path.bats tests/develop-worker-ci-checks.bats tests/owner-question-style.bats`、`python3 -m pytest plugins/dev-workflow/tests/test_codex_worktree_docs.py`、`bats tests/injection-budget.bats`。確認: すべて終了コード 0。触る範囲: なし（実行のみ）
- [x] 5.2 `openspec validate codex-body-ci-watch --type change --strict` が通る。触る範囲: なし（実行のみ）

## Workflow follow-up

- 本体がマージ後に Codex 本体で単発を 1 件流し、記録先に `CI 見張り開始:` / `CI 見張り終了:` が出て工程の並びが Claude 本体とそろうこと、自動コンパクトの回数と読み直しを #1917 に貼る

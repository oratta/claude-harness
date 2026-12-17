## Why

オーナーは「マージした」と打ったあとや「全部止まってるように見えるけど、どうだい？」と聞いたときに、エピック全体の状態を 1 画面で受け取りたい。今は親が GitHub と各子の画面を毎回読み直しており、時間とトークンを使う（会話ログ 316 本で約 35 回。関係: #1826）。

## What Changes

- 新しいスクリプト `plugins/dev-workflow/scripts/epic-status.sh <エピック番号>` を足す。子ごとの PR・ゲート結果・待っている相手（主・親・子・CI）と、主が次にすること（無ければ「なし」）を 1 画面で出す。読むだけで、何も書かない
- `references/epic-loop.md` に、マージの知らせを受けたときと主に状況を聞かれたときにこのスクリプトを使う手順を足す。`references/epic-merge-wait.md` に、マージ待ちの子を処理したあとの状況の聞かれ方への案内を足す
- `tests/epic-status.bats` を足す
- 新しい待ちの仕組みや子の記録の項目は作らない。子の記録は `epic-state.sh` の読み取り関数、PR のゲート結果は PR のラベル、依存は `blocked_by` をそのまま読む。前提は `gh`・`jq` と、親のワークツリーの origin から読むエピックのリポジトリ（単一リポジトリのエピックだけ）。既存の状態表は置き換えず、出力はその材料にする。`epic-dispatch.sh` は変えない

## Capabilities

### New Capabilities
- `dev-workflow-epic-status`: エピックの状態と主が次にすることを 1 画面で出すスクリプトの振る舞い

### Modified Capabilities
なし

## Impact

- 追加: `plugins/dev-workflow/scripts/epic-status.sh`、`plugins/dev-workflow/tests/epic-status.bats`、`plugins/dev-workflow/changes/1942.md`
- 手順書の追記: `plugins/dev-workflow/skills/develop/references/epic-loop.md`、`epic-merge-wait.md`
- `SKILL.md` と `epic-dispatch.sh` は触らない

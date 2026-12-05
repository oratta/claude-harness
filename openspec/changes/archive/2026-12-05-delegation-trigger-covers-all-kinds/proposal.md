## Why

主が親のタブで子の判断を任せると言っても、親は「任せる」をもう 1 回打たせる問いを出している。外出・就寝の直前に言うことが多く、もう 1 ターンが要ると任せられないまま止まる。原因は次の 3 つ。

- `主の委任: 論点なしの止まり` にはきっかけの形（主の発言そのものを確認とする形）が無い（2026-12-04 のエピック #1944）。
- 範囲が読めない発言の受け方と、「なるべく」のような程度の語の扱いが決まっていない。
- 親のターンの途中に届いた主の発言は、会話ログに `type: "attachment"`・`attachment.type: "queued_command"` の行として残る。`owner-reply-check.sh` はこの形を主の発言として数えないので、`--locate` も `--delegated-trigger` も通らず、親はきっかけの形を諦めて問いの形で受け直した（2026-12-05 の genetta-inc/flatmate#2516）。

## What Changes

- `主の委任: 論点なしの止まり` にきっかけの形を足す（4 行目の `期間:` がきっかけの形の文、5 行目は定型の `根拠:`、6 行目が `きっかけ:` に主の発言の全文）。
- きっかけの形で受ける条件に、委任の種類の決め方を足す。論点なしの止まり全体（聖域の変更・破壊的な git 操作・マージ待ちを含む）を任せる旨が全文から読めるときは `論点なしの止まり`、それ以外（リスク許容だけが読める・どちらか読めない）は狭い側の `リスク許容` をきっかけの形で受ける。
- 「なるべく」「できるだけ」「基本的に」のような程度の語は、除外・期限・条件として数えない。
- `owner-reply-check.sh` が、親のターンの途中に届いた主の発言（`queued_command` の `attachment` 行）を主の発言として数える。既定の使い方・`--locate`・`--relayed`・`--delegated`・`--delegated-trigger` のすべてで同じ。
- 子（`epic-child-stop.md` の「親から届いた返事」）とゲート（`authenticity-delegated.md`）が、論点なしの止まりのきっかけの形を有効な委任として読む。
- bats で、2026-12-05 の発言と同じ形のログが `--locate` と `--delegated-trigger` で通ることと、論点なしの止まりのきっかけの形をゲートの手順が読むことを固定する。

## Capabilities

### Modified Capabilities

- `dev-workflow-owner-reply-check`: 主の発言として数える行に、ターン途中に届いた発言の形を足す。ターン途中の発言のログで委任の合否を固定する要件を足す。
- `dev-workflow-develop`: 親が委任を受ける要件（きっかけの形を論点なしの止まりにも持たせる）と、委任が有効かの条件（論点なしの止まりのきっかけの形）。
- `dev-workflow-pr-review-gate`: ゲートが委任の確認を確かめる要件に、論点なしの止まりのきっかけの形を足す。

## Impact

- `plugins/dev-workflow/skills/develop/references/epic-delegation.md`・`epic-stop.md`
- `plugins/dev-workflow/scripts/owner-reply-check.sh`
- `plugins/dev-workflow/skills/pr-review-gate/stages/authenticity-delegated.md`
- `plugins/dev-workflow/tests/owner-reply-check.bats`・`owner-reply-delegated-scenario.bats`
- `plugins/dev-workflow/skills/develop/references/epic-child-stop.md`（触るファイルの欄の外）
- `plugins/dev-workflow/changes/1955.md`
- 手順書の文言を固定している既存の bats（`develop-skill.bats`・`pr-review-gate-skill.bats` など）が落ちたら、落ちた文言だけ追従する。

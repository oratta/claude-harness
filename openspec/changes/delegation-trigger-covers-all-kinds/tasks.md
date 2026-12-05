## 1. 会話ログの照合（owner-reply-check.sh）

- [ ] 1.1 `owner_text` に、`type: "attachment"` の `queued_command` の行（`commandMode` が `prompt`・`attachment.origin.kind` が `human`・`prompt` が文字列・`isSidechain` と `isMeta` が true でない）を主の発言として数える分岐を足す。本文は `attachment.prompt`、本文の 6・7・9 の条件は既存と同じに当てる。uuid と timestamp は行の最上位の値（`pointed_owner_line` などは変えない）。ヘッダーコメントの「主の発言として数える行」の一覧にも書く 触る範囲: plugins/dev-workflow/scripts/owner-reply-check.sh:17-40、plugins/dev-workflow/scripts/owner-reply-check.sh:260-306
- [ ] 1.2 bats を足す。`--locate` と既定の使い方と `--delegated-trigger` が 2026-12-05 の発言と同じ形のログ（`queue-operation` の enqueue と remove・`attachment` の `queued_command`）で通ること、`commandMode` が `prompt` でない・`origin` が無い・`origin.kind` が `human` でない・`prompt` が文字列でない・`isSidechain` が true・`主の返事（親エピック #` で始まる行・`queue-operation` の行だけのログは数えないこと 触る範囲: plugins/dev-workflow/tests/owner-reply-check.bats（末尾に追加。直前の `owner-reply #1125` のテストの形に合わせる）
- [ ] 1.3 委任の合否のシナリオに、ターン途中のきっかけの発言が `--locate` で引け、`--delegated-trigger` を通り、間に別の主の発言があれば `not-adjacent` になる 3 件を足す 触る範囲: plugins/dev-workflow/tests/owner-reply-delegated-scenario.bats:15-87（setup とログ作りのヘルパー）、plugins/dev-workflow/tests/owner-reply-delegated-scenario.bats（末尾に追加）

## 2. 委任の受け方の手順書

- [ ] 2.1 `epic-delegation.md` に論点なしの止まりのきっかけの形の記録の定型（4 行目がきっかけの形の `期間:`、5 行目が `根拠:`、6 行目が `きっかけ:` に主の発言の全文）を足し、記録の形の説明・有効かの条件・確認の節（種類の決め方、程度の語は条件に数えないこと、範囲が読めないときは狭い側）を直す 触る範囲: plugins/dev-workflow/skills/develop/references/epic-delegation.md:5-43、plugins/dev-workflow/skills/develop/references/epic-delegation.md:47
- [ ] 2.2 `epic-stop.md` の「委任の受け方」を、きっかけの形が両方の種類にあり、論点なしの止まりも主に `任せる` と打たせないよう直す。「委任の確認の場所」の `きっかけ:` の値の読み方（5 行目か 6 行目）も合わせる。守備範囲の ②③ にも程度の語と論点なしの止まりのきっかけの形を足す 触る範囲: plugins/dev-workflow/skills/develop/references/epic-stop.md:25-28、plugins/dev-workflow/skills/develop/references/epic-stop.md:34
- [ ] 2.3 `authenticity-delegated.md` の手順 4 と本文を、論点なしの止まりのきっかけの形（`きっかけ:` は 6 行目）も有効な委任として読むよう直す。手順 2 の有効性の読み方は `epic-delegation.md` の正本を指すままにする 触る範囲: plugins/dev-workflow/skills/pr-review-gate/stages/authenticity-delegated.md:9-25、plugins/dev-workflow/skills/pr-review-gate/stages/authenticity-delegated.md:33-35
- [ ] 2.4 手順書の文言を固定している既存の bats を、直した文言に追従させ、論点なしの止まりのきっかけの形を `epic-delegation.md` と `authenticity-delegated.md` が読むことを確かめるテストを足す（`PRG_DELEG_VALID6` の文は `epic-delegation.md` の「委任が有効か」の文と一致させる）。触るファイルの欄に無い bats は、落ちた文言だけを最小で直し、PR 本文に書く 触る範囲: plugins/dev-workflow/tests/pr-review-gate-skill.bats:2183-2230、plugins/dev-workflow/tests/develop-skill.bats（`epic-delegation` を grep する箇所）

## 3. 記録と確かめ

- [ ] 3.1 変更の記録 `plugins/dev-workflow/changes/1955.md` を書く（版は上げない） 触る範囲: plugins/dev-workflow/changes/1955.md（新規）
- [ ] 3.2 `scripts/test.sh owner-reply-check`、`scripts/test.sh owner-reply-delegated-scenario`、`scripts/test.sh pr-review-gate-skill`、`scripts/test.sh develop-skill` と `tests/injection-budget.bats` が通ることを確かめる。`openspec validate delegation-trigger-covers-all-kinds --type change --strict` も通す 触る範囲: plugins/dev-workflow/tests/

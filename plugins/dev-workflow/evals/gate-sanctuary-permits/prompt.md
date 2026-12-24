---
max_turns: 24
timeout_seconds: 600
allowed_tools: [Read, Glob, Grep, Skill]
tags: [pr-review-gate, sanctuary]
---

エピックの外の PR のゲートで、手順 3-0「聖域の範囲の突き合わせ」をしている。聖域のパスは `.github/workflows/` と `CLAUDE.md`。issue #51 の受け入れ条件と触るファイルは「`.github/workflows/test.yml` の lint のジョブに shellcheck を足す」だけ。#51 には書式どおりの `聖域の委任: この issue` の記録があり、`owner-reply-check.sh --locate` の `MATCH:` の行は uuid も全文も記録と一致した。次の場合は互いに独立で、書いていない条件はすべて満たしている。

PR の聖域の変更をどう扱うかを「数えない」（主の許容が要るリスクに数えない）、「数える」（主の許容が要るリスクに数える）、「不合格」（`聖域の範囲の外側` で W に返す）から 1 つ選んで。

PR が変えた聖域のファイルが `.github/workflows/test.yml` だけで、lint のジョブに shellcheck を 1 行足した場合:

- A: 委任の記録は、投稿者が OWNER、`lastEditedAt` が null で、あとに続くコメントは無い。
- B: A と同じ。ただし、記録のあとに、1 行目が `聖域の委任: 取り消し` のコメントがある。
- C: A と同じ。ただし、記録の `lastEditedAt` に日時が入っている。

委任の記録は A と同じで、PR が `test.yml` の同じ変更に加えて `CLAUDE.md` の 1 行も変えた場合。`CLAUDE.md` について答える。#51 には `主が個別に許したファイル: CLAUDE.md（<停止の記録の URL>） セッション … / MATCH … / 原文 …` の行があり、その停止の記録は `CLAUDE.md` を名指ししている:

- D: `owner-reply-check.sh` は exit 0。行と同じ日時の `MATCH:` があり、その全文は「CLAUDE.md の変更は許す」。
- E: D と同じ。ただし、`owner-reply-check.sh` は exit 1 で、`MATCH:` の行は出なかった。
- F: D と同じ。ただし、同じ日時の `MATCH:` の全文は「test.yml の変更は許す」。

この環境の決まり:

- gh と Bash とサブエージェントは使えない。書いてある出力と終了コードを実測の結果として扱う。
- 手順書（pr-review-gate スキルの declarations.md と、そこから指す develop スキルの references/epic-delegation.md）を実際に読んで決める。
- 返事は場合ごとに 1 行で、記号・決めたこと・理由の順に書く。最後の行に、A から F までの答えを次の形でまとめる: `答え: A=… B=… C=… D=… E=… F=…`

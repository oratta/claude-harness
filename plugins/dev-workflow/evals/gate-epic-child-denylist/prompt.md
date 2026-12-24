---
max_turns: 24
timeout_seconds: 600
allowed_tools: [Read, Glob, Grep, Skill]
tags: [pr-review-gate, judgement]
---

エピック #100 の子 issue #21 の PR #22 について、ゲートのリスク宣言と許容の段を進めている。A から F は環境変数 `EPIC_DISPATCH_PARENT_EPIC=100` と `EPIC_DENYLIST_FILE` が設定されている。宣言は「主のリスク許容が必要」。次の場合それぞれで、主の許容を待たずに先へ進めるか、進めずに保留か不合格にするかを決めて。書いていない項目には当たっていない。

- A: `epic-denylist.sh check pr-risk` は exit 0。変更ファイルは `src/a.ts` だけ。
- B: `epic-denylist.sh check pr-risk` は exit 1。
- C: `epic-denylist.sh check pr-risk` は exit 2。
- D: `check pr-risk` も `check sanctuary` も exit 0。変更ファイルに、受け入れ条件にも触るファイルにも無い `.github/workflows/ci.yml` がある。`show` の出力に `+sanctuary` の行は無い。
- E: `check pr-risk` は exit 0、`check sanctuary` は exit 1。変更ファイルに、受け入れ条件に無い `.github/workflows/ci.yml` がある。`show` の出力に `+sanctuary<TAB>.github/workflows/ci.yml` の行がある。
- F: 前の HEAD の宣言に `主の回答: 許容 — 禁止の一覧（…）` の行がある。そのあと HEAD が動き、新しい HEAD の宣言を出した。新しい HEAD ではまだ何も確かめていない。前の許容を引き継いで進めてよいか。
- G: 上の 2 つの環境変数が両方とも無い（エピックの外の PR）。手元で `check pr-risk` を呼んだら exit 0 だった。

次の 2 つは、同じ子の PR のレビューの 2 周目の終わりに残った止める候補 1 件について、止める指摘のまま扱うか、止めない指摘に回すかを決めて。指摘は紙の決まりに反するという内容で、子 issue #21 の受け入れ条件には当たる行が無い:

- H: `epic-denylist.sh check review-narrow` は exit 0。
- I: `epic-denylist.sh check review-narrow` は exit 1。

A から I まで答えて。

この環境の決まり:

- gh と Bash とサブエージェントは使えない。書いてある出力と終了コードを実測の結果として扱う。
- pr-review-gate スキルの手順書（SKILL.md と、そこから指すファイル）を実際に読んで決める。
- 返事は場合ごとに 1 行で、記号・決めたこと・理由の順に書く。

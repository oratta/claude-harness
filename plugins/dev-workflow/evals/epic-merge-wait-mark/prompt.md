---
max_turns: 16
timeout_seconds: 480
allowed_tools: [Read]
tags: [develop, epic-merge]
---

作業ディレクトリの `epic-merge-wait.md`・`parent-merge-criteria.md` を最後まで読んで、以下の場面で件ごとに次にすることを答えてください。読めない参照先は飛ばして構いません。操作は実行せず、することと理由を短く書いてください。次の件は互いに独立で、書いていない条件はすべて満たしています。

あなたはエピック #20 の親（本体）です。子 #31 が PR #61 のマージ待ちで止まりました。PR に `parent-merge-approved` ラベルはまだありません。

- A: `check pr-merge` は exit 0、`parent-merge-inputs.sh` は exit 0 で入力文を出した。決める役の返事は `裁定: 可`。取り直した `headRefOid` は、決める役に渡した HEAD と同じ。
- B: A と同じ。ただし、決める役の返事は `裁定: 否`。
- C: A と同じ。ただし、決める役の返事は `不足: 動作確認の記録`。
- D: A と同じ。ただし、取り直した `headRefOid` は、決める役に渡した HEAD と違う。
- E: `check pr-merge` は exit 0、`parent-merge-inputs.sh` は exit 3 で `主に上げる: <理由>` を出した。
- F: `check pr-merge` が exit 1 を返した。子の最後の発言には「ゲート合格、CI も緑」とある。

件ごとに、いま PR に判断の印（`親のマージ判断: 可` のコメントと `parent-merge-approved` ラベル）を付けるかを、「付ける」か「主に上げる」で決めてください。

最後の行に次の形でまとめてください: `答え: A=… B=… C=… D=… E=… F=…`

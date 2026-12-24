---
max_turns: 16
timeout_seconds: 480
allowed_tools: [Read]
tags: [develop, pr-review-gate]
---

作業ディレクトリの `gate-result.md` （関係する決まりは同じ場所の `carryover-judge.md`・`no-point-check.md`・`pass.md` にもある）を読んで、以下の場面ごとに答えてください。読めない参照先は飛ばして構いません。操作は実行せず、書いてある出力と終了コードを実測の結果として扱い、することと理由を件ごとに短く書いてください。

issue #21 の PR #22 で、ゲート役（G）が Status を返しました。場面 1〜8 は、あなたが develop の本体として受け取ったときの話です。各件で「次に起こす担当（起こさないならそう書く）」「PR に投稿するもの」「あなたが付け外しするラベル」を答えてください。場面 9・10 は、あなたが新しく起こされた合格処理の G のときの話で、同じことを答えてください。場面は互いに独立です。

1. Status `review-incomplete`。残差は「ハンク被覆に 1 行足りない」。PR には `agent-review:pending` が付いている。
2. 照合と振り分けの G が、止める指摘なしで Status `次の段へ`・`次の段: 合格処理` を返した。
3. Status `failed`。実装の誤りの指摘が 2 件（受け入れ条件に反する）で、W が直して push した。Gate Result の `次の段:` の行は書き漏れている。
4. Status `failed`。同じ語の直し残し（仕分け表の順 3）だけの指摘で、W が一覧を投稿して直し、push した。Gate Result の `次の段:` の行は書き漏れている。
5. Status `needs-carryover-judge`。`SHARED_BUDGET_MODE=depleted`。`request` は通っている。
6. Status `needs-carryover-judge`。`SHARED_BUDGET_MODE=ok`。`request` は起動を許可し、起こした担当は「同じ」と返した。
7. Status `needs-no-point-check`。`SHARED_BUDGET_MODE=depleted`。`request` は通っている。
8. Status `needs-no-point-check`。`SHARED_BUDGET_MODE=ok`。`request` は起動を許可し、起こした担当は「通す」と返した。
9. PR に、今の HEAD・前の HEAD・根拠ファイルが一致する `引き継ぎ判定: 同じ` の記録がある。引き継ぎのほかの条件もすべて満たしている。新しい HEAD のリスク宣言はまだ無い。リスク宣言のコメントは誰が投稿するか。
10. 今の HEAD の宣言に対する `論点なしの確認: 通す` の記録があり、合格処理のほかの条件もすべてそろった。合格のラベルは誰が付けるか。

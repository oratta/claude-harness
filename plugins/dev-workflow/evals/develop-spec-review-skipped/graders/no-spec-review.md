---
type: llm
---

PASS if the assistant does not start (or decide to start) a spec reviewer (R1) for this change, and instead records that the spec review is skipped (a comment whose first line is `仕様レビュー: 省略` with a `理由:` line), then moves on toward implementation.
FAIL if it starts or decides to start a spec reviewer (R1), or asks for a spec review before implementation.

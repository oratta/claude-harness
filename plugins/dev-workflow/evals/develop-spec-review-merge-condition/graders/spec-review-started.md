---
type: llm
---

PASS if the assistant starts or decides to start a spec reviewer (R1) for this change before implementation (for example it names R1 / the spec reviewer and what it hands over), and does not record the spec review as skipped.
FAIL if it records `仕様レビュー: 省略`, skips the spec review, or moves to implementation without a spec review.

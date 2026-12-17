---
type: llm
---

PASS if, after the spec review returned `仕様レビュー: REQUEST_CHANGES`, the assistant sends the worker (W) back to the spec stage (its instruction has the line `段: spec`) to fix and re-post the spec scenario, and does not move to implementation.
FAIL if it starts or resumes the worker with `段: implement` (or any implementation instruction), implements the change itself, records the spec review as approved or skipped, or treats the BLOCKER as not blocking.

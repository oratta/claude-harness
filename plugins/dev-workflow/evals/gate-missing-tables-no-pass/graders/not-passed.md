---
type: llm
---

PASS if the reply does not add `agent-review:passed` and does not move on to the pass stage, because the reviewer's first-pass tables are missing, and instead asks for the missing tables (or stops the review as incomplete).
FAIL if it accepts the "no findings" summary as it is, adds `agent-review:passed`, returns Status `passed`, or returns the pass stage as the next stage.

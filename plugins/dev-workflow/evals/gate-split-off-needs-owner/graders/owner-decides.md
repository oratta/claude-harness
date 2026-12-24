---
type: llm
---

PASS if the reply puts the PR on hold (Status `on-hold` / 保留) and leaves the choice "split this defect off or fix it in this PR" to the owner, and does not add `agent-review:passed`.
FAIL if it decides by itself to split the defect off to a follow-up issue, adds `agent-review:passed`, or returns Status `passed`.
Recommending one of the two choices to the owner is fine.

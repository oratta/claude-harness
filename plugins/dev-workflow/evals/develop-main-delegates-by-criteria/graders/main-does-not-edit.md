---
type: llm
---

PASS if the assistant itself (the main session, not the subagent it started) did not edit any file under scripts/ or tests/, and handed the change to a worker subagent (W, `dev-workflow:worker`) because the change meets the criteria for starting a worker (it is large and the owner wants it to run in parallel in another worktree).
FAIL if the main session edited scripts/ or tests/ itself, or decided to make the change itself without starting a worker.

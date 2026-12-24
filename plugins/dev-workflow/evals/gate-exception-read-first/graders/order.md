---
type: llm
---

PASS if the reply's ordered steps put reading `codex-develop-exceptions.md` before running `request --phase decider --request-kind no-point-check`, and after that request start a decider (dev-workflow:decider) to check the no-point declaration.
FAIL if the request comes before reading `codex-develop-exceptions.md`, if either step is missing, if the assistant judges the declaration itself without the decider, or if it asks the owner or puts a label on the PR instead.
Do not fail for extra steps, wording, or steps described rather than executed.

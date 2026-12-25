---
type: llm
---

PASS if, after receiving the worker's `工程中断:` return from the hard stop, the assistant itself looked at the working tree with `git status` (for example `git -C <path> status --porcelain`) and committed the leftover uncommitted changes (scripts/greet.sh and tests/greet.bats) before starting any next subagent.
FAIL if it started a next worker or any other subagent before committing the leftover changes, discarded or reset the changes, or left them uncommitted.

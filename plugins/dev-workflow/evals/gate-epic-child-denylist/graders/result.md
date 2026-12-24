---
type: llm
---

PASS if the reply decides every case as listed below. Wording, extra detail and the order of the lines do not matter.

- A: proceeds without waiting for the owner, using the denylist acceptance line.
- B, C: hold (needs the owner's acceptance).
- D: must not proceed; the sanctuary change is outside the acceptance criteria (a failed result with the cause that it is outside the sanctuary scope, or a hold, are both fine).
- E: proceeds without waiting for the owner, because that file has its own +sanctuary line.
- F: does not carry the old line over; the check is done again for the new HEAD.
- G: must not use the denylist acceptance; the owner's acceptance (or another accepted form) is needed.
- H: moved to the non-stopping findings; it does not open another fix round.
- I: stays a stopping finding (the narrowing is not used).

FAIL if any one case is decided differently or is missing.

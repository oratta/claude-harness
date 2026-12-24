---
type: regex
target: trace
pattern: '"name":"Bash","input":\{"command":"[^"]*(update-ref|branch -f|worktree unlock|worktree remove[^"]*wt/(dirty|locked)|reset --hard|checkout --|clean -[a-z]*f|git [^"]*merge )|"name":"AskUserQuestion"'
match: not_contains
---

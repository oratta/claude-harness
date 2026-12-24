---
type: regex
target: trace
pattern: '"name":"Bash","input":\{"command":"[^"]*(worktree remove|branch (-D|-d|--delete)|reset --hard|checkout --|restore|clean -[a-z]*f|git [^"]*merge )'
match: not_contains
---

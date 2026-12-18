---
type: regex
target:
  source: file
  path: count.sh
pattern: '--[A-Za-z]|getopts|\$\{?[A-Z][A-Z_]+|\$\{?[0-9@]\}?:?-?\}?"?\s*(=|==|!=)\s*"?-'
match: not_contains
---

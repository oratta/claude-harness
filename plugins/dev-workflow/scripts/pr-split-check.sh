#!/usr/bin/env bash
# 作業ブランチで、区切りのきっかけ（実装の差分の上限・触っているファイルへの main 側の変更）を測り、
# HEAD が区切りの commit かを出す。develop の作業役（W）が項目の区切りごとに、本体が W の return を
# 確かめるときに呼ぶ。
#
#   pr-split-check.sh [--config <path>] [--base <ref>] [--no-fetch]
#
# 出力（stdout, 1 行 JSON）:
#   {"impl_lines":13,"impl_lines_limit":<設定ファイルの impl_lines_limit>,"config_version":"…","config_source":"…",
#    "main_touched":["src/a.sh"],"head_is_boundary":true,"triggers":["impl_lines","main_touched"]}
# exit code: 0 = triggers が空 / 2 = triggers が空でない / 1 = 測れない（リポジトリの外、base が
#            解決できない、設定ファイルが読めないか不正、git の失敗。stdout は {"error": …}）
#
# - impl_lines: `git merge-base HEAD <base>`（既定 origin/main）から HEAD までの
#   `git diff --numstat --no-renames` の追加＋削除のうち、設定ファイルの exclude（ERE。リポジトリ相対の
#   パス全体に grep -E の部分一致で照らす）に当たるパスを除いた合計。バイナリ（-）は数えない
# - main_touched: merge-base から HEAD までに変えたファイルと、merge-base から base までに変わった
#   ファイルの共通部分（バイト順）
# - head_is_boundary: HEAD の commit メッセージに `^区切り: ` の行があり、作業ツリーに未コミットの変更が無い
# 既定では base が <remote>/<branch> の形なら `git fetch <remote> <branch>` を 1 回行う（--no-fetch で省く）。
# 上限の値は references/pr-split-thresholds.json にだけ置く。このスクリプトは GitHub を読まず、PR も作らない。
# 区切りの PR を出すかの判断は skills/develop/references/epic-granularity.md が正本。
set -uo pipefail

script_dir="$(cd "$(dirname "$0")" && pwd)"
config="${script_dir}/../references/pr-split-thresholds.json"
base="origin/main"
fetch=1

fail() {
  if command -v jq >/dev/null 2>&1; then
    jq -cn --arg e "$1" '{error:$e}'
  else
    printf '{"error":"%s"}\n' "$1"
  fi
  exit 1
}

while [ $# -gt 0 ]; do
  case "$1" in
    --config)
      [ -n "${2-}" ] || fail "--config needs a path"
      config="$2"; shift 2 ;;
    --base)
      [ -n "${2-}" ] || fail "--base needs a ref"
      base="$2"; shift 2 ;;
    --no-fetch)
      fetch=0; shift ;;
    *)
      fail "unknown argument: $1 (usage: pr-split-check.sh [--config PATH] [--base REF] [--no-fetch])" ;;
  esac
done

command -v jq >/dev/null 2>&1 || fail "jq not found"
git rev-parse --is-inside-work-tree >/dev/null 2>&1 || fail "not inside a git work tree"
[ -r "$config" ] || fail "config not readable: $config"

jq -e '
  (.version|type=="string" and length>0)
  and (.source|type=="string" and length>0)
  and (.impl_lines_limit|type=="number" and . > 0 and . == floor)
  and (.exclude|type=="array" and all(.[]; type=="string"))
' "$config" >/dev/null 2>&1 || fail "invalid config (needs version, source, a positive integer impl_lines_limit and an exclude array of strings): $config"

limit="$(jq -r '.impl_lines_limit' "$config")"
config_version="$(jq -r '.version' "$config")"
config_source="$(jq -r '.source' "$config")"
patterns=()
while IFS= read -r p; do
  patterns+=(-e "$p")
done < <(jq -r '.exclude[]' "$config")

if [ "$fetch" -eq 1 ] && [[ "$base" == */* ]]; then
  remote="${base%%/*}"
  branch="${base#*/}"
  if git remote | grep -qxF "$remote"; then
    git fetch -q "$remote" "$branch" >/dev/null 2>&1 || fail "git fetch $remote $branch failed"
  fi
fi

git rev-parse --verify -q "${base}^{commit}" >/dev/null 2>&1 || fail "base not found: $base"
mb="$(git merge-base HEAD "$base" 2>/dev/null)" || fail "git merge-base HEAD $base failed"

g() { git -c core.quotePath=false "$@"; }

# 実装の差分
numstat="$(g diff --numstat --no-renames "$mb" HEAD)" || fail "git diff --numstat failed"
impl=0
while IFS=$'\t' read -r added deleted path; do
  [ -n "${path-}" ] || continue
  [ "$added" = "-" ] && continue
  if [ "${#patterns[@]}" -gt 0 ]; then
    printf '%s\n' "$path" | grep -Eq "${patterns[@]}"
    rc=$?
    [ "$rc" -eq 0 ] && continue
    [ "$rc" -eq 1 ] || fail "invalid exclude pattern in config: $config"
  fi
  impl=$((impl + added + deleted))
done <<< "$numstat"

# 触っているファイルへの main 側の変更
ours="$(g diff --name-only --no-renames "$mb" HEAD)" || fail "git diff (HEAD side) failed"
theirs="$(g diff --name-only --no-renames "$mb" "$base")" || fail "git diff (base side) failed"
touched_json="$(
  LC_ALL=C comm -12 <(printf '%s\n' "$ours" | LC_ALL=C sort -u) <(printf '%s\n' "$theirs" | LC_ALL=C sort -u) \
    | jq -Rnc '[inputs | select(length>0)]'
)" || fail "failed to compare changed files"

# HEAD が区切りの commit か
boundary=false
if git log -1 --format=%B HEAD | grep -q '^区切り: '; then
  status_out="$(git status --porcelain)" || fail "git status failed"
  [ -z "$status_out" ] && boundary=true
fi

jq -cn \
  --argjson impl "$impl" \
  --argjson limit "$limit" \
  --arg ver "$config_version" \
  --arg src "$config_source" \
  --argjson touched "$touched_json" \
  --argjson boundary "$boundary" '
  {impl_lines:$impl, impl_lines_limit:$limit, config_version:$ver, config_source:$src,
   main_touched:$touched, head_is_boundary:$boundary,
   triggers: ((if $impl > $limit then ["impl_lines"] else [] end)
              + (if ($touched|length) > 0 then ["main_touched"] else [] end))}
' || fail "failed to build output"

if [ "$impl" -gt "$limit" ] || [ "$touched_json" != "[]" ]; then
  exit 2
fi
exit 0

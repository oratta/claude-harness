#!/usr/bin/env bats
#
# pr-split-check.sh: 作業ブランチの merge-base から HEAD までの実装の差分（除外パターンに当たる
# パスを除く）と、触っているファイルへの main 側の変更と、HEAD が区切りの commit かを測り、
# 区切りのきっかけに当たったら exit 2 を返す（develop の作業役が項目の区切りで、本体が確かめに呼ぶ）。
#
# spec: openspec/specs/dev-workflow-pr-split

load ../../../tests/lib/git-isolate

setup() {
  git_isolate_config # scratch repo に実行者の署名の強制と hook を持ち込まない（#147）
  bats_require_minimum_version 1.5.0
  PLUGIN_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  SCRIPT="${PLUGIN_DIR}/scripts/pr-split-check.sh"
  CONFIG_DEFAULT="${PLUGIN_DIR}/references/pr-split-thresholds.json"
  T="$(cd "$BATS_TEST_TMPDIR" && pwd -P)"
  ORIGIN="${T}/origin.git"
  WT="${T}/wt"
  OTHER="${T}/other"
  CFG="${T}/cfg.json"
  export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t

  git init -q --bare -b main "$ORIGIN"
  git clone -q "$ORIGIN" "$WT" 2>/dev/null
  git -C "$WT" checkout -q -b main
  git -C "$WT" commit -q --allow-empty -m init
  git -C "$WT" push -q origin main
  git -C "$WT" checkout -q -b feat
  write_config 10
}

# $1 = impl_lines_limit（JSON の値として書く）
write_config() {
  cat > "$CFG" <<EOF
{"version":"t1","source":"https://example.invalid/c","impl_lines_limit":$1,"basis":"b","revisit":"r",
 "exclude":["(^|/)tests?/","\\\\.bats\$","^openspec/","^plugins/[^/]+/changes/"],"exclude_source":"s"}
EOF
}

# $1 = リポジトリ $2 = パス $3 = 足す行数
add_lines() {
  mkdir -p "$(dirname "$1/$2")"
  local i
  for i in $(seq 1 "$3"); do echo "line $i $RANDOM" >> "$1/$2"; done
}

commit_all() {
  git -C "$1" add -A
  git -C "$1" commit -q -m "$2"
}

@test "script: is executable" {
  [ -x "$SCRIPT" ]
}

@test "default config: has source, a positive limit and an exclude array" {
  run jq -e '.source and .version and .basis and .revisit and .exclude_source and (.impl_lines_limit|type=="number" and .>0) and (.exclude|type=="array")' "$CONFIG_DEFAULT"
  [ "$status" -eq 0 ]
}

@test "spec over-limit impl diff: tests are not counted, exit 2 once over the limit" {
  add_lines "$WT" src/a.sh 8
  add_lines "$WT" tests/a.bats 30
  commit_all "$WT" "a"
  cd "$WT"
  run --separate-stderr "$SCRIPT" --config "$CFG" --no-fetch
  [ "$status" -eq 0 ]
  [ "$(jq -r .impl_lines <<<"$output")" = 8 ]
  [ "$(jq -r .impl_lines_limit <<<"$output")" = 10 ]
  [ "$(jq -r .config_version <<<"$output")" = t1 ]
  [ "$(jq -r .config_source <<<"$output")" = "https://example.invalid/c" ]
  [ "$(jq -c .triggers <<<"$output")" = "[]" ]

  add_lines "$WT" src/b.sh 5
  commit_all "$WT" "b"
  run --separate-stderr "$SCRIPT" --config "$CFG" --no-fetch
  [ "$status" -eq 2 ]
  [ "$(jq -r .impl_lines <<<"$output")" = 13 ]
  [ "$(jq -c .triggers <<<"$output")" = '["impl_lines"]' ]
}

@test "spec openspec and change records are not counted: excluded paths give 0" {
  add_lines "$WT" openspec/changes/x/tasks.md 40
  add_lines "$WT" plugins/dev-workflow/changes/1958.md 40
  commit_all "$WT" "spec"
  cd "$WT"
  run --separate-stderr "$SCRIPT" --config "$CFG" --no-fetch
  [ "$status" -eq 0 ]
  [ "$(jq -r .impl_lines <<<"$output")" = 0 ]
}

@test "exclude: patterns match the whole repo-relative path by substring (ERE)" {
  # src/openspec/ は ^openspec/ に当たらないので数える
  add_lines "$WT" src/openspec/a.sh 4
  commit_all "$WT" "a"
  cd "$WT"
  run --separate-stderr "$SCRIPT" --config "$CFG" --no-fetch
  [ "$status" -eq 0 ]
  [ "$(jq -r .impl_lines <<<"$output")" = 4 ]
}

@test "spec main also changed a touched file: main_touched after the default fetch" {
  add_lines "$WT" src/a.sh 1
  commit_all "$WT" "feat a"
  git clone -q "$ORIGIN" "$OTHER" 2>/dev/null
  add_lines "$OTHER" src/a.sh 1
  add_lines "$OTHER" src/c.sh 1
  commit_all "$OTHER" "main a c"
  git -C "$OTHER" push -q origin main
  cd "$WT"
  # 既定では fetch してから測る
  run --separate-stderr "$SCRIPT" --config "$CFG"
  [ "$status" -eq 2 ]
  [ "$(jq -c .main_touched <<<"$output")" = '["src/a.sh"]' ]
  [ "$(jq -c .triggers <<<"$output")" = '["main_touched"]' ]
}

@test "main_touched: --no-fetch does not see the remote's new commits" {
  add_lines "$WT" src/a.sh 1
  commit_all "$WT" "feat a"
  git clone -q "$ORIGIN" "$OTHER" 2>/dev/null
  add_lines "$OTHER" src/a.sh 1
  commit_all "$OTHER" "main a"
  git -C "$OTHER" push -q origin main
  cd "$WT"
  run --separate-stderr "$SCRIPT" --config "$CFG" --no-fetch
  [ "$status" -eq 0 ]
  [ "$(jq -c .main_touched <<<"$output")" = '[]' ]
}

@test "main_touched: Japanese paths are not quoted or escaped" {
  add_lines "$WT" "src/日本語.sh" 1
  commit_all "$WT" "feat"
  git clone -q "$ORIGIN" "$OTHER" 2>/dev/null
  add_lines "$OTHER" "src/日本語.sh" 1
  commit_all "$OTHER" "main"
  git -C "$OTHER" push -q origin main
  cd "$WT"
  run --separate-stderr "$SCRIPT" --config "$CFG"
  [ "$status" -eq 2 ]
  [ "$(jq -r '.main_touched[0]' <<<"$output")" = "src/日本語.sh" ]
  [ "$(jq -r .impl_lines <<<"$output")" = 1 ]
}

@test "spec boundary commit: head_is_boundary is true only with a boundary line and a clean tree" {
  add_lines "$WT" src/a.sh 1
  git -C "$WT" add -A
  git -C "$WT" commit -q -m "feat: a" -m "区切り: 項目 2"
  cd "$WT"
  run --separate-stderr "$SCRIPT" --config "$CFG" --no-fetch
  [ "$status" -eq 0 ]
  [ "$(jq -r .head_is_boundary <<<"$output")" = true ]

  add_lines "$WT" src/a.sh 1
  run --separate-stderr "$SCRIPT" --config "$CFG" --no-fetch
  [ "$(jq -r .head_is_boundary <<<"$output")" = false ]
}

@test "head_is_boundary: false without a boundary line" {
  add_lines "$WT" src/a.sh 1
  commit_all "$WT" "feat: a"
  cd "$WT"
  run --separate-stderr "$SCRIPT" --config "$CFG" --no-fetch
  [ "$(jq -r .head_is_boundary <<<"$output")" = false ]
}

@test "spec cannot measure: a non-numeric limit gives {error} and exit 1" {
  write_config '"many"'
  cd "$WT"
  run --separate-stderr "$SCRIPT" --config "$CFG" --no-fetch
  [ "$status" -eq 1 ]
  jq -e '.error' <<<"$output"
}

@test "spec cannot measure: a base that does not exist gives {error} and exit 1" {
  cd "$WT"
  run --separate-stderr "$SCRIPT" --config "$CFG" --no-fetch --base origin/nope
  [ "$status" -eq 1 ]
  jq -e '.error' <<<"$output"
}

@test "spec cannot measure: outside a repository gives {error} and exit 1" {
  mkdir -p "${T}/plain"
  cd "${T}/plain"
  run --separate-stderr "$SCRIPT" --config "$CFG" --no-fetch
  [ "$status" -eq 1 ]
  jq -e '.error' <<<"$output"
}

@test "spec config without source or limit is not used: exit 1" {
  jq 'del(.source)' "$CFG" > "${T}/nosrc.json"
  jq 'del(.impl_lines_limit)' "$CFG" > "${T}/nolim.json"
  cd "$WT"
  run --separate-stderr "$SCRIPT" --config "${T}/nosrc.json" --no-fetch
  [ "$status" -eq 1 ]
  jq -e '.error' <<<"$output"
  run --separate-stderr "$SCRIPT" --config "${T}/nolim.json" --no-fetch
  [ "$status" -eq 1 ]
  jq -e '.error' <<<"$output"
}

@test "scope: the script does not call gh" {
  run grep -nE '(^|[^a-z_])gh ' "$SCRIPT"
  [ "$status" -ne 0 ]
}

# 4.7: 上限の数値は設定ファイルにだけ置き、手順の本文には書かない
@test "docs: the impl lines limit appears only in the config, docs point to it" {
  plugin="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  limit="$(jq -r '.impl_lines_limit' "$plugin/references/pr-split-thresholds.json")"
  [ -n "$limit" ] && [ "$limit" != null ]
  files=("$plugin/skills/develop/SKILL.md" "$plugin/templates/escalation-tripwires.md")
  while IFS= read -r f; do files+=("$f"); done < <(find "$plugin/skills/develop/references" -name '*.md')
  # 区切りのきっかけの文脈（区切り・pr-split・実装の差分・きっかけ・impl_lines を含む行）にその数値が無い。
  # grep -n の行番号に当たらないよう、行番号と本文を分けて本文だけから数値を探す
  hits="$(grep -HnE '区切り|pr-split|実装の差分|きっかけ|impl_lines' "${files[@]}" \
    | awk -v lim="$limit" '{ n = index($0, ":"); m = index(substr($0, n + 1), ":"); body = substr($0, n + m + 1)
        if (body ~ ("(^|[^0-9,])" lim "([^0-9,]|$)")) print }' || true)"
  [ -z "$hits" ] || { echo "limit in docs: $hits"; return 1; }
  grep -qF 'pr-split-thresholds.json' "$plugin/skills/develop/references/epic-granularity.md"
}

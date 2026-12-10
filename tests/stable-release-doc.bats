#!/usr/bin/env bats
# issue #2074: 安定版（stable ブランチとタグ）の導入先と手順書を固定する。
# 守備範囲: README の導入コマンドが #stable を指すこと、docs/stable-release.md に
# 4 条件・タグ名の形・進める人・戻し方・同時公開の語が残ること、集計 CLI の --help に
# 手順書が使う 4 つの引数名があること。文面の意味や数字の妥当性は PR のゲートと主のレビューが見る。

setup() {
  REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  DOC="$REPO_ROOT/docs/stable-release.md"
  README="$REPO_ROOT/README.md"
  SUMMARY="$REPO_ROOT/plugins/dev-workflow/scripts/develop-record-summary.py"
}

@test "README quickstart marketplace add line ends with #stable" {
  run awk '
    /^## クイックスタート[[:blank:]]*$/ { quickstart = 1; next }
    quickstart && /^##+([[:blank:]]|$)/ { exit }
    quickstart && /^\/plugin marketplace add oratta\/claude-harness([#[:blank:]]|$)/ { print }
  ' "$README"
  [ "$status" -eq 0 ]
  [ "$output" = '/plugin marketplace add oratta/claude-harness#stable' ]
}

@test "README tells users to turn on auto update for the marketplace" {
  run grep -F 'Marketplaces タブ' "$README"
  [ "$status" -eq 0 ]
}

@test "stable-release doc exists" {
  [ -f "$DOC" ]
}

@test "stable-release doc keeps the words the release procedure depends on" {
  for w in 'stable' 'stable-YYYYMMDD' 'git push --atomic' 'fast-forward' '主' 'force' \
           '条件 1' '条件 2' '条件 3' '条件 4' '1.10' '有効件数' '比較なし' '中央値' '合計 ÷ 有効件数' \
           '--harness-from' '--harness-to' '--since' '--repo' '--harness-git' 'ls-remote' \
           'bug' '半開区間'; do
    run grep -F -- "$w" "$DOC"
    [ "$status" -eq 0 ] || { echo "missing: $w"; return 1; }
  done
}

@test "stable-release doc says stable condition is separate from improvement" {
  run grep -F '指標が下がり続けることの確認ではない' "$DOC"
  [ "$status" -eq 0 ]
}

@test "summary CLI --help lists the four arguments the doc uses" {
  run python3 "$SUMMARY" --help
  [ "$status" -eq 0 ]
  for a in --harness-from --harness-to --repo --harness-git; do
    [[ "$output" == *"$a"* ]] || { echo "missing: $a"; return 1; }
  done
}

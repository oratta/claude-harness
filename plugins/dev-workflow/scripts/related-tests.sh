#!/bin/sh
# related-tests.sh — 変えたファイルの一覧から、関係する bats のテストファイルを選ぶ（issue #1978）
#
#   related-tests.sh <変えたファイルのリポジトリ相対パス>...
#   related-tests.sh --common-paths     全件に倒す共通の補助のパターンを 1 行 1 つ出す
#
# 出力: 1 行 1 パス。出力をそのまま `scripts/test.sh` に渡す（フィルタはパスの部分一致）。
#   - 何も出さず exit 0: 走らせるテストが無い（一覧が空、または変更記録だけ）。
#     この場合 `scripts/test.sh` を呼ばない（引数ゼロの test.sh は全件を回す）。
#   - 全件（追跡下の全 bats。_longruns/ は除く）: 取りこぼさない側に倒した。理由は stderr に 1 行出す。
# 終了コード: 0。リポジトリの外で呼んだときだけ 1。
#
# 判定の順（変えたファイルごとに 1〜4、5 は一覧全体）:
#   1. 変更記録（plugins/*/changes/*.md）は飛ばす
#   2. 実在する .bats は、名前の検索を待たず選ぶ集合に入れる（削除した .bats は 3・4 に回す）
#   3. COMMON_PATHS に当たるものがあれば全件に倒す（名前で引けても全件）
#   4. 残りは、他の bats の本文にファイル名が出るかを検索して選ぶ。1 つも出なければ全件に倒す
#      同じ名前の別の追跡ファイルがあるとき（README.md・SKILL.md など）は、ファイル名ではなく次で当てる（#1840）
#        - リポジトリ相対パス（直下のファイルは、別のディレクトリの同名を除いた形）
#        - 直下でないファイルは、ワイルドカードを含むパス（plugins/*/hooks/hooks.json）でも当てる
#        - plugins/<名前>/ の下のファイルは、そのプラグインの中の bats に限り、プラグイン内の相対パスでも当てる
#   5. 全件に倒れていなければ、選ぶ集合を出す
#
# 守備範囲:
#   - 入力の出どころ: 作業役が `git diff --name-only` 等で作る、変えたファイルのリポジトリ相対パスの一覧
#   - 拾いたい誤り: 変えたファイルを名前で参照するテストの失敗を、ゲートより後まで持ち越すこと
#   - 通ってよい入力: 補助を経由して間接に読むテスト、bats の外の python のテスト、ファイル名の
#     部分一致で余分に選ばれるテスト。削除・改名したファイルは名前が引けず全件に倒れる（安全側）。
#     同名があるファイルを、ディレクトリを入れた変数経由（$SKILL_DIR/SKILL.md）で読むテストは拾わないことがある
#   - 穴が見つかるたびに塞ぎ切ることを完了条件にしない。拾えなかったものは CI と合格後の CI の見張りが拾う
set -u

# 全件に倒す共通の補助と CI の設定（シェルの case パターン。実在するものだけ。1 か所の定義）
COMMON_PATHS='.github/*
scripts/test.sh
scripts/lint.sh
tests/lib/*
plugins/*/tests/lib/*
plugins/*/tests/helper.bash
plugins/*/tests/fixtures/*.bash'

if [ "${1:-}" = "--common-paths" ]; then
  echo "$COMMON_PATHS"
  exit 0
fi

ROOT=$(git rev-parse --show-toplevel 2>/dev/null) || { echo "git のリポジトリの中で実行してください" >&2; exit 1; }
cd "$ROOT" || exit 1

# 追跡下でも作業ツリーから消したものは除く
ALL=$(git ls-files -- '*.bats' ':(exclude)_longruns/' | while IFS= read -r t; do
  [ -f "$t" ] && echo "$t"
done)

print_all() {
  echo "全件: $1" >&2
  echo "$ALL"
  exit 0
}

# パターンをファイルシステムで展開させない（set -f）。展開させると `.github/*` が
# 実在のディレクトリ名に化け、`.github/workflows/ci.yml` が当たらなくなる（PR #1995 の F1）
is_common() {
  _oldifs=$IFS
  IFS='
'
  set -f
  for _pat in $COMMON_PATHS; do
    # shellcheck disable=SC2254
    case "$1" in
      $_pat) set +f; IFS=$_oldifs; return 0 ;;
    esac
  done
  set +f
  IFS=$_oldifs
  return 1
}

TRACKED=$(git ls-files)

# $1 と同じ名前の、別の追跡ファイルがあるか
has_namesake() {
  echo "$TRACKED" | F="$1" B="${1##*/}" awk -F/ '
    $NF == ENVIRON["B"] && $0 != ENVIRON["F"] { found = 1 }
    END { exit !found }'
}

ere_quote() {
  printf '%s\n' "$1" | sed 's/[][\\.^$*+?(){}|]/\\&/g'
}

# 同名があるファイル $1 を、bats $2 がパスで参照しているか
refers_by_path() {
  case "$1" in
    */*)
      grep -qF -- "$1" "$2" && return 0
      # plugins/*/hooks/hooks.json のように、ワイルドカードで同名のファイルを巡る参照も数える
      grep -qE -- "\\*[A-Za-z0-9_./*-]*/$(ere_quote "${1##*/}")" "$2" && return 0 ;;
    *)
      # 直下のファイル: 前に別のディレクトリが付く言及は数えない。リポジトリの根の変数は数える
      grep -qE -- "(^|[^A-Za-z0-9_./-]|\\\$\\{?(REPO_ROOT|ROOT)\\}?/)$(ere_quote "$1")" "$2" && return 0 ;;
  esac
  case "$1" in
    plugins/*/*) ;;
    *) return 1 ;;
  esac
  _rel=${1#plugins/*/}
  _plugin=${1%"/$_rel"}
  case "$2" in
    "$_plugin"/*) ;;
    *) return 1 ;;
  esac
  case "$_rel" in
    */*) grep -qF -- "$_rel" "$2" ;;
    *) grep -qE -- "\\\$\\{?(PLUGIN_DIR|PLUGIN_ROOT|PLUGIN)\\}?/$(ere_quote "$_rel")" "$2" ;;
  esac
}

SELECTED=""
for f in "$@"; do
  [ -n "$f" ] || continue
  case "$f" in
    plugins/*/changes/*.md) continue ;;
    *.bats)
      # 削除した .bats は選ばない（無いパスを test.sh に渡すと非 0 になる）。名前の検索に回す
      if [ -f "$f" ]; then SELECTED="$SELECTED
$f"; continue; fi ;;
  esac
  is_common "$f" && print_all "共通の補助か CI の設定を変えた: $f"
  base=${f##*/}
  if has_namesake "$f"; then dup=1; else dup=; fi
  hits=$(echo "$ALL" | while IFS= read -r t; do
    [ -f "$t" ] || continue
    if [ -n "$dup" ]; then
      refers_by_path "$f" "$t" && echo "$t"
    else
      grep -qF -- "$base" "$t" && echo "$t"
    fi
  done)
  [ -n "$hits" ] || print_all "どのテストにも${dup:+パスでは}名前が出ない: $f"
  SELECTED="$SELECTED
$hits"
done

echo "$SELECTED" | sed '/^$/d' | sort -u
exit 0

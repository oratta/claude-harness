#!/usr/bin/env bats
#
# CI の bats を複数のジョブに分けて走らせる構成（issue #990）。
#
#   1. scripts/test.sh の分割指定（TEST_SHARD=k/N）
#   2. .github/workflows/ci.yml の matrix と、結果をまとめる `bats suites` ジョブの構造
#   3. scripts/test-auto-merge-workflow.sh の「ci.yml の全ジョブは必須チェックか、
#      必須チェックのジョブが needs で待つジョブ」の検査
#
# scripts/test.sh を回すケースの多くは、何もせず exit 0 する `bats` の代役を PATH の先頭に
# 置く。test.sh は実行前に対象スイートを表示するので、それと代役が受け取った引数を見れば
# 「どのスイートが選ばれたか」を、内側で本物の bats を走らせずに確かめられる。
#
# このスイート自身が CI では TEST_SHARD 付きで実行されるので、内側の test.sh には
# TEST_SHARD / TEST_EXCLUDE を必ず明示して渡す（外側の値を引き継がせない）。
#
# 守備範囲（仕様: specs/ci-bats-shards.md）:
#   ci.yml を読む検査は、`shard: [1, 2, 3, 4]` の 1 行リスト・
#   `TEST_SHARD: ${{ matrix.shard }}/4` の数字の分母と、集約ジョブの `if: always()` を読む。
#   必須チェックの検査はジョブの識別・依存関係・結果判定を現行のインデントと裸のキーで読み、
#   対象キーの重複や読めない構造を行番号つきで拒否する。ステップの先頭と後続のキーは同じ階層。
#   式とシェルの意味は解釈せず、判定本体の空白行の扱いは #2381 で追う。
#   分けたジョブの固定（issue #1659）は `runs-on: ubuntu-<数字>.<数字>`・`bats=<版>`・
#   ステップ名 `install bats (<版>)` の形を読み、版がそろっていることだけを見る
#   （その版がランナーの apt に実在するかは CI の install bats の手順が確かめる）。

setup() {
  ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  CI_YML="$ROOT/.github/workflows/ci.yml"
  REPO="${BATS_TEST_TMPDIR}/repo"
  ERR="${BATS_TEST_TMPDIR}/stderr.txt"

  # 何もせず exit 0 する bats の代役。受け取った引数を 1 行 1 個で残す。
  STUB_BIN="${BATS_TEST_TMPDIR}/stub-bin"
  STUB_ARGS="${BATS_TEST_TMPDIR}/stub-args.txt"
  export STUB_ARGS
  mkdir -p "$STUB_BIN"
  printf '%s\n' '#!/bin/sh' 'printf "%s\n" "$@" >"$STUB_ARGS"' 'exit 0' >"$STUB_BIN/bats"
  chmod +x "$STUB_BIN/bats"
}

# ── 使い捨てリポジトリ ────────────────────────────────────────

# t/s1.bats 〜 t/s<n>.bats を追跡下に持つ使い捨てリポジトリを作る
make_repo() { # <n>
  local i
  mkdir -p "$REPO/scripts" "$REPO/t"
  cp "$ROOT/scripts/test.sh" "$REPO/scripts/test.sh"
  i=1
  while [ "$i" -le "$1" ]; do
    # 行頭に @test を書かない（bats 1.10 の前処理が外側のテストとして数える）
    printf '%s "s%s passes" {\n  true\n}\n' '@test' "$i" >"$REPO/t/s$i.bats"
    i=$((i + 1))
  done
  ( cd "$REPO" && git init -q && git config user.email t@example.com \
      && git config user.name t && git add -A )
}

# bats の代役を使って test.sh を回す。標準エラーは $ERR に分ける。
#   <root> <TEST_SHARD の値（空なら未設定）> <TEST_EXCLUDE の値（空なら未設定）> [フィルタ...]
shard_run() {
  local root=$1 shard=$2 exclude=$3
  shift 3
  rm -f "$STUB_ARGS"
  if [ -n "$shard" ]; then
    env -u TEST_SHARD -u TEST_EXCLUDE PATH="$STUB_BIN:$PATH" \
      TEST_SHARD="$shard" ${exclude:+TEST_EXCLUDE="$exclude"} \
      sh "$root/scripts/test.sh" "$@" 2>"$ERR"
  else
    env -u TEST_SHARD -u TEST_EXCLUDE PATH="$STUB_BIN:$PATH" \
      ${exclude:+TEST_EXCLUDE="$exclude"} \
      sh "$root/scripts/test.sh" "$@" 2>"$ERR"
  fi
}

# test.sh の出力（stdin）から対象スイートの一覧を取り出す。
# 一覧は `▶ bats suites:` の次の行から、`  (` で始まる最初の行の手前まで。
listed_suites() {
  awk '
    /^▶ bats suites:$/ { on = 1; next }
    on && /^  \(/ { exit }
    on { sub(/^  /, ""); print }
  '
}

# ── ci.yml を読む検査（写しにも当てられるよう関数にしてある）────

# jobs: の直下（インデント 2）のジョブ ID を列挙する
job_ids() { # <ci.yml>
  awk '
    /^jobs:[ \t]*$/ { j = 1; next }
    j && /^[^ \t#]/ { j = 0 }
    j && /^  [A-Za-z_][A-Za-z0-9_-]*:[ \t]*$/ {
      id = $0; sub(/^  /, "", id); sub(/:[ \t]*$/, "", id); print id
    }
  ' "$1"
}

# 指定したジョブ ID のブロック（ID の行を除く）を出す
job_block() { # <ci.yml> <job id>
  awk -v want="$2" '
    /^jobs:[ \t]*$/ { j = 1; next }
    j && /^[^ \t#]/ { j = 0 }
    j && /^  [A-Za-z_][A-Za-z0-9_-]*:[ \t]*$/ {
      id = $0; sub(/^  /, "", id); sub(/:[ \t]*$/, "", id); on = (id == want); next
    }
    j && on { print }
  ' "$1"
}

# name: が一致するジョブ ID を列挙する
job_ids_named() { # <ci.yml> <name>
  local id
  for id in $(job_ids "$1"); do
    if job_block "$1" "$id" | grep -qxF "    name: $2"; then echo "$id"; fi
  done
}

# matrix で分けたジョブ（ブロックに `shard: ` の行を持つジョブ）の ID
shard_job_ids() { # <ci.yml>
  local id
  for id in $(job_ids "$1"); do
    if job_block "$1" "$id" | grep -qE '^ +shard:'; then echo "$id"; fi
  done
}

# ジョブブロックから、指定したステップ直下とその run の行を出す。
step_block() { # <step name>, stdin: job block
  awk -v name="$1" '
    /^      - / { on = ($0 == "      - name: " name); next }
    on && !/^[[:space:]]*#/ { print }
  '
}

check_main_baseline() {
  local id step
  id=$(shard_job_ids "$1")
  step=$(job_block "$1" "$id" | step_block 'fetch main for statusline comparisons')
  if [ "$step" != '        run: |
          git fetch --depth=1 origin +refs/heads/main:refs/remotes/origin/main
          git show origin/main:plugins/statusline/scripts/statusline.sh >/dev/null' ]; then
    echo "ジョブ $id は専用ステップで origin/main を浅く取得し、比較元を読む" >&2
    return 1
  fi
}

# 組の番号がちょうど 1〜N で、TEST_SHARD の分母が N に等しいことを確かめ、N を出す。
# 読めない形（複数行の matrix・式を経由した分母など）は失敗にする。
check_shard_matrix() { # <ci.yml>
  local id line nums n denom_line denom expect
  id=$(shard_job_ids "$1")
  if [ -z "$id" ] || [[ "$id" == *$'\n'* ]]; then
    echo "ci.yml の shard ジョブがちょうど 1 つではない" >&2
    return 1
  fi
  line=$(job_block "$1" "$id" | awk '
    /^[[:space:]]*($|#)/ { next }
    /^    [^ ]/ {
      in_strategy = /^    strategy:[ \t]*$/
      strategies += in_strategy
      in_matrix = 0
    }
    in_strategy && /^      [^ ]/ {
      in_matrix = /^      matrix:[ \t]*$/
      matrices += in_matrix
      next
    }
    in_matrix {
      if ($0 !~ /^        shard: \[[1-9][0-9]*(, *[1-9][0-9]*)*\]$/) invalid = 1
      shard = $0
      rows++
    }
    END {
      if (invalid || strategies != 1 || matrices != 1 || rows != 1) exit 1
      print shard
    }
  ') || {
    echo "ci.yml のジョブ $id の strategy.matrix を読めない（shard: [1, 2, 3, 4] の 1 行の形で書く）" >&2
    return 1
  }
  nums=$(printf '%s\n' "$line" | sed 's/^.*\[//; s/\]$//' | tr ',' '\n' | tr -d ' ')
  n=$(printf '%s\n' "$nums" | wc -l | tr -d ' ')
  expect=$(i=1; while [ "$i" -le "$n" ]; do echo "$i"; i=$((i + 1)); done)
  if [ "$(printf '%s\n' "$nums" | sort -n)" != "$expect" ]; then
    echo "ci.yml の matrix の組の番号がちょうど 1〜$n ではない: $line" >&2
    return 1
  fi
  if [ "$(grep -cE '^ +TEST_SHARD:' "$1")" -ne 1 ]; then
    echo "ci.yml の TEST_SHARD: の行がちょうど 1 つではない" >&2
    return 1
  fi
  denom_line=$(grep -E '^ +TEST_SHARD: \$\{\{ matrix\.shard \}\}/[1-9][0-9]*$' "$1") || {
    echo "ci.yml の TEST_SHARD: を読めない（TEST_SHARD: \${{ matrix.shard }}/4 の形で書く）" >&2
    return 1
  }
  denom=${denom_line##*/}
  if [ "$denom" != "$n" ]; then
    echo "ci.yml の TEST_SHARD の分母（${denom}）が matrix の組の数（${n}）と違う" >&2
    return 1
  fi
  echo "$n"
}

# 結果をまとめるジョブ（name: bats suites）の構造を確かめる
check_result_job() { # <ci.yml>
  local ids id block needs shard_id
  ids=$(job_ids_named "$1" "bats suites")
  if [ "$(printf '%s\n' "$ids" | grep -c .)" -ne 1 ]; then
    echo "name: bats suites のジョブがちょうど 1 つではない: [$ids]" >&2
    return 1
  fi
  id=$ids
  block=$(job_block "$1" "$id")
  needs=$(printf '%s\n' "$block" \
    | sed -n -E 's/^    needs: (\[[^]]+\]|[A-Za-z_][A-Za-z0-9_-]*)$/\1/p' \
    | tr -d '[] ' | tr ',' '\n')
  if [ -z "$needs" ]; then
    echo "ジョブ $id の needs: を読めない（1 行の形で書く）" >&2
    return 1
  fi
  shard_id=$(shard_job_ids "$1")
  if [ -z "$shard_id" ]; then
    echo "matrix で分けたジョブが見つからない" >&2
    return 1
  fi
  for s in $shard_id; do
    printf '%s\n' "$needs" | grep -qxF "$s" || {
      echo "ジョブ $id の needs: に分けたジョブ $s が無い" >&2
      return 1
    }
  done
  # インデント 4 の行そのもの。コメント行（# で始まる）は一致しない。
  printf '%s\n' "$block" | grep -qxF '    if: always()' || {
    echo "ジョブ $id に if: always() が無い" >&2
    return 1
  }
  block=$(printf '%s\n' "$block" | grep -vE '^[[:space:]]*#')
  printf '%s\n' "$block" | grep -qxF "          NEEDS_RESULTS: \${{ join(needs.*.result, ' ') }}" || {
    echo "ジョブ $id の判定が needs.*.result を参照していない" >&2
    return 1
  }
  # ジョブ ID は英字か _ で始まるので、`needs.*.result` の `*` はこの形に一致しない。
  if printf '%s\n' "$block" | grep -qE 'needs\.[A-Za-z_][A-Za-z0-9_-]*\.result'; then
    echo "ジョブ $id の判定がジョブ ID を列挙している（needs.<ジョブ ID>.result の形）" >&2
    return 1
  fi
  return 0
}

# 分けたジョブが、ランナーの版と bats の版をそろえて固定していることを確かめる（issue #1659）。
# runs-on: は ubuntu-<数字>.<数字> の 1 行、bats は apt-get install に bats=<版> で入れ、
# ステップ名 install bats (<版>) の版が bats=<版> と等しいこと。読めない形は失敗にする。
# その版がそのランナーの apt に実在するかは見ない（CI の install bats の手順が確かめる）。
check_bats_pin() { # <ci.yml>
  local id block runs installs pinned named
  id=$(shard_job_ids "$1")
  if [ "$(printf '%s\n' "$id" | grep -c .)" -ne 1 ]; then
    echo "matrix で分けたジョブがちょうど 1 つではない: [$id]" >&2
    return 1
  fi
  block=$(job_block "$1" "$id")
  runs=$(printf '%s\n' "$block" | grep -E '^    runs-on:')
  if [ "$(printf '%s\n' "$runs" | grep -c .)" -ne 1 ]; then
    echo "ジョブ $id の runs-on: の行がちょうど 1 つではない" >&2
    return 1
  fi
  printf '%s\n' "$runs" | grep -qxE '    runs-on: ubuntu-[0-9]+\.[0-9]+' || {
    echo "ジョブ $id の runs-on: がランナーの版を固定していない（runs-on: ubuntu-24.04 の形で書く）: $runs" >&2
    return 1
  }
  # コメント以外の行で、apt-get install で bats を入れている行
  installs=$(printf '%s\n' "$block" | grep -vE '^[[:space:]]*#' \
    | grep -E 'apt-get install' | grep -E '(^|[ \t])bats(=|[ \t]|$)')
  if [ "$(printf '%s\n' "$installs" | grep -c .)" -ne 1 ]; then
    echo "ジョブ $id で bats を apt-get install する行がちょうど 1 つではない" >&2
    return 1
  fi
  pinned=$(printf '%s\n' "$installs" | sed -n -E 's/^.*[ \t]bats=([0-9][0-9A-Za-z.+~-]*)([ \t].*)?$/\1/p')
  if [ -z "$pinned" ]; then
    echo "ジョブ $id の bats の版が固定されていない（bats=<版> の形で書く）: $installs" >&2
    return 1
  fi
  named=$(printf '%s\n' "$block" | sed -n -E 's/^      - name: install bats \(([^)]+)\)$/\1/p')
  if [ "$(printf '%s\n' "$named" | grep -c .)" -ne 1 ]; then
    echo "ジョブ $id に install bats (<版>) のステップ名がちょうど 1 つではない" >&2
    return 1
  fi
  if [ "$named" != "$pinned" ]; then
    echo "ジョブ $id のステップ名の版（${named}）が bats=${pinned} と違う" >&2
    return 1
  fi
  printf '%s\n' "$block" | step_block "install bats ($named)" | grep -qxF '        timeout-minutes: 3' || {
    echo "ジョブ $id の install bats ステップに timeout-minutes: 3 が無い" >&2
    return 1
  }
  return 0
}

# ── 不変条件の検査（scripts/test-auto-merge-workflow.sh）を当てる写し ──

# このリポジトリのワークフロー・docs・検査スクリプトを写した木を作る
make_tree() {
  TREE="${BATS_TEST_TMPDIR}/tree"
  mkdir -p "$TREE/.github/workflows" "$TREE/docs" "$TREE/scripts"
  cp "$ROOT/.github/workflows/auto-merge.yml" "$ROOT/.github/workflows/revert-pr.yml" \
    "$ROOT/.github/workflows/ci.yml" "$TREE/.github/workflows/"
  cp "$ROOT/docs/auto-merge.md" "$TREE/docs/"
  cp "$ROOT/scripts/test-auto-merge-workflow.sh" "$TREE/scripts/"
  # hooks.json が呼ぶスクリプトと SACRED の突き合わせ（#1163）は hooks.json が無いと失敗にするので写す
  local hj p
  for hj in "$ROOT"/plugins/*/hooks/hooks.json; do
    p=$(basename "$(dirname "$(dirname "$hj")")")
    mkdir -p "$TREE/plugins/$p/hooks"
    cp "$hj" "$TREE/plugins/$p/hooks/"
  done
  TREE_CI="$TREE/.github/workflows/ci.yml"
}

run_invariants() {
  # 写しごとに検査 (2) を通す。自動マージの振る舞いは CI の単独実行で全場面を確かめる。
  run env AUTOMERGE_TEST_ONLY='dry_run でない実行' AUTOMERGE_TEST_ROOT="$TREE" \
    sh "$TREE/scripts/test-auto-merge-workflow.sh"
}

# 必須チェックでも、必須チェックの needs でもないジョブを写しの ci.yml の末尾に足す
append_job() { # <job id> <name>
  printf '\n  %s:\n    name: %s\n    runs-on: ubuntu-latest\n    steps:\n      - run: "true"\n' \
    "$1" "$2" >>"$TREE_CI"
}

# 写しの ci.yml を awk のプログラムで書き換える
rewrite_ci() { # <ci.yml> <awk の -v 代入...> <awk program>
  local f=$1
  shift
  awk "$@" "$f" >"$f.new"
  mv -f "$f.new" "$f"
}

# パスに触れるだけで、ランナー全体を起動しない追跡下の Bats。
INNER_TEST_PATH_EXCEPTIONS=(
  # ランナーを読み、切り出した関数だけを代役の Bats で確かめる。
  tests/test-runner-role-env.bats
  # パスをテストデータと related-tests.sh への入力に使うだけで、ランナーは起動しない。
  plugins/dev-workflow/tests/related-tests.bats
)

inner_test_isolated() { # <読むファイル> <リポジトリ相対パス>
  local exception lines
  for exception in "${INNER_TEST_PATH_EXCEPTIONS[@]}"; do
    if [ "$2" = "$exception" ]; then
      return 0
    fi
  done
  lines=$(sed '/^[[:space:]]*#/d' "$1") || return 1
  if ! grep -qF -- 'scripts/test.sh' <<<"$lines"; then
    return 0
  fi
  grep -qF -- '-u TEST_SHARD' <<<"$lines"
}

check_shard_execution() {
  local id block
  id=$(shard_job_ids "$1")
  [ "$(printf '%s\n' "$id" | grep -c .)" -eq 1 ] || return 1
  block=$(job_block "$1" "$id")
  printf '%s\n' "$block" | grep -qxE ' +fail-fast: false' || return 1
  printf '%s\n' "$block" | grep -qE '^    name: ' || return 1
  ! printf '%s\n' "$block" | grep -qxF '    name: bats suites' || return 1
  printf '%s\n' "$block" | grep -qxF '        run: scripts/test.sh' || {
    echo "ジョブ $id は scripts/test.sh を引数なしで直接実行する" >&2
    return 1
  }
  ! grep -vE '^[[:space:]]*#' "$1" "$2" | grep -qE -- '(--jobs|bats +-j)' || return 1
}

# ══ 1. scripts/test.sh の分割指定 ═════════════════════════════

@test "shard: all shards together cover every suite exactly once" {
  make_repo 7
  : >"${BATS_TEST_TMPDIR}/listed.txt"
  : >"${BATS_TEST_TMPDIR}/passed.txt"
  local k
  for k in 1 2 3; do
    run shard_run "$REPO" "$k/3" ""
    [ "$status" -eq 0 ] || { echo "$output"; cat "$ERR"; return 1; }
    printf '%s\n' "$output" | listed_suites >>"${BATS_TEST_TMPDIR}/listed.txt"
    cat "$STUB_ARGS" >>"${BATS_TEST_TMPDIR}/passed.txt"
  done
  git -C "$REPO" ls-files -- '*.bats' ':(exclude)_longruns/' | LC_ALL=C sort \
    >"${BATS_TEST_TMPDIR}/all.txt"
  [ "$(wc -l <"${BATS_TEST_TMPDIR}/all.txt" | tr -d ' ')" -eq 7 ]
  # 表示された一覧に重複が無く、全件と一致する
  [ -z "$(LC_ALL=C sort "${BATS_TEST_TMPDIR}/listed.txt" | uniq -d)" ]
  diff "${BATS_TEST_TMPDIR}/all.txt" <(LC_ALL=C sort "${BATS_TEST_TMPDIR}/listed.txt")
  # bats に実際に渡されたスイートも同じ
  diff "${BATS_TEST_TMPDIR}/all.txt" <(LC_ALL=C sort "${BATS_TEST_TMPDIR}/passed.txt")
}

@test "shard: equal-weight suites are assigned in git ls-files order, and the shard line follows the skipped line" {
  make_repo 7
  run shard_run "$REPO" "2/3" ""
  [ "$status" -eq 0 ] || { echo "$output"; cat "$ERR"; return 1; }
  [ "$(printf '%s\n' "$output" | listed_suites | tr '\n' ' ')" = "t/s2.bats t/s5.bats " ]
  [ "$(tr '\n' ' ' <"$STUB_ARGS")" = "t/s2.bats t/s5.bats " ]
  # (skipped ...) の行のすぐ次が (shard k/N)、その次が区切り線
  printf '%s\n' "$output" | grep -A2 -xF '  (skipped by TEST_EXCLUDE: 0)' >"${BATS_TEST_TMPDIR}/after.txt"
  [ "$(sed -n 2p "${BATS_TEST_TMPDIR}/after.txt")" = "  (shard 2/3)" ]
  [ "$(sed -n 3p "${BATS_TEST_TMPDIR}/after.txt")" = "----------------------------------------" ]
}

@test "shard: a suite with many tests gets a shard to itself instead of sharing by position" {
  make_repo 7
  # s1 だけ @test が 6 件（行頭に書かないのは make_repo と同じ理由）
  local i
  : >"$REPO/t/s1.bats"
  for i in 1 2 3 4 5 6; do
    printf '%s "s1 case %s" {\n  true\n}\n' '@test' "$i" >>"$REPO/t/s1.bats"
  done
  git -C "$REPO" add -A
  local k want
  for k in 1 2 3; do
    case "$k" in
      1) want="t/s1.bats " ;;
      2) want="t/s2.bats t/s4.bats t/s6.bats " ;;
      3) want="t/s3.bats t/s5.bats t/s7.bats " ;;
    esac
    run shard_run "$REPO" "$k/3" ""
    [ "$status" -eq 0 ] || { echo "$output"; cat "$ERR"; return 1; }
    [ "$(printf '%s\n' "$output" | listed_suites | tr '\n' ' ')" = "$want" ] || {
      echo "shard $k/3: expected '$want'"; echo "$output"; return 1
    }
  done
}

@test "shard: weight is the @test count plus one, so 4,2,1,1 tests split as {s1,s4} and {s2,s3}" {
  make_repo 4
  local n i k want
  for n in 1:4 2:2 3:1 4:1; do
    i=${n%%:*}; : >"$REPO/t/s$i.bats"
    for k in $(seq 1 "${n##*:}"); do
      printf '%s "s%s case %s" {\n  true\n}\n' '@test' "$i" "$k" >>"$REPO/t/s$i.bats"
    done
  done
  git -C "$REPO" add -A
  for k in 1 2; do
    case "$k" in
      1) want="t/s1.bats t/s4.bats " ;;
      2) want="t/s2.bats t/s3.bats " ;;
    esac
    run shard_run "$REPO" "$k/2" ""
    [ "$status" -eq 0 ] || { echo "$output"; cat "$ERR"; return 1; }
    [ "$(printf '%s\n' "$output" | listed_suites | tr '\n' ' ')" = "$want" ] || {
      echo "shard $k/2: expected '$want'"; echo "$output"; return 1
    }
  done
}

@test "shard: without TEST_SHARD every suite runs and no shard line is printed" {
  make_repo 7
  run shard_run "$REPO" "" ""
  [ "$status" -eq 0 ] || { echo "$output"; cat "$ERR"; return 1; }
  [ "$(printf '%s\n' "$output" | listed_suites | wc -l | tr -d ' ')" -eq 7 ]
  [ "$(wc -l <"$STUB_ARGS" | tr -d ' ')" -eq 7 ]
  ! printf '%s\n' "$output" | grep -qF '(shard' || return 1
}

@test "shard: an empty TEST_SHARD is the same as unset" {
  make_repo 7
  run env -u TEST_EXCLUDE PATH="$STUB_BIN:$PATH" TEST_SHARD= sh "$REPO/scripts/test.sh"
  [ "$status" -eq 0 ] || { echo "$output"; return 1; }
  [ "$(wc -l <"$STUB_ARGS" | tr -d ' ')" -eq 7 ]
  ! printf '%s\n' "$output" | grep -qF '(shard' || return 1
}

@test "shard: a filter does not change which shard a suite belongs to" {
  make_repo 7
  run shard_run "$REPO" "2/3" "" s5
  [ "$status" -eq 0 ] || { echo "$output"; cat "$ERR"; return 1; }
  [ "$(printf '%s\n' "$output" | listed_suites | tr '\n' ' ')" = "t/s5.bats " ]
  # 一致するスイートが別の組にしか無いときは、対象が空なので失敗する
  run shard_run "$REPO" "1/3" "" s5
  [ "$status" -ne 0 ]
  [ ! -e "$STUB_ARGS" ]
}

@test "shard: an excluded suite is counted only in the shard it belongs to" {
  make_repo 7
  local k want
  for k in 1 2 3; do
    want=0
    [ "$k" -eq 2 ] && want=1
    run shard_run "$REPO" "$k/3" "s2"
    [ "$status" -eq 0 ] || { echo "$output"; cat "$ERR"; return 1; }
    printf '%s\n' "$output" | grep -qxF "  (skipped by TEST_EXCLUDE: $want)" || {
      echo "shard $k/3: expected skipped $want"; echo "$output"; return 1
    }
  done
}

@test "shard: malformed TEST_SHARD values are rejected without running anything" {
  make_repo 7
  local v
  for v in "0/4" "5/4" "2" "a/4" "1/0" "1/4/2" "01/4" "1/04" " 1/4" "1/4 " "/" "1/" "/4" "-1/4"; do
    run shard_run "$REPO" "$v" ""
    [ "$status" -ne 0 ] || { echo "accepted: '$v'"; echo "$output"; return 1; }
    grep -qF -- "'$v'" "$ERR" || { echo "stderr does not show '$v':"; cat "$ERR"; return 1; }
    if printf '%s\n' "$output" | grep -qF '▶ bats suites:'; then echo "listed for '$v'"; return 1; fi
    [ ! -e "$STUB_ARGS" ] || { echo "bats was run for '$v'"; return 1; }
  done
}

@test "shard: operands longer than nine digits are rejected before suite discovery" {
  make_repo 0
  local v
  for v in 1/1000000000 1000000000/1000000000; do
    run shard_run "$REPO" "$v" ""
    [ "$status" -ne 0 ]
    grep -qF 'TEST_SHARD は k/N' "$ERR"
    grep -qF "'$v'" "$ERR"
    [ ! -e "$STUB_ARGS" ]
  done
}

@test "shard: a shard with no suites fails instead of passing with nothing run" {
  make_repo 2
  run shard_run "$REPO" "3/3" ""
  [ "$status" -ne 0 ]
  [ ! -e "$STUB_ARGS" ]
  grep -qF '3/3' "$ERR"
}

@test "shard: a shard really runs its suites with the real bats" {
  make_repo 7
  # 外側の bats の出力パイプと実行環境を内側に渡さない
  # （理由は tests/test-sh-residual-guard.bats の run_test_sh_isolated と同じ）
  inner() {
    local f v
    for f in /dev/fd/*; do
      f=${f##*/}
      [ "$f" -gt 2 ] 2>/dev/null || continue
      eval "exec $f>&-" 2>/dev/null || true
    done
    PATH=${BATS_SAVED_PATH:-$PATH}
    for v in $(compgen -e | grep '^BATS_'); do unset "$v"; done
    unset TEST_EXCLUDE
    TEST_SHARD=2/3 sh "$REPO/scripts/test.sh"
  }
  run inner
  [ "$status" -eq 0 ] || { echo "$output"; return 1; }
  [[ "$output" == *"1..2"* ]] || return 1
  [[ "$output" == *"ok 1 s2 passes"* ]] || return 1
  [[ "$output" == *"ok 2 s5 passes"* ]] || return 1
}

# ══ 2. ci.yml の matrix と、結果をまとめるジョブ ══════════════

@test "ci.yml: shard numbers are exactly 1..N and the TEST_SHARD denominator is N" {
  run check_shard_matrix "$CI_YML"
  [ "$status" -eq 0 ] || { echo "$output"; return 1; }
  [ "$output" -ge 2 ]
}

@test "ci.yml: a missing shard number is detected" {
  cp "$CI_YML" "${BATS_TEST_TMPDIR}/ci.yml"
  local n
  n=$(check_shard_matrix "$CI_YML")
  # 最後の組を落とす（分母は N のまま）
  rewrite_ci "${BATS_TEST_TMPDIR}/ci.yml" -v last=", $n]" \
    '/^ +shard: \[/ { i = index($0, last); if (i) $0 = substr($0, 1, i - 1) "]" } { print }'
  ! diff -q "$CI_YML" "${BATS_TEST_TMPDIR}/ci.yml" >/dev/null || return 1
  run check_shard_matrix "${BATS_TEST_TMPDIR}/ci.yml"
  [ "$status" -ne 0 ]
}

@test "ci.yml: a matrix or a denominator in a form the check cannot read fails" {
  # 複数行のリストで書いた matrix
  cp "$CI_YML" "${BATS_TEST_TMPDIR}/multi.yml"
  rewrite_ci "${BATS_TEST_TMPDIR}/multi.yml" \
    '/^ +shard: \[/ { ind = $0; sub(/shard:.*$/, "", ind); print ind "shard:"; print ind "  - 1"; print ind "  - 2"; next } { print }'
  ! diff -q "$CI_YML" "${BATS_TEST_TMPDIR}/multi.yml" >/dev/null || return 1
  run check_shard_matrix "${BATS_TEST_TMPDIR}/multi.yml"
  [ "$status" -ne 0 ]

  # 式を経由した分母
  cp "$CI_YML" "${BATS_TEST_TMPDIR}/expr.yml"
  rewrite_ci "${BATS_TEST_TMPDIR}/expr.yml" \
    '/^ +TEST_SHARD: / { sub(/\/[0-9]+$/, "/${{ env.SHARDS }}") } { print }'
  ! diff -q "$CI_YML" "${BATS_TEST_TMPDIR}/expr.yml" >/dev/null || return 1
  run check_shard_matrix "${BATS_TEST_TMPDIR}/expr.yml"
  [ "$status" -ne 0 ]

  local key added copy mutation failures=
  copy="${BATS_TEST_TMPDIR}/matrix.yml"
  for key in include '"include"' "'include'" exclude '"exclude"' "'exclude'"; do
    printf -v added '        %s: [{shard: 1}]' "$key"
    cp "$CI_YML" "$copy"
    rewrite_ci "$copy" -v added="$added" '
      { print }
      /^        shard:/ { print added }'
    run check_shard_matrix "$copy"
    [ "$status" -ne 0 ] || failures="$failures"$'\n'"$added"
  done
  for mutation in \
    '/^        shard:/ { print "        ? exclude"; print "        : [{shard: 1}]" } { print }' \
    '/^      matrix:$/ { next } /^        shard:/ { print "      matrix: {" substr($0, 9) "}"; next } { print }' \
    '{ sub(/^      matrix:$/, "      \"matrix\":"); print }' \
    '{ sub(/^    strategy:$/, "    \"strategy\":"); print }' \
    "{ sub(/^      matrix:$/, \"      'matrix':\"); print }" \
    "{ sub(/^    strategy:$/, \"    'strategy':\"); print }"; do
    cp "$CI_YML" "$copy"
    rewrite_ci "$copy" "$mutation"
    ! diff -q "$CI_YML" "$copy" >/dev/null || return 1
    run check_shard_matrix "$copy"
    [ "$status" -ne 0 ] || failures="$failures"$'\n'"$mutation"
  done
  [ -z "$failures" ] || { printf 'accepted matrix forms:%s\n' "$failures"; return 1; }
}

@test "ci.yml: the shards of the real repository cover every tracked suite exactly once" {
  local n k
  n=$(check_shard_matrix "$CI_YML")
  : >"${BATS_TEST_TMPDIR}/listed.txt"
  k=1
  while [ "$k" -le "$n" ]; do
    run shard_run "$ROOT" "$k/$n" ""
    [ "$status" -eq 0 ] || { echo "shard $k/$n"; echo "$output" | tail -5; cat "$ERR"; return 1; }
    printf '%s\n' "$output" | listed_suites >>"${BATS_TEST_TMPDIR}/listed.txt"
    k=$((k + 1))
  done
  git -C "$ROOT" ls-files -- '*.bats' ':(exclude)_longruns/' | LC_ALL=C sort \
    >"${BATS_TEST_TMPDIR}/all.txt"
  [ "$(wc -l <"${BATS_TEST_TMPDIR}/listed.txt" | tr -d ' ')" -eq "$(wc -l <"${BATS_TEST_TMPDIR}/all.txt" | tr -d ' ')" ]
  [ -z "$(LC_ALL=C sort "${BATS_TEST_TMPDIR}/listed.txt" | uniq -d)" ]
  diff "${BATS_TEST_TMPDIR}/all.txt" <(LC_ALL=C sort "${BATS_TEST_TMPDIR}/listed.txt")
}

@test "ci.yml: shards keep running when one fails, and never use bats' own parallel jobs" {
  check_shard_execution "$CI_YML" "$ROOT/scripts/test.sh"
  local copy="${BATS_TEST_TMPDIR}/filtered.yml"
  cp "$CI_YML" "$copy"
  rewrite_ci "$copy" '/^        run: scripts\/test\.sh$/ { $0 = $0 " plugins" } { print }'
  run check_shard_execution "$copy" "$ROOT/scripts/test.sh"
  [ "$status" -ne 0 ]
}

@test "ci.yml: a tab-indented parallelism comment is ignored but a parallel invocation is rejected" {
  local copy="${BATS_TEST_TMPDIR}/test.sh"
  printf '\t# bats --jobs 2\n' >"$copy"
  check_shard_execution "$CI_YML" "$copy"
  printf '\tbats --jobs 2\n' >>"$copy"
  run check_shard_execution "$CI_YML" "$copy"
  [ "$status" -ne 0 ]
}

@test "ci.yml: the bats suites job waits for the shards and judges every needs result" {
  run check_result_job "$CI_YML"
  [ "$status" -eq 0 ] || { echo "$output"; return 1; }
  # auto-merge.yml の必須チェック名は変えていない
  grep -qxF "          REQUIRED_CHECKS='shellcheck" "$ROOT/.github/workflows/auto-merge.yml"
  grep -qxF "          bats suites'" "$ROOT/.github/workflows/auto-merge.yml"
}

@test "ci.yml: a judgement that names a job id, or a missing if: always(), is detected" {
  local shard_id
  shard_id=$(shard_job_ids "$CI_YML")

  cp "$CI_YML" "${BATS_TEST_TMPDIR}/named.yml"
  rewrite_ci "${BATS_TEST_TMPDIR}/named.yml" -v id="$shard_id" \
    '{ print } /^ +NEEDS_RESULTS:/ { print "          ONE_RESULT: ${{ needs." id ".result }}" }'
  run check_result_job "${BATS_TEST_TMPDIR}/named.yml"
  [ "$status" -ne 0 ]
  [[ "$output" == *"判定がジョブ ID を列挙している"* ]] || { echo "$output"; return 1; }

  cp "$CI_YML" "${BATS_TEST_TMPDIR}/fixed.yml"
  rewrite_ci "${BATS_TEST_TMPDIR}/fixed.yml" '/^ +NEEDS_RESULTS:/ { $0 = "          NEEDS_RESULTS: success" } { print }'
  run check_result_job "${BATS_TEST_TMPDIR}/fixed.yml"
  [ "$status" -ne 0 ]
  [[ "$output" == *"判定が needs.*.result を参照していない"* ]] || { echo "$output"; return 1; }

  cp "$CI_YML" "${BATS_TEST_TMPDIR}/noalways.yml"
  rewrite_ci "${BATS_TEST_TMPDIR}/noalways.yml" '$0 != "    if: always()" { print }'
  ! diff -q "$CI_YML" "${BATS_TEST_TMPDIR}/noalways.yml" >/dev/null || return 1
  run check_result_job "${BATS_TEST_TMPDIR}/noalways.yml"
  [ "$status" -ne 0 ]
}

@test "ci.yml: the auto-merge invariants run exactly once, in the shellcheck job" {
  [ "$(grep -cE '^ +run: scripts/test-auto-merge-workflow\.sh$' "$CI_YML")" -eq 1 ]
  local id
  id=$(job_ids_named "$CI_YML" "shellcheck")
  [ "$(printf '%s\n' "$id" | grep -c .)" -eq 1 ]
  job_block "$CI_YML" "$id" | grep -qE '^ +run: scripts/test-auto-merge-workflow\.sh$'
  ! job_block "$CI_YML" "$id" | grep -qE '^ +shard:' || return 1
}

@test "ci.yml: each shard fetches and verifies the statusline baseline in a dedicated step" {
  run check_main_baseline "$CI_YML"
  [ "$status" -eq 0 ] || { echo "$output"; return 1; }
  local copy="${BATS_TEST_TMPDIR}/no-baseline.yml" command
  for command in 'git fetch' 'git show'; do
    cp "$CI_YML" "$copy"
    rewrite_ci "$copy" -v command="$command" 'index($0, "          " command " ") != 1 { print }'
    run check_main_baseline "$copy"
    [ "$status" -ne 0 ] || { echo "accepted missing $command"; return 1; }
  done
}

@test "ci.yml: the shard job pins both the runner image and the bats version, and the step name matches" {
  run check_bats_pin "$CI_YML"
  [ "$status" -eq 0 ] || { echo "$output"; return 1; }
}

@test "ci.yml: an unpinned runner (ubuntu-latest or an expression) is detected" {
  local shard_id
  shard_id=$(shard_job_ids "$CI_YML")

  cp "$CI_YML" "${BATS_TEST_TMPDIR}/latest.yml"
  rewrite_ci "${BATS_TEST_TMPDIR}/latest.yml" -v id="$shard_id" '
    /^  [A-Za-z_][A-Za-z0-9_-]*:[ \t]*$/ { on = ($0 == "  " id ":") }
    on && /^    runs-on:/ { $0 = "    runs-on: ubuntu-latest" }
    { print }'
  job_block "${BATS_TEST_TMPDIR}/latest.yml" "$shard_id" | grep -qxF '    runs-on: ubuntu-latest'
  run check_bats_pin "${BATS_TEST_TMPDIR}/latest.yml"
  [ "$status" -ne 0 ]
  [[ "$output" == *"runs-on: がランナーの版を固定していない"* ]] || { echo "$output"; return 1; }

  cp "$CI_YML" "${BATS_TEST_TMPDIR}/expr.yml"
  rewrite_ci "${BATS_TEST_TMPDIR}/expr.yml" -v id="$shard_id" '
    /^  [A-Za-z_][A-Za-z0-9_-]*:[ \t]*$/ { on = ($0 == "  " id ":") }
    on && /^    runs-on:/ { $0 = "    runs-on: ${{ vars.CI_RUNNER }}" }
    { print }'
  job_block "${BATS_TEST_TMPDIR}/expr.yml" "$shard_id" | grep -qxF '    runs-on: ${{ vars.CI_RUNNER }}'
  run check_bats_pin "${BATS_TEST_TMPDIR}/expr.yml"
  [ "$status" -ne 0 ]
  [[ "$output" == *"runs-on: がランナーの版を固定していない"* ]] || { echo "$output"; return 1; }
}

@test "ci.yml: an unpinned bats, or a step name whose version differs from bats=, is detected" {
  cp "$CI_YML" "${BATS_TEST_TMPDIR}/nover.yml"
  rewrite_ci "${BATS_TEST_TMPDIR}/nover.yml" \
    '/apt-get install/ && !/^[[:space:]]*#/ { sub(/bats=[^ \t]+/, "bats") } { print }'
  ! diff -q "$CI_YML" "${BATS_TEST_TMPDIR}/nover.yml" >/dev/null || return 1
  run check_bats_pin "${BATS_TEST_TMPDIR}/nover.yml"
  [ "$status" -ne 0 ]
  [[ "$output" == *"bats の版が固定されていない"* ]] || { echo "$output"; return 1; }

  cp "$CI_YML" "${BATS_TEST_TMPDIR}/mismatch.yml"
  rewrite_ci "${BATS_TEST_TMPDIR}/mismatch.yml" \
    '/apt-get install/ && !/^[[:space:]]*#/ { sub(/bats=[^ \t]+/, "bats=9.9.9-1") } { print }'
  grep -qF 'bats=9.9.9-1' "${BATS_TEST_TMPDIR}/mismatch.yml"
  ! grep -qF 'install bats (9.9.9-1)' "${BATS_TEST_TMPDIR}/mismatch.yml" || return 1
  run check_bats_pin "${BATS_TEST_TMPDIR}/mismatch.yml"
  [ "$status" -ne 0 ]
  [[ "$output" == *"ステップ名の版（1.10.0-1）が bats=9.9.9-1 と違う"* ]] || { echo "$output"; return 1; }
}

@test "ci.yml: the three-minute limit belongs to the bats install step" {
  local copy="${BATS_TEST_TMPDIR}/job-timeout.yml"
  cp "$CI_YML" "$copy"
  rewrite_ci "$copy" '
    /^    name: bats shard / { print; print "    timeout-minutes: 3"; next }
    $0 != "        timeout-minutes: 3" { print }'
  run check_bats_pin "$copy"
  [ "$status" -ne 0 ]
  [[ "$output" == *"install bats ステップに timeout-minutes: 3 が無い"* ]] || { echo "$output"; return 1; }
}

# ══ 3. 必須チェックと ci.yml のジョブの対応の検査 ═════════════

@test "invariants: ci.yml passes with a guard at the first step key and unrelated dependency settings" {
  make_tree
  grep -qxF '    if: always()' "$TREE_CI"
  run_invariants
  [ "$status" -eq 0 ] || { echo "$output" | grep -v '^PASS'; return 1; }
  [[ "$output" == *"PASS  ci.yml の全ジョブが必須チェックか"* ]] || return 1
  local first
  for first in env run; do
    cp "$CI_YML" "$TREE_CI"
    rewrite_ci "$TREE_CI" -v first="$first" '
      /^  [^ ]/ { in_shards = $0 == "  test:"; in_result = $0 == "  test-result:" }
      in_shards && $0 == "    steps:" { print "    steps: &shard_steps"; next }
      $0 == "      - name: all shards succeeded" { next }
      first == "env" && $0 == "        env:" && in_result { sub(/^        /, "      - ") }
      first == "run" && in_result && /^        env:/ { save_env = 1 }
      save_env && /^          / { saved_env = saved_env "\n" $0; next }
      save_env && /^        env:/ { saved_env = $0; next }
      first == "run" && in_result && /^        run:/ { save_env = 0; sub(/^        /, "      - ") }
      { print }
      END { if (first == "run") print saved_env }'
    run_invariants
    [ "$status" -eq 0 ] || { echo "$output" | grep -v '^PASS'; return 1; }
  done
}

@test "invariants: a job that is neither required nor needed by a required job is detected" {
  make_tree
  append_job extra "extra job"
  run_invariants
  [ "$status" -ne 0 ]
  printf '%s\n' "$output" | grep '^FAIL' | grep -qF 'extra'
}

@test "invariants: a conditional required job must judge all of its direct needs and propagate failure" {
  make_tree
  local comment setting missed=0
  for comment in '' '      # NEEDS_RESULTS: ${{ join(needs.*.result, '\'' '\'') }}'; do
    cp "$CI_YML" "$TREE_CI"
    append_job extra "extra job"
    rewrite_ci "$TREE_CI" -v comment="$comment" '
      { print }
      $0 == "    name: shellcheck" {
        print "    needs: [extra]"
        print "    if: always()"
        if (comment != "") print comment
      }'
    run_invariants
    [ "$status" -ne 0 ]
    printf '%s\n' "$output" | grep '^FAIL' | grep -F 'lint' | grep -qF 'needs.*.result'
  done
  for setting in '        if: false' '        continue-on-error: true' '    continue-on-error: true' \
    '      - "if": false' "        'if': false" '        "continue-on-error": true' \
    "      - 'continue-on-error': true" '    "continue-on-error": true' \
    '        if : false' '      - {name: all shards succeeded}' \
    '    "if": always()' '    steps: &steps' '        env: &env' \
    '          NEEDS_RESULTS: success' '        run: |' '    name: bats suites' '      continued name' \
    '    needs: [test]' '    if: always()'; do
    cp "$CI_YML" "$TREE_CI"
    rewrite_ci "$TREE_CI" -v setting="$setting" '
      $0 == "    if: always()" && setting == "    \"if\": always()" {
        print setting
        print "    steps:"
        print "      - run: true"
        exit
      }
      $0 == "    steps:" && in_result && setting == "    steps: &steps" {
        print setting
        next
      }
      $0 == "        env:" && in_result && setting == "        env: &env" {
        print setting
        next
      }
      $0 == "      - name: all shards succeeded" && setting ~ /^      - / {
        print setting
        if (setting !~ /^      - \{/) print "        name: all shards succeeded"
        next
      }
      $0 == "        run: |" && in_result && setting == "        run: |" { print }
      { print }
      $0 == "    name: bats suites" {
        in_result = 1
        if (setting == "      continued name" ||
            (setting ~ /^    [^ ]/ && setting !~ /^    ("if"|steps):/)) print setting
      }
      $0 == "      - name: all shards succeeded" && setting ~ /^        / &&
        setting !~ /^        (env|run):/ { print setting }
      in_result && /^          NEEDS_RESULTS:/ && setting ~ /^          / { print setting }
    '
    run_invariants
    if [ "$status" -ne 1 ]; then
      echo "expected exit 1, got $status: $setting"
      missed=1
    else
      printf '%s\n' "$output" | grep -E '^FAIL  ci.yml:[0-9]+:.*test-result' >/dev/null || {
        echo "$output"
        return 1
      }
    fi
  done
  # 全件判定を残しても、依存の失敗でジョブごと飛ばされる条件は拒否する。
  for setting in 'success()' "github.event_name == 'push'" '${{ always() }}'; do
    cp "$CI_YML" "$TREE_CI"
    rewrite_ci "$TREE_CI" -v setting="$setting" '
      $0 == "    if: always()" { print "    if: " setting; next }
      { print }'
    run_invariants
    if [ "$status" -eq 1 ] &&
      printf '%s\n' "$output" | grep -E '^FAIL  ci.yml:[0-9]+:.*test-result' | grep -qF 'if: always()'; then
      continue
    fi
    echo "if: always() 以外を拒否しない: $setting (exit $status)"
    missed=1
  done
  [ "$missed" -eq 0 ]
}

@test "invariants: unsupported job ids are rejected" {
  make_tree
  local key
  for key in '"test":' 'test: # shard job' duplicate; do
    cp "$CI_YML" "$TREE_CI"
    if [ "$key" = duplicate ]; then
      append_job test "duplicate shard job"
    else
      rewrite_ci "$TREE_CI" -v key="$key" '$0 == "  test:" { $0 = "  " key } { print }'
    fi
    run_invariants
    [ "$status" -ne 0 ]
    printf '%s\n' "$output" | grep -E '^FAIL  ci.yml:[0-9]+:.*(ジョブ ID として読めないキー|ジョブ ID が重複)' >/dev/null
  done
}

@test "invariants: a job needed only transitively is detected" {
  make_tree
  local shard_id
  shard_id=$(shard_job_ids "$TREE_CI")
  append_job extra "extra job"
  # 分けたジョブが extra を待つ（bats suites のジョブの needs: には書かない）
  rewrite_ci "$TREE_CI" -v id="$shard_id" \
    '{ print } $0 == "  " id ":" { print "    needs: [extra]" }'
  job_block "$TREE_CI" "$shard_id" | grep -qxF '    needs: [extra]'
  run_invariants
  [ "$status" -ne 0 ]
  printf '%s\n' "$output" | grep '^FAIL' | grep -qF 'extra'
}

@test "invariants: a multi-line needs fails and asks for the one-line form" {
  make_tree
  rewrite_ci "$TREE_CI" \
    '/^    needs: / { print "    needs:"; print "      - " substr($0, 12); next } { print }'
  ! diff -q "$CI_YML" "$TREE_CI" >/dev/null || return 1
  run_invariants
  [ "$status" -ne 0 ]
  printf '%s\n' "$output" | grep '^FAIL' | grep -qF '1 行の形'
}

@test "invariants: a required check name with no matching job is detected" {
  make_tree
  rewrite_ci "$TREE_CI" '$0 == "    name: bats suites" { print "    name: bats all"; next } { print }'
  ! diff -q "$CI_YML" "$TREE_CI" >/dev/null || return 1
  run_invariants
  [ "$status" -ne 0 ]
  printf '%s\n' "$output" | grep '^FAIL' | grep -qF 'bats suites'
}

@test "invariants: a required check name used by two jobs is detected" {
  make_tree
  append_job extra "bats suites"
  run_invariants
  [ "$status" -ne 0 ]
  printf '%s\n' "$output" | grep '^FAIL' | grep -qF 'bats suites'
}

@test "invariants: a job without a name is detected" {
  make_tree
  local shard_id
  shard_id=$(shard_job_ids "$TREE_CI")
  rewrite_ci "$TREE_CI" -v id="$shard_id" '
    /^  [A-Za-z_][A-Za-z0-9_-]*:[ \t]*$/ { on = ($0 == "  " id ":") }
    on && /^    name: / { next }
    { print }'
  ! diff -q "$CI_YML" "$TREE_CI" >/dev/null || return 1
  run_invariants
  [ "$status" -ne 0 ]
  printf '%s\n' "$output" | grep '^FAIL' | grep -qF "$shard_id"
}

# ══ 4. 内側で test.sh を回すスイートは、外側の TEST_SHARD を引き継がない ══
#
# CI は全スイートを TEST_SHARD=k/N 付きで回す。使い捨てリポジトリの中で test.sh を呼ぶ
# スイートが外側の値を引き継ぐと、内側では空の組になって落ちる。1 番の組に入っている
# あいだは通ってしまい、スイートの増減で組がずれたときに初めて落ちるので、書き方で確かめる。
# コメントだけの行を除き、パスの文字列がある追跡下の Bats に分割解除のマーカーを求める。
# ファイル単位で確認し、パスに触れるだけのファイルは理由つきの例外に載せる。
@test "shard: tracked Bats with the runner path require the marker or a named exception" {
  local f bad="" tracked
  for f in "${INNER_TEST_PATH_EXCEPTIONS[@]}"; do
    git -C "$ROOT" ls-files --error-unmatch -- "$f" >/dev/null || {
      echo "追跡下にない Bats が例外一覧にある: $f"
      return 1
    }
  done
  tracked=$(git -C "$ROOT" ls-files -- '*.bats') || return 1
  while IFS= read -r f; do
    inner_test_isolated "$ROOT/$f" "$f" || bad="$bad $f"
  done <<<"$tracked"
  [ -z "$bad" ] || { echo "scripts/test.sh の記述に env -u TEST_SHARD または例外が必要:$bad"; return 1; }
}

@test "shard: runner path and marker checks ignore comment-only lines" {
  local copy="${BATS_TEST_TMPDIR}/inner.bats"
  printf '%s\n' "run --separate-stderr bash './scripts/test.sh'" >"$copy"
  ! inner_test_isolated "$copy" inner.bats || return 1
  printf '\t# %s\n' 'env -u TEST_SHARD' >>"$copy"
  ! inner_test_isolated "$copy" inner.bats || return 1

  printf '%s\n' "run env -u TEST_SHARD -u TEST_EXCLUDE bash './scripts/test.sh'" >"$copy"
  inner_test_isolated "$copy" inner.bats || return 1
  printf '\t# %s\n' 'bash scripts/test.sh' >"$copy"
  inner_test_isolated "$copy" inner.bats
}

@test "shard: only named exceptions may mention the runner path without a marker" {
  local copy="${BATS_TEST_TMPDIR}/path-only.bats"
  printf '%s\n' 'python3 - "$ROOT/scripts/test.sh"' >"$copy"
  ! inner_test_isolated "$copy" path-only.bats || return 1
  inner_test_isolated "$copy" tests/test-runner-role-env.bats || return 1
  inner_test_isolated "$copy" plugins/dev-workflow/tests/related-tests.bats
}

# ══ 時間のかかるスイートの固定の重み（issue #2417）══════════════

@test "shard: tests/python-suites.bats is weighed by a fixed value, not by its @test count" {
  make_repo 3
  mkdir -p "$REPO/tests"
  printf '%s "py passes" {\n  true\n}\n' '@test' >"$REPO/tests/python-suites.bats"
  # 件数では s1（3 件）がいちばん重い。固定の重みが効けば python-suites が 1 組を占める。
  printf '%s "s1 extra a" {\n  true\n}\n%s "s1 extra b" {\n  true\n}\n' '@test' '@test' >>"$REPO/t/s1.bats"
  git -C "$REPO" add -A
  run shard_run "$REPO" "1/2" ""
  [ "$status" -eq 0 ] || { echo "$output"; cat "$ERR"; return 1; }
  [ "$(printf '%s\n' "$output" | listed_suites | tr '\n' ' ')" = "tests/python-suites.bats " ] || {
    echo "$output"; return 1
  }
}

@test "shard: epic-dispatch and python-suites land in different shards of the real repository" {
  local k list heavy=0 python=0
  for k in 1 2 3 4; do
    run shard_run "$ROOT" "$k/4" ""
    [ "$status" -eq 0 ] || { echo "$output"; cat "$ERR"; return 1; }
    list=$(printf '%s\n' "$output" | listed_suites)
    if grep -qxF plugins/dev-workflow/tests/epic-dispatch.bats <<<"$list"; then heavy=$k; fi
    if grep -qxF tests/python-suites.bats <<<"$list"; then python=$k; fi
  done
  [ "$heavy" -ne 0 ] && [ "$python" -ne 0 ] && [ "$heavy" -ne "$python" ] || {
    echo "epic-dispatch: shard $heavy / python-suites: shard $python"; return 1
  }
}

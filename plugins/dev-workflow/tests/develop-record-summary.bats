#!/usr/bin/env bats
#
# develop-record-summary.py（issue #1964）— 記録先の `develop 実績: ` の 1 行だけを入力にして、
# 実装の行数の帯ごとの表・まとめた子の見込みとの差・実装の倍率・今の 2 つの数字の近くの帯の本数を出す。
# spec: specs/dev-workflow-develop-record.md
# テスト名は ASCII のみ（bats はマルチバイトのテスト名を扱えない）。

bats_require_minimum_version 1.5.0

setup() {
  export LC_ALL=C.UTF-8
  PLUGIN_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  SCRIPT="${PLUGIN_DIR}/scripts/develop-record-summary.py"
  FIX="${PLUGIN_DIR}/tests/fixtures/develop-record"
  CONF=(--coefficients "${FIX}/coefficients.json" --thresholds "${FIX}/thresholds.json")
  WORK="$BATS_TEST_TMPDIR"
}

has() { printf '%s\n' "$output" | grep -qxF -- "$1"; }

@test "summary: the fixed three records give the expected four tables" {
  run python3 "$SCRIPT" --records "${FIX}/records.txt" "${CONF[@]}"
  [ "$status" -eq 0 ]
  has '## o/r（記録 3 件）'
  # 表 1: 100〜200 は 2 本。総トークンは A の 6,000 だけ（B は Codex が欠測）。止まっていた時間は [600,1200] の上側
  has '| 100〜200 | 2 | 6,000（欠測 1） | 1,200 | 2 |'
  has '| 200〜400 | 1 | 10,000 | 300 | 0 |'
  has '| 20 未満 | 0 | - | - | - |'
  has '実装の行数が欠測で外した記録: 0 本'
  # 表 2: まとめた子 #3 は 300 行 ÷ 体験 2 = 150 行 → 100〜200 の体験 1 つの中央値 6,000 × 2
  has '| o/r#3 | 2 | 300 | 10,000 | 12,000 | -2,000 |'
  has '| 合計 |  |  | 10,000 | 12,000 | -2,000 |'
  # 表 3: 倍率 [0.75, 1.5, 2.0]
  has '| 3 | 0.75 | 0.75 | 1.50 | 2.00 | 2.00 |'
  has '見積もりが欠測か 0 で外した記録: 0 本'
  # 表 4
  has '| まとめる上限 merge_line_limit | 500 | 200〜400: 1 本（少ない） | 400〜800: 0 本（少ない） | 800〜1,600: 0 本（少ない） |'
  has '| 区切る上限 impl_lines_limit | 800 | 400〜800: 0 本（少ない） | 800〜1,600: 0 本（少ない） | 1,600 以上: 0 本（少ない） |'
  # 4 表がこの順に出る
  order="$(printf '%s\n' "$output" | grep -E '^### [1-4]\.' | cut -c5-6 | tr -d '\n')"
  [ "$order" = "1.2.3.4." ]
}

@test "summary: a merged child whose total is missing gets no estimate in the sum" {
  sed 's/"tokens_codex":2000/"tokens_codex":"欠測"/' "${FIX}/records.txt" > "${WORK}/r.txt"
  run python3 "$SCRIPT" --records "${WORK}/r.txt" "${CONF[@]}"
  [ "$status" -eq 0 ]
  has '| o/r#3 | 2 | 300 | 欠測 | 12,000 | 欠測 |'
  has '| 合計 |  |  | 0 | 0 | 0 |'
}

@test "summary: no single-experience baseline in the band leaves the estimate missing" {
  sed 's/"impl_lines":300,/"impl_lines":1000,/' "${FIX}/records.txt" > "${WORK}/r.txt"
  run python3 "$SCRIPT" --records "${WORK}/r.txt" "${CONF[@]}"
  [ "$status" -eq 0 ]
  has '| o/r#3 | 2 | 1,000 | 10,000 | 欠測 | 欠測 |'
}

@test "summary: since and until filter by the UTC date of merged_at, both ends included" {
  run python3 "$SCRIPT" --records "${FIX}/records.txt" "${CONF[@]}" --since 2026-12-02 --until 2026-12-03
  [ "$status" -eq 0 ]
  has '## o/r（記録 2 件）'
  run python3 "$SCRIPT" --records "${FIX}/records.txt" "${CONF[@]}" --until 2026-12-01
  has '## o/r（記録 1 件）'
}

@test "summary: merged_at with a time zone offset is compared by its UTC date" {
  sed 's/"merged_at":"2026-12-03T23:59:59Z"/"merged_at":"2026-12-04T08:00:00+09:00"/' "${FIX}/records.txt" > "${WORK}/r.txt"
  grep -qF '"merged_at":"2026-12-04T08:00:00+09:00"' "${WORK}/r.txt"
  run python3 "$SCRIPT" --records "${WORK}/r.txt" "${CONF[@]}" --until 2026-12-03
  [ "$status" -eq 0 ]
  has '## o/r（記録 3 件）'
  run python3 "$SCRIPT" --records "${WORK}/r.txt" "${CONF[@]}" --since 2026-12-04
  [[ "$output" != *'（記録 1 件）'* ]] || return 1
}

@test "summary: bad lines are skipped and counted by reason on stderr" {
  {
    cat "${FIX}/records.txt"
    echo 'develop 実績: {not json'
    sed -n 1p "${FIX}/records.txt" | sed 's/"v":1/"v":2/; s/"record":1/"record":91/'
    sed -n 1p "${FIX}/records.txt" | sed 's/"tokens_main":1000,//; s/"record":1/"record":92/'
    sed -n 1p "${FIX}/records.txt" | sed 's/"idle_sec":1200/"idle_sec":"a lot"/; s/"record":1/"record":93/'
  } > "${WORK}/r.txt"
  run --separate-stderr python3 "$SCRIPT" --records "${WORK}/r.txt" "${CONF[@]}"
  [ "$status" -eq 0 ]
  has '## o/r（記録 3 件）'
  printf '%s\n' "$stderr" | grep -qxF '読み飛ばした: JSON として読めない 1 件'
  printf '%s\n' "$stderr" | grep -qxF '読み飛ばした: v が 1 でない 1 件'
  printf '%s\n' "$stderr" | grep -qxF '読み飛ばした: 鍵が欠けている 1 件'
  printf '%s\n' "$stderr" | grep -qxF '読み飛ばした: 数でも欠測でもない値 1 件'
}

@test "summary: unknown keys are ignored" {
  sed 's/"v":1,/"v":1,"future_metric":{"x":1},/' "${FIX}/records.txt" > "${WORK}/r.txt"
  run python3 "$SCRIPT" --records "${WORK}/r.txt" "${CONF[@]}"
  [ "$status" -eq 0 ]
  has '## o/r（記録 3 件）'
  has '| 100〜200 | 2 | 6,000（欠測 1） | 1,200 | 2 |'
}

@test "summary: the same repo and record twice keeps only the first line" {
  { cat "${FIX}/records.txt"; sed -n 1p "${FIX}/records.txt" | sed 's/"impl_lines":100/"impl_lines":5000/'; } > "${WORK}/r.txt"
  run python3 "$SCRIPT" --records "${WORK}/r.txt" "${CONF[@]}"
  [ "$status" -eq 0 ]
  has '## o/r（記録 3 件）'
  has '| 1,600 以上 | 0 | - | - | - |'
}

@test "summary: several repos print per-repo tables and a combined set" {
  { cat "${FIX}/records.txt"; sed -n 1p "${FIX}/records.txt" | sed 's#"repo":"o/r"#"repo":"x/y"#'; } > "${WORK}/r.txt"
  run python3 "$SCRIPT" --records "${WORK}/r.txt" "${CONF[@]}" --repo o/r --repo x/y
  [ "$status" -eq 0 ]
  has '## o/r（記録 3 件）'
  has '## x/y（記録 1 件）'
  has '## 全部（o/r, x/y。記録 4 件）'
  run python3 "$SCRIPT" --records "${WORK}/r.txt" "${CONF[@]}" --repo x/y
  has '## x/y（記録 1 件）'
  ! printf '%s\n' "$output" | grep -qF '## 全部' || return 1
}

@test "summary: reads the record lines from repository comments through gh and never writes" {
  mkdir -p "${WORK}/bin"
  cat > "${WORK}/bin/gh" <<'SH'
#!/usr/bin/env bash
echo "$*" >> "${GH_CALLS}"
case "$*" in *-X*|*POST*|*PATCH*|*--input*) echo "write attempted" >&2; exit 9 ;; esac
cat "${GH_PAGES}"
SH
  chmod +x "${WORK}/bin/gh"
  python3 - "${FIX}/records.txt" "${WORK}/pages.json" <<'PY'
import json, sys
lines = [l.rstrip("\n") for l in open(sys.argv[1], encoding="utf-8") if l.strip()]
page = [{"body": "unrelated", "created_at": "2026-12-01T00:00:00Z"}]
page += [{"body": l + "\n", "created_at": "2026-12-0%dT10:00:00Z" % (i + 1)} for i, l in enumerate(lines)]
json.dump([page], open(sys.argv[2], "w", encoding="utf-8"), ensure_ascii=False)
PY
  GH_CALLS="${WORK}/calls" GH_PAGES="${WORK}/pages.json" PATH="${WORK}/bin:${PATH}" \
    run python3 "$SCRIPT" --repo o/r "${CONF[@]}" --since 2026-11-01
  [ "$status" -eq 0 ]
  has '## o/r（記録 3 件）'
  has '| o/r#3 | 2 | 300 | 10,000 | 12,000 | -2,000 |'
  grep -qF 'repos/o/r/issues/comments' "${WORK}/calls"
  grep -qF -- '--paginate' "${WORK}/calls"
}

@test "summary: the config files are left unchanged" {
  before="$(cat "${PLUGIN_DIR}/references/epic-granularity-coefficients.json" "${PLUGIN_DIR}/references/pr-split-thresholds.json" | shasum)"
  run python3 "$SCRIPT" --records "${FIX}/records.txt"
  [ "$status" -eq 0 ]
  after="$(cat "${PLUGIN_DIR}/references/epic-granularity-coefficients.json" "${PLUGIN_DIR}/references/pr-split-thresholds.json" | shasum)"
  [ "$before" = "$after" ]
  # 既定では本物の設定ファイルの値を表 4 に出す
  limit="$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["merge_line_limit"])' "${PLUGIN_DIR}/references/epic-granularity-coefficients.json")"
  printf '%s\n' "$output" | grep -qF "| まとめる上限 merge_line_limit | ${limit} |"
}

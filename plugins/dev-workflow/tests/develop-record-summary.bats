#!/usr/bin/env bats
#
# develop-record-summary.py（issue #1964）— 記録先の `develop 実績: ` の 1 行だけを入力にして、
# 実装の行数の帯ごとの表・まとめた子の見込みとの差・実装の倍率・今の 2 つの数字の近くの帯の本数を出す。
# spec: specs/dev-workflow-develop-record.md
# テスト名は ASCII のみ（bats はマルチバイトのテスト名を扱えない）。

bats_require_minimum_version 1.5.0

load ../../../tests/lib/git-isolate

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
  has '見積もりはあるが実装の行数が欠測で外した記録: 0 本'
  has '合計に足したまとめた子: 1 本・外した子: 0 本'
  # 表 4
  has '| まとめる上限 merge_line_limit | 500 | 200〜400: 1 本（少ない） | 400〜800: 0 本（少ない） | 800〜1,600: 0 本（少ない） |'
  has '| 区切る上限 impl_lines_limit | 800 | 400〜800: 0 本（少ない） | 800〜1,600: 0 本（少ない） | 1,600 以上: 0 本（少ない） |'
  # 4 表がこの順に出る
  order="$(printf '%s\n' "$output" | grep -E '^### [1-4]\.' | cut -c5-6 | tr -d '\n')"
  [ "$order" = "1.2.3.4." ]
  # 表 1〜4 は全行が一致する（余分な行・帯ごとの値の誤りを落とす）
  cat > "${WORK}/expected" <<'EOF'
### 1. 実装の行数の帯ごと
| 帯 | 本数 | 総トークンの中央値 | 止まっていた時間の中央値（秒） | 停止の回数の中央値 |
|---|---|---|---|---|
| 20 未満 | 0 | - | - | - |
| 20〜50 | 0 | - | - | - |
| 50〜100 | 0 | - | - | - |
| 100〜200 | 2 | 6,000（欠測 1） | 1,200 | 2 |
| 200〜400 | 1 | 10,000 | 300 | 0 |
| 400〜800 | 0 | - | - | - |
| 800〜1,600 | 0 | - | - | - |
| 1,600 以上 | 0 | - | - | - |

実装の行数が欠測で外した記録: 0 本

### 2. まとめた子の見込みとの差（見込み = 実装の行数を体験の数で等分した帯の、体験 1 つの総トークンの中央値 × 体験の数）
| 記録先 | 体験 | 実装の行数 | 実際の総トークン | 見込み | 差 |
|---|---|---|---|---|---|
| o/r#3 | 2 | 300 | 10,000 | 12,000 | -2,000 |
| 合計 |  |  | 10,000 | 12,000 | -2,000 |

合計に足したまとめた子: 1 本・外した子: 0 本

### 3. 実装の倍率（実装の行数 ÷ 見積もり）
| 本数 | 最小 | 25% | 中央値 | 75% | 最大 |
|---|---|---|---|---|---|
| 3 | 0.75 | 0.75 | 1.50 | 2.00 | 2.00 |

見積もりが欠測か 0 で外した記録: 0 本
見積もりはあるが実装の行数が欠測で外した記録: 0 本

### 4. 今の 2 つの数字と近くの帯の本数
| 数字 | 値 | 前の帯 | 入る帯 | 次の帯 |
|---|---|---|---|---|
| まとめる上限 merge_line_limit | 500 | 200〜400: 1 本（少ない） | 400〜800: 0 本（少ない） | 800〜1,600: 0 本（少ない） |
| 区切る上限 impl_lines_limit | 800 | 400〜800: 0 本（少ない） | 800〜1,600: 0 本（少ない） | 1,600 以上: 0 本（少ない） |

表 4 は見積もりの上限を実際の実装の行数の帯に当てはめているので、表 3 の倍率と合わせて読む。
EOF
  printf '%s\n' "$output" | awk '/^### 5\./{exit} /^### 1\./{p=1} p' > "${WORK}/actual"
  # 末尾の空行は $(...) で落として比べる
  diff <(printf '%s\n' "$(cat "${WORK}/expected")") <(printf '%s\n' "$(cat "${WORK}/actual")")
}

@test "summary: table 1 takes the median, not an end value, in the bands of 400 lines and more" {
  n=0
  for lines in 500 900 2000; do
    for k in 3 1 2; do
      n=$((n + 1))
      setrec 1 "{\"record\":$n,\"impl_lines\":$lines,\"tokens_main\":${k}000,\"tokens_sub\":0,\"tokens_codex\":0,\"idle_sec\":${k}0,\"idle_count\":$k}"
    done
  done > "${WORK}/r.txt"
  run python3 "$SCRIPT" --records "${WORK}/r.txt" "${CONF[@]}"
  [ "$status" -eq 0 ]
  has '| 400〜800 | 3 | 2,000 | 20 | 2 |'
  has '| 800〜1,600 | 3 | 2,000 | 20 | 2 |'
  has '| 1,600 以上 | 3 | 2,000 | 20 | 2 |'
}

@test "summary: a merged child whose total is missing gets no estimate in the sum" {
  sed 's/"tokens_codex":2000/"tokens_codex":"欠測"/' "${FIX}/records.txt" > "${WORK}/r.txt"
  run python3 "$SCRIPT" --records "${WORK}/r.txt" "${CONF[@]}"
  [ "$status" -eq 0 ]
  has '| o/r#3 | 2 | 300 | 欠測 | 12,000 | 欠測 |'
  has '| 合計 |  |  | - | - | - |'
  has '合計に足したまとめた子: 0 本・外した子: 1 本'
}

@test "summary: with no merged child at all the sum is a dash, not zero" {
  sed -n '/"record":3,/!p' "${FIX}/records.txt" > "${WORK}/r.txt"
  run python3 "$SCRIPT" --records "${WORK}/r.txt" "${CONF[@]}"
  [ "$status" -eq 0 ]
  has '| 合計 |  |  | - | - | - |'
  has '合計に足したまとめた子: 0 本・外した子: 0 本'
}

@test "summary: table 3 counts a missing estimate and a missing implementation size separately" {
  {
    setrec 1 '{"record":1,"estimate_lines":"欠測"}'
    setrec 1 '{"record":2,"estimate_lines":0}'
    setrec 1 '{"record":3,"estimate_lines":"欠測","impl_lines":"欠測"}'  # 両方欠けたら見積もりの側だけ
    setrec 1 '{"record":4,"impl_lines":"欠測"}'
    setrec 1 '{"record":5}'
  } > "${WORK}/r.txt"
  run python3 "$SCRIPT" --records "${WORK}/r.txt" "${CONF[@]}"
  [ "$status" -eq 0 ]
  has '| 1 | 2.00 | 2.00 | 2.00 | 2.00 | 2.00 |'
  has '見積もりが欠測か 0 で外した記録: 3 本'
  has '見積もりはあるが実装の行数が欠測で外した記録: 1 本'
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

@test "summary: with several repos every table of each set is built from the right records" {
  { cat "${FIX}/records.txt"; sed -n '/"record":[13],/p' "${FIX}/records.txt" | sed 's#"repo":"o/r"#"repo":"x/y"#'; } > "${WORK}/r.txt"
  # "## <名前>（" の節の中身（見出しの行を除く）
  section() { awk -v h="## $1（" 'index($0, "## ") == 1 { p = (index($0, h) == 1); next } p'; }
  run python3 "$SCRIPT" --records "${WORK}/r.txt" "${CONF[@]}" --repo o/r --repo x/y
  [ "$status" -eq 0 ]
  multi="$output"
  for r in o/r x/y; do
    run python3 "$SCRIPT" --records "${WORK}/r.txt" "${CONF[@]}" --repo "$r"
    a="$(printf '%s\n' "$multi" | section "$r")"; b="$(printf '%s\n' "$output" | section "$r")"  # 末尾の空行は落ちる
    [ -n "$a" ]
    diff <(printf '%s\n' "$a") <(printf '%s\n' "$b")
  done
  output="$(printf '%s\n' "$multi" | section 全部)"
  has '| 100〜200 | 3 | 6,000（欠測 1） | 1,200 | 2 |'
  has '| 200〜400 | 2 | 10,000 | 300 | 0 |'
  has '| o/r#3 | 2 | 300 | 10,000 | 12,000 | -2,000 |'
  has '| x/y#3 | 2 | 300 | 10,000 | 12,000 | -2,000 |'
  has '| 合計 |  |  | 20,000 | 24,000 | -4,000 |'
  has '| 5 | 0.75 | 0.75 | 1.50 | 2.00 | 2.00 |'
  has '| まとめる上限 merge_line_limit | 500 | 200〜400: 2 本（少ない） | 400〜800: 0 本（少ない） | 800〜1,600: 0 本（少ない） |'
  has '| 200〜400 | 2 | 1 | 2 | -（欠測 2） | -（欠測 2） |'
}

@test "summary: through gh the line with the earliest created_at wins, whatever order gh returns" {
  mkdir -p "${WORK}/bin"
  cat > "${WORK}/bin/gh" <<'SH'
#!/usr/bin/env bash
[ "$#" -eq 4 ] && [ "$1 $2 $3" = "api --paginate --slurp" ] || { echo "$*" >> "$(dirname "$0")/unexpected"; echo "unexpected gh call: $*" >&2; exit 9; }
case "$4" in
  "repos/o/r/issues/comments?per_page=100") cat "${GH_PAGES}" ;;
  repos/o/r/issues/*/timeline\?per_page=100) printf '[[]]' ;;
  *) echo "$*" >> "$(dirname "$0")/unexpected"; echo "unexpected gh call: $*" >&2; exit 9 ;;
esac
SH
  chmod +x "${WORK}/bin/gh"
  python3 - "${FIX}/records.txt" "${WORK}/pages.json" <<'PY'
import json, sys
first = open(sys.argv[1], encoding="utf-8").readline().rstrip("\n")
later = first.replace('"impl_lines":100', '"impl_lines":5000')
json.dump([[{"body": later, "created_at": "2026-12-09T00:00:00Z"}], [{"body": first, "created_at": "2026-12-01T00:00:00Z"}]],
          open(sys.argv[2], "w", encoding="utf-8"), ensure_ascii=False)
PY
  GH_PAGES="${WORK}/pages.json" PATH="${WORK}/bin:${PATH}" run python3 "$SCRIPT" --repo o/r "${CONF[@]}"
  [ "$status" -eq 0 ]
  has '## o/r（記録 1 件）'
  has '| 100〜200 | 1 | 6,000 | 1,200 | 2 |'
  has '| 1,600 以上 | 0 | - | - | - |'
  [ ! -e "${WORK}/bin/unexpected" ]
}

@test "summary: reads the record lines from repository comments through gh and never writes" {
  mkdir -p "${WORK}/bin"
  cat > "${WORK}/bin/gh" <<'SH'
#!/usr/bin/env bash
echo "$*" >> "${GH_CALLS}"
[ "$#" -eq 4 ] && [ "$1 $2 $3" = "api --paginate --slurp" ] || { echo "$*" >> "$(dirname "$0")/unexpected"; echo "unexpected gh call: $*" >&2; exit 9; }
case "$4" in
  "repos/o/r/issues/comments?per_page=100&since=2026-11-01T00:00:00Z") cat "${GH_PAGES}" ;;
  repos/o/r/issues/*/timeline\?per_page=100) printf '[[]]' ;;
  *) echo "$*" >> "$(dirname "$0")/unexpected"; echo "unexpected gh call: $*" >&2; exit 9 ;;
esac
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
  [ ! -e "${WORK}/bin/unexpected" ]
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

# --- 版の範囲・表 5・マージ後の直し（issue #2073） ---

# 記録の鍵を差し替えた行を出す: setrec <records の行番号> <Python の dict の式>（"_drop" の鍵は消す）
setrec() {
  python3 - "${FIX}/records.txt" "$1" "$2" <<'PY'
import json, sys
lines = [l.rstrip("\n") for l in open(sys.argv[1], encoding="utf-8") if l.strip()]
pre = "develop 実績: "
rec = json.loads(lines[int(sys.argv[2]) - 1][len(pre):])
for k, v in eval(sys.argv[3]).items():
    if v == "_drop":
        rec.pop(k, None)
    else:
        rec[k] = v
print(pre + json.dumps(rec, ensure_ascii=False, separators=(",", ":")))
PY
}

# テストの一時フォルダに 3 つの commit とタグ v1（2 つ目）を持つ git の作業ツリーを作る
mkgit() {
  git_isolate_config # scratch repo に実行者の署名の強制と hook を持ち込まない（#147）
  G="${WORK}/g"
  git init -q -b main "$G"
  for i in 1 2 3; do
    git -C "$G" -c user.name=t -c user.email=t@e commit -q --allow-empty -m "c$i"
  done
  C1="$(git -C "$G" rev-parse HEAD~2)"; C2="$(git -C "$G" rev-parse HEAD~1)"; C3="$(git -C "$G" rev-parse HEAD)"
  git -C "$G" tag v1 "$C2"
}

@test "summary: old records without the version keys stay in every table when no range is given" {
  run --separate-stderr python3 "$SCRIPT" --records "${FIX}/records.txt" "${CONF[@]}"
  [ "$status" -eq 0 ]
  has '## o/r（記録 3 件）'
  ! printf '%s\n' "$stderr" | grep -qF '版が分からない' || return 1
  [ -z "$stderr" ]
}

@test "summary: table 5 shows reviews, owner messages and fixes by band after table 4" {
  {
    setrec 1 '{"owner_messages":3}'
    setrec 2 '{"owner_messages":"欠測"}'
    setrec 3 '{"owner_messages":0}'
  } > "${WORK}/r.txt"
  run python3 "$SCRIPT" --records "${WORK}/r.txt" "${CONF[@]}"
  [ "$status" -eq 0 ]
  has '### 5. 結果（実装の行数の帯ごと）'
  has '| 帯 | 本数 | 仕様レビューの中央値 | PR レビューの中央値 | 主の発言の中央値 | マージ後の直しの合計 |'
  # 100〜200: 仕様レビュー [1,2] の上側、PR レビュー [1,1]、主の発言は 3（欠測 1）、--records では直しは全部欠測
  has '| 100〜200 | 2 | 2 | 1 | 3（欠測 1） | -（欠測 2） |'
  has '| 200〜400 | 1 | 1 | 2 | 0 | -（欠測 1） |'
  has '| 20 未満 | 0 | - | - | - | - |'
  order="$(printf '%s\n' "$output" | grep -E '^### [1-5]\.' | cut -c5-6 | tr -d '\n')"
  [ "$order" = "1.2.3.4.5." ]
  # 古い記録（鍵が無い）は主の発言を欠測として数える
  run python3 "$SCRIPT" --records "${FIX}/records.txt" "${CONF[@]}"
  has '| 100〜200 | 2 | 2 | 1 | -（欠測 2） | -（欠測 2） |'
}

@test "summary: a bad harness_sha or owner_messages is skipped with or without a range" {
  {
    cat "${FIX}/records.txt"
    setrec 1 '{"record":91,"harness_sha":"abc"}'
    setrec 1 '{"record":92,"owner_messages":"many"}'
  } > "${WORK}/r.txt"
  run --separate-stderr python3 "$SCRIPT" --records "${WORK}/r.txt" "${CONF[@]}"
  [ "$status" -eq 0 ]
  has '## o/r（記録 3 件）'
  printf '%s\n' "$stderr" | grep -qxF '読み飛ばした: 数でも欠測でもない値 2 件'
  mkgit
  run --separate-stderr python3 "$SCRIPT" --records "${WORK}/r.txt" "${CONF[@]}" --harness-git "$G" --harness-to HEAD
  [ "$status" -eq 0 ]
  printf '%s\n' "$stderr" | grep -qxF '読み飛ばした: 数でも欠測でもない値 2 件'
}

@test "summary: a harness range keeps the records whose version is in it and counts the unknown versions on stderr" {
  mkgit
  {
    setrec 1 "{\"harness_sha\":\"$C1\"}"
    setrec 2 "{\"harness_sha\":\"$C2\"}"
    setrec 3 "{\"harness_sha\":\"$C3\"}"
    setrec 1 '{"record":81}'                                 # 鍵が無い古い記録
    setrec 1 '{"record":82,"harness_sha":"欠測"}'
    setrec 1 '{"record":83,"harness_sha":"0000000000000000000000000000000000000000"}'  # 範囲の外
  } > "${WORK}/r.txt"
  run --separate-stderr python3 "$SCRIPT" --records "${WORK}/r.txt" "${CONF[@]}" --harness-git "$G" --harness-from "$C2" --harness-to "$C3"
  [ "$status" -eq 0 ]
  has "版の範囲: ${C2}..${C3}"
  has '## o/r（記録 2 件）'
  has '| 200〜400 | 1 | 10,000 | 300 | 0 |'
  printf '%s\n' "$stderr" | grep -qxF '読み飛ばした: 版が分からない 2 件'
  # 範囲の行は表の前
  [ "$(printf '%s\n' "$output" | grep -nF '版の範囲:' | cut -d: -f1)" -lt "$(printf '%s\n' "$output" | grep -nF '## o/r' | cut -d: -f1)" ]
  # to だけ（タグで渡す）: to から辿れるすべて
  run --separate-stderr python3 "$SCRIPT" --records "${WORK}/r.txt" "${CONF[@]}" --harness-git "$G" --harness-to v1
  [ "$status" -eq 0 ]
  has '## o/r（記録 2 件）'
  has '| 200〜400 | 0 | - | - | - |'
  # from だけ（to の既定は HEAD）: from 自身を含む
  run --separate-stderr python3 "$SCRIPT" --records "${WORK}/r.txt" "${CONF[@]}" --harness-git "$G" --harness-from v1
  [ "$status" -eq 0 ]
  has '## o/r（記録 2 件）'
  # 期間と一緒に渡すと両方を満たす記録だけ
  run --separate-stderr python3 "$SCRIPT" --records "${WORK}/r.txt" "${CONF[@]}" --harness-git "$G" --harness-from v1 --until 2026-12-02
  [ "$status" -eq 0 ]
  has '## o/r（記録 1 件）'
}

@test "summary: without --harness-git the range is solved in the work tree holding the script" {
  head="$(git -C "$PLUGIN_DIR" rev-parse HEAD)"
  setrec 1 "{\"harness_sha\":\"$head\"}" > "${WORK}/r.txt"
  run python3 "$SCRIPT" --records "${WORK}/r.txt" "${CONF[@]}" --harness-to HEAD
  [ "$status" -eq 0 ]
  has '## o/r（記録 1 件）'
}

@test "summary: an unsolvable rev or no work tree exits 1 with a reason and no tables" {
  mkgit
  run --separate-stderr python3 "$SCRIPT" --records "${FIX}/records.txt" "${CONF[@]}" --harness-git "$G" --harness-from nosuchrev
  [ "$status" -eq 1 ]
  [ -n "$stderr" ]
  ! printf '%s\n' "$output" | grep -qF '###' || return 1
  mkdir -p "${WORK}/plain"
  run --separate-stderr python3 "$SCRIPT" --records "${FIX}/records.txt" "${CONF[@]}" --harness-git "${WORK}/plain" --harness-to HEAD
  [ "$status" -eq 1 ]
  [ -n "$stderr" ]
  ! printf '%s\n' "$output" | grep -qF '###' || return 1
}

@test "summary: fixes after merge count cross references within 14 days from GitHub, and missing when too new or unreadable" {
  mkdir -p "${WORK}/bin" "${WORK}/s"
  # gh の偽物: endpoint ごとに $WORK/s/<名前>.json を返す（無ければ失敗）。書き込みは拒む
  cat > "${WORK}/bin/gh" <<'SH'
#!/usr/bin/env bash
echo "$*" >> "${GH_CALLS}"
[ "$#" -eq 4 ] && [ "$1 $2 $3" = "api --paginate --slurp" ] || { echo "$*" >> "$(dirname "$0")/unexpected"; echo "unexpected gh call: $*" >&2; exit 9; }
case "$4" in
  "repos/o/r/issues/comments?per_page=100"|repos/o/r/issues/*/timeline\?per_page=100) ;;
  *) echo "$*" >> "$(dirname "$0")/unexpected"; echo "unexpected gh call: $*" >&2; exit 9 ;;
esac
ep="${4%%\?*}"
key="$(printf '%s' "$ep" | tr '/' '_')"
[ -e "${GH_S}/${key}.json" ] || { echo "no stub for ${key}" >&2; exit 1; }
cat "${GH_S}/${key}.json"
SH
  chmod +x "${WORK}/bin/gh"
  {
    setrec 1 '{"merged_at":"2026-11-01T00:00:00Z","prs":["https://github.com/o/r/pull/101"]}'   # 数える
    setrec 2 '{"merged_at":"2026-12-05T00:00:00Z"}'                                            # 14 日たっていない
    setrec 3 '{"merged_at":"2026-11-01T00:00:00Z"}'                                            # timeline を読めない
  } > "${WORK}/lines.txt"
  python3 - "${WORK}/lines.txt" "${WORK}/s/repos_o_r_issues_comments.json" <<'PY'
import json, sys
lines = [l.rstrip("\n") for l in open(sys.argv[1], encoding="utf-8") if l.strip()]
json.dump([[{"body": l, "created_at": "2026-12-0%dT10:00:00Z" % (i + 1)} for i, l in enumerate(lines)]],
          open(sys.argv[2], "w", encoding="utf-8"), ensure_ascii=False)
PY
  xref() { printf '{"event":"cross-referenced","source":{"type":"issue","issue":{"number":%s,"created_at":"%s","repository":{"full_name":"%s"}%s}}}' "$1" "$2" "$3" "$4"; }
  printf '[[%s,%s,%s,%s,%s,%s,%s]]' \
    "$(xref 500 2026-11-03T00:00:00Z o/r '')" \
    "$(xref 501 2026-11-03T00:00:00Z x/y '')" \
    "$(xref 502 2026-10-30T00:00:00Z o/r '')" \
    "$(xref 503 2026-11-20T00:00:00Z o/r '')" \
    "$(xref 10 2026-11-03T00:00:00Z o/r '')" \
    "$(xref 101 2026-11-03T00:00:00Z o/r ',"pull_request":{}')" \
    '{"event":"commented","created_at":"2026-11-03T00:00:00Z"}' > "${WORK}/s/repos_o_r_issues_1_timeline.json"
  printf '[[%s,%s]]' "$(xref 500 2026-11-03T00:00:00Z o/r '')" "$(xref 504 2026-11-14T23:00:00Z o/r ',"pull_request":{}')" \
    > "${WORK}/s/repos_o_r_issues_101_timeline.json"
  printf '[[]]' > "${WORK}/s/repos_o_r_issues_2_timeline.json"
  printf '[[]]' > "${WORK}/s/repos_o_r_issues_102_timeline.json"
  GH_CALLS="${WORK}/calls" GH_S="${WORK}/s" PATH="${WORK}/bin:${PATH}" DEVELOP_RECORD_SUMMARY_NOW=2026-12-10T00:00:00Z \
    run python3 "$SCRIPT" --repo o/r "${CONF[@]}"
  [ "$status" -eq 0 ]
  # #1: 500 と 504 の 2 件（501 は別リポジトリ、502 はマージ前、503 は 14 日より後、10 は epic、101 は自分の PR）。#2 は 14 日たっていない
  has '| 100〜200 | 2 | 2 | 1 | -（欠測 2） | 2（欠測 1） |'
  # #3 は timeline を読めない
  has '| 200〜400 | 1 | 1 | 2 | -（欠測 1） | -（欠測 1） |'
  grep -qF 'repos/o/r/issues/1/timeline' "${WORK}/calls"
  ! grep -qF 'repos/o/r/issues/2/timeline' "${WORK}/calls" || return 1
  [ ! -e "${WORK}/bin/unexpected" ]
}

# レビュー指摘 F3: harness_sha は 40 桁の 16 進（大文字も可）か欠測だけ。末尾の改行は通さない。範囲との照合は小文字で
@test "summary: harness_sha with a trailing newline is skipped, and an upper-case sha is kept and matched in the range" {
  mkgit
  upper="$(printf '%s' "$C3" | tr 'a-f' 'A-F')"
  {
    setrec 1 "{\"harness_sha\":\"$C3\\n\"}"
    setrec 2 "{\"harness_sha\":\"$upper\"}"
    setrec 3 "{\"harness_sha\":\"$C3\"}"
  } > "${WORK}/r.txt"
  run --separate-stderr python3 "$SCRIPT" --records "${WORK}/r.txt" "${CONF[@]}"
  [ "$status" -eq 0 ]
  has '## o/r（記録 2 件）'
  printf '%s\n' "$stderr" | grep -qxF '読み飛ばした: 数でも欠測でもない値 1 件'
  run --separate-stderr python3 "$SCRIPT" --records "${WORK}/r.txt" "${CONF[@]}" --harness-git "$G" --harness-from "$C3" --harness-to "$C3"
  [ "$status" -eq 0 ]
  has '## o/r（記録 2 件）'
  printf '%s\n' "$stderr" | grep -qxF '読み飛ばした: 数でも欠測でもない値 1 件'
}

# レビュー指摘 F5: 空の --harness-to は rev を解けないものとして exit 1（省略したときだけ HEAD）
@test "summary: an empty --harness-to or --harness-from exits 1 with no tables" {
  mkgit
  run --separate-stderr python3 "$SCRIPT" --records "${FIX}/records.txt" "${CONF[@]}" --harness-git "$G" --harness-to ''
  [ "$status" -eq 1 ]
  [ -n "$stderr" ]
  ! printf '%s\n' "$output" | grep -qF '###' || return 1
  run --separate-stderr python3 "$SCRIPT" --records "${FIX}/records.txt" "${CONF[@]}" --harness-git "$G" --harness-from ''
  [ "$status" -eq 1 ]
  [ -n "$stderr" ]
  ! printf '%s\n' "$output" | grep -qF '###' || return 1
}

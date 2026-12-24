#!/usr/bin/env bats
#
# develop-record.py write（issue #1964）— 最後の PR のマージを見届けたら、記録先に `develop 実績: ` ＋ 1 行の JSON を 1 件だけ残す。
# 手順書（SKILL.md「ループの終わり」・epic-loop.md 手順 4・epic-granularity.md）が呼ぶことも確かめる。
# spec: specs/dev-workflow-develop-record.md
# テスト名は ASCII のみ（bats はマルチバイトのテスト名を扱えない）。

bats_require_minimum_version 1.5.0

setup() {
  export LC_ALL=C.UTF-8
  PLUGIN_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  SCRIPT="${PLUGIN_DIR}/scripts/develop-record.py"
  WORK="$(cd "$BATS_TEST_TMPDIR" && pwd -P)"
  STUB="${WORK}/stub"
  mkdir -p "${WORK}/bin" "$STUB"

  # gh のスタブ: 引数の repos/... の / を _ にした名前の $STUB/<名前>.json を出す（? 以降は捨てる）。
  # <名前>.404 があれば HTTP 404 で exit 1。POST（--input）は標準入力を $STUB/posted.json に書く
  cat > "${WORK}/bin/gh" <<'SH'
#!/usr/bin/env bash
echo "$*" >> "${GH_STUB}/calls"
ep=""; post=0
for a in "$@"; do
  case "$a" in repos/*) ep="$a" ;; --input|POST) post=1 ;; esac
done
ep="${ep%%\?*}"
if [ "$post" = 1 ]; then
  cat > "${GH_STUB}/posted.json"
  echo '{"html_url":"https://github.com/o/r/issues/7#issuecomment-1"}'
  exit 0
fi
key="$(printf '%s' "$ep" | tr '/' '_')"
if [ -e "${GH_STUB}/${key}.404" ]; then echo "gh: Not Found (HTTP 404)" >&2; exit 1; fi
[ -e "${GH_STUB}/${key}.json" ] || { echo "no stub for ${key}" >&2; exit 1; }
cat "${GH_STUB}/${key}.json"
SH
  chmod +x "${WORK}/bin/gh"
  # pr-token-measure.sh の代わり: $MEASURE_OUT を出して $MEASURE_EXIT で終わる。呼ばれたら印を残す
  cat > "${WORK}/bin/measure" <<'SH'
#!/usr/bin/env bash
echo "$*" > "${GH_STUB}/measure-called"
printf '%s\n' "${MEASURE_OUT}"
exit "${MEASURE_EXIT:-0}"
SH
  chmod +x "${WORK}/bin/measure"
  export GH_STUB="$STUB" PATH="${WORK}/bin:${PATH}"
  export DEVELOP_RECORD_MEASURE_CMD="${WORK}/bin/measure"
  export MEASURE_OUT='{"claude_tokens":5000,"codex_tokens":700,"unresolved":0,"codex_unresolved":0}' MEASURE_EXIT=2

  # 作業リポジトリ（origin は o/r）
  REPO="${WORK}/repo"
  git init -q -b main "$REPO"
  git -C "$REPO" remote add origin https://github.com/o/r.git
  OTHER="${WORK}/other"
  git init -q -b main "$OTHER"
  cd "$REPO"

  # GitHub の中身
  stub repos_o_r_pulls_201 '{"number":201,"html_url":"https://github.com/o/r/pull/201","merged_at":"2026-12-05T10:00:00Z","head":{"ref":"feat/7"}}'
  stub repos_o_r_pulls_200 '{"number":200,"html_url":"https://github.com/o/r/pull/200","merged_at":"2026-12-04T10:00:00Z","head":{"ref":"feat/7"}}'
  stub repos_o_r_pulls_199 '{"number":199,"html_url":"https://github.com/o/r/pull/199","merged_at":null,"state":"closed","head":{"ref":"feat/7"}}'
  stub repos_o_r_pulls_201_files '[[{"filename":"src/a.sh","additions":10,"deletions":5},{"filename":"tests/x.bats","additions":20,"deletions":0}]]'
  stub repos_o_r_pulls_200_files '[[{"filename":"lib/b.py","additions":30,"deletions":10},{"filename":"plugins/dev-workflow/changes/7.md","additions":3,"deletions":0}]]'
  stub repos_o_r_pulls_199_files '[[{"filename":"lib/c.py","additions":999,"deletions":0}]]'
  stub repos_o_r_issues_7 '{"number":7,"body":"## 概要\n体験: 一覧を見る、詳細を見る\n実装の見積もり: 120 行\n"}'
  stub repos_o_r_issues_7_parent '{"number":10}'
  stub repos_o_r_issues_7_comments '[[{"body":"仕様化判断: する","author_association":"OWNER","created_at":"2026-12-01T00:00:00Z"},{"body":"仕様レビュー: REQUEST_CHANGES\nx","author_association":"OWNER","created_at":"2026-12-01T01:00:00Z"},{"body":"仕様レビュー: APPROVE","author_association":"OWNER","created_at":"2026-12-01T02:00:00Z"},{"body":"PR の区切り: 1 本目\nPR: https://github.com/o/r/pull/200\nきっかけ: 実装の差分、待ち\n区切りの commit: abc","author_association":"OWNER","created_at":"2026-12-02T00:00:00Z"},{"body":"PR の区切り: 2 本目\nPR: https://github.com/o/r/pull/199\nきっかけ: main の変更","author_association":"OWNER","created_at":"2026-12-03T00:00:00Z"}]]'
  stub repos_o_r_issues_201_comments '[[{"body":"レビュー重量: 標準\n…"},{"body":"関係ない"},{"body":"レビュー重量: 重い"}]]'
  stub repos_o_r_issues_200_comments '[[{"body":"レビュー重量: 軽い"}]]'

  # 会話ログ: 本体のトランスクリプトとサブエージェントのトランスクリプト
  PROJ="${WORK}/projects"
  export CLAUDE_PROJECTS_DIR="$PROJ"
  mkdir -p "${PROJ}/p/s1/subagents"
  {
    line false feat/7 "$REPO" 2026-12-05T09:00:00.000Z r1
    line false feat/7 "$REPO" 2026-12-05T09:00:00.000Z r1
    line false feat/7 "$REPO" 2026-12-05T09:01:40.000Z r2
    line false feat/7 "$REPO" 2026-12-05T09:13:20.000Z r3
    line false other "$REPO" 2026-12-05T09:05:00.000Z r4
    line false feat/7 "$OTHER" 2026-12-05T09:06:00.000Z r5
    line false feat/7 "" 2026-12-05T09:07:00.000Z r6
    echo 'not json'
  } > "${PROJ}/p/s1.jsonl"
  line true feat/7 "$REPO" 2026-12-05T09:14:10.000Z r7 > "${PROJ}/p/s1/subagents/agent-a.jsonl"
}

stub() { printf '%s' "$2" > "${STUB}/$1.json"; }

# line <sidechain> <branch> <cwd> <timestamp> <requestId> — usage は 1+2+3+4=10（サイドチェーンは 1000）
line() {
  python3 - "$@" <<'PY'
import json, sys
side, branch, cwd, ts, rid = sys.argv[1:6]
side = side == "true"
u = {"input_tokens": 1000, "cache_creation_input_tokens": 0, "cache_read_input_tokens": 0, "output_tokens": 0} if side else \
    {"input_tokens": 1, "cache_creation_input_tokens": 2, "cache_read_input_tokens": 3, "output_tokens": 4}
d = {"type": "assistant", "isSidechain": side, "gitBranch": branch, "timestamp": ts, "requestId": rid,
     "message": {"id": rid, "usage": u}}
if cwd:
    d["cwd"] = cwd
print(json.dumps(d))
PY
}

posted() { python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["body"])' "${STUB}/posted.json"; }
val() { posted | python3 -c 'import json,sys;b=sys.stdin.read();print(json.dumps(json.loads(b.split(": ",1)[1])[sys.argv[1]],ensure_ascii=False))' "$1"; }

@test "write: posts one comment whose single line is the prefix and the JSON with the fixed keys" {
  run python3 "$SCRIPT" write --repo o/r --record 7 --pr https://github.com/o/r/pull/201
  [ "$status" -eq 0 ]
  body="$(posted)"
  [ "$(printf '%s' "$body" | wc -l | tr -d ' ')" = 0 ]
  case "$body" in "develop 実績: {"*) ;; *) false ;; esac
  keys="$(posted | python3 -c 'import json,sys;print(" ".join(json.loads(sys.stdin.read().split(": ",1)[1]).keys()))')"
  [ "$keys" = "v repo record epic merged_at prs estimate_lines experiences impl_lines total_lines pr_count tokens_main tokens_sub tokens_codex active_sec idle_sec idle_count spec_reviews pr_reviews splits harness_sha owner_messages" ]
  [ "$(val v)" = 1 ]
  [ "$(val repo)" = '"o/r"' ]
  [ "$(val record)" = 7 ]
  [ "$(val epic)" = 10 ]
  [ "$(val merged_at)" = '"2026-12-05T10:00:00Z"' ]
}

@test "write: prs are the merged split PRs and the last PR, and lines skip the excluded paths" {
  run python3 "$SCRIPT" write --repo o/r --record 7 --pr https://github.com/o/r/pull/201
  [ "$status" -eq 0 ]
  [ "$(val prs)" = '["https://github.com/o/r/pull/200", "https://github.com/o/r/pull/201"]' ]
  [ "$(val pr_count)" = 2 ]
  [ "$(val impl_lines)" = 55 ]
  [ "$(val total_lines)" = 78 ]
}

@test "write: splits count every trigger word including the closed split PR" {
  run python3 "$SCRIPT" write --repo o/r --record 7 --pr https://github.com/o/r/pull/201
  [ "$status" -eq 0 ]
  [ "$(val splits)" = '{"待ち": 1, "実装の差分": 1, "main の変更": 1, "PR トークン上限": 0, "段の切れ目": 0}' ]
}

@test "write: estimate, experiences and review counts come from the record and the PRs" {
  run python3 "$SCRIPT" write --repo o/r --record 7 --pr https://github.com/o/r/pull/201
  [ "$status" -eq 0 ]
  [ "$(val estimate_lines)" = 120 ]
  [ "$(val experiences)" = 2 ]
  [ "$(val spec_reviews)" = 2 ]
  [ "$(val pr_reviews)" = 3 ]
}

@test "write: tokens come from pr-token-measure and the main transcript, time from all matching responses" {
  run python3 "$SCRIPT" write --repo o/r --record 7 --pr https://github.com/o/r/pull/201
  [ "$status" -eq 0 ]
  [ "$(val tokens_sub)" = 5000 ]
  [ "$(val tokens_codex)" = 700 ]
  # 本体の応答 r1・r2・r3 だけ（r1 は 2 行あるが 1 回）。別ブランチ・別リポジトリ・作業ディレクトリ無し・サイドチェーンは数えない
  [ "$(val tokens_main)" = 30 ]
  # 時刻 0・100・800・850 秒: 100 と 50 が動いていた時間、700 が止まっていた時間
  [ "$(val active_sec)" = 150 ]
  [ "$(val idle_sec)" = 700 ]
  [ "$(val idle_count)" = 1 ]
  grep -qF -- '--repo o/r 7' "${STUB}/measure-called"
}

@test "write: measurement failure or unresolved parts become missing, not zero" {
  MEASURE_EXIT=1 MEASURE_OUT='{"error":"x"}' run python3 "$SCRIPT" write --repo o/r --record 7 --pr https://github.com/o/r/pull/201
  [ "$status" -eq 0 ]
  [ "$(val tokens_sub)" = '"欠測"' ]
  [ "$(val tokens_codex)" = '"欠測"' ]
  rm -f "${STUB}/posted.json"
  MEASURE_EXIT=0 MEASURE_OUT='{"claude_tokens":5000,"codex_tokens":700,"unresolved":1,"codex_unresolved":0}' \
    run python3 "$SCRIPT" write --repo o/r --record 7 --pr https://github.com/o/r/pull/201
  [ "$(val tokens_sub)" = '"欠測"' ]
  [ "$(val tokens_codex)" = 700 ]
  rm -f "${STUB}/posted.json"
  MEASURE_EXIT=0 MEASURE_OUT='{"claude_tokens":5000,"codex_tokens":700,"unresolved":0,"codex_unresolved":2}' \
    run python3 "$SCRIPT" write --repo o/r --record 7 --pr https://github.com/o/r/pull/201
  [ "$(val tokens_sub)" = 5000 ]
  [ "$(val tokens_codex)" = '"欠測"' ]
}

@test "write: no matching transcript makes the main tokens and the times missing" {
  rm -rf "${PROJ:?}/p"
  run python3 "$SCRIPT" write --repo o/r --record 7 --pr https://github.com/o/r/pull/201
  [ "$status" -eq 0 ]
  for k in tokens_main active_sec idle_sec idle_count; do [ "$(val "$k")" = '"欠測"' ]; done
}

@test "write: run outside a clone of the repo marks the log-based values missing and keeps the GitHub ones" {
  cd "$OTHER"
  run python3 "$SCRIPT" write --repo o/r --record 7 --pr https://github.com/o/r/pull/201
  [ "$status" -eq 0 ]
  for k in tokens_main tokens_sub tokens_codex active_sec idle_sec idle_count; do [ "$(val "$k")" = '"欠測"' ]; done
  [ "$(val impl_lines)" = 55 ]
  [ "$(val estimate_lines)" = 120 ]
  [ ! -e "${STUB}/measure-called" ]
}

@test "write: a different origin or a directory outside any repository marks the log-based values missing" {
  git -C "$OTHER" remote add origin https://github.com/x/y.git
  mkdir -p "${WORK}/plain"
  for d in "$OTHER" "${WORK}/plain"; do
    rm -f "${STUB}/posted.json" "${STUB}/measure-called"
    cd "$d"
    run python3 "$SCRIPT" write --repo o/r --record 7 --pr https://github.com/o/r/pull/201
    [ "$status" -eq 0 ]
    for k in tokens_main tokens_sub tokens_codex active_sec idle_sec idle_count owner_messages; do
      [ "$(val "$k")" = '"欠測"' ]
    done
    [ "$(val impl_lines)" = 55 ]
    [ ! -e "${STUB}/measure-called" ]
  done
}

@test "write: an existing record line prints skipped, exits 0 and posts nothing" {
  stub repos_o_r_issues_7_comments '[[{"body":"develop 実績: {\"v\":1}","author_association":"MEMBER","created_at":"2026-12-05T11:00:00Z"}]]'
  run python3 "$SCRIPT" write --repo o/r --record 7 --pr https://github.com/o/r/pull/201
  [ "$status" -eq 0 ]
  [ "$output" = skipped ]
  [ ! -e "${STUB}/posted.json" ]
}

@test "write: an unmerged last PR exits 1 with the reason and posts nothing" {
  run --separate-stderr python3 "$SCRIPT" write --repo o/r --record 7 --pr https://github.com/o/r/pull/199
  [ "$status" -eq 1 ]
  printf '%s' "$stderr" | grep -qF 'マージされていない'
  [ ! -e "${STUB}/posted.json" ]
}

@test "write: without the experience line a child of an epic gets missing and a lone record gets one" {
  stub repos_o_r_issues_7 '{"number":7,"body":"no lines"}'
  run python3 "$SCRIPT" write --repo o/r --record 7 --pr https://github.com/o/r/pull/201
  [ "$status" -eq 0 ]
  [ "$(val experiences)" = '"欠測"' ]
  [ "$(val estimate_lines)" = '"欠測"' ]
  rm -f "${STUB}/posted.json" "${STUB}/repos_o_r_issues_7_parent.json"
  touch "${STUB}/repos_o_r_issues_7_parent.404"
  run python3 "$SCRIPT" write --repo o/r --record 7 --pr https://github.com/o/r/pull/201
  [ "$status" -eq 0 ]
  [ "$(val epic)" = null ]
  [ "$(val experiences)" = 1 ]
  [ "$(val estimate_lines)" = '"欠測"' ]
}

@test "write: experience and estimate lines are read in list, full-width colon and backtick forms" {
  local body
  for body in \
    '- 体験: 一覧を見る、詳細を見る\n- 実装の見積もり: 120 行' \
    '* 体験: 一覧を見る、詳細を見る\r\n* 実装の見積もり: 120 行\r\n' \
    '体験：一覧を見る、詳細を見る\n実装の見積もり：120 行' \
    '`体験: 一覧を見る、詳細を見る`\n`実装の見積もり: 120 行`' \
    '- `体験: 一覧を見る、詳細を見る`\n- `実装の見積もり: 120 行`'
  do
    rm -f "${STUB}/posted.json"
    stub repos_o_r_issues_7 "{\"number\":7,\"body\":\"${body}\"}"
    run python3 "$SCRIPT" write --repo o/r --record 7 --pr https://github.com/o/r/pull/201
    [ "$status" -eq 0 ]
    echo "body=${body} $(val experiences) $(val estimate_lines)"
    [ "$(val experiences)" = 2 ]
    [ "$(val estimate_lines)" = 120 ]
  done
}

@test "write: an empty experience or estimate line does not take the next line as its value" {
  stub repos_o_r_issues_7 '{"number":7,"body":"- 体験:\r\n実装の見積もり:\r\n99 行\r\n- 実装の見積もり: 120 行\r\n- 体験: 一覧を見る、詳細を見る\r\n"}'
  run python3 "$SCRIPT" write --repo o/r --record 7 --pr https://github.com/o/r/pull/201
  [ "$status" -eq 0 ]
  [ "$(val experiences)" = 2 ]
  [ "$(val estimate_lines)" = 120 ]
}

@test "write: a Draft PR record writes to that PR with its own number" {
  stub repos_o_r_issues_201 '{"number":201,"body":"受け入れ条件","pull_request":{}}'
  touch "${STUB}/repos_o_r_issues_201_parent.404"
  stub repos_o_r_issues_201_comments '[[{"body":"レビュー重量: 標準"}]]'
  run python3 "$SCRIPT" write --repo o/r --record 201 --pr https://github.com/o/r/pull/201
  [ "$status" -eq 0 ]
  [ "$(val record)" = 201 ]
  [ "$(val prs)" = '["https://github.com/o/r/pull/201"]' ]
  [ "$(val experiences)" = 1 ]
  grep -qF 'repos/o/r/issues/201/comments' "${STUB}/calls"
}

@test "write: comments by others than owner, member or collaborator are not read" {
  python3 - "${STUB}/repos_o_r_issues_7_comments.json" <<'PY2'
import json, sys
p = sys.argv[1]
pages = json.load(open(p, encoding="utf-8"))
pages[0] += [
  {"body": "develop 実績: {\"v\":1}", "author_association": "NONE"},
  {"body": "PR の区切り: 3 本目\nPR: https://github.com/o/r/pull/198\nきっかけ: 段の切れ目", "author_association": "CONTRIBUTOR"},
  {"body": "仕様レビュー: APPROVE", "author_association": "NONE"},
]
json.dump(pages, open(p, "w", encoding="utf-8"), ensure_ascii=False)
PY2
  stub repos_o_r_pulls_198 '{"number":198,"html_url":"https://github.com/o/r/pull/198","merged_at":"2026-12-04T10:00:00Z","head":{"ref":"feat/7"}}'
  run python3 "$SCRIPT" write --repo o/r --record 7 --pr https://github.com/o/r/pull/201
  [ "$status" -eq 0 ]
  [ -e "${STUB}/posted.json" ]
  [ "$(val prs)" = '["https://github.com/o/r/pull/200", "https://github.com/o/r/pull/201"]' ]
  [ "$(val spec_reviews)" = 2 ]
  [ "$(val splits)" = '{"待ち": 1, "実装の差分": 1, "main の変更": 1, "PR トークン上限": 0, "段の切れ目": 0}' ]
}

@test "write: a split PR in another repository is dropped with a line on stderr" {
  sed -i.bak 's#https://github.com/o/r/pull/200#https://github.com/evil/big/pull/200#' "${STUB}/repos_o_r_issues_7_comments.json" && rm "${STUB}/repos_o_r_issues_7_comments.json.bak"
  stub repos_evil_big_pulls_200 '{"number":200,"html_url":"https://github.com/evil/big/pull/200","merged_at":"2026-12-04T10:00:00Z","head":{"ref":"feat/7"}}'
  run --separate-stderr python3 "$SCRIPT" write --repo o/r --record 7 --pr https://github.com/o/r/pull/201
  [ "$status" -eq 0 ]
  printf '%s' "$stderr" | grep -qF 'https://github.com/evil/big/pull/200'
  [ "$(val prs)" = '["https://github.com/o/r/pull/201"]' ]
  ! grep -qF 'repos/evil/big' "${STUB}/calls" || return 1
}

@test "write: PR URLs and repo names outside the GitHub name characters or with dot segments are rejected" {
  for u in https://github.com/../r/pull/201 https://github.com/o/./pull/201 'https://github.com/o%2f/r/pull/201'; do
    run python3 "$SCRIPT" write --repo o/r --record 7 --pr "$u"
    [ "$status" -eq 1 ]
  done
  run python3 "$SCRIPT" write --repo o/.. --record 7 --pr https://github.com/o/r/pull/201
  [ "$status" -eq 1 ]
  [ ! -e "${STUB}/posted.json" ]
}

@test "procedure: the loop end calls develop-record.py write before mark and goes on when it fails" {
  # #2077: ループの終わりは references/loop-end.md へ移した
  sec="$(cat "${PLUGIN_DIR}/skills/develop/references/loop-end.md")"
  printf '%s' "$sec" | grep -qF 'scripts/develop-record.py write --repo <owner/repo> --record <記録先番号> --pr <最後の PR の URL>'
  printf '%s' "$sec" | grep -qF '区切りの PR（最初の参照が `Refs`）のマージでは呼ばない'
  printf '%s' "$sec" | grep -qF '記録先が Draft PR ならその PR の番号と URL で呼ぶ'
  printf '%s' "$sec" | grep -qF '記録先が Draft PR のときは `epic-dispatch.sh mark <done|waiting>` を呼ばない'
  printf '%s' "$sec" | grep -qF '止まらずに'
  # 記録の行が mark の行より前にある
  rec_line="$(printf '%s\n' "$sec" | grep -nF 'develop-record.py write' | head -1 | cut -d: -f1)"
  mark_line="$(printf '%s\n' "$sec" | grep -nF 'epic-dispatch.sh mark <done|waiting>' | head -1 | cut -d: -f1)"
  [ "$rec_line" -lt "$mark_line" ]
}

@test "procedure: the epic parent records a completed child in step 4" {
  f="${PLUGIN_DIR}/skills/develop/references/epic-loop.md"
  step4="$(awk '/^4\. `closed <N>\.\.\.`/{reading=1; print; next} reading && /^[^[:space:]]/{exit} reading' "$f")"
  printf '%s' "$step4" | grep -qF 'develop-record.py write --repo <子のリポジトリ> --record <N> --pr <URL>'
  printf '%s' "$step4" | grep -qF 'completed ごとに `gh pr list'
  printf '%s' "$step4" | grep -qF 'exit 1 はエピックに 1 行残して続ける'
  printf '%s' "$step4" | grep -qF '子を閉じた PR が無い子（PR を伴わない調査・主が手で閉じた子）では `write` を呼ばず、区切りの PR（`Refs`）の URL も渡さない'
}

@test "procedure: the subagent epic parent records a merged child" {
  f="${PLUGIN_DIR}/skills/develop/references/epic-subagent.md"
  line="$(grep -F '子 #N マージ → 残り k 件' "$f")"
  printf '%s' "$line" | grep -qF 'develop-record.py write --repo <owner/repo> --record <N> --pr <子を閉じた PR の URL>'
  printf '%s' "$line" | grep -qF 'exit 1'
}

@test "procedure: epic-granularity.md says how to revisit the two numbers" {
  f="${PLUGIN_DIR}/skills/develop/references/epic-granularity.md"
  sec="$(awk '/^### 2 つの数字を決め直す/{p=1;next} /^##/{p=0} p' "$f")"
  [ -n "$sec" ]
  for w in develop-record-summary.py merge_line_limit merge_line_limit_source merge_line_limit_basis impl_lines_limit revisit '表 3'; do
    printf '%s' "$sec" | grep -qF -- "$w"
  done
}

# --- 版と主の発言の数（issue #2073） ---

# 会話ログの 1 行を作る: ulog <JSON の dict を返す Python の式>（変数 B=feat/7、R=${REPO}、O=${OTHER} を使える）
ulog() {
  python3 - "$REPO" "$OTHER" "$1" <<'PY'
import json, sys
R, O, expr = sys.argv[1], sys.argv[2], sys.argv[3]
B = "feat/7"
def u(text, **kw):
    d = {"type": "user", "isSidechain": False, "gitBranch": B, "cwd": R, "timestamp": "2026-12-05T09:00:00.000Z",
         "message": {"role": "user", "content": text}}
    d.update(kw)
    return {k: v for k, v in d.items() if v is not None}
def q(prompt, kind="human", **kw):
    d = {"type": "attachment", "isSidechain": False, "timestamp": "2026-12-05T09:00:00.000Z",
         "attachment": {"type": "queued_command", "commandMode": "prompt", "prompt": prompt, "origin": {"kind": kind}}}
    d.update(kw)
    return d
print(json.dumps(eval(expr)))
PY
}

# 開発用の clone や worktree から動く write: プラグインの根の作業ツリーの HEAD
@test "write: harness_sha is the HEAD of the git work tree that holds the plugin" {
  run python3 "$SCRIPT" write --repo o/r --record 7 --pr https://github.com/o/r/pull/201
  [ "$status" -eq 0 ]
  head="$(git -C "$PLUGIN_DIR" rev-parse HEAD)"
  [ "$(val harness_sha)" = "\"${head}\"" ]
  ! grep -qF '/commits/' "${STUB}/calls" || return 1
}

# キャッシュから動く write: known_marketplaces.json の source で短い SHA を 40 桁に直す
cache_plugin() {
  CONF_DIR="${WORK}/conf"
  CACHED="${CONF_DIR}/plugins/cache/mk/dev-workflow/abc1234"
  mkdir -p "${CACHED}/scripts" "${CACHED}/references"
  cp "$SCRIPT" "${CACHED}/scripts/"
  cp "${PLUGIN_DIR}/references/pr-split-thresholds.json" "${CACHED}/references/"
  printf '%s' '{"mk":{"source":{"source":"github","repo":"h/arn"},"installLocation":"/x"}}' > "${CONF_DIR}/plugins/known_marketplaces.json"
  export CLAUDE_CONFIG_DIR="$CONF_DIR"
}

@test "write: harness_sha from the plugin cache is resolved to 40 digits through the marketplace source" {
  cache_plugin
  stub repos_h_arn_commits_abc1234 '{"sha":"abc1234def5678901234567890abcdef12345678"}'
  run python3 "${CACHED}/scripts/develop-record.py" write --repo o/r --record 7 --pr https://github.com/o/r/pull/201
  [ "$status" -eq 0 ]
  [ "$(val harness_sha)" = '"abc1234def5678901234567890abcdef12345678"' ]
  grep -qF 'repos/h/arn/commits/abc1234' "${STUB}/calls"
}

@test "write: harness_sha is missing when neither the cache nor git gives 40 hex digits, and the rest is written" {
  cache_plugin
  # GitHub で引けない
  run python3 "${CACHED}/scripts/develop-record.py" write --repo o/r --record 7 --pr https://github.com/o/r/pull/201
  [ "$status" -eq 0 ]
  [ "$(val harness_sha)" = '"欠測"' ]
  [ "$(val impl_lines)" = 55 ]
  # 40 桁の 16 進でない
  rm -f "${STUB}/posted.json"
  stub repos_h_arn_commits_abc1234 '{"sha":"not-a-sha"}'
  run python3 "${CACHED}/scripts/develop-record.py" write --repo o/r --record 7 --pr https://github.com/o/r/pull/201
  [ "$status" -eq 0 ]
  [ "$(val harness_sha)" = '"欠測"' ]
  # キャッシュの形でも git の作業ツリーでもない
  rm -f "${STUB}/posted.json"
  LOOSE="${WORK}/loose/dev-workflow"
  mkdir -p "${LOOSE}/scripts" "${LOOSE}/references"
  cp "$SCRIPT" "${LOOSE}/scripts/"
  cp "${PLUGIN_DIR}/references/pr-split-thresholds.json" "${LOOSE}/references/"
  run python3 "${LOOSE}/scripts/develop-record.py" write --repo o/r --record 7 --pr https://github.com/o/r/pull/201
  [ "$status" -eq 0 ]
  [ "$(val harness_sha)" = '"欠測"' ]
  [ "$(val estimate_lines)" = 120 ]
}

@test "write: owner_messages counts owner lines on the matching branch and drops the first input of the session" {
  {
    ulog 'u("please build it")'                                   # 最初の人の入力（主の発言として数え、1 を引く）
    ulog 'u("one more thing")'                                    # 数える
    ulog 'u([{"type":"tool_result","tool_use_id":"t","content":"x"}])'
    ulog 'u("meta", isMeta=True)'
    ulog 'u("summary", isCompactSummary=True)'
    ulog 'u("<bash-stdout>ok</bash-stdout>")'
    ulog 'u("Another Claude session sent a message: hi")'
    ulog 'u("親エピック #10 の返事です")'
    ulog 'u("not a person", origin={"kind":"task-notification"})'
    ulog 'q("queued while busy")'                                 # 前の行の文脈（feat/7・作業リポジトリ）で数える
    ulog 'q("queued by a tool", kind="task-notification")'
    ulog 'u("on another branch", gitBranch="other", origin={"kind":"human"})'
    ulog 'q("queued on another branch")'                          # 直前の文脈が別ブランチなので数えない
    ulog 'u("in another repo", cwd=O, origin={"kind":"human"})'
    ulog 'u("sidechain", isSidechain=True)'
  } > "${PROJ}/p/s2.jsonl"
  run python3 "$SCRIPT" write --repo o/r --record 7 --pr https://github.com/o/r/pull/201
  [ "$status" -eq 0 ]
  [ "$(val owner_messages)" = 2 ]
}

@test "write: owner_messages subtracts nothing when the first input is not counted, and a line with no context before it is not counted" {
  {
    ulog 'u("親エピック #10 の子として起動します")'                   # 最初の人の入力だが主の発言ではない
    ulog 'u("real owner line", origin={"kind":"human"})'           # 数える
  } > "${PROJ}/p/s3.jsonl"
  {
    ulog 'q("queued with no context before it")'                  # 最初の人の入力。文脈が前に無いので数えない
    ulog 'u("second line", origin={"kind":"human"})'               # 数える
  } > "${PROJ}/p/s4.jsonl"
  run python3 "$SCRIPT" write --repo o/r --record 7 --pr https://github.com/o/r/pull/201
  [ "$status" -eq 0 ]
  [ "$(val owner_messages)" = 2 ]
}

@test "write: a channel line among the matching lines makes owner_messages missing" {
  {
    ulog 'u("start")'
    ulog 'u("<channel source=\"d\" user_id=\"1\">\nhi\n</channel>", origin={"kind":"channel","server":"d"}, isMeta=True)'
  } > "${PROJ}/p/s2.jsonl"
  run python3 "$SCRIPT" write --repo o/r --record 7 --pr https://github.com/o/r/pull/201
  [ "$status" -eq 0 ]
  [ "$(val owner_messages)" = '"欠測"' ]
}

@test "write: owner_messages is missing with no matching response or outside a clone of the repo" {
  ulog 'u("start")' > "${PROJ}/p/s2.jsonl"
  rm -f "${PROJ}/p/s1.jsonl"
  run python3 "$SCRIPT" write --repo o/r --record 7 --pr https://github.com/o/r/pull/201
  [ "$status" -eq 0 ]
  [ "$(val owner_messages)" = '"欠測"' ]
  rm -f "${STUB}/posted.json"
  cd "$OTHER"
  run python3 "$SCRIPT" write --repo o/r --record 7 --pr https://github.com/o/r/pull/201
  [ "$status" -eq 0 ]
  [ "$(val owner_messages)" = '"欠測"' ]
}

# レビュー指摘 F1: 画像付きの最初の依頼も最初の人の入力として引く（本文の判定は数える側だけで使う）
@test "write: a first request with an image is the first input of the session and the next owner line is counted" {
  {
    ulog 'u([{"type":"text","text":"please build it"},{"type":"image","source":{"type":"base64","media_type":"image/png","data":"AA=="}}])'
    ulog 'u("one more thing")'                                    # 数える
  } > "${PROJ}/p/s2.jsonl"
  run python3 "$SCRIPT" write --repo o/r --record 7 --pr https://github.com/o/r/pull/201
  [ "$status" -eq 0 ]
  [ "$(val owner_messages)" = 1 ]
}

# レビュー指摘 F2: 会話ログは改行（\n）だけで行に割る。本文の U+2028 などで割らない
@test "write: a raw U+2028 inside a user line or a response does not split the transcript line" {
  rm -f "${PROJ}/p/s1.jsonl"
  python3 - "$REPO" > "${PROJ}/p/s2.jsonl" <<'PY'
import json, sys
R = sys.argv[1]
def u(text):
    return {"type": "user", "isSidechain": False, "gitBranch": "feat/7", "cwd": R, "timestamp": "2026-12-05T09:00:00.000Z",
            "message": {"role": "user", "content": text}}
a = {"type": "assistant", "isSidechain": False, "gitBranch": "feat/7", "cwd": R, "timestamp": "2026-12-05T09:01:00.000Z",
     "requestId": "r9", "message": {"id": "r9", "content": [{"type": "text", "text": "a b\x85c"}],
     "usage": {"input_tokens": 1, "cache_creation_input_tokens": 2, "cache_read_input_tokens": 3, "output_tokens": 4}}}
for d in (u("start"), u("more text end"), a):
    print(json.dumps(d, ensure_ascii=False))
PY
  grep -qF "$(printf '\342\200\250')" "${PROJ}/p/s2.jsonl"
  run python3 "$SCRIPT" write --repo o/r --record 7 --pr https://github.com/o/r/pull/201
  [ "$status" -eq 0 ]
  [ "$(val owner_messages)" = 1 ]
  [ "$(val tokens_main)" = 10 ]
}

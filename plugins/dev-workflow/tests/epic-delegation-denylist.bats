#!/usr/bin/env bats
# エピックの禁止の一覧（#2018・#2124）。プリセットの項目が禁止事項の正本と一致すること、PR のリスク許容の止まりを
# 自動の判断が通さない歯止め（#2009）、マージの入力文が一覧の確認の行を渡すことを確かめる。
# 手順書の決まり（聖域の範囲・主の承認）を読んだ動きは evals/ のお題で見る
# （gate-sanctuary-scope・epic-child-stop-approval・epic-stop-denylist・epic-parent-pass-judgment・epic-parent-merge-judgment）。
#
# stop-judge.sh と parent-merge-inputs.sh は gh・git・claude を PATH 上のスタブにして振る舞いを確かめる
# （スタブは stop-judge.bats と parent-merge-inputs.bats のやり方を写したもの）。

setup() {
  PLUGIN_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
}

@test "denylist doc: one rule for parent, child and gate, with the list file, presets and script" {
  # プリセットの各項目 ID は禁止事項の正本に同じ見出しがある
  local proh="$PLUGIN_DIR/../casting/catalog/prohibitions.md"
  for p in default delegate; do
    [ -f "$PLUGIN_DIR/scripts/denylist-presets/$p.txt" ] || return 1
    for id in $(grep -v '^#' "$PLUGIN_DIR/scripts/denylist-presets/$p.txt" | cut -f1); do
      grep -qxF "### $id" "$proh" || { echo "no heading for $id in prohibitions.md"; return 1; }
    done
  done
  [ "$(grep -v '^#' "$PLUGIN_DIR/scripts/denylist-presets/delegate.txt" | cut -f1 | paste -sd ' ' -)" = 'production money external irreversible owner-only sanctuary grant' ]
}

@test "hook-stopped (#2263): owner-only stays denied without a permit; the child re-runs once only on the parent's --epic-child-main reply" {
  # 許可の無い hook の拒否（owner-only）は、どちらのプリセットの子のコピーでも禁止のまま
  for p in default delegate; do
    EPIC_DENYLIST_FILE="$PLUGIN_DIR/scripts/denylist-presets/$p.txt" run bash "$PLUGIN_DIR/scripts/epic-denylist.sh" check owner-only
    [ "$status" -eq 1 ] || { echo "owner-only allowed in $p"; return 1; }
  done
}

# ---- stop-judge.sh のスタブ試験 ----

stub_setup() {
  STUB_BIN="${BATS_TEST_TMPDIR}/bin"
  export STUB_CFG="${BATS_TEST_TMPDIR}/cfg"
  export STUB_LOG="${BATS_TEST_TMPDIR}/calls.log"
  mkdir -p "$STUB_BIN" "$STUB_CFG" "$BATS_TEST_TMPDIR/repo"
  : > "$STUB_LOG"
  printf '%s\n' "$BATS_TEST_TMPDIR/repo" > "$STUB_CFG/toplevel"
  printf '%s\n' 'エピックの本文' > "$STUB_CFG/body_400"
  printf '%s\n' '子の本文' > "$STUB_CFG/body_11"
  echo '[]' > "$STUB_CFG/comments_400"
  cat > "$STUB_BIN/gh" <<'EOF'
#!/bin/bash
{ printf '%s' gh; printf ' %q' "$@"; echo; } >> "$STUB_LOG"
if [ "$1" = pr ]; then cat "$STUB_CFG/pr_list" 2>/dev/null || echo '[]'; exit 0; fi
path=""
for a in "$@"; do case "$a" in repos/*) path="$a" ;; esac; done
case "$path" in
  */comments)
    n="${path%/comments}"; n="${n##*/}"
    cat "$STUB_CFG/comments_$n" 2>/dev/null || echo '[]'
    exit 0 ;;
  *)
    n="${path##*/}"
    jq -n --arg b "$(cat "$STUB_CFG/body_$n" 2>/dev/null)" '{body: $b, author_association: "OWNER"}'
    exit 0 ;;
esac
EOF
  cat > "$STUB_BIN/git" <<'EOF'
#!/bin/bash
[ "$1" = rev-parse ] && { cat "$STUB_CFG/toplevel"; exit 0; }
exit 0
EOF
  cat > "$STUB_BIN/claude" <<'EOF'
#!/bin/bash
{ printf '%s' claude; printf ' %q' "$@"; echo; } >> "$STUB_LOG"
cat > /dev/null
cat "$STUB_CFG/model_out"
EOF
  chmod +x "$STUB_BIN/gh" "$STUB_BIN/git" "$STUB_BIN/claude"
  unset EPIC_DISPATCH_JUDGE_CMD EPIC_DISPATCH_JUDGE_MODEL
}

# 子 #11 の停止の記録を 1 件置く。引数は `止まった理由:` の行の値（\r を含めてよい）
stop_record() {
  jq -n --arg r "$1" '[{body: ("子の停止: 主の返事待ち\n止まった理由: " + $r + "\n主に聞く理由: 論点あり（受け入れるリスクを主が決める）\n前提: なし\n推奨: 許容する\n推奨の根拠: 戻せる\n受け入れるリスク: 一時的に遅くなる\n再開に要る途中経過: なし"), author_association: "OWNER", html_url: "https://github.com/o/r/issues/11#issuecomment-9"}]' > "$STUB_CFG/comments_11"
}
model() { printf '%s\n' "$@" > "$STUB_CFG/model_out"; }
judge() { PATH="$STUB_BIN:/usr/bin:/bin" "$PLUGIN_DIR/scripts/stop-judge.sh" "$@" 2>"$BATS_TEST_TMPDIR/stderr"; }

@test "stop-judge (#2009): a risk-tolerance prefixed stop is not passed" {
  stub_setup
  stop_record 'PR のリスク許容: 遅くなるリスクを許容するか決めてほしい'
  model '判断: 通す' '理由: 戻せる' '返事: 許容する'
  run judge 400 11
  [ "$status" -eq 1 ]
  [ -z "$output" ]
}

@test "stop-judge (#2009): a risk-tolerance prefixed stop is not turned into a parent action" {
  stub_setup
  stop_record 'PR のリスク許容: 遅くなるリスクを許容するか決めてほしい'
  model '判断: 親が動く' '理由: 依存を張り替える' '返事: 許容する'
  run judge 400 11
  [ "$status" -eq 1 ]
  [ -z "$output" ]
}

@test "stop-judge (#2009): a CRLF risk-tolerance prefixed stop is not passed either" {
  stub_setup
  stop_record $'PR のリスク許容: 決めてほしい\r'
  model '判断: 通す' '理由: 戻せる' '返事: 許容する'
  run judge 400 11
  [ "$status" -eq 1 ]
  [ -z "$output" ]
}

@test "stop-judge (#2009): a risk-tolerance prefixed stop may still be escalated" {
  stub_setup
  stop_record 'PR のリスク許容: 遅くなるリスクを許容するか決めてほしい'
  model '判断: 主に上げる' '理由: リスクの許容が要る' '返事:'
  run judge 400 11
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "判断: 主に上げる" ]
  [ "${lines[3]}" = "記録: https://github.com/o/r/issues/11#issuecomment-9" ]
}

@test "stop-judge (#2009): records without the prefix keep the model's pass" {
  stub_setup
  for r in 'hook がファイルの読み取りを止めた' '聖域の変更の承認: hooks/x.sh を直す' '破壊的な git 操作の承認: git branch -D old'; do
    stop_record "$r"
    model '判断: 通す' '理由: 戻せる' '返事: 進めてよい'
    run judge 400 11
    [ "$status" -eq 0 ] || { echo "reason=$r status=$status"; return 1; }
    [ "${lines[0]}" = "判断: 通す" ]
  done
}

# ---- parent-merge-inputs.sh のスタブ試験 ----

@test "merge inputs: old delegation records are not read and the parent's denylist check lines are a section" {
  CFG="$BATS_TEST_TMPDIR/mcfg"; mkdir -p "$CFG" "$BATS_TEST_TMPDIR/mbin" "$BATS_TEST_TMPDIR/mrepo"
  export CFG TOP="$BATS_TEST_TMPDIR/mrepo"
  cat > "$BATS_TEST_TMPDIR/mbin/gh" <<'STUB'
#!/bin/bash
case "$*" in
  'pr view '*) cat "$CFG/pr" ;;
  'pr diff '*) echo 'diff --git a/new.sh b/new.sh' ;;
  'api repos/{owner}/{repo}/issues/400') echo '{"body":"エピック本文","author_association":"OWNER"}' ;;
  'api repos/other/child/issues/11') echo '{"body":"子本文","author_association":"MEMBER"}' ;;
  'api --paginate repos/{owner}/{repo}/issues/400/comments') cat "$CFG/epic-comments" ;;
  'api --paginate repos/other/child/issues/'*'/comments') echo '[]' ;;
  'api --paginate repos/other/child/pulls/99/files') echo '[{"filename":"new.sh","status":"modified"}]' ;;
  'api repos/other/child/contents/'*) printf '%s\n' 'parent-merge-approved' '# >>> sacred-paths' 'SACRED=secret' '# <<< sacred-paths' '# >>> merge-condition-paths' 'MERGE_CONDITION=wf' '# <<< merge-condition-paths' | base64 ;;
  *) echo "unexpected gh: $*" >&2; exit 1 ;;
esac
STUB
  printf '#!/bin/bash\nprintf "%%s\\n" "$TOP"\n' > "$BATS_TEST_TMPDIR/mbin/git"
  chmod +x "$BATS_TEST_TMPDIR/mbin/gh" "$BATS_TEST_TMPDIR/mbin/git"
  echo '{"body":"Refs #11","labels":[{"name":"human-merge"}],"state":"OPEN","headRefOid":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","baseRefName":"main","statusCheckRollup":[{"conclusion":"SUCCESS"}]}' > "$CFG/pr"
  cat > "$CFG/epic-comments" <<'JSON'
[{"body":"禁止の一覧\nold-record","html_url":"old-url","created_at":"2026-01-01T00:00:00Z","author_association":"OWNER"}]
JSON
  printf '%s\n' '子の最後の全文' '止まった理由: PR のマージ待ち（human-merge）' > "$CFG/last"
  run env PATH="$BATS_TEST_TMPDIR/mbin:$PATH" /bin/bash "$PLUGIN_DIR/scripts/parent-merge-inputs.sh" 400 'other/child#11' https://github.com/other/child/pull/99 --last-message "$CFG/last" --denylist-check 'pr-merge: 許可（deny-url）'
  [ "$status" -eq 0 ] || { echo "$output"; return 1; }
  [[ "$output" == *"## 禁止の一覧の確認"* ]] || return 1
  [[ "$output" == *"pr-merge: 許可（deny-url）"* ]] || return 1
  [[ "$output" != *old-record* ]] || return 1
}

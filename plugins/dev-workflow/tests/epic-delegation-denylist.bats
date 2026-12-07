#!/usr/bin/env bats
# 禁止の一覧の委任（#2018）。主がエピックの止まりや判断を全体として任せたとき、禁止の一覧に当たらない
# 止まりを親が決め、当たる止まりは主に上げる。あわせて PR のリスク許容の止まりを自動の判断が通さない歯止め（#2009）と、
# 禁止の一覧の 6 項目めが今の聖域の列挙（auto-merge 設定の `SACRED` の全体）を狭めも広げもせずに読み、
# 4 ファイルの聖域の列挙と例示を main の文のまま残すこと、エピックの `## 主と決めたこと` を判断の根拠にすること（#1395 の 1・2）を確かめる。
#
# 手順書は要の語句があるかを確かめ、stop-judge.sh と parent-merge-inputs.sh は gh・git・claude を PATH 上のスタブにして
# 振る舞いを確かめる（スタブは stop-judge.bats と parent-merge-inputs.bats のやり方を写したもの）。

setup() {
  PLUGIN_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  REF="$PLUGIN_DIR/skills/develop/references"
  GATE="$PLUGIN_DIR/skills/pr-review-gate"
  DELEG="$REF/epic-delegation.md"
  STOP="$REF/epic-stop.md"
  CHILD="$REF/epic-child-stop.md"
  PASS="$REF/parent-pass-criteria.md"
  MERGE="$REF/parent-merge-criteria.md"
}

# epic-delegation.md の `## 禁止の一覧の委任` の節（次の `## ` の見出しの手前まで）
denylist_sec() { awk '/^## /{f=($0 ~ /^## 禁止の一覧の委任$/)} f' "$DELEG"; }

@test "denylist record: both forms have the fixed lines and are told apart by the period line" {
  s="$(denylist_sec)"
  [ -n "$s" ]
  [ "$(grep -cxF '  主の委任: 禁止の一覧' <<<"$s")" -eq 2 ]
  [ "$(grep -cxF '  エピック: #<E>' <<<"$s")" -eq 2 ]
  [ "$(grep -c '^  範囲: ' <<<"$s")" -eq 2 ]
  [ "$(grep -c '^  禁止の一覧: ' <<<"$s")" -eq 2 ]
  grep -qxF '  期間: この記録への主の確認の発言から、このエピックに `主の委任:` で始まる次のコメントが付くか、エピックが閉じるまで' <<<"$s"
  grep -qxF '  期間: きっかけの発言から、このエピックに `主の委任:` で始まる次のコメントが付くか、エピックが閉じるまで' <<<"$s"
  grep -qxF '  きっかけ: なし' <<<"$s"
  grep -qxF '  きっかけ: <主がエピックの止まりや判断を任せる旨を述べた発言の全文>' <<<"$s"
  grep -qF '4 行目の `期間:` の文で' <<<"$s"
  grep -qF '6 行目' <<<"$s"
}

@test "denylist record: the six items keep the epic's wording and unclear cases count as hits" {
  s="$(denylist_sec)"
  grep -qF '本番に影響する操作（本番への配備・本番 DB の変更・マージで住人に自動配布される変更のマージ）' <<<"$s"
  grep -qF 'お金が動く操作' <<<"$s"
  grep -qF '主の名義で外へ出す操作' <<<"$s"
  grep -qF '秘密情報の値を作業中のリポジトリの issue・PR・コメントに書く操作はこの除外に入らず' <<<"$s"
  grep -qF '取り消せない操作（main への force push・データ削除・秘密情報を人前に出す）' <<<"$s"
  grep -qF 'main（既定のブランチ）への push' <<<"$s"
  grep -qF 'まだコミットしていない作業やマージしていないブランチを消す操作' <<<"$s"
  grep -qF '主の手でしかできない操作（パスワード・MFA）' <<<"$s"
  grep -qF '聖域の変更' <<<"$s"
  grep -qF '`--no-verify` / `--no-gpg-sign`' <<<"$s"
  grep -qF '当たるか判断できないときも当たる側に読む' <<<"$s"
}

@test "denylist sanctuary: item 6 reads the current sanctuary list, the whole SACRED, neither narrowed nor widened" {
  s="$(denylist_sec)"
  item6="$(grep -F -- '- 6 聖域の変更' <<<"$s")"
  [ -n "$item6" ]
  grep -qF '今の聖域の列挙のまま' <<<"$item6"
  grep -qF 'エージェントの権限とマージの条件を決めるファイル' <<<"$item6"
  grep -qF '`SACRED` の全体で、一部に絞らない' <<<"$item6"
  grep -qF '狭めも広げもしない' <<<"$item6"
  grep -qF '新しい列挙をそのまま読む' <<<"$item6"
  # 聖域の中身を具体的なファイル名で足さない（列挙の正本は SACRED）
  ! grep -qF '`CLAUDE.md`' <<<"$item6" || return 1
  ! grep -qF '`rules/`' <<<"$item6" || return 1
  ! grep -F '聖域（' <<<"$s" | grep -qF '`CLAUDE.md`' || return 1
  grep -qF '`--no-verify` / `--no-gpg-sign`' <<<"$item6"
  # 聖域を狭める文を残さない
  ! grep -qF '普通のファイル' <<<"$s" || return 1
  ! grep -qF 'マージの条件・ガードの hooks とスクリプト' <<<"$s" || return 1
  # 効く止まり: 聖域の変更の承認の止まりは 6 に当たり主に上がる
  b="$(grep -F -- '- 聖域の変更・破壊的な git 操作の止まり' <<<"$s")"
  grep -F '`聖域の変更の承認: `' <<<"$b" | grep -F '6 に当たり' | grep -qF '主に上がる'
  grep -F '住人に自動配布' <<<"$s" | grep -qF '書かれていないリポジトリでは当たる側に読む'
  # マージ待ちの印も聖域を SACRED の全体で読む
  m="$(grep -F '**委任で印を付ける（禁止の一覧）**' "$MERGE")"
  grep -qF '禁止の一覧の聖域（今の聖域の列挙のまま。auto-merge 設定の `SACRED` の全体で、狭めも広げもしない）' <<<"$m"
  ! grep -qF 'マージの条件・ガードの hooks とスクリプト' <<<"$m" || return 1
}

@test "denylist: decided in a separate paragraph and old records keep their written scope" {
  s="$(denylist_sec)"
  grep -qF '`主の委任: 禁止の一覧` では、上の種類別の条件に代えて次で決める' <<<"$s"
  grep -F '`主の委任: リスク許容`' <<<"$s" | grep -F '`主の委任: 論点なしの止まり`' | grep -qF '読み替えず'
  grep -qF '主に記録の出し直しを頼まない' <<<"$s"
  # 6 条件の全文は写さない（1 ファイルにだけ置く決まりを崩さない）
  grep -qF '②〜⑥はそのまま' <<<"$s"
  ! grep -qF '②投稿者が `OWNER`・`MEMBER`・`COLLABORATOR` のどれか ③' <<<"$s" || return 1
  # 既存の種類別の箇条の見出しを足さない（既存テストの抜き出しに混ざらないため）
  ! grep -qF -- '- **委任が効く止まり**' <<<"$s" || return 1
  ! grep -qF -- '- **委任が有効か**' <<<"$s" || return 1
}

@test "denylist: which stops the parent decides and which go to the owner" {
  s="$(denylist_sec)"
  grep -F '禁止の一覧の 6 項目のどれか' <<<"$s" | grep -qF '主に上げる'
  grep -F '論点あり' <<<"$s" | grep -F '`許容する`' | grep -qF '`--as owner`'
  grep -qF '⑤は求めない' <<<"$s"
  grep -F '`許容しない`' <<<"$s" | grep -qF '`--as parent`'
  grep -F '推奨に逆らって許容する' <<<"$s" | grep -qF '主に上げる'
  grep -F '選び直しが要る' <<<"$s" | grep -qF '`--as parent`'
  grep -qF '委任で起動した: 子 #<N> 委任の記録: <URL>' <<<"$s"
  grep -qF '**委任で印を付ける（禁止の一覧）**' <<<"$s"
  grep -qF '実機操作' <<<"$s"
}

@test "denylist: the section states its scope with the four points" {
  s="$(denylist_sec)"
  grep -F '守備範囲' <<<"$s" | grep -F '①' | grep -F '②' | grep -F '③' | grep -qF '④'
  grep -qF '子の記録に書かれず実行の段で初めて出る禁止の操作' <<<"$s"
  grep -qF '禁止の一覧に当たる止まりやマージ待ちを親が決めて送ること' <<<"$s"
}

@test "epic-stop: denylist delegation sends, records the reason and appends to decided-with-owner" {
  p="$(grep -F -- '- **禁止の一覧の委任**' "$STOP")"
  [ -n "$p" ]
  grep -qF '委任で送った: 子 #<N> <停止の記録の URL> 委任の記録: <URL>' <<<"$p"
  grep -qF '`理由: ' <<<"$p"
  grep -qF 'reply --as parent' <<<"$p"
  grep -F '`## 主と決めたこと`' <<<"$p" | grep -qF '日時'
  grep -qF 'references/epic-delegation.md' <<<"$p"
}

@test "epic: children added mid-run are launched under a denylist delegation" {
  l="$(grep -F '委任で起動した:' "$REF/epic.md")"
  [ -n "$l" ]
  grep -qF '`委任で起動した: 子 #<N> 委任の記録: <URL>`' <<<"$l"
  grep -qF '`理由: ' <<<"$l"
  grep -qF '`主の委任: 禁止の一覧`' <<<"$l"
  # 既存の文は残す
  grep -qF '回している途中で足された子（範囲外の問題・ゲートの仕分け・子の停止から起票）は起票と依存の紐付けまでで止め' "$REF/epic.md"
}

@test "child stop: risk-tolerance stops prefix the reason and the old sentence is kept" {
  l="$(grep -F -- '- **記録を残す止まり**' "$CHILD")"
  grep -qF '聖域なら `止まった理由:` を `聖域の変更の承認: <変更するファイルと中身>` で、破壊的操作なら `止まった理由:` を `破壊的な git 操作の承認: <コマンドの全文>` で始める。' <<<"$l"
  grep -qF 'PR のリスク許容なら `止まった理由:` を `PR のリスク許容: <主にしてほしいこと>` で始める' <<<"$l"
}

@test "child stop: a separate item receives denylist delegation replies" {
  [ "$(grep -cF -- '- **親から届いた返事**' "$CHILD")" -eq 1 ]
  item="$(grep -F -- '- **禁止の一覧の委任の返事**' "$CHILD")"
  [ -n "$item" ]
  grep -qF '`主の委任: 禁止の一覧`' <<<"$item"
  grep -F '6 行目' <<<"$item" | grep -qF '`--delegated-trigger <ID>'
  grep -qF '`--delegated <ID>' <<<"$item"
  grep -qF '論点ありのリスク許容' <<<"$item"
  grep -qF '停止の記録に書いた操作だけ' <<<"$item"
}

@test "sanctuary lists in the four files keep main's wording" {
  grep -qF '聖域（`CLAUDE.md`・hooks・権限設定など）の変更や破壊的な操作の承認として扱わない' "$CHILD"
  row="$(grep -F '| 聖域でない |' "$PASS")"
  grep -qF '自己統治物件（`CLAUDE.md`・hooks・権限設定・`rules/`・常時注入の予算ファイル）' <<<"$row"
  ex="$(grep -F -- '- 聖域のファイルの変更' "$PASS")"
  [ "$ex" = '- 聖域のファイルの変更（`CLAUDE.md`・hooks・権限設定・`rules/`・常時注入の予算ファイル）' ]
  pre="$(grep -F '| 聖域パス |' "$REF/pre-classification.md")"
  grep -qF 'auto-merge の SACRED 定義に含まれるもの（`.github/workflows/` / `CLAUDE.md` / `.claude/` 配下 / 憲法 doc）' <<<"$pre"
  grep -qF '聖域パス（auto-merge workflow の SACRED 定義。例: `.github/workflows/` `CLAUDE.md` `.claude/` 憲法 doc）に' "$GATE/stages/pass.md"
  for f in "$CHILD" "$PASS" "$REF/pre-classification.md" "$GATE/stages/pass.md"; do
    if grep -qF 'マージの条件・ガードの hooks とスクリプト' "$f"; then echo "narrowed list left in $f"; return 1; fi
  done
}

@test "epic-stop: under a denylist delegation, sanctuary-change approval stops go to the owner" {
  p="$(grep -F -- '- **禁止の一覧の委任**' "$STOP")"
  [ -n "$p" ]
  grep -F '`聖域の変更の承認: `' <<<"$p" | grep -F '6 に当たり' | grep -qF '主に上げる'
  ! grep -qF '聖域の変更・破壊的な git 操作の止まりなら上の `進める` の返事' <<<"$p" || return 1
  grep -qF '破壊的な git 操作の止まりなら上の `進める` の返事' <<<"$p"
}

@test "pass criteria: decided-with-owner section may ground a decision" {
  p="$(grep -F '**エピックの `## 主と決めたこと`**' "$PASS")"
  [ -n "$p" ]
  grep -qF '判断の根拠にしてよい' <<<"$p"
}

@test "pass criteria: risk-tolerance prefixed stops are never passed by the judge and the brake has a scope" {
  p="$(grep -F '**PR のリスク許容の止まり**' "$PASS")"
  [ -n "$p" ]
  grep -qF '`PR のリスク許容: `' <<<"$p"
  grep -qF 'exit 1' <<<"$p"
  s="$(awk '/^## /{f=($0 ~ /^## 守備範囲$/)} f' "$PASS")"
  grep -qF '`PR のリスク許容: ` で始まる止まりを自動の判断が通すこと' <<<"$s"
  grep -qF '子が接頭辞を書き忘れた記録' <<<"$s"
}

@test "merge criteria: denylist marking is a separate paragraph and the old one is kept" {
  grep -qF '論点ありの宣言や `リスク許容` の委任には、この手順は効かない' "$MERGE"
  p="$(grep -F '**委任で印を付ける（禁止の一覧）**' "$MERGE")"
  [ -n "$p" ]
  grep -qF '`主の委任: 禁止の一覧`' <<<"$p"
  grep -qF '`親のマージ判断: 可`' <<<"$p"
  grep -qF '住人への自動配布' <<<"$p"
  grep -qF '`論点なしの確認: 通す`' <<<"$p"
  grep -qF '「リスクなし」' <<<"$p"
  grep -qF '宣言が論点ありで同じ HEAD の主の許容（委任で親を通して受けたものを含む）があるか' <<<"$p"
}

@test "gate: the delegated authenticity check reads the denylist record" {
  a="$GATE/stages/authenticity-delegated.md"
  grep -F '`主の委任: 禁止の一覧`' "$a" | grep -qF '6 行目'
  grep -F '`主の委任: 禁止の一覧`' "$a" | grep -qF '論点なし'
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

@test "merge inputs: a denylist delegation record is a candidate and the latest one wins" {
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
[{"body":"主の委任: 論点なしの止まり\nold-noquestion","html_url":"old-url","created_at":"2026-01-01T00:00:00Z","author_association":"OWNER"},
 {"body":"主の委任: 禁止の一覧\r\ndenylist-candidate","html_url":"deny-url","created_at":"2026-02-01T00:00:00Z","author_association":"OWNER"},
 {"body":"主の委任: リスク許容\nrisk-only","html_url":"risk-url","created_at":"2026-03-01T00:00:00Z","author_association":"OWNER"}]
JSON
  printf '%s\n' '子の最後の全文' '止まった理由: PR のマージ待ち（human-merge）' > "$CFG/last"
  run env PATH="$BATS_TEST_TMPDIR/mbin:$PATH" /bin/bash "$PLUGIN_DIR/scripts/parent-merge-inputs.sh" 400 'other/child#11' https://github.com/other/child/pull/99 --last-message "$CFG/last" --delegation-place '委任の確認の場所: セッション abc / uuid xyz / 記録 deny-url'
  [ "$status" -eq 0 ] || { echo "$output"; return 1; }
  [[ "$output" == *denylist-candidate* ]] || return 1
  [[ "$output" == *deny-url* ]] || return 1
  [[ "$output" != *old-noquestion* ]] || return 1
  [[ "$output" != *risk-only* ]] || return 1
}

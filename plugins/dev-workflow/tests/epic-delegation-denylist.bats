#!/usr/bin/env bats
# エピックの禁止の一覧の手順書（#2018・#2124）。正本の epic-delegation.md が、親・子・G の 1 本の決まり（自分の一覧に
# 当たる操作だけ止まって上に聞く）、一覧のファイルとプリセット、主の言葉で緩めるときの --said・--session、
# エピックの外の issue ごとの聖域の委任と守備範囲を書くこと。あわせて PR のリスク許容の止まりを自動の判断が通さない
# 歯止め（#2009）と、6 項目めが今の聖域の列挙（auto-merge 設定の `SACRED` の全体）を狭めも広げもせずに読み、
# 4 ファイルの聖域の列挙と例示を main の文のまま残すこと、エピックの `## 主と決めたこと` を判断の根拠にすること（#1395 の 1・2）、
# G の聖域の範囲の突き合わせ（#2020）を確かめる。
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
  DECL="$GATE/declarations.md"
  HOLD="$GATE/stages/hold-categories.md"
  RUNNER="$REF/roles/gate-runner.md"
}

# epic-delegation.md の `## <見出し>` の節（次の `## ` の見出しの手前まで）
deleg_sec() { awk -v h="## $1" '/^## /{f=($0 == h)} f' "$DELEG"; }
gate_30() { awk '/^#### 3-0\. /{f=1;print;next} /^#### /{f=0} /^### /{f=0} f' "$DECL"; }

@test "denylist doc: one rule for parent, child and gate, with the list file, presets and script" {
  d="$(cat "$DELEG")"
  grep -qF '自分の禁止の一覧に当たる操作だけ止まって上に聞き、当たらなければ進める' <<<"$d"
  grep -qF '${EPIC_STATE_ROOT:-~/.claude/epic-state}/<o>.<r>-<E>/denylist/' <<<"$d"
  grep -qF 'リポジトリの中には作らない' <<<"$d"
  grep -qF '`EPIC_DENYLIST_FILE=<コピーの絶対パス>`' <<<"$d"
  # プリセットの各項目 ID は禁止事項の正本に同じ見出しがある
  local proh="$PLUGIN_DIR/../casting/catalog/prohibitions.md"
  for p in default delegate; do
    [ -f "$PLUGIN_DIR/scripts/denylist-presets/$p.txt" ] || return 1
    for id in $(grep -v '^#' "$PLUGIN_DIR/scripts/denylist-presets/$p.txt" | cut -f1); do
      grep -qxF "### $id" "$proh" || { echo "no heading for $id in prohibitions.md"; return 1; }
    done
  done
  [ "$(grep -v '^#' "$PLUGIN_DIR/scripts/denylist-presets/delegate.txt" | cut -f1 | paste -sd ' ' -)" = 'production money external irreversible owner-only sanctuary grant' ]
  s="$(deleg_sec 'スクリプトの使い方')"
  for op in init preset allow deny check show post; do
    grep -qE "^\| \`$op( |\`)" <<<"$s" || { echo "missing op $op"; return 1; }
  done
  grep -qF '`allow sanctuary` は `--child` が無ければ exit 2' <<<"$s"
  grep -qF '1 行目が `禁止の一覧` ちょうどのコメントを新しく 1 件足す' <<<"$s"
  grep -qF 'exit 4' <<<"$s"
  grep -qF '`check`・`show` だけを受け' <<<"$s"
}

@test "denylist doc: the child does not check the parent's reply and stops only on its own list" {
  s="$(deleg_sec '子と親の決まり')"
  c="$(grep -F -- '- **子**' <<<"$s")"
  grep -qF '主の指示と同じに扱い、照合しない' <<<"$c"
  grep -qF '`一覧の確認: <項目> 許可（<show が出すコメントの URL>）`' <<<"$c"
  grep -qF '`禁止の一覧: <項目>（<操作>）`' <<<"$c"
  # 受け入れ条件の外の聖域のファイルは子のコピーの + の行で数え、check sanctuary の終了コードを見ない（P6-F1）
  grep -qF '引数なしの `show` に `+sanctuary<TAB><パス>` の行があるときだけ進め' <<<"$c"
  grep -qF '`check sanctuary` の終了コードは見ない' <<<"$c"
  p="$(grep -F -- '- **親**' <<<"$s")"
  grep -qF '`check <項目> --epic <E> --child <N>`' <<<"$p"
  grep -qF 'exit 1 なら主に上げる' <<<"$p"
  grep -qF '`allow` してから `epic-dispatch.sh reply`' <<<"$p"
  g="$(grep -F -- '- **G**' <<<"$s")"
  grep -qF '`check pr-risk`' <<<"$g"
  grep -qF '引数なしの `show` に `+sanctuary<TAB><パス>` の行があるファイルだけ' <<<"$g"
  grep -qF '`check sanctuary` の終了コードは見ない' <<<"$g"
  if grep -qF 'check sanctuary --target <パス>' "$DELEG"; then return 1; fi
  grep -F -- '- **PR のリスク許容の止まり**' <<<"$s" | grep -qF '`stop-judge.sh` が通さない'
  # 照合のための順番やタブの指定は主への文面に書かない
  ! grep -qF '直後に打' "$DELEG" || return 1
  ! grep -qF '間に別の発言を挟まない' "$DELEG" || return 1
}

@test "denylist doc: loosening needs the owner's words found by --locate; --standing has a place and refuses fixed items" {
  s="$(deleg_sec '主の言葉で緩める')"
  grep -qF '`--said`' <<<"$s"
  grep -qF '`--session`' <<<"$s"
  grep -qF '`owner-reply-check.sh --locate <--session> <--said>`' <<<"$s"
  grep -qF '`MATCHES=0`' <<<"$s"
  grep -qF '順番は見ない' <<<"$s"
  grep -qF '`preset delegate`' <<<"$s"
  grep -qF '`DEV_WORKFLOW_DENYLIST_PRESET_DIR`' <<<"$s"
  grep -qF 'exit 3' <<<"$s"
}

@test "denylist sanctuary: the doc does not narrow the sanctuary and the merge mark needs an unrestricted allow" {
  # 聖域を狭める文を残さない
  ! grep -qF '普通のファイル' "$DELEG" || return 1
  ! grep -qF 'マージの条件・ガードの hooks とスクリプト' "$DELEG" || return 1
  # 聖域はエピック全体では許さず、マージの印は対象を限らない許しと内側のコメントがあるときだけ
  grep -F -- '- **項目ごとの読み方**' "$DELEG" | grep -F '`sanctuary` が対象を限らずに許され' | grep -qF '`--target` の許しは印に効かない'
}

@test "denylist: the doc states its scope with the four points" {
  s="$(deleg_sec '守備範囲')"
  grep -F '①' <<<"$s" | grep -F '②' | grep -F '③' | grep -qF '④'
  grep -qF '子が一覧に当たる操作を親の指示だけで進めること' <<<"$s"
  grep -qF '親が主の発言を見つけずに一覧を広げること' <<<"$s"
  grep -qF '子の記録に書かれず実行の段で初めて出る禁止の操作' <<<"$s"
  grep -qF '`MERGE_CONDITION` に触れる PR は印があっても auto-merge の処理が止める' <<<"$s"
}

@test "sanctuary record (outside an epic): fixed lines, checked by --locate, not for epic children" {
  s="$(deleg_sec 'issue ごとの聖域の委任（エピックの外）')"
  [ -n "$s" ]
  grep -qxF '  聖域の委任: この issue' <<<"$s"
  grep -qxF '  issue: #<N>' <<<"$s"
  grep -qxF '  範囲: この issue の受け入れ条件どおりに聖域のファイルを変えること。受け入れ条件を超えた聖域の変更と、受け入れ条件に無い聖域のファイルの変更は含まない' <<<"$s"
  grep -qF '  根拠: 主の発言' <<<"$s"
  grep -qxF '  確認の場所: セッション <ID> / uuid <uuid>' <<<"$s"
  grep -qF '`lastEditedAt` が null' <<<"$s"
  grep -qF '`聖域の委任: 取り消し`' <<<"$s"
  grep -qF '`owner-reply-check.sh --locate <ID> <きっかけ>` の `MATCH:` に記録の uuid で全文がきっかけと一致する行がある' <<<"$s"
  grep -qF '投稿者が OWNER というだけでは有効にしない' <<<"$s"
  grep -qF '本文はエージェントが書いたものと見分けられないので、それだけでは記録にしない' <<<"$s"
  grep -qF '「はい」だけの答えでは記録にせず' <<<"$s"
  grep -qF '`根拠: 主の起動`' <<<"$s"
  # エピックの子では記録を使わず allow sanctuary --child にする
  grep -qF 'エピックの子では使わない（主が聖域の変更も任せると言ったら、親は `allow sanctuary --child <N>` を呼ぶ）' <<<"$s"
  grep -qF '有効な `聖域の委任:` の記録が無い issue では今までどおり' <<<"$s"
  grep -qF '`EPIC_DISPATCH_PARENT_EPIC`' <<<"$s"
  grep -qF '子のコピーの `+sanctuary<TAB><パス>` の行' <<<"$s"
  # 効くこと: 受け入れ条件どおりなら止まらず、超えた変更と受け入れ条件に無いファイルでは止まる（owner-standing-delegation.bats から移した）
  e="$(grep -F -- '- **効くこと**' <<<"$s")"
  grep -qF '受け入れ条件どおりの聖域のファイルの変更では `聖域の変更の承認:` で止まらず' <<<"$e"
  grep -qF '受け入れ条件を超えた変更と、受け入れ条件に無い聖域のファイルの変更では今までどおり止まる' <<<"$e"
  grep -qF '超えた差分は不合格にする' <<<"$e"
  # エピックの外の個別の許しは owner-decisions.md の直接の形（主に聞く理由の段落）
  sk="$(grep -F '本体・W・G が主に聞くのは' "$REF/owner-decisions.md")"
  grep -qF '有効な `聖域の委任:` の記録' <<<"$sk"
}

@test "sanctuary record issue: the gate checks sanctuary files against the acceptance criteria before the risk declaration" {
  grep -qF '#### 3-0. 聖域の範囲の突き合わせ' "$DECL"
  s="$(gate_30)"
  grep -qF '聖域の範囲: 受け入れ条件の内側' <<<"$s"
  grep -qF '受け入れ条件どおりの聖域の変更を宣言のリスクに数えない' <<<"$s"
  grep -qF '無ければ今までどおり' <<<"$s"
  h="$(grep -F '| 4 | 主名義の操作と聖域 |' "$HOLD")"
  grep -qF '`聖域の範囲: 受け入れ条件の内側`' <<<"$h"
}

@test "sanctuary record issue: a sanctuary change beyond the acceptance criteria fails the gate, judged per file" {
  s="$(gate_30)"
  grep -qF '聖域の範囲: 受け入れ条件の外側' <<<"$s"
  grep -qF '超えたファイル: <パス>（<理由>）' <<<"$s"
  grep -qF 'passed を付けず' <<<"$s"
  grep -qF '`原因: 聖域の範囲の外側`' <<<"$s"
  grep -qF 'PR の変更ファイル（rename 元を含む）' <<<"$s"
  grep -qF '聖域のファイルごとに' <<<"$s"
  grep -qF '受け入れ条件か触るファイルにそのファイルが名指しされ、変更の中身が受け入れ条件の文から外れないときだけ内側。それ以外と判断できないときは外側' <<<"$s"
  row="$(grep -F '| failed |' "$RUNNER")"
  grep -qF '`原因: 聖域の範囲の外側`' <<<"$row"
  prow="$(grep -F '| 合格処理 |' "$RUNNER" | tail -1)"
  grep -qF '聖域の範囲の外側' <<<"$prow"
}

@test "epic-stop: the parent checks the stop's item in the child's list, asks the owner only when denied, and allows before replying" {
  p="$(grep -F '**禁止の一覧**（手順 8 の続き' "$STOP")"
  [ -n "$p" ]
  grep -qF 'epic-denylist.sh check <項目> --epic <E> --child <N>' <<<"$p"
  for h in '`禁止の一覧: <項目>（<操作>）`' '`PR のリスク許容: ` なら `pr-risk`' '`聖域の変更の承認: ` なら `sanctuary`' '`破壊的な git 操作の承認: ` なら `owner-only`' 'マージ待ちなら `pr-merge`'; do
    grep -qF "$h" <<<"$p" || { echo "missing: $h"; return 1; }
  done
  grep -F -- '- **exit 0（許可）**' "$STOP" | grep -qF '主に上げず'
  grep -F -- '- **exit 1（禁止）**' "$STOP" | grep -qF '主に上げる'
  a="$(grep -F -- '- **主が答えたら**' "$STOP")"
  grep -F 'epic-denylist.sh allow <項目> --epic <E> --child <N>' <<<"$a" | grep -qF 'reply --as owner'
  grep -qF 'exit 2（主の発言が見つからない）' <<<"$a"
}

@test "epic: children added mid-run are launched when add-child is allowed and leave a parent-decision line" {
  l="$(grep -F 'check add-child --epic <E>' "$REF/epic.md")"
  [ -n "$l" ]
  grep -qF '`親の判断: 子 #<N> を起動した — ' <<<"$l"
  grep -qF '禁止の一覧 <show が出すコメントの URL>' <<<"$l"
  # 既存の文は残す
  grep -qF '回している途中で足された子（範囲外の問題・ゲートの仕分け・子の停止から起票）は起票と依存の紐付けまでで止め' "$REF/epic.md"
}

@test "child stop: risk-tolerance stops prefix the reason and the old sentence is kept" {
  l="$(grep -F -- '- **記録を残す止まり**' "$CHILD")"
  grep -qF '引数なしの `show` の出力に `+sanctuary<TAB><パス>` の行があるときだけ進める' <<<"$l"
  grep -qF '`check sanctuary` の終了コードは見ない' <<<"$l"
  if grep -qF 'check sanctuary --target <パス>' "$CHILD"; then return 1; fi
  grep -qF '聖域なら `止まった理由:` を `聖域の変更の承認: <変更するファイルと中身>` で、破壊的操作なら `止まった理由:` を `破壊的な git 操作の承認: <コマンドの全文>` で始める。' <<<"$l"
  grep -qF 'PR のリスク許容なら `止まった理由:` を `PR のリスク許容: <主にしてほしいこと>` で始める' <<<"$l"
}

@test "child stop: the parent's reply is treated like the owner's and only listed operations are checked" {
  [ "$(grep -cF -- '- **親から届いた返事**' "$CHILD")" -eq 1 ]
  item="$(grep -F -- '- **親から届いた返事**' "$CHILD")"
  grep -qF 'どちらの頭でも照合せず、親の指示を主の指示と同じに扱う' <<<"$item"
  grep -qF '止まらずに動いている今の端末へ届いたときも' <<<"$item"
  c="$(grep -F -- '- **禁止の一覧で確かめる**' "$CHILD")"
  [ -n "$c" ]
  grep -qF 'epic-denylist.sh check <項目>' <<<"$c"
  grep -qF '`EPIC_DENYLIST_FILE`' <<<"$c"
  grep -qF '`一覧の確認: <項目> 許可（<show が出すコメントの URL>）`' <<<"$c"
  grep -qF '打ち直さず' <<<"$c"
}

@test "sanctuary lists in the four files keep main's wording" {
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

@test "epic-stop: a sanctuary handover for an epic child is allow sanctuary --child, and hook-stopped operations stay with the owner" {
  p="$(grep -F -- '- **聖域の変更**' "$STOP")"
  [ -n "$p" ]
  grep -qF '`allow sanctuary --child <N>`' <<<"$p"
  grep -qF '`聖域の委任:` の記録は投稿せず' <<<"$p"
  # 受け入れ条件の外の聖域のファイルの止まりは子のコピーの + の行で決め、主が許したら --target で許してから返す
  o="$(grep -F -- '- **受け入れ条件の外の聖域のファイル**' "$STOP")"
  grep -qF '`show --epic <E> --child <N>`' <<<"$o"
  grep -qF '`+sanctuary<TAB><パス>`' <<<"$o"
  grep -qF '`check sanctuary` の終了コードでは決めない' <<<"$o"
  grep -qF '`allow sanctuary --child <N> --target <パス> --said' <<<"$o"
  if grep -qF '聖域のファイルは `--target <パス>` も' "$STOP"; then return 1; fi
  h="$(grep -F -- '- **hook に止められた操作**' "$STOP")"
  grep -qF '一覧で外れない' <<<"$h"
  grep -qF '`!` で実行してほしい' <<<"$h"
}

@test "hook-stopped (#2263): owner-only stays denied without a permit; the child re-runs once only on the parent's --epic-child-main reply" {
  # 許可の無い hook の拒否（owner-only）は、どちらのプリセットの子のコピーでも禁止のまま
  for p in default delegate; do
    EPIC_DENYLIST_FILE="$PLUGIN_DIR/scripts/denylist-presets/$p.txt" run bash "$PLUGIN_DIR/scripts/epic-denylist.sh" check owner-only
    [ "$status" -eq 1 ] || { echo "owner-only allowed in $p"; return 1; }
  done
  # 子: 通常は打ち直さず親に返し、例外は親の --epic-child-main の返事の 1 回だけ
  c="$(grep -F -- '- **禁止の一覧で確かめる**' "$CHILD")"
  grep -qF 'hook に止められた操作（破壊的な git 操作など）は一覧によらず、打ち直さず' <<<"$c"
  grep -qF '例外は親の返事が `--epic-child-main` で許可を書いたと言うときだけ' <<<"$c"
  grep -qF '1 文字も変えずに同じコマンドを 1 回だけ打ち直す（また拒否されたら打ち直さず親に返す）' <<<"$c"
  d="$(grep -F -- '- **hook に止められた操作**' "$DELEG")"
  grep -qF '`owner-only` に読む。子は打ち直さず' <<<"$d"
  grep -qF '行き先が scratchpad の中だけで親が `--epic-child-main` で許可を書いたと返したとき' <<<"$d"
  grep -qF '1 回だけ打ち直す' <<<"$d"
  h="$(grep -F -- '- **hook に止められた操作**' "$STOP")"
  grep -qF '行き先が scratchpad の中だけなら上の **git ガードに止められた子** で許可を書ける' <<<"$h"
  # 親が送る返事は、子が例外と読む語（--epic-child-main）を含む
  grep -F "reply --as parent" "$REF/epic-git-guard-stop.md" | grep -qF "'--epic-child-main で許可を書いた。同じコマンドをそのまま 1 回だけ打ち直す'"
  r="$(grep -F 'サブエージェントから呼ばれたとき' "$PLUGIN_DIR/../../rules/destructive-git-guard.md")"
  grep -qF '承認されても主が自分で実行する' <<<"$r"
  grep -qF '例外はエピックの子で、親が `--epic-child-main` で許可を書いたと返したときだけ同じコマンドを 1 回打ち直す' <<<"$r"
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

@test "merge criteria: one denylist paragraph replaces the delegated marking paragraphs" {
  p="$(grep -F '**禁止の一覧の確認**' "$MERGE")"
  [ -n "$p" ]
  grep -qF '`default` の一覧には `pr-merge` があるので' <<<"$p"
  grep -qF '`## 禁止の一覧の確認`' <<<"$p"
  for gone in '**委任で印を付ける**' '**委任で印を付ける（禁止の一覧）**' '**聖域の委任の確認**' '## 聖域の委任の確認'; do
    if grep -qF -- "$gone" "$MERGE"; then echo "left: $gone"; return 1; fi
  done
}

@test "gate: the denylist form of the tolerance checks the child's pr-risk and other items" {
  p="$GATE/stages/pass.md"
  grep -qF 'epic-denylist.sh check pr-risk' "$p"
  grep -qF '主の回答: 許容 — 禁止の一覧（pr-risk が子 #<N> の一覧に無い。<show が出すコメントの URL>）' "$p"
  grep -qF '`+sanctuary<TAB><パス>`' "$p"
  if grep -qF 'check sanctuary --target <パス>' "$p"; then return 1; fi
  [ ! -e "$GATE/stages/authenticity-""delegated.md" ]
  [ ! -e "$GATE/stages/authenticity-""relayed.md" ]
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

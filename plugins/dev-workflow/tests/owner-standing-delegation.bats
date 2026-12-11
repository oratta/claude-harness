#!/usr/bin/env bats
# 主の環境の積み上げと issue ごとの聖域の委任（#2020）。
# 主が「今後も親がやって」と言った種類を主の環境の一覧（置き場は環境変数で解決し、リポジトリの外）に積み、
# 別のエピックでも主に上げないこと、一覧の表示と削除、置き場が未設定かリポジトリの中なら書かないこと、
# 有効な `聖域の委任:` の記録がある issue の受け入れ条件どおりの聖域の変更で止まらず、超えた差分はゲートで不合格に
# なり、記録の無い issue では今までどおり主に上がることを確かめる。
#
# スクリプトは実ホームに触れないよう HOME と置き場を一時ディレクトリに差し替えて振る舞いを確かめ、
# 手順書は要の語句があるかを確かめる。

setup() {
  PLUGIN_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  SCRIPT="$PLUGIN_DIR/scripts/owner-standing-delegation.sh"
  REF="$PLUGIN_DIR/skills/develop/references"
  GATE="$PLUGIN_DIR/skills/pr-review-gate"
  DELEG="$REF/epic-delegation.md"
  STOP="$REF/epic-stop.md"
  CHILD="$REF/epic-child-stop.md"
  MERGE="$REF/parent-merge-criteria.md"
  SKILL="$PLUGIN_DIR/skills/develop/SKILL.md"
  DECL="$GATE/declarations.md"
  HOLD="$GATE/stages/hold-categories.md"
  RUNNER="$REF/roles/gate-runner.md"
  REPO_ROOT="$(cd "$PLUGIN_DIR/../.." && pwd)"

  T="$BATS_TEST_TMPDIR"
  export HOME="$T/home"
  mkdir -p "$HOME" "$T/store" "$T/cwd"
  STORE="$T/store/standing.jsonl"
  unset DEV_WORKFLOW_STANDING_DELEGATION_FILE
}

add_ci() {
  DEV_WORKFLOW_STANDING_DELEGATION_FILE="$STORE" bash "$SCRIPT" add --kind 'CI の止まり' \
    --said "${1:-CI の止まりは今後も親がやって}" --where 'セッション s1 / uuid u1' \
    --source 'https://github.com/o/r/issues/100'
}

# ---------- 置き場 ----------

@test "add: an unset location is not written anywhere and tells the parent to ask" {
  cd "$T/cwd"
  run bash "$SCRIPT" add --kind 'CI の止まり' --said 'x' --where 'セッション s / uuid u' --source 'https://e/1'
  [ "$status" -eq 3 ]
  [[ "$output" == *'置き場が未設定: DEV_WORKFLOW_STANDING_DELEGATION_FILE'* ]] || return 1
  [ -z "$(find "$T/cwd" "$HOME" "$T/store" -type f)" ]
  DEV_WORKFLOW_STANDING_DELEGATION_FILE='' run bash "$SCRIPT" add --kind 'CI の止まり' --said 'x' --where 'w' --source 's'
  [ "$status" -eq 3 ]
  [ -z "$(find "$T/cwd" "$HOME" "$T/store" -type f)" ]
}

@test "add: a location inside a git work tree is refused, judged by the target path not the cwd" {
  git init -q "$T/repo"
  cd "$T/cwd"
  DEV_WORKFLOW_STANDING_DELEGATION_FILE="$T/repo/sub/dir/standing.jsonl" \
    run bash "$SCRIPT" add --kind 'CI の止まり' --said 'x' --where 'w' --source 's'
  [ "$status" -eq 3 ]
  [ ! -e "$T/repo/sub" ]
  # カレントディレクトリが作業ツリーの中でも、置き場が外なら書く
  cd "$T/repo"
  run add_ci
  [ "$status" -eq 0 ]
  [ -f "$STORE" ]
}

@test "add: kinds that need the owner's own answer or a fixed reply are refused" {
  for k in 'PR のリスク許容' '聖域の変更の承認' '破壊的な git 操作の承認' 'PR のマージ待ち' 'PR トークン上限'; do
    DEV_WORKFLOW_STANDING_DELEGATION_FILE="$STORE" run bash "$SCRIPT" add --kind "$k" --said 'x' --where 'w' --source 's'
    [ "$status" -eq 2 ]
  done
  [ ! -e "$STORE" ]
}

@test "add: an empty kind, saying, place or source is refused" {
  for a in kind said where source; do
    args=(--kind 'CI の止まり' --said 'x' --where 'w' --source 's')
    case "$a" in kind) args[1]='';; said) args[3]='';; where) args[5]='';; source) args[7]='';; esac
    DEV_WORKFLOW_STANDING_DELEGATION_FILE="$STORE" run bash "$SCRIPT" add "${args[@]}"
    [ "$status" -eq 2 ]
  done
  [ ! -e "$STORE" ]
}

@test "add: one JSON line per entry, ids count up, and a saying with newlines and tabs stays on one line" {
  run add_ci "$(printf '一行目\n\t二行目')"
  [ "$status" -eq 0 ]
  [ "$output" = 'id 1' ]
  DEV_WORKFLOW_STANDING_DELEGATION_FILE="$STORE" run bash "$SCRIPT" add --kind 'レビューの周の上限' --said 'y' \
    --where 'セッション s2 / uuid u2' --source 'https://github.com/o/r/issues/101'
  [ "$output" = 'id 2' ]
  [ "$(wc -l <"$STORE" | tr -d ' ')" -eq 2 ]
  jq -e -s '.[0] | .id == 1 and .kind == "CI の止まり" and .said == "一行目\n\t二行目" and .where == "セッション s1 / uuid u1"
    and .source == "https://github.com/o/r/issues/100" and (.at | test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T"))' "$STORE"
  jq -e -s '.[1].id == 2' "$STORE"
}

# ---------- 当てる・表示・削除 ----------

@test "match: a kind added in one epic hits for any epic, by the exact kind or the whole stop reason" {
  add_ci
  DEV_WORKFLOW_STANDING_DELEGATION_FILE="$STORE" run bash "$SCRIPT" match 'CI の止まり'
  [ "$status" -eq 0 ]
  [[ "$output" == *'"id":1'* ]] || return 1
  [[ "$output" == *'https://github.com/o/r/issues/100'* ]] || return 1
  DEV_WORKFLOW_STANDING_DELEGATION_FILE="$STORE" run bash "$SCRIPT" match \
    'CI の止まり（https://github.com/o/r/pull/7 / test / abc123）: 落ちたチェックを無関係として扱ってよいか'
  [ "$status" -eq 0 ]
  DEV_WORKFLOW_STANDING_DELEGATION_FILE="$STORE" run bash "$SCRIPT" match 'CI の止まりの件'
  [ "$status" -eq 1 ]
  DEV_WORKFLOW_STANDING_DELEGATION_FILE="$STORE" run bash "$SCRIPT" match 'レビューの周の上限'
  [ "$status" -eq 1 ]
}

@test "match: no file or an unset location is a miss" {
  DEV_WORKFLOW_STANDING_DELEGATION_FILE="$STORE" run bash "$SCRIPT" match 'CI の止まり'
  [ "$status" -eq 1 ]
  run bash "$SCRIPT" match 'CI の止まり'
  [ "$status" -eq 1 ]
  [ ! -e "$STORE" ]
}

@test "list: shows id, time, kind, source, place and the saying on one line each" {
  DEV_WORKFLOW_STANDING_DELEGATION_FILE="$STORE" run bash "$SCRIPT" list
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  add_ci "$(printf '一行目\n二行目')"
  DEV_WORKFLOW_STANDING_DELEGATION_FILE="$STORE" run bash "$SCRIPT" list
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 1 ]
  [[ "${lines[0]}" == 1$'\t'* ]] || return 1
  [[ "${lines[0]}" == *'CI の止まり'* ]] || return 1
  [[ "${lines[0]}" == *'https://github.com/o/r/issues/100'* ]] || return 1
  [[ "${lines[0]}" == *'セッション s1 / uuid u1'* ]] || return 1
  [[ "${lines[0]}" == *'一行目 二行目'* ]] || return 1
  run bash "$SCRIPT" list
  [ "$status" -eq 3 ]
}

@test "remove: a removed kind misses again and goes back to the owner; an unknown id is exit 1" {
  add_ci
  DEV_WORKFLOW_STANDING_DELEGATION_FILE="$STORE" run bash "$SCRIPT" remove 9
  [ "$status" -eq 1 ]
  DEV_WORKFLOW_STANDING_DELEGATION_FILE="$STORE" run bash "$SCRIPT" remove 1
  [ "$status" -eq 0 ]
  DEV_WORKFLOW_STANDING_DELEGATION_FILE="$STORE" run bash "$SCRIPT" match 'CI の止まり'
  [ "$status" -eq 1 ]
  DEV_WORKFLOW_STANDING_DELEGATION_FILE="$STORE" run bash "$SCRIPT" list
  [ -z "$output" ]
}

@test "repository: only the script and the test are tracked, no data file" {
  run git -C "$REPO_ROOT" ls-files
  hits="$(grep standing-delegation <<<"$output")"
  [ "$(grep -c . <<<"$hits")" -eq 2 ]
  grep -qx 'plugins/dev-workflow/scripts/owner-standing-delegation.sh' <<<"$hits"
  grep -qx 'plugins/dev-workflow/tests/owner-standing-delegation.bats' <<<"$hits"
}

# ---------- 手順書: 積み上げ ----------

# epic-delegation.md の見出し $1 の節（次の `## ` の見出しの手前まで）
deleg_sec() { awk -v h="## $1" '/^## /{f=($0 == h)} f' "$DELEG"; }

@test "epic-delegation: the standing list is read from the env var, only located sayings are added, and refused kinds are named" {
  s="$(deleg_sec '主の環境の積み上げ')"
  [ -n "$s" ]
  grep -qF '`DEV_WORKFLOW_STANDING_DELEGATION_FILE`' <<<"$s"
  grep -qF '置き場を聞く' <<<"$s"
  grep -qF '`--locate <親のセッション ID> <発言>`' <<<"$s"
  grep -qF 'scripts/owner-standing-delegation.sh add --kind <種類> --said <主の発言の全文> --where "セッション <ID> / uuid <uuid>" --source <エピックの URL>' <<<"$s"
  grep -qF '`積み上げた: <種類> id <id>`' <<<"$s"
  for k in 'PR のリスク許容' '聖域の変更の承認' '破壊的な git 操作の承認' 'PR のマージ待ち' 'PR トークン上限'; do
    grep -qF "\`$k\`" <<<"$s"
  done
  grep -qF '禁止の一覧に当たるので積めない' <<<"$s"
  grep -qF '**守備範囲**' <<<"$s"
}

@test "epic-stop: a listed kind is matched once, after delegation, right before the pass criteria, also on pending-owner" {
  step8="$(sed -n '/^8\. /p' "$STOP")"
  grep -qF 'owner-standing-delegation.sh match' <<<"$step8"
  # 委任で送らなかった止まりに当て、照らす直前の 1 か所
  grep -qF '委任で送らなかったものは、主に上げる前に、まず `scripts/owner-standing-delegation.sh match <種類>`' <<<"$step8"
  grep -qF '委任で送った止まりには当てない' <<<"$step8"
  p="$(grep -F '`pending` の子ごとに' "$STOP")"
  grep -qF 'owner-standing-delegation.sh match' <<<"$p"
}

@test "epic-stop: a hit still goes through the pass criteria; the list line only grounds the no-owner-information condition" {
  step8="$(sed -n '/^8\. /p' "$STOP")"
  grep -qF '当たっても `references/parent-pass-criteria.md` への照らしは外さない' <<<"$step8"
  grep -qF '「主の側の情報が要らない」を満たす根拠としてだけ読み' <<<"$step8"
  grep -qF '「エピックの目的・原則から推奨が決まるとき」の段落の根拠の制限の外にある別の根拠' <<<"$step8"
  grep -qF '受け入れるリスク' <<<"$step8"
  grep -qF 'リスクの許容が要る止まりは主に上げる' <<<"$step8"
  grep -qF '`親の判断: 子 #N 通した — 積み上げ id <id>（種類 <種類>）: <理由> 発言 <止まりの uuid か 不明>`' <<<"$step8"
  grep -qF '`判断: 親が動く`' <<<"$step8"
}

@test "epic-stop: a second CI stop on the same PR, check and HEAD goes to the owner even when the kind is listed" {
  step8="$(sed -n '/^8\. /p' "$STOP")"
  grep -qF '同じ PR・同じチェック・同じ HEAD の CI の止まりで 2 回目に止まったら、表の「繰り返していない」で通らず主に上げる' <<<"$step8"
}

@test "epic-stop: a job-timeout escalated CI stop goes to the owner even when the kind is listed" {
  step8="$(sed -n '/^8\. /p' "$STOP")"
  grep -qF '`job-timeout` で見張りが `escalate` した CI の止まりは、節「CI の見張りのやり直しの上限で止まった子」が主に上げるとし、積み上げに当たっても主に上げる' <<<"$step8"
}

# ---------- 手順書: issue ごとの聖域の委任 ----------

@test "epic-delegation: the per-issue sanctuary record has fixed lines and is valid only when the owner's saying or launch is confirmed" {
  s="$(deleg_sec 'issue ごとの聖域の委任')"
  [ -n "$s" ]
  grep -qxF '  聖域の委任: この issue' <<<"$s"
  grep -qxF '  issue: #<N>' <<<"$s"
  grep -qxF '  範囲: この issue の受け入れ条件どおりに聖域のファイルを変えること。受け入れ条件を超えた聖域の変更と、受け入れ条件に無い聖域のファイルの変更は含まない' <<<"$s"
  grep -qF '  根拠: 主の発言' <<<"$s"
  grep -qxF '  確認の場所: セッション <ID> / uuid <uuid>' <<<"$s"
  grep -qF '`lastEditedAt` が null' <<<"$s"
  grep -qF '`聖域の委任: 取り消し`' <<<"$s"
  grep -qF '`owner-reply-check.sh --delegated-trigger <ID> <uuid> <記録の作成日時> <きっかけ>`' <<<"$s"
  grep -qF '投稿者が OWNER というだけでは有効にしない' <<<"$s"
  # issue 本文は根拠にせず、「はい」だけの答えでは記録にしない
  grep -qF '本文はエージェントが書いたものと見分けられないので、それだけでは記録にしない' <<<"$s"
  grep -qF '「はい」だけの答えでは記録にせず' <<<"$s"
  # 主の起動
  grep -qF '`根拠: 主の起動`' <<<"$s"
  grep -qF 'エピックの子（親が起動）は `主の起動` を使えない' <<<"$s"
  grep -qF '**守備範囲**' <<<"$s"
}

@test "sanctuary record issue: changes within the acceptance criteria do not stop the child, the main session or the parent" {
  s="$(deleg_sec 'issue ごとの聖域の委任')"
  grep -qF '受け入れ条件どおりの聖域のファイルの変更では `聖域の変更の承認:` で止まらず' <<<"$s"
  c="$(grep -F -- '- **記録を残す止まり**' "$CHILD")"
  grep -qF '有効な `聖域の委任:` の記録' <<<"$c"
  grep -qF '受け入れ条件どおりの聖域のファイルの変更では止まらず' <<<"$c"
  # 主に聞く理由の段落は develop の SKILL.md から references/owner-decisions.md へ移した
  sk="$(grep -F '本体・W・G が主に聞くのは' "$PLUGIN_DIR/skills/develop/references/owner-decisions.md")"
  grep -qF '有効な `聖域の委任:` の記録' <<<"$sk"
  b="$(grep -F -- '- 聖域の変更・破壊的な git 操作の止まり' "$DELEG")"
  grep -qF '有効な `聖域の委任:` の記録がある issue の受け入れ条件どおりの変更は、子が止まらない' <<<"$b"
}

@test "sanctuary record issue: the gate checks sanctuary files against the acceptance criteria before the risk declaration" {
  grep -qF '#### 3-0. 聖域の範囲の突き合わせ' "$DECL"
  s="$(awk '/^#### 3-0\. /{f=1;print;next} /^#### /{f=0} /^### /{f=0} f' "$DECL")"
  grep -qF '聖域の範囲: 受け入れ条件の内側' <<<"$s"
  grep -qF '委任の記録: <記録の URL>' <<<"$s"
  grep -qF '受け入れ条件どおりの聖域の変更を宣言のリスクに数えない' <<<"$s"
  h="$(grep -F '| 4 | 主名義の操作と聖域 |' "$HOLD")"
  grep -qF '`聖域の範囲: 受け入れ条件の内側`' <<<"$h"
}

@test "sanctuary record issue: a sanctuary change beyond the acceptance criteria fails the gate" {
  s="$(awk '/^#### 3-0\. /{f=1;print;next} /^#### /{f=0} /^### /{f=0} f' "$DECL")"
  grep -qF '聖域の範囲: 受け入れ条件の外側' <<<"$s"
  grep -qF '超えたファイル: <パス>（<理由>）' <<<"$s"
  grep -qF 'passed を付けず' <<<"$s"
  grep -qF '`原因: 聖域の範囲の外側`' <<<"$s"
  # 主が止まりで個別に許したファイルは外側のまま保留に落とし、親のマージの印には効かせない
  grep -qF '主が個別に許したファイル: <パス>（<停止の記録の URL>）' <<<"$s"
  grep -qF -- '--relayed' <<<"$s"
  row="$(grep -F '| failed |' "$RUNNER")"
  grep -qF '`原因: 聖域の範囲の外側`' <<<"$row"
  prow="$(grep -F '| 合格処理 |' "$RUNNER" | tail -1)"
  grep -qF '聖域の範囲の外側' <<<"$prow"
}

@test "sanctuary record issue: without a valid record a sanctuary change still goes to the owner" {
  s="$(deleg_sec 'issue ごとの聖域の委任')"
  grep -qF '有効な `聖域の委任:` の記録が無い issue では今までどおり' <<<"$s"
  s0="$(awk '/^#### 3-0\. /{f=1;print;next} /^#### /{f=0} /^### /{f=0} f' "$DECL")"
  grep -qF '無ければ今までどおり' <<<"$s0"
  # 既存の文（委任中も聖域の変更の承認は主に上がる）は残す
  grep -F -- '- **禁止の一覧の委任**' "$STOP" | grep -F '`聖域の変更の承認: `' | grep -qF '6 に当たり'
}

@test "parent merge: the parent passes a checked sanctuary record to the decider as a fenced section the scope names" {
  p="$(grep -F '**聖域の委任の確認**' "$MERGE")"
  [ -n "$p" ]
  grep -qF '`## 聖域の委任の確認`' <<<"$p"
  grep -qF '`有効`' <<<"$p"
  grep -qF '`聖域の範囲: 受け入れ条件の内側`' <<<"$p"
  grep -qF '`MERGE_CONDITION`' <<<"$p"
  grep -qF '`主が個別に許したファイル:`' <<<"$p"
  scope="$(awk '/^## /{f=($0 == "## 守備範囲")} f' "$MERGE")"
  grep -qF '親が確かめて足す `## 聖域の委任の確認` の節' <<<"$scope"
}

@test "sanctuary record issue: the gate judges each sanctuary file, including rename sources, and unknown means outside" {
  s="$(awk '/^#### 3-0\. /{f=1;print;next} /^#### /{f=0} /^### /{f=0} f' "$DECL")"
  grep -qF 'PR の変更ファイル（rename 元を含む）' <<<"$s"
  grep -qF '聖域のファイルごとに' <<<"$s"
  grep -qF '受け入れ条件か触るファイルにそのファイルが名指しされ、変更の中身が受け入れ条件の文から外れないときだけ内側。それ以外と判断できないときは外側' <<<"$s"
}

@test "sanctuary record issue: an owner's direct reply checked by the direct match also leaves the individually-allowed line" {
  # 子のタブ（エピックの子）でも本体のタブ（エピックの外）でも、主の直接の返事を直接の照合で確かめたら同じ形の行を残す
  c="$(grep -F -- '- **記録を残す止まり**' "$CHILD")"
  grep -qF '`owner-reply-check.sh <セッション ID> <原文>`' <<<"$c"
  grep -qF '`主が個別に許したファイル: <パス>（<停止の記録の URL>） セッション <ID> / MATCH <timestamp> / 原文 <原文>`' <<<"$c"
  # 主に聞く理由の段落は develop の SKILL.md から references/owner-decisions.md へ移した
  sk="$(grep -F '本体・W・G が主に聞くのは' "$PLUGIN_DIR/skills/develop/references/owner-decisions.md")"
  grep -qF '`owner-reply-check.sh <セッション ID> <原文>`' <<<"$sk"
  grep -qF '`主が個別に許したファイル: <パス>（<停止の記録の URL>） セッション <ID> / MATCH <timestamp> / 原文 <原文>`' <<<"$sk"
  # ゲートは親経由の行と直接の行の両方を数える
  s="$(awk '/^#### 3-0\. /{f=1;print;next} /^#### /{f=0} /^### /{f=0} f' "$DECL")"
  grep -qF -- '--relayed' <<<"$s"
  grep -qF '主が個別に許したファイル: <パス>（<停止の記録の URL>） セッション <ID> / MATCH <timestamp> / 原文 <原文>' <<<"$s"
  grep -qF '`owner-reply-check.sh <ID> <原文>`' <<<"$s"
}

@test "parent merge: the inside comment counts only from an OWNER, MEMBER or COLLABORATOR, the latest on the current HEAD" {
  p="$(grep -F '**聖域の委任の確認**' "$MERGE")"
  grep -qF '今の HEAD の `聖域の範囲:` のコメントのうち、投稿者の `author_association` が OWNER・MEMBER・COLLABORATOR の最新のものが `受け入れ条件の内側`' <<<"$p"
}

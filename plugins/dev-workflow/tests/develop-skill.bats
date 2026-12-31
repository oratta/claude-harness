#!/usr/bin/env bats
#
# develop スキル（本体＝オーケストレータ）の構造検証（issue #203）
#
# SKILL.md は実行コードではないため、規定（いつ使うか・本体の禁止事項・入口 0・
# 1 ループ・モデル・実行モード・前提・エピック）の記述が存在することを文書アサーションで検証する。
# 内容は develop_procedures / codex_procedures の集合で確認し、入口と量は別テストで守る。
#
# spec: dev-workflow-develop, dev-workflow-execution-strategy (REMOVED), dev-workflow-escalation-tripwires

load lib/develop-docs
load lib/gate-docs

setup() {
  # 文面検査の正規表現（[^。]* など）は多バイトを 1 文字として数える UTF-8 ロケールが前提。
  # LANG 未設定（C ロケール）だと [^。] が日本語の文字を構成するバイトを除外して空振りする（#662）
  export LC_ALL=C.UTF-8
  PLUGIN_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  SKILL_DIR="${PLUGIN_DIR}/skills/develop"
  SKILL="${SKILL_DIR}/SKILL.md"
  # エピックの 2 節は SKILL.md から references/ へ移した（#1219）
  # Paragraph wording is checked across the epic references; reading boundaries have their own tests.
  EPIC="$BATS_TEST_TMPDIR/epic-all.md"
  cat "${PLUGIN_DIR}/skills/develop/references/epic.md" > "$EPIC"
  for doc in loop stop delegation merge-wait multirepo subagent keepalive; do
    if [ -f "${PLUGIN_DIR}/skills/develop/references/epic-$doc.md" ]; then cat "${PLUGIN_DIR}/skills/develop/references/epic-$doc.md" >> "$EPIC"; fi
  done
  EPIC_CHILD_STOP="${SKILL_DIR}/references/epic-child-stop.md"
  # 「保留で止まるときの引き継ぎ」節は SKILL.md から references/ へ移した（#1220）
  # 「レビューの周を主に聞かずに続ける（直し方の判定）」節は SKILL.md から references/ へ移した（#1222）
  gate_test_docs
}

# 「## <見出し>」から次の「## 」までを切り出す
# 第 2 引数で読むファイルを変えられる（既定は SKILL.md）
section() {
  if [ "$1" = 'エピックの扱い' ] && [ "${2:-}" = "$EPIC" ]; then cat "$EPIC"; return; fi
  awk -v h="## $1" 'index($0, h)==1 && $0 !~ /^### /{f=1; print; next} /^## /{f=0} f' "${2:-$SKILL}"; }
frontmatter() { awk 'NR==1 && /^---$/{f=1; next} f && /^---$/{exit} f' "$SKILL"; }

# 「1 ループ」のコードブロックから工程の指示を切り出す。境界は**行頭の工程ラベル**だけで、
# 説明文の途中に出てくる "(3a)" / "(4)" のような参照では区切らない（本文に無害な行を足しても
# 切り出し位置がずれないようにするため）。
#   top_step 3  : 列 0 の "(3) " から次の列 0 の "(N) " の手前まで
#   substep 3a  : インデントされた "(3a) " から次の "(3a)/(3b)/(3)" ラベルか列 0 の "(N) " の手前まで
#                 （字下げした "(3) " の行は (3) 全体への注記で、(3a) にも (3b) にも属さない）
top_step() { awk -v s="$1" '$0 ~ "^\\(" s "\\)[[:space:]]" {f=1; print; next} f && /^\([0-9]+\)[[:space:]]/ {f=0} f'; }
substep() { awk -v s="$1" '$0 ~ "^[[:space:]]+\\(" s "\\)[[:space:]]" {f=1; print; next} f && (/^[[:space:]]+\(3[ab]?\)[[:space:]]/ || /^\([0-9]+\)[[:space:]]/) {f=0} f'; }

# 否定アサーション: refute "<本文>" -F|-E '<パターン>'
# bats（bash の set -e）は `!` を先頭に付けたコマンドの失敗を無視するため、テストの最終行以外に
# 書いた `! ... | grep -q ...` は退行を検出できない（bats 1.13 で実測）。否定はこの関数で書く。
refute() {
  local body="$1"; shift
  if grep -q "$@" <<<"$body"; then
    echo "一致してはならないパターンに一致した: $*" >&2
    return 1
  fi
}

# --- 存在・frontmatter ---

epic_step() {
  local number=$1
  awk -v start="^$number\\. " '
    $0 ~ start { reading=1; print; next }
    reading && /^[^[:space:]]/ { exit }
    reading { print }
  ' "$SKILL_DIR/references/epic-loop.md"
}

@test "skill: develop SKILL.md exists and the old issue-only skill dir is gone" {
  [ -f "$SKILL" ]
  [ ! -e "${PLUGIN_DIR}/skills/github-""issue" ]
}

@test "frontmatter: name is develop and version is at least 2.0.0" {
  frontmatter | grep -q '^name: develop$'
  v="$(frontmatter | awk -F': ' '/^version:/{print $2; exit}')"
  [ -n "$v" ]
  printf '2.0.0\n%s\n' "$v" | sort -V -C
}

# --- 実行モード ---

@test "token budget: exit 2 stops before spawn / SendMessage / Codex, decides by the criteria, and asks only at the 800-line stop" {
  s="$(develop_procedures)"
  grep -q 'exit 2' <<<"$s"
  grep -q 'spawn / .*op:role-resume.*/ Codex への委譲をせず' <<<"$s"
  sec="$(awk '/\*\*exit 2（上限超）\*\*/{f=1} /^決めたあとの動き:/{f=0} f' <<<"$s")"
  grep -qF 'needs-approval' <<<"$sec"
  grep -F '`triggers` に `impl_lines` があり' <<<"$sec" | grep -qF '続けるか、範囲外として閉じるか'
  grep -F '`triggers` に `impl_lines` があり' <<<"$sec" | grep -qF '実物の行つき'
  grep -F '`triggers` に `impl_lines` があり' <<<"$sec" | grep -qF 'エピックの外は主に知らせる'
  grep -F 'それ以外' <<<"$sec" | grep -F 'parent-pass-criteria.md` の上限の判断基準の節' | grep -qF '主にも親にも聞かない'
  grep -qF '全モデル週次枠が depleted でも止まらない' <<<"$sec"
  grep -q 'unmanned' <<<"$sec"
}

@test "token budget: measurement is not placed in the Codex adapter reference" {
  run grep -F 'pr-token-budget' "${PLUGIN_DIR}/scripts/codex-worker.py"
  [ "$status" -eq 1 ]
}

@test "no-point check (#1653): step (4) handles needs-no-point-check by starting the decider, posting the record and starting the pass G" {
  # #2077: (4) の return の一覧で読む
  section '1 ループ' | top_step 4 | grep -F 'return「' | grep -qF 'needs-no-point-check'
  nc="$(develop_status needs-no-point-check)"
  [ -n "$nc" ] || { echo "no needs-no-point-check line in step (4)"; return 1; }
  for token in 'PR トークン上限' 'dev-workflow:decider' '`opus`' '宣言の本文と PR の差分だけ' '記録を PR に' '合格処理の G を新しく起こす' '`stages/no-point-check.md`' '6-0' 'SHARED_BUDGET_MODE=depleted' '`論点なしの確認: 判断できない`' 'ラベルを付けず' '主に聞かない' '同じ宣言・同じ HEAD' '起こし直さず'; do
    grep -qF -- "$token" <<<"$nc" || { echo "missing: $token"; return 1; }
  done
  grep -qF '6-0.' "${PLUGIN_DIR}/skills/pr-review-gate/stages/no-point-check.md"
  # 記録の書式は no-point-check.md を正本にし、SKILL.md に再掲しない
  ! grep -qF '確認者: dev-workflow:decider（' <<<"$nc" || return 1
}

@test "no-point check (#1653): the model table has the no-point checker row (decider, opus, not started when depleted)" {
  row="$(section 'モデル' | grep -E '^\| ' | grep -F '論点なしの確認役')"
  [ -n "$row" ] || { echo "no no-point checker row"; return 1; }
  grep -qF '`dev-workflow:decider`' <<<"$row"
  grep -qF '`opus`' <<<"$row"
  grep -qF 'depleted' <<<"$row"
  grep -qF '起こさず' <<<"$row"
}

# --- Requirement: 親は主の答えを書き換えずに送り、子は照合せず親の指示を主の指示と同じに扱う（#1059 を #2124 で禁止の一覧に置き換え） ---
# 照合の対象は develop の SKILL.md・references/epic.md・references/epic-child-stop.md の文だけで、openspec の spec の文言は照合しない。

@test "parent reply (#2124): Orca step 8 reports in the body and relays the owner's answer unchanged after allow" {
  line="$(grep -E '^8\. `stopped <N>\.\.\.` で起こされたら' "$EPIC")"
  grep -qF '本文で報告する（質問ツールで聞かない）' <<<"$line"
  grep -qF '**禁止の一覧** の段落どおり `allow` してから' <<<"$line"
  grep -qF '主の答えは書き換えず、何も足さない' <<<"$line"
  grep -qF '照合のための停止の記録の URL も書かない' <<<"$line"
}

@test "parent reply (#2124): the child's 'reply from the parent' item does not check and runs check only for denylist items" {
  item="$(grep -F -- '- **親から届いた返事**' "$EPIC_CHILD_STOP")"
  grep -qF '照合せず、親の指示を主の指示と同じに扱う' <<<"$item"
  grep -qF '**禁止の一覧で確かめる** で `check` してから進め' <<<"$item"
  grep -qF 'G が子の一覧の `pr-risk` を確かめる' <<<"$item"
}

@test "parent reply (#2124): a reply on a relaunch or to a running child is handled before resume step 2" {
  item="$(grep -F -- '- **親から届いた返事**' "$EPIC_CHILD_STOP")"
  grep -qF '止まらずに動いている今の端末へ届いたときも' <<<"$item"
  grep -qF '「新しいセッションでの再開」の手順 2 より先に当てる' <<<"$item"
}


@test "parent reply (#2124): a reply that refuses the acceptance is followed without waking G" {
  item="$(grep -F -- '- **親から届いた返事**' "$EPIC_CHILD_STOP")"
  grep -qF '返事が許容しないと読めるときは、G を起こさずに返事の代わりの指示に従う' <<<"$item"
}

# spec: dev-workflow-develop（Orca 経路の親は止まった子を解決し、解決できないものを主に分かる形で上げる）

@test "skill (cross-repo): the child side and ci-watch accept the reply heads with (<owner>/<repo>)" {
  c="$(section 'エピックの子が主の返事を待って止まるとき' "$EPIC_CHILD_STOP")"
  printf '%s\n' "$c" | grep -qF '親エピック #<E>（<owner>/<repo>）の判断（主の承認ではない）: '
  printf '%s\n' "$c" | grep -qF '主の返事（親エピック #<E>（<owner>/<repo>）経由）: '
  w="$(grep -F '親エピック #<E> の判断（主の承認ではない）:' "$PLUGIN_DIR/references/ci-watch.md")"
  printf '%s\n' "$w" | grep -qF '親エピック #<E>（<owner>/<repo>）の判断（主の承認ではない）:'
}

@test "idle compaction (#1385): common entrance checks applies and verifies without per-worktree approval" {
  s="$(section '開始時の idle compaction 設定')"
  [ -n "$s" ]
  printf '%s\n' "$s" | grep -qF 'references/reply-after-idle.md'
  printf '%s\n' "$s" | grep -qF 'Read'
  printf '%s\n' "$s" | grep -qF '従う'
  for word in '親・子・単発' '新セッション' 'compact 後'; do
    printf '%s\n' "$s" | grep -qF "$word" || return 1
  done
  for word in '--check' '--apply' '/config'; do
    if printf '%s\n' "$s" | grep -qF -- "$word"; then
      echo "startup details belong in reply-after-idle.md: $word"
      return 1
    fi
  done
  s="$(section '開始時の設定' "$SKILL_DIR/references/reply-after-idle.md")"
  grep -qF 'op:idle-config' <<<"$s"
  s="$(section 'op:idle-config' "${PLUGIN_DIR}/references/develop-providers/claude.md")"
  for word in '--check'  '--apply' '<worktree>' 'exit 0' 'exit 1' 'exit 2' '親・子・単発' 'interactive / unmanned' '新セッション' 'compact 後' '一度の承認' '承認確認・追加質問はしない' '他キー・別ファイル・symlink 先' '従来の聖域承認' '自動復元しない' '/config' '再起動' '開始を止め' '通常の自動 compact' 'Codex worker'; do
    printf '%s\n' "$s" | grep -qF -- "$word" || return 1
  done
  start="$(grep -n '^## 開始時の idle compaction 設定' "$SKILL" | cut -d: -f1)"
  roles="$(grep -n '^## Role profile' "$SKILL" | cut -d: -f1)"
  [ "$start" -lt "$roles" ]
}

@test "parent resume (#1385): time classification precedes events and preserves all pending input" {
  p="$(cat "$SKILL_DIR/references/reply-after-idle.md")"
  [ -n "$p" ]
  for word in '手順 3〜8' '主の返事' '起床の API リクエストを除いた待機前' 'キャッシュを書いた行の時刻' '60 分以上' 'closed / done / stopped / unrecorded' '長い timeout' 'スリープ' '子を調べ直さず' 'wait を掛け直さず' 'worktree' 'stderr / exit code' '元セッション ID / 発言 uuid / 時刻' '/develop <エピック番号>' '記録に失敗' '未保存内容'; do
    printf '%s\n' "$p" | grep -qF "$word" || return 1
  done
  p7="$(epic_step 7)"
  local reply
  reply="$(printf '%s\n' "$p7" | grep -F '未処理の主の返事は')"
  for word in '保存した元セッション ID・発言 uuid で元発言を' '手順 8 の停止 uuid（空なら最新の停止記録 URL）で対象を照合' '主本人の原文と一致した返事→通知→純粋な timeout' '引き継ぎコメントの写しだけで許容とせず' '旧親への打ち直しは求めない' '同じ uuid（空なら同じ停止記録 URL）への送信済みの判断は再送しない'; do
    printf '%s\n' "$reply" | grep -qF "$word" || return 1
  done
  for word in 'pending-owner' '停止記録 URL' '条件 (d)' '終了直前の確認' '新たな 6 時間待ち'; do
    printf '%s\n' "$p7" | grep -qF "$word" || return 1
  done
  l="$(section '主への報告' "$SKILL_DIR/references/epic-loop.md")"
  epic_step 5 | grep -F '純粋な timeout' | grep -qF '読まず報告せず'
  parent="$(section '親への適用' "$SKILL_DIR/references/reply-after-idle.md")"
  printf '%s\n' "$parent" | grep -F '| 親の最後のリクエストから 60 分未満' | grep -qF '| そのまま続ける |'
  printf '%s\n' "$parent" | grep -F '| 親の最後のリクエストから 60 分以上' | grep -qF '| 起動し直す |'
  printf '%s\n' "$l" | grep -qF '旧親の再開案内'
}

@test "epic: the merge wait and the implementation-diff cap read this stop's record, not the latest one" {
  p="$(grep -F '**マージ待ちの子**' "$EPIC")"
  printf '%s\n' "$p" | grep -qF 'のうち、今回の止まった理由が `PR のマージ待ち（` で始まる子は'
  p="$(grep -F '**実装の差分の上限の子**' "$EPIC")"
  printf '%s\n' "$p" | grep -qF '手順 8 で、今回の止まった理由が `実装の差分の上限（` で始まる子（'
  ! grep -qF '最新の `子の停止: 主の返事待ち` の記録' "$EPIC" || return 1
  grep -qF '今回の停止の記録' "$PLUGIN_DIR/skills/develop/references/parent-merge-criteria.md"
  ! grep -qF '最新の `子の停止: 主の返事待ち` の記録' "$PLUGIN_DIR/skills/develop/references/parent-merge-criteria.md" || return 1
}

# spec: dev-workflow-develop（本体は着手前に読む量を 4 つの規則で絞る。#1902）

@test "startup reads: the 3 files named in SKILL.md match the startup budget file (#1902)" {
  budget="${PLUGIN_DIR}/../../tests/develop-startup-budget.txt"
  core="$(sed '/<!-- startup-core-end -->/,$d' "$SKILL")"
  while read -r path _; do
    printf '%s\n' "$core" | grep -qF "\`$path\`"
  done < "$budget"
  [ "$(wc -l < "$budget" | tr -d ' ')" -eq 3 ]
}

@test "ci-watch.md references under skills resolve from the document location (#1917)" {
  run python3 -B - "$PLUGIN_DIR" <<'PY'
import re, sys
from pathlib import Path
plugin = Path(sys.argv[1]).resolve()
root = plugin.parent.parent
pat = re.compile(r'(?:\]\(|`)([^`()\s]*/ci-watch\.md)(?:#[^`)\s]*)?(?:\)|`)')
bad = []
for doc in sorted((plugin / 'skills').rglob('*.md')):
    for n, line in enumerate(doc.read_text().splitlines(), 1):
        for ref in pat.findall(line):
            if not (doc.parent / ref).is_file():
                bad.append(f'{doc.relative_to(root)}:{n}: {ref}')
print('\n'.join(bad))
sys.exit(1 if bad else 0)
PY
  echo "$output"
  [ "$status" -eq 0 ]
}

@test "parent direct send (#1998): a direct send to the child terminal starts with the parent judgement head" {
  f="${SKILL_DIR}/references/epic-stop.md"
  grep -qF '別のエピックの親も含め、子へ指示を送るときは頭の印が付く `reply` を使い、子の端末へ手で打ち込まない' "$f" || return 1
  grep -qF '`reply --as parent` は本文の頭を `親エピック #<エピック> の判断（主の承認ではない）: ` にする' "$f" || return 1
  grep -qF 'この頭の無い本文は主が子のタブに打ち込んだ入力と同じに扱われ、そのターンの止まりは下の `owner-away` で知らせるだけになる' "$f" || return 1
}

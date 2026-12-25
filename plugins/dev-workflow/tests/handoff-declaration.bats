#!/usr/bin/env bats
#
# 手渡し規則の正本（`skills/develop/references/decision-criteria.md` の
# 「コンテキスト上限（サブエージェントの手渡し）」節と、W と G の宣言を持つ
# `skills/develop/references/return-declaration.md` の 2 か所。#1683）が①〜④を現に規定していることの検査
#
# 2026-09 の事故（バックグラウンドコマンド待ちで idle になっていた前任 W を「工程を終えた」と
# 誤認して手渡し、同じ worktree に新旧 2 人の W が並んだ）を受けて、判定材料を本体側の内容
# 判断から W / G 側の return 1 行目宣言に移した。その規則を 10 前後の面に言い換えて配ったことが
# 3 周続けての書き換え漏れを生んだので、本文を正本 1 箇所に畳み、他の面は参照だけを書く設計にした。
#
# 「本文が正本 1 箇所にしかない」ことはこのファイルでは検査しない。規則の言い換えを機械で
# 検出する試みは PR #253 で 7 周続けて fail-open で落ちており、機械検査が成立するかごと
# follow-up issue に切り出した（下の spec 参照）。再掲を捕まえるのは spec の MUST NOT と
# 仕様レビューである。
#
# このファイルが担う検査は 1 つ: 正本が①〜④を実際に規定していること（`criteria:` 系）。
# spec は①〜④の答えを再掲しないので、正本の答えが逆に書き換わったときに落ちるのはこのテストだけ。
#
# spec: dev-workflow-execution-strategy, dev-workflow-develop

setup() {
  PLUGIN_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  CRITERIA="${PLUGIN_DIR}/skills/develop/references/decision-criteria.md"
  RETURN_DECL="${PLUGIN_DIR}/skills/develop/references/return-declaration.md"
  SKILL="${PLUGIN_DIR}/skills/develop/SKILL.md"
}

# 「## <見出し>」から次の見出し（`## ` または `### `）までを切り出す。
# `## ` だけで止めると、節のあとに続く `### ` 小節まで巻き込む（正本の節では残量モードの 2 小節が
# 入り、正本の本文がその小節へ移動しても `criteria:` 系が緑のままになる。PR #253 のレビュー指摘）。
section() { awk -v h="## $2" 'index($0, h)==1 && $0 !~ /^### /{f=1; print; next} /^#{2,3} /{f=0} f' "$1"; }

# 正本 = decision-criteria.md のコンテキスト上限節（本体向け）＋ return-declaration.md の全文（W と G の宣言。#1683）
cap_sec() { section "$CRITERIA" 'コンテキスト上限（サブエージェントの手渡し）'; cat "$RETURN_DECL"; }
role_sec() { section "$SKILL" '本体の役割'; }

# ---------------------------------------------------------------------------
# 1. 正本が①〜④を規定していることの検査
#
# spec（dev-workflow-execution-strategy）は①〜④の答えを再掲しない（MUST NOT）ので、
# 正本が「上限超過なら即座に手渡してよい」に書き換わっても `openspec validate` は通る。
# 規範の中身を担保するのはこの節の検査だけなので、他の検査を外すときも一緒に落としてはならない。
# `grep` の引数として正本の断片を引用することは、spec が禁じる「言い換え」に当たらない
# （テストは読ませる面ではなく、正本の本文が壊れていないことを機械的に検査する面であるため）。
# ---------------------------------------------------------------------------

# ①送ってよい SendMessage と送ってはならない SendMessage

# ②手渡しを行ってよい条件
@test "criteria(2): handoff is permitted only when the predecessor declared process-complete" {
  cap_sec | grep -qF '工程完了: <工程名>'
  cap_sec | grep -qF '手渡しの許可'
  # 「行ってよいのは…のいずれかだけ」を述語ごと固定する（限定が外れる反転を落とす）
  cap_sec | grep -qF 'を行ってよいのは、①前任の直近の return の 1 行目が'
  cap_sec | grep -qF '完全一致するとき'
  cap_sec | grep -qF 'のいずれかだけ'
}

@test "criteria(2): the cap alone is not a reason to swap the predecessor out right now" {
  cap_sec | grep -qF '「今すぐ交代させる」条件ではない'
}

@test "criteria(3): idle while waiting is distinguished from a completed return" {
  cap_sec | grep -qF 'idle'
  cap_sec | grep -qF '工程の終わりではない'
}

# ④前任が動作中のまま交代させる手順と、その待ち方
@test "criteria(4): predecessor still running requires a stop instruction before handoff" {
  cap_sec | grep -qF '停止を指示'
  cap_sec | grep -qF '破壊的 git 操作'
  # 順序まで固定する。「停止確認」の語だけを見ると、spawn を先に許す反転が素通りする
  cap_sec | grep -qF 'を受け取ってから手渡し先を spawn する'
  cap_sec | grep -qF '停止確認を受け取る前に手渡し先を spawn しない'
}

# 同一 worktree の同一役割は 1 人（dev-workflow-develop の別要件）
@test "skill: same-worktree same-role concurrency is capped at one" {
  role_sec | grep -qE '1 人|同時に動く同一役割'
  role_sec | grep -qF '別々の worktree'
}

# ⑤停止確認が返らないときの終端（#266）。帰結は「手渡さず止めて人間に報告」で、第 3 の経路を作らない
@test "criteria(5): terminal needs both elapsed-since-stop and transcript-idle, measured through op:context-refresh" {
  cap_sec | grep -qF '停止確認が返らないときの終端'
  cap_sec | grep -qF '停止指示からの経過時間が `DEV_WORKFLOW_STOP_CONFIRM_TIMEOUT` 以上、かつ前任のトランスクリプトの無更新時間が `DEV_WORKFLOW_STOP_CONFIRM_STALL` 以上'
  cap_sec | grep -qF 'op:context-refresh'
  grep -qF 'subagent-context.sh <名前>' "$PLUGIN_DIR/references/develop-providers/claude.md"
  grep -qF '同じ名前に `--stop-since <停止を指示した epoch 秒>`' "$PLUGIN_DIR/references/develop-providers/claude.md"
  grep -qF 'subagent-context.sh --file <同じ transcript_path>' "$PLUGIN_DIR/references/develop-providers/codex.md"
  grep -qF '同じ transcript_path への `--file` 計測に `--stop-since <停止を指示した epoch 秒>`' "$PLUGIN_DIR/references/develop-providers/codex.md"
}

@test "criteria(5): reaching the terminal stops work and reports to the human, never spawns the successor" {
  cap_sec | grep -qF '手渡し先を spawn せず、その作業を止めて人間に報告する'
  # 反転（前任を放置して spawn してよい）を落とす: 禁止の述語と、第 3 の経路でない旨を固定する
  cap_sec | grep -qF '終端は第 3 の経路ではない'
  cap_sec | grep -qF '前任を放置したまま手渡し先を spawn してはならない'
  cap_sec | grep -qF '人間の返事も経過時間も、停止確認の代わりにならない'
  if cap_sec | grep -qF '前任を放置して手渡し先を spawn してよい'; then return 1; fi
}

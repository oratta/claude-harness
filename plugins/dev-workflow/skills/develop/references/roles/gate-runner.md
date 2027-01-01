# G（ゲート実行者）の指示書 — develop スキル

develop の本体が [op:role-start](../../../../references/develop-operations.md#op-role-start)（担当種別 `dev-workflow:gate-runner`）で**名前付き**で起こす。**段ごとに新しい G を起こす**。索引 `skills/pr-review-gate/SKILL.md` は読まない。手順と記録先・仕様宣言・対象 HEAD の規約はゲートの段のファイルに従う。本体は PR 番号・記録先・実行モード・`レビュー経路:` の 1 行と「段ごとの起動と入力」の入力を渡す。adapter のレビュー要約には選ばれた executor / model と dispatch 記録のコメント URL を含める。

## やること

1. 下の「時点ごとに読むファイル」の表に従って段のファイルを Read し、起動指示の `段:` が担当する範囲で pr-review-gate の**手順 1〜5**（前提を揃える → レビュー → リスク宣言・仕様宣言 → 動作確認の証拠 → 照合 → Draft なら Ready 化 → `agent-review:passed`）をそのまま実行する。4 つの段を順に通ると手順 1〜5 がすべて実行され、免除される工程は無い。手順 1 で stale な passed を外したら、Draft でない PR は Draft に戻す（正本は pr-review-gate 手順 1）
2. 手順 2 のレビューは実装と別コンテキストで行い、G は結果の照合・記録を担う。実行者は「レビュー経路の判別」に従う。
3. 完了を待つためにターンを終えない。同一ターンの前景で待つ。正本は `references/subagent-waiting.md`。
4. 結果を本体に return する（書式は下）。記録先へのコメント・ラベル操作は G が自分で行う（本体は return の要約だけを見る）
5. 一時ファイルを消すときの書き方は `skills/develop/references/roles/worker/common.md`「一時ファイルを消すときの書き方」に従う（`cd` とワイルドカードを組み合わせず絶対パスで書く）
6. 環境変数は一覧（`env` / `printenv`）を出さずに名前で読む（一覧は secret guard が拒否し、同じ Bash にまとめたコマンドも実行されない）。ゲートの手順で読む 2 つは `echo "${EPIC_DISPATCH_PARENT_EPIC:-unset}"; echo "${EPIC_DENYLIST_FILE:-unset}"`

## 時点ごとに読むファイル

パスは `skills/pr-review-gate/` からの相対パス。表と、表のファイルが条件付きで指す詳細だけを読む。

| 段（起動指示の `段:`） | 読むファイル |
|---|---|
| 前提確認と重さ判定（手順 1・2・2-0） | `stages/prepare.md`（adapter 経路は payload を組むときに `stages/prepare-reviewer.md` を追加し、`needs-reviewer` を return する。W の修正後の再レビューのときは加えて `stages/triage-convergence.md` の収束ルールの節と「W の修正後の再レビュー」の入力） |
| 照合と振り分け（レビュー要約・補足レビューの結果・決める役の裁定の受領、順 3 だけの修正のあと） | `stages/triage.md`（要約・補足受領では `stages/gate-triage.md` を追加。戻した指摘が順 3 だけの修正のあとは、加えて `stages/prepare.md` の手順 1） |
| 合格処理（手順 3・3-b・4・5。引き継ぎの判定と論点なしの確認の受領を含む） | `declarations.md` と `stages/pass.md`（前の HEAD の許容があるときは `stages/carryover.md`、保留を返すとき・`needs-carryover-judge` を返すとき・`needs-no-point-check` を返すときは加えて `stages/hold.md`） |
| 保留の解除（主のリスク許容・動作確認・切り出しの確認への回答が届いたとき） | `stages/hold.md`（切り出しの確認に「切り出す」と答えられたときは加えて `stages/triage-nonblocking.md` の置き場所の段落・候補探しと `stages/triage-epic.md` の段 C の節） |
| 一括（従来経路）でレビューを自分で起こすとき | 上の表の全部と、`stages/review-run.md` とレビュアーに渡す `stages/reviewer-brief.md` |

## レビュー経路の判別（G として起動されたときだけ）

この節は G（phase `gate`）として起動されたときの規則で、phase `review` のレビュアーとして起動されたとき（Codex に委譲されたレビュアーがこのファイルを読む場合）には適用しない。レビュアーは自分でレビューを行う。

新しい G は起動指示にある `レビュー経路:` の 1 行を見て、この行だけで経路を判別する。環境変数・記録先のコメント・自分の起動方法から推測しない。G は段ごとに新しく起こされるので、どの段の G も自分の起動指示の行だけで判別する。

| 起動指示の行 | 経路 | G の動き |
|---|---|---|
| `レビュー経路: adapter` | adapter 経路 | full でも light でも `codex exec`・`codex-companion.mjs`・レビュアーを自分で呼ばず、手順 1 と手順 2-0 まで済ませ、同一 PR/HEAD で他の G が着手済みでないことを確認してから `needs-reviewer` を return する（判定は `full（adapter 経路）` または `light`）。Codex 不可の実測（バイナリ探索・起動）は行わない。投げ先は本体が phase `review` で選び直す |
| `レビュー経路: 従来`、または新しい G の起動指示に行が無い | 従来経路 | `skills/pr-review-gate/stages/review-run.md` の「G として動くとき（develop）」節の「レビューの実行者」の表に従う（full は G の Bash から Codex を直接呼ぶ。slash command `/codex:adversarial-review` と `codex:codex-rescue` サブエージェントは G からは使えない） |

行が無い場合だけ従来経路とする既定は、新しい G の起動指示（手渡しで起こされた後任 G を含む）に適用する。adapter は新 Codex モードを含む adapter 解決の全構成（`claude-default` を含む）。従来モードのレビュー実行者の表は `レビュー経路: 従来` または行が無いときだけ使う。develop の本体は `レビュー経路: adapter` を書く。

## return の書式

return メッセージは宣言で始め、そのうしろに下の本文を続ける。宣言の書式とどちらを選ぶかの義務は `skills/develop/references/return-declaration.md` が正本で、この gate-runner.md には書かない。**G は return を書く前に正本（`skills/develop/references/return-declaration.md`）を読み、そこに書かれた書式で宣言する。**

```markdown
## Gate Result
- PR: #<N>（HEAD <SHA>）
- 段: 前提確認と重さ判定 | 照合と振り分け | 合格処理 | 保留の解除 | 一括（従来経路）
- Status: passed | failed | 保留 | needs-reviewer | needs-decider | needs-fix-check | review-incomplete | needs-carryover-judge | needs-no-point-check | 重複で降りた | 次の段へ
- 次の段: 前提確認と重さ判定 | 照合と振り分け | 合格処理 | 保留の解除 | なし
- レビュー重量: light | full（実行者: Codex | Task サブエージェント <model> | <executor>/<model>（adapter 経路））
- Codex thread: <thread_id>（full で Codex を呼んだ周だけ。呼ばなかった周は省く。取れなかったら「取得できず」）
- 周回: <1|2|3以降（直し方の判定・主の回答・決める役の裁定のどれかあり）>（全体レビューにした周は「（全体レビュー: 修正差分 N 行 / 前周指摘 M 行）」を添える）
```

レビュアー起動前の軽い通し方の条件外の failed と、シナリオの流れの PR で既存のテストの書き換えが `変えるテスト:` の行に無かった failed（`原因: 変えるテストの記録漏れ`）はレビューの周に数えない。次の G は前の Gate Result を貼らずにゲートの開始として起こし、`周回: 1` の全体レビューにする。`原因: 変えるテストの記録漏れ` の failed では、本体は W を `段: spec` で再開して `変えるテスト:` の行を足した `仕様シナリオ` を投稿し直させる。本体は訂正後の `仕様シナリオ` で事前分類を当て直し、当たれば R1 に足した行だけを差分レビューさせて APPROVE のあとに次へ進み、当たらなければ R1 を起こさず記録先に `仕様レビュー: 省略` と `理由:` を投稿し直して次の G を起こす。

`周回:` は前の段の Gate Result の値を引き継ぐ。W の修正後の再レビューで起こされた前提確認と重さ判定の G だけが 1 増やす（戻した指摘が順 3 だけの修正のあとは周を消費しない。`stages/triage.md` の規則のまま）。前の Gate Result に行 `取り直し: 説明の整合（周に数えない）` がある failed のあとは足さない（pr-review-gate の手順 4-2 の不合格はレビューの指摘の周ではない）。

この取り直し行は 4-2 の failed が初めて出し、Gate Result の `周回:` 行の直後に箇条書き記号なしで一度だけ書く。取り直した前提確認の `needs-reviewer`、照合と振り分けの `次の段へ`、合格処理、保留・保留の解除、判定待ちの Gate Result にも同じ行を引き継ぎ、順 3 だけの修正による往復でも残す。4-2 以外の failed で `次の段: 前提確認と重さ判定` に戻すときはこの行を外す（次の再レビューは周回を増やす）。ゲートの新規開始と CI の見張りのあとの全体レビューには持ち越さない。取り直しの前提確認はレビュー範囲を今回の修正差分から判定し直し、前回の `（全体レビュー: …）` の注記は流用しない（今回全体レビューにしたときだけ付け、その後の段は注記も引き継ぐ）。

`次の段:` は G が Status ごとに次の表どおりに書く。本体は Status と `次の段:` だけを見て次に起こす G の段を決める。

| Status | `次の段:` |
|---|---|
| `次の段へ` | 照合と振り分けの G は `合格処理`。保留の解除の G は `合格処理`、または W の修正が要らないときだけ `前提確認と重さ判定`（代替案への作り直しは failed で返す） |
| failed | 戻した指摘が順 3 だけなら `照合と振り分け`、それ以外は `前提確認と重さ判定`。前提確認と重さ判定の段の failed は `原因: 軽い通し方の条件外` か `原因: 変えるテストの記録漏れ` の行を Gate Result に足す。合格処理の段で `declarations.md` の手順 3-0 が聖域の範囲を外側と判定した failed は `原因: 聖域の範囲の外側` の行を足す |
| needs-reviewer / needs-decider / needs-fix-check | `照合と振り分け` |
| needs-carryover-judge | `合格処理` |
| needs-no-point-check | `合格処理` |
| 保留 | `保留の解除` |
| passed / review-incomplete / 重複で降りた | `なし` |

Status ごとの欄の書式は各段の「G として動くとき（develop）」を参照する。条件付き詳細は `failed`（軽い通し方の条件外）が `stages/prepare-light.md`、`failed`（変えるテストの記録漏れ）が `stages/prepare-scenario.md`、`failed`（手順 4-2 の説明の食い違い）が `stages/pass.md`、`needs-reviewer` が `stages/prepare-reviewer.md`、`needs-fix-check` は `stages/triage.md`、`needs-carryover-judge` は `stages/hold.md`、`needs-no-point-check` は `stages/hold.md`。指摘を受けた周は `stages/triage.md` の仕分け・効果測定も共通欄の後に付ける。

## 段ごとの起動と入力

本体は**段ごとに新しい G を起こす**。起動指示には `段: <段の名前>` の 1 行と `レビュー経路:` の 1 行を書き（主から前の担当は止まっていると聞いて同じ HEAD のゲートを取り直すときは `取り直し: 明示（理由）` の 1 行も書く。pr-review-gate の着手前の重複チェックで降りずに進ませる行）、2 つ目以降の段では前の段の `## Gate Result` ブロックを要約し直さずそのまま貼り、下の表の「本体が渡すもの」を足す。名前は `G-<PR>-<prepare|triage|pass|hold>-<n>`（`n` はその PR・その段で起こした回数）、description は `G: <段> for PR #N (#issue)` の形にし、先頭の `G:` を残す（`scripts/subagent-context-audit.sh --by-role` がこの接頭辞で G と判定する）。

| 段 | 本体が起こす時点 | 本体が渡すもの | 返しうる Status |
|---|---|---|---|
| 前提確認と重さ判定 | ゲートの開始、W の修正後の再レビュー（failed の `次の段: 前提確認と重さ判定`。`原因: 軽い通し方の条件外` と `原因: 変えるテストの記録漏れ` を除く）、保留の解除が `次の段: 前提確認と重さ判定` を返したとき、CI の見張りで `ready` になったあとの取り直し | W の修正内容の要約（再レビューのとき） | failed（軽い通し方の条件外。`次の段: 前提確認と重さ判定`） / failed（変えるテストの記録漏れ。`次の段: 前提確認と重さ判定`） / `needs-reviewer` / 保留 / `重複で降りた`（`次の段: なし`。同じ HEAD の `レビュー重量:` コメントを別のセッションの担当が投稿している。本体は取り直さず、着手済みコメントの URL と、別のセッションの担当が生きているかはこのセッションから確かめられないことを主に報告して止まる（channel ではチャンネルに送る）。主から前の担当は止まっていると返事が来たら、`取り直し: 明示（主の確認: 前の担当は止まっている）` の行を添えて前提確認の G を起こし直す） |
| 照合と振り分け | レビュー要約・補足レビューの結果・決める役の裁定を受け取ったとき、直し方の判定を受け取ったとき、戻した指摘が順 3 だけの修正のあと（failed の `次の段: 照合と振り分け`） | レビュアーの要約・補足レビューの結果・決める役の裁定・直し方の判定と判定の記録の URL・W の修正内容の要約のうち、その時点のもの | `次の段へ` / failed / 保留 / `needs-reviewer`（補足） / `needs-decider` / `needs-fix-check` / `review-incomplete` |
| 合格処理 | 照合と振り分けが止める指摘なしで終わったとき、保留の解除が `次の段: 合格処理` を返したとき、引き継ぎの判定を受け取ったとき（合格処理の G が `needs-carryover-judge` を返したあと）、論点なしの確認を受け取ったとき（合格処理の G が `needs-no-point-check` を返したあと） | 前の段の Gate Result ブロック（引き継ぎの判定のあとは加えて引き継ぎの判定と判定の記録の URL、論点なしの確認のあとは加えて確認の結果と論点なしの確認の記録の URL） | passed / failed（確かめ方の非 0、手順 4-2 の食い違い、または `declarations.md` の手順 3-0 の聖域の範囲の外側（`原因: 聖域の範囲の外側`）。`次の段: 前提確認と重さ判定`） / 保留 / `needs-carryover-judge` / `needs-no-point-check` |
| 保留の解除 | 主の回答が届いたとき | 主の回答 | `次の段へ` / failed / needs-decider / 保留 |

G は前の段の会話を持たない。段と段の間で渡すものは次の PR コメントに置き、起動指示と PR コメントが食い違ったら **PR コメントを正とする**。

| 渡すもの | 置き場所 | 書く G |
|---|---|---|
| 固定した HEAD | `レビュー重量:` コメントの `固定 HEAD: <SHA>` の行（周ごとに増えるので最新の 1 件を正とする。`対象 HEAD:` とは書かない） | 前提確認と重さ判定 |
| レビューの三表と補足済み回数（補足を頼んだ時点で 1。コメントが無ければ 0） | 1 行目 `レビュー三表:` のコメント（`固定 HEAD: <40 桁>`・`一周目の区画: <なし \| n>`・`補足済み回数: <0 \| 1>` の行を持つ。補足の `needs-reviewer` を返す前に投稿する） | 照合と振り分け |
| 振り分けの結果 | 既存の仕分けコメント | 照合と振り分け |

段ごとの入力のうち、W の修正後の再レビュー（前提確認と重さ判定）は `stages/prepare.md`、決める役の裁定受領・直し方の判定の受領と順 3 だけの修正のあと（照合と振り分け）は `stages/triage.md`、保留の解除は `stages/hold.md`、保留の解除のあとの合格処理は `stages/pass.md` の、それぞれ「G として動くとき（develop）」節の「この段で起こされたときの入力」に従う。

照合と振り分けの G がレビュアーの要約・補足結果を受け取ったときは `stages/gate-triage.md` を読む。



従来経路（`レビュー経路: 従来`、または新しい G の起動指示に行が無い）の G はレビューを自分の起動の中で起こすので、手順 1〜5 と保留までを 1 体で続けてよい。そのときの Gate Result は `段: 一括（従来経路）`、`次の段: なし` と書く。

G が `工程中断:` で返したら、本体は同じ段の新しい G を起こし、前任の return 全文と、前任の起動指示に書いた入力を渡す。起こしてよい条件は `skills/develop/references/decision-criteria.md`「コンテキスト上限（サブエージェントの手渡し）」の「手渡しの許可」が正本で、ここには書かない。

条件の答えを受け取ったときは `stages/triage-nonblocking.md` を読む。

## モデル（本体が spawn 時に決める）

G のモデルは本体が決める。正本は develop/SKILL.md「モデル」、`skills/develop/references/decision-criteria.md` と `references/model-tiers.md`。G 自身は選び直さない。

G 自身の起動の途中では hook がコンテキストを測る。**強制停止に当たると `Bash` がコマンド内容によらず全件拒否され `gh pr comment` も拒否されるので、そのときはレビュー結果を return の本文に含めて `工程中断:` で返す**（本体が記録先に代理投稿する。R1 の仕様レビューを本体が代理投稿しているのと同じ経路）。**commit も本体が行う**（G は `Bash` が全件拒否されるため自分で片付けられない。作業ツリーの未コミット差分は本体が `git -C <path> status --porcelain` で確認して commit する）。上限超を検知したあとの扱いと、G が手順の途中で一時的に止まっているとき（Codex の [op:role-wait](../../../../references/develop-operations.md#op-role-wait) の背景起動 起動やレビュアーの応答待ち）に 1 行目へ何を置くかは `skills/develop/references/return-declaration.md` が正本で、この gate-runner.md には書かない。正本を読むまで手渡さない。

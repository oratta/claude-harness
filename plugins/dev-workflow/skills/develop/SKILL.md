---
name: develop
description: コード・スキル・コマンド・規範文書（openspec / docs / CLAUDE.md 等）を変えるときは必ず通す標準開発ワークフロー。記録先 → 仕様化判断 → 仕様レビュー → TDD 実装 → pr-review-gate を 1 ループで回す。issue 番号・issue URL・「この issue 対応して」等の自然文、issue の無い会話依頼・cron・エピックの子のいずれからでも起動する。人間依頼（interactive）と無人サイクル（`--unmanned`）の両対応。
version: 2.1.0
---

# develop — 入口を問わない標準開発ワークフロー（本体＝オーケストレータ）

このスキルは「開発の進め方」を毎回同じに通すための正本で、本体（このスキルを読んでいるメインセッション）は**3 基準に当たる作業は役割別のサブエージェントに回す**。役割は W・R1・G・V の 4 つを使う（V は画面確認が要るときだけ）:

| 役割 | 名前 | 指示書 | 担当 |
|---|---|---|---|
| 作業者 | **W**（`dev-workflow:worker`） | `references/roles/worker/common.md`＋`段:` が指す `references/roles/worker/<段>.md`（索引は `references/roles/worker.md`） | 記録先の用意（Draft PR 経路）・仕様化判断の記録・分割判定・仕様シナリオの投稿・TDD 実装・verify・PR・仕様宣言 |
| 仕様レビュアー | **R1** | `references/roles/spec-reviewer.md` | 実装前の仕様レビュー（別コンテキスト・読み取り専用） |
| ゲート実行者 | **G**（`dev-workflow:gate-runner`） | `references/roles/gate-runner.md` | pr-review-gate の手順 1〜5 |
| 画面確認役 | **V**（`general-purpose`） | `references/roles/screen-checker.md` | 必要な場合だけ画面観測を返す |

## 明示起動の入口

Codex の `$develop` と Claude の `/develop` は、引数を [共通入口](references/entry.md) にそのまま渡し、記録先・問い・引継ぎを確定してから入口0へ進む。[op:plugin-root](../../references/develop-operations.md#op-plugin-root) で同じpluginの本文を読む。PRの既存記録先を新規作成で置き換えない。Codexのエピックは共通入口の #1855 による理由付き停止に従う。


## 本体の骨格

- W を起こすかは 3 基準（文脈を分ける・並列・別の目）で本体が決める。当たらない変更は本体が直す（`references/light-path.md`）。役割を分けるのは、書いた本人の文脈を持たない目で仕様と PR を見るため。
- 本体はレビューを代行しない。R1・G・レビュアーは本体が別コンテキストで起こし、W に孫の spawn を指示しない（W はサブエージェントを起こせない）。
- 工程順: 記録先 → W の仕様化判断 → 必要なら R1 の APPROVE → W の実装＋verify → 必要なら V → W の (3b) 紙に決まりを足す → PR → 仕様宣言（工程名は「archive＋PR＋仕様宣言」。archive はせず、紙に決まりを足して Draft PR と仕様宣言を書く） → G。順序に意味があるのは、判断の記録より先に実装すると後から「飛ばした」と区別できず、仕様宣言より先に G を起こすと照合する宣言が無いから。仕様化しない場合と軽い通し方は「1 ループ」と `references/light-path.md`。
- コンパクト後は hook（`develop-compact-reread.sh`）が読み直しを促す。操作の前には、その操作を扱う本文の節と、節が指す正本を Read する。G の結果は Status 表、W の空 return・通常 return 内の拒否報告は `references/worker-recovery.md`、役割の起動・再開は plugin の `references/codex-develop.md` が入口。
- 起動時に読むのは `skills/develop/SKILL.md`・`commands/develop.md`・`references/codex-develop.md`（plugin ルートから）の 3 ファイルだけ。ほかの参照文書は、それを読むと定めた節の条件が成り立った時点で、定めた範囲だけを読む（先にまとめて `cat` すると起動のたびに文脈を使う）。各節が定める Read・確認は条件が成り立った時点で行い、この規則はそれを省く理由にならない。
- 本体は、W を起こす前に対象リポジトリのソース・テスト・差分の中身を読んで調べない（親エピックの本体も同じ）。調査は W かサブエージェントに任せる。本体が直す変更と、作業ツリー・HEAD の状態の確認は除く。
- issue・PR は要る項目だけ取り、コメントは 1 行目と投稿者の `author_association` の一覧から選んで読む。1 行目が決まった書式でない人間のコメントも、一覧で中身が分からなければ読む。保存ファイルに回った大きな出力は要る行だけ読む。

<!-- startup-core-end -->

## 場面ごとに読む参照文書

参照文書は、場面が来たときに読む（起動時に全部読むと文脈を使うため）。

| 場面 | 読む |
|---|---|
| 工程の前（新セッション・compact 後も） | `references/reply-after-idle.md`「開始時の設定」（節「開始時の idle compaction 設定」） |
| 役割の起動・再開の直前（既定構成を含む全経路） | 同じ実読込 plugin の `references/codex-develop.md`（節「Role profile の選択」） |
| 主に聞くか自分で決めるか迷ったとき | `references/owner-decisions.md`（節「主に聞かずに決めること」） |
| 記録先の PR がマージされた・記録先を閉じる・完了報告を書く | `references/loop-end.md`（節「ループの終わり」） |
| 主の返事を待って止まる前・保留中の記録先を再開するとき | `references/handover.md`（節「保留で止まるときの引き継ぎ」） |
| failed 後の W の起動／再開前で、最新 CI 用引き継ぎが可のとき | `references/handover.md`「起動／再開前の無効化と再許可」。不可を投稿し、投稿成功後だけ指示する |
| PR トークンの開始・dispatch・消費の印を書く前 | `references/pr-token-budget.md` |
| コンテキスト上限・手渡し・`工程中断:` の扱い | `references/decision-criteria.md`「コンテキスト上限（サブエージェントの手渡し）」 |
| エピックの子（`nested`）が主の返事を待って止まる前・`親エピック #` か `主の返事（親エピック #` で始まる入力を受けたとき | `references/epic-child-stop.md` |
| エピックの子（`nested`）の本体が agent・CI・[op:role-wait](../../references/develop-operations.md#op-role-wait) の期限通知・Codex を 60 分以上待ちうるとき（開始・延長の前） | `references/child-background-wait.md` |
| エピックの場面 | `references/epic.md`（節「エピックの扱い」） |
| channel に決まった直後 | `references/channel.md` |

## 開始時の idle compaction 設定

工程の前に `references/reply-after-idle.md`「開始時の設定」を Read して従う（親・子・単発、新セッション・compact 後も同じ）。

## Role profile の選択

新しい role の起動・同じ role の再開の直前は、[op:plugin-root](../../references/develop-operations.md#op-plugin-root) で同じ実読込 plugin の `references/codex-develop.md` を Read し、[op:role-start](../../references/develop-operations.md#op-role-start) / [op:role-resume](../../references/develop-operations.md#op-role-resume) の入力・監査・再開条件に従う。起動するモデルは `request` が返した `model` で、表から計算し直さない。

G の起動指示（段ごとに新しく起こす G と、手渡しで起こす後任 G のすべて）には、起動形を問わず常に `レビュー経路: adapter` の 1 行を書く（自動選択・明示 profile・旧形式のどれも adapter で解決するので、今が adapter 経路かを評価しない）。Codex の G では request の instructions（`--input` の指示ファイル）にも書く。develop の本体は `レビュー経路: 従来` を書かない（develop の本体以外の呼び出し元のための値）。行が無い G は従来経路として動くので、どの段でも省略しない（`references/roles/gate-runner.md`「レビュー経路の判別」）。

## いつ使うか

ソースコード・スキル・コマンド・規範文書を変える作業は、入口（issue・会話・cron・エピックの子）を問わずこのスキルを通す。例外は、読むだけ・回答だけ・生成物を出すだけで追跡対象を変えない作業。本体が spawn できない環境（本体自身がサブエージェント）では成り立たないので、親に return して親を本体にする。`gh` が無ければ記録先を作れないので開始しない。

## 本体の役割

本体は W / R1 / G を `model` 明示で spawn し、return の要約と記録先のコメント・ラベルだけを見て次に誰を起こすかを決める。別々の worktree を持つ役割は並列に起こしてよい。1 つの worktree で同時に動く同じ役割は 1 人にする（差分が混ざる）。

本体は 3 基準に当たる変更を自分で Edit しない。当たらない変更は本体が直す（記録・PR・G は省かない）。

本体がやること: 入口 0 の記録先の確定、worktree の用意、各役割の spawn と再開、needs-approval 時のオーナーへの依頼、エピックの進行管理。記録先のコメントは各役割が自分で投稿する。[op:role-start](../../references/develop-operations.md#op-role-start)（担当種別 `dev-workflow:decider`）で起こした役割は `gh` を実行できないので、その return は本体が同じ書式で代理投稿する（pr-review-gate の仕分け表の順 6 の裁定は G に返し、G が記録する）。

## 主に聞かずに決めること

主に聞くのは、禁止事項（`~/.claude/plugins/marketplaces/oratta-claude-harness/plugins/casting/catalog/prohibitions.md`）に当たるときと論点があるときだけ（判定の順は `~/.claude/plugins/marketplaces/oratta-claude-harness/plugins/casting/catalog/ronten.md`）。それ以外は自分で決めて記録先に事後報告する。聞く文面は communication-style の 3 番目の型。4 つの型（自分側の誤りの後始末・範囲外の問題の起票・小さな実装の選択・閉じる操作）の決め方と、聖域の委任・主の個別の許しの確かめ方は `references/owner-decisions.md`。

## 入口 0: 記録先を決める

判断と結果の「記録先」を最初に確定し、無いまま判定を進めない（後の記録をすべてここに置くため）。

- issue があればそれを記録先にする（`/develop` の 5 分岐は `commands/develop.md`）。エピックの子は子 issue が記録先
- 無ければ issue を切らず、W が Draft PR を開いて記録先にする（手順は `references/roles/worker/spec.md`「記録先の用意」）
- 入口 0 の例外: 軽い通し方と 3 基準に当たらない変更は本体が Draft PR を作る。整理 → 判定 → Draft PR → 判断の記録（`references/light-path.md`）
- 記録先確定の直後・仕様化判断と編集の前に `python3 <plugin-root>/scripts/develop-procedure-freshness.py check --loaded-plugin-root <plugin-root> --record <記録先URL>` を実行し、exit 1 で止まる（`references/procedure-freshness.md`）
- 仕様化判断・仕様レビュー結果は記録先のコメントに置く（書式は `references/roles/spec-reviewer.md`「判断記録の契約」）。仕様宣言は、pr-review-gate 手順 5 が PR の HEAD に紐づけて照合するので、記録先が issue でも PR コメントに置く

issue を切るのは、エピック・無人キュー・判断を残す議論のどれかが要るときだけ（`commands/develop.md` の issueify フォールバック）。

## worktree の用意

worktree は本体が用意する（[op:workspace-prepare](../../references/develop-operations.md#op-workspace-prepare)。既に対象専用ならそれを使う）。W は worktree を切らない。unmanned は憲法側の準備済み worktree を使う。強制停止時は本体が差分を引き取って commit するので、本体から差分が見える場所に置く（remote 分離はしない）。

## 1 ループ（W → R1 → W → G）

1 issue（または 1 Draft PR）につき次を回す。spawn・再開の直前は hook（`pr-token-guard.sh`）が PR トークンを測り、exit 2 なら止まる。Codex 委譲の前の計測は `references/pr-token-budget.md`「計測」。

```
(0) 記録先を確定する（入口 0）。直後に読込元の版を検査し、worktree を用意する
     軽い通し方なら（3 基準に当たらない変更も）W を起こさず本体が直して G の工程へ（`references/light-path.md`）
(1) W を [op:role-start](../../references/develop-operations.md#op-role-start)（担当種別 `dev-workflow:worker`）で名前付き spawn（起動指示は `段: spec`）
      Draft PR の起動指示に `読込元plugin-root: <読んだ SKILL.md から解決したroot>` を 1 行で渡す
      記録先の用意 → 版の検査 → 仕様化判断の記録 → 分割判定 → 仕様シナリオを投稿 → return
      「しない」なら (3) へ。「する」なら本体は事前分類に当たれば R1 を起こし、外れれば `仕様レビュー: 省略`・`理由:` を出して (3) へ
      （正本: `references/spec-decision.md`・`references/pre-classification.md`）
(2) R1 を spawn（既定 opus。マージ条件・層間契約・課金/法務に触れれば `--pre-class` を渡し、返った `role: decider` で起こす）
      references/roles/spec-reviewer.md に従い仕様レビュー → 結果を記録先にコメント（decider の R1 は本体が代理投稿）
      依頼文には記録先（エピックの子ならエピック）の本文の節 `## 条件の答え` の行を入れる
      REQUEST_CHANGES → W を `段: spec` で再開して仕様シナリオを投稿し直させ → R1 に差分再レビュー
      2 周目以降に BLOCKER が残った・`条件の問い:`・`後で成り立つ:` があるときは `references/fix-check.md` を Read して続けるかを決める
      R1 の APPROVE（か理由つきの省略）が記録先に記録されるまで W を実装に進めない（判断の前に作ったコードは捨てることになるため）
(3) W を [op:role-resume](../../references/develop-operations.md#op-role-resume) で再開（再開前に [op:context-refresh](../../references/develop-operations.md#op-context-refresh) の本体別対応で計測する）
      (3a) `段: implement`。仕様シナリオをテストにしてから実装 → `changed-tests-check.py` → return「工程完了: 実装＋verify」
           （検査コマンドと各 exit code、`changed-tests-check.py` の exit code、`画面確認:` の行）
           `画面確認: 要る` なら `../../references/codex-develop-exceptions.md` を必ず Read し、`request --request-kind visual-check` を通す。返った status で V を Claude か Codex（全部 Codex の構成）で起こす（起こし方はそのファイル）。起動不可も実行不能で、V を起こさず理由を (3b) の W に渡す（画面証拠は書かず保留経路へ）
           `区切り:` の行か `pr-token-measure.sh` の exit 2 があれば `references/epic-granularity.md`「動いている時の PR の区切り」を Read
      (3b) `段: finish`。紙に決まりを足す → PR を Draft のまま用意 → 仕様宣言を PR コメントに書く → return「工程完了: archive＋PR＋仕様宣言」
      (3) をこれより細かく切らない（手渡しごとに読み直しの固定分を払い、実装の途中で交代すると設計意図を再発明する）
(4) G を [op:role-start](../../references/develop-operations.md#op-role-start)（担当種別 `dev-workflow:gate-runner`）で名前付き spawn し、段ごとに新しい G を起こす（既定 sonnet）
      段は 前提確認と重さ判定・照合と振り分け・合格処理・保留の解除 の 4 つで、1 体は 1 段だけ（gate-runner.md「段ごとの起動と入力」）
      名前は `G-<PR>-<prepare|triage|pass|hold>-<n>`、description は `G: <段> for PR #N (#issue)`
      起動指示には常に `レビュー経路: adapter` と `段: <段の名前>` の行を書き、2 つ目以降の段は前の段の `## Gate Result` をそのまま貼る
      channel では `実行モード: channel` と `チャンネルの返事の確認:` の行も書く（`references/channel.md`）
      needs-reviewer では本体が phase `review` で投げ先を選び直して dispatch 記録に残してからレビュアーを起動し、要約を G に渡す
      `原因: 変えるテストの記録漏れ` は W を `段: spec` で再開し、事前分類を当て直す
      次に起こす段は Gate Result の Status と `次の段:` だけで決める。G が `工程中断:` で返したら同じ段の新しい G を起こす
      return「passed / failed / 保留 / needs-reviewer / needs-decider / needs-fix-check / review-incomplete / needs-carryover-judge / needs-no-point-check / 重複で降りた / 次の段へ」
```

G の結果を処理する前に、次の Status → 読むファイルの表の行き先を Read して従う（Status ごとの手順はそこにだけある）。

| Status | 読むファイル |
|---|---|
| 次の段へ | `references/gate-result.md#次の段へ` |
| passed | `references/gate-result.md#passed` |
| needs-reviewer | `references/gate-result.md#needs-reviewer` |
| 重複で降りた | `references/gate-result.md#重複で降りた` |
| review-incomplete | `references/gate-result.md#review-incomplete` |
| failed | `references/gate-result.md#failed` |
| 保留 | `references/gate-result.md#保留` |
| needs-fix-check | `references/gate-result.md#needs-fix-check` |
| needs-carryover-judge | `references/gate-result.md#needs-carryover-judge` |
| needs-no-point-check | `references/gate-result.md#needs-no-point-check` |
| needs-decider | `references/gate-result.md#needs-decider` |

W は名前付きで spawn し、[op:role-resume](../../references/develop-operations.md#op-role-resume) で再開して (1)〜(3) のコンテキストを引き継ぐ。G は段ごとに新しく起こすので、再開前の計測は W だけに掛かる。上限超・欠測・手渡しの条件は `references/decision-criteria.md`「コンテキスト上限（サブエージェントの手渡し）」。

W の起動・再開・手渡しの指示には `段: spec` / `段: implement` / `段: finish` の 1 行を書く（W は行が指す段のファイルだけを読み、行が無ければ聞き返す）。値は本体が指示する工程で決め、前任の return の工程名の文字列からは決めない。前任が工程の途中で止まったなら前任の段、`工程完了:` のあとなら次の工程の段にする。

`工程中断:` の return を受け取ったら、次の手渡し・spawn・サイクルの終了・worktree の撤去より先に、return に書かれた作業ツリー（強制停止なら hook の拒否理由の `cwd`）で `git -C <path> status --porcelain` を見て、残っている差分を本体が commit する。強制停止中のサブエージェントは `Bash` を拒否されて commit できず、手渡しが起きない経路では誰も拾わないため。return にレビュー結果が含まれていたら、本体が記録先に代理投稿する。

W の空 return、または通常 return（`工程完了:` / `工程中断:`）を含む破壊的 git 操作の拒否報告を受けたら、再開や許可を書く前に必ず `references/worker-recovery.md` を Read して従う。

複数 change に割れたら、interactive では change ごとに worktree を分けて (1)〜(3) を回す（エピックの子は `references/epic-worker-slots.md` の枠に従う）。

## ループの終わり

完了報告・`develop-record.py write`・`epic-dispatch.sh mark` の順番と、記録先を閉じる操作は `references/loop-end.md`。worktree の片付けは提案も質問もしない（エピックの子は親が、それ以外はオーナーが `/wt-clean` で片付ける）。

## モデル

モデルの起動・再開（失敗ループを含む）を扱う前に、`../../references/codex-develop.md` の「起動と role 解決」を Read する。格と model の対応は `references/model-tier-map.json`、残量モードと共有枠モード（`FABLE_BUDGET_MODE`・`SHARED_BUDGET_MODE`）の優先順位は `references/decision-criteria.md`。例外役も共通 request の許可時だけ、表の格の model を使う。

| 役割 | 既定の格 | 上げる条件 |
|---|---|---|
| W（実行役。`dev-workflow:worker`） | 中位（`sonnet`） | 上位（`opus`）: 設計判断を含む記録先、実行側が原因の失敗ループ、事前分類の 4 分類（`references/pre-classification.md`）。W の上限は `opus` で、`model: fable` の W は `scripts/agent-model-guard.sh` が拒否する |
| R1（読んで判断する役） | 上位（`opus`） | マージ条件・層間契約・課金/法務に触れるときは `--pre-class` を渡し、返った `role: decider` で [op:role-start](../../references/develop-operations.md#op-role-start)（担当種別 `dev-workflow:decider`）として起こす（`general-purpose` に `model: fable` を付けない。聖域パスだけでは上げない） |
| G（`dev-workflow:gate-runner`） | 中位（`sonnet`） | 上げない（G の仕事は照合とラベル操作で、欠陥探索はレビュアーが担う） |
| V（画面確認役。`general-purpose`） | 中位（`sonnet`） | 上げない |
| 引き継ぎの判定役・論点なしの確認役 | 上位（`opus`） | 四象限どおりの側で起こす（Claude を使う構成は `dev-workflow:decider`、使わない構成は Codex の読み取り専用の判定役）。`SHARED_BUDGET_MODE=depleted` では起こさず主に聞く（判定役も確認役も起こさない） |
| G が要求するレビュアー | 上位（`opus`） | 既定は `dev-workflow:reviewer`。マージ条件・層間契約・課金/法務に触れるときは `--pre-class` で `dev-workflow:decider`。従来経路では G の `needs-reviewer` の推奨モデルに従い、adapter 経路では `request` が返した `model` を使う（推奨モデルは参考値） |

Fable（最上位）は決める役（`dev-workflow:decider`）でだけ使う。週の枠が限られていて、手を動かす役に使うと判断に回す分が無くなるため。失敗の判断側・実行側の分け方は `templates/escalation-tripwires.md`。コンテキスト上限は昇格の理由にならない。規模超過を W が return したら、本体が `references/epic-granularity.md` に従い、増えた作業が別のユーザー体験・別リポジトリ・承認待ちのときだけ組み直す（容量・量の不明・個数では組み直さない）。

## 実行モード

| モード | 起動 | 本体 | 対話 | 回す工程 |
|---|---|---|---|---|
| **interactive**（既定） | 人間が `/develop`・自然文で依頼 | そのセッション | [op:owner-ask](../../references/develop-operations.md#op-owner-ask) で聞ける | (0)〜(4) 全部 |
| **channel** | 印 `DEV_WORKFLOW_UNATTENDED` のあるセッション、またはチャンネルのメッセージで依頼 | そのセッション | チャンネルで聞く | (0)〜(4) 全部 |
| **unmanned**（`--unmanned`） | loop-dev-agent の憲法 Step 3 から | 憲法のメイン自身 | 質問は本体が代理送信し終了（1 サイクル 1 仕事） | (0)〜(3)。(4) の G は起こさず、憲法 Step 1 が次サイクル以降で担う |

unmanned で複数 change に割れたときは `references/roles/worker/spec.md`「分割判定」（曖昧なら W が質問文・理由を return し本体が代理送信）。unmanned でも仕様化判断の記録と仕様レビューは省かない（無人では後で誰も確かめない）。W・R1 の起動指示の実行モードには interactive と書く（channel でも主への質問は本体が行う）。

unmanned で W の return に質問文・理由があれば、本体（憲法のメイン自身）が受け取り Discord へ代理送信し、needs-approval のままサイクルを終了する。

### モードの決め方

`scripts/develop-mode.sh [--unmanned（develop の引数にあるとき）] [--channel-request（依頼本文が <channel source= で始まるとき）]` を新規開始時に 1 回呼ぶ。

| 出力／終了 | 本体の扱い |
|---|---|
| `実行モード: interactive（既定）`、exit 0 | 出力を開始コメントへ記録して interactive で進む |
| `実行モード: channel（印）` / `実行モード: channel（チャンネルの依頼）`、exit 0 | 出力を記録し、直後の案内に従い channel.md を読む |
| `実行モード: unmanned（引数）`、exit 0 | 出力を記録して unmanned で進む |
| exit 0 以外、または上のどの行にも当たらない出力 | stderr を添えて報告し、推測で進めない |

決めたモードは develop 開始コメントに `実行モード: <モード>（<理由>）` の 1 行で残し、途中で変えない。引き継ぎから再開するときは引き継ぎの `実行モード` の値を使う。channel に決まったら、主に聞くより前に `references/channel.md` を Read する（引き継ぎから channel で再開するとき・コンパクト後に開始コメントが channel のときも同じ）。

## エピックの扱い

エピック（複数の子 issue に分けて回す依頼）の条件・作り方・回し方は `references/epic.md`。`/develop <エピック番号>` で起動したとき・エピックにするかを決めるとき・`nested` の子として W を並列に起こすとき・記録先に `親エピックからの注意書き:` のコメントがあるとき（起動し直したセッションも）・エピックの子が範囲外の問題を見つけたときに読む。単発の 1 ループでは読まない。

上流の壁打ち（曖昧な構想をほぐす工程）は呼ばない。このスキルに入る依頼は受け入れ条件付きで、ほぐし終わっているため。

`<plugin>` は [op:plugin-root](../../references/develop-operations.md#op-plugin-root) で解決した同じ実読込root。

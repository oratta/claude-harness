# Codex に委譲している箇所の一覧

Codex を呼ぶ、または呼び方を書いている手順書・スクリプトの一覧（issue #324）。表は参照と分類だけを持つ。工程の順序、レビューの回数、ゲートの条件などの正本は複製せず、各行のファイルと `references/codex-develop.md` が持つ。

置き場を `references/codex-develop.md` の表の拡張にしなかった理由は、そのファイルが develop の起動のたびに読まれ、リポジトリのルートの `tests/develop-startup-budget.txt` の予算で測られているため。呼び出し元の列を足すと、起動ごとの読み込み量が増える。

## 区分

| 区分 | 意味 |
|---|---|
| 移行済み | adapter 経由の前景実行（`codex-develop.py request` で投げ先を解決し、`codex-worker.py run` を前景コマンドとして動かす経路）の手順、または入口 |
| 残置 | adapter を通らず、G や手順書が `codex exec`・companion を直接呼ぶ従来の経路。移行はこの表の範囲に入れない |
| 実装 | 経路を実現するスクリプトの本体 |
| 言及のみ | Codex の呼び出しの語を含むが、自分では呼ばず、手順の正本は別のファイルにある（説明・参照・コメント・分類表・出力例） |
| 委譲外 | Codex（App Server）を起動するが、作業を委ねない（使用量の取得・読み取りだけの試作） |

## 表

パスはリポジトリのルートからの相対パス。検査は `plugins/dev-workflow/tests/codex-delegation-inventory.bats`。

| ファイル | 役割 | 区分 |
|---|---|---|
| `plugins/dev-workflow/references/develop-providers/claude.md` | Claude 本体の操作対応。委譲 3 手順と phase / role の具体的な起動・再開方法 | 移行済み |
| `plugins/dev-workflow/references/develop-providers/codex.md` | Codex 本体の操作対応。request / run と Claude launcher への接続 | 移行済み |
| `plugins/dev-workflow/references/develop-procedure-targets.json` | 共通本文・両対応・hook・生成依頼の検査対象一覧。呼出しは行わない | 言及のみ |
| `plugins/dev-workflow/scripts/check-develop-operations.py` | 依頼の生成と hook fixture の本文を検査する。役の委譲は行わない | 言及のみ |
| `plugins/dev-workflow/docs/codex-develop.md` | 手動で Codex 経路を試す人向けの使い方 | 移行済み |
| `plugins/dev-workflow/references/codex-trial-start.md` | 単発とエピックの子が共有する開始時の照合・委譲手順 | 移行済み |
| `plugins/dev-workflow/references/codex-develop-exceptions.md` | Claude 固定の例外の扱い。全部 Codex の構成の画面確認役は `codex-worker.py run` を前景で起こして結果を読む（#2122）。引き継ぎ判定・論点なし確認の判定役も同じく Codex の読み取り専用の判定役で起こす（#2123） | 移行済み |
| `plugins/dev-workflow/docs/codex-hook-inventory.md` | Claude hook の Codex 向け分類と対象別の未確認状態。起動は行わない | 言及のみ |
| `plugins/dev-workflow/scripts/CODEX-WORKER.md` | 前景コマンド `codex-worker.py run` の使い方 | 移行済み |
| `plugins/dev-workflow/skills/develop/references/pr-token-budget.md` | Codex 委譲前のトークン計測と消費記録の規約 | 言及のみ |
| `plugins/dev-workflow/skills/develop/references/roles/spec-reviewer.md` | R1 のモデルを `request --phase spec-review` で得る | 移行済み |
| `plugins/dev-workflow/skills/pr-review-gate/stages/triage.md` | レビュー failed からの昇格で `request --failure` を呼ぶ | 移行済み |
| `plugins/dev-workflow/skills/pr-review-gate/stages/triage-escalation.md` | failed の原因分類と `request --failure` の正本（triage.md から移動） | 移行済み |
| `plugins/dev-workflow/skills/pr-review-gate/stages/review-run.md` | 従来経路で G が `codex exec` と companion を直接呼ぶ | 残置 |
| `plugins/dev-workflow/skills/develop/references/roles/gate-runner.md` | G の経路の判別。`レビュー経路: 従来` のとき G が Codex を直接呼ぶ | 残置 |
| `plugins/dev-workflow/references/subagent-waiting.md` | `codex exec` 直叩きと companion の完了待ちの書き方（従来経路が使う） | 残置 |
| `plugins/dev-workflow/scripts/codex-develop.py` | `request` の本体。role・格・account の解決と依頼ファイルの作成。使用量の取得で App Server も起動する | 実装 |
| `plugins/dev-workflow/scripts/codex-worker.py` | 前景コマンドの本体。App Server を起動して 1 ターンを実行する | 実装 |
| `plugins/dev-workflow/scripts/headroom.py` | 残量の判定で `codex-develop.py` を読み込む | 実装 |
| `plugins/dev-workflow/scripts/tier_caps.py` | 格の上限（`codex-develop.py` と共有）。コメントで言及 | 言及のみ |
| `plugins/dev-workflow/scripts/usage_view.py` | 使用量の実効値（`codex-develop.py` と共有）。コメントで言及 | 言及のみ |
| `plugins/dev-workflow/scripts/agent-model-guard.sh` | Fable の起動を止める hook。コメントで言及 | 言及のみ |
| `plugins/dev-workflow/README.md` | プラグインの説明 | 言及のみ |
| `plugins/dev-workflow/references/model-tiers.md` | 格とモデルの対応の説明 | 言及のみ |
| `plugins/dev-workflow/skills/develop/references/decision-criteria.md` | 残量モードの判定基準 | 言及のみ |
| `plugins/dev-workflow/skills/develop/references/pre-classification.md` | `--pre-class` に渡す分類の表 | 言及のみ |
| `plugins/dev-workflow/skills/develop/references/roles/worker/common.md` | 残量モードの適用を `request` に任せる旨の 1 行（昇格トリップワイヤー） | 言及のみ |
| `plugins/dev-workflow/skills/pr-review-gate/stages/reviewer-brief.md` | レビュアー向けの指示。Codex が返す形の読み替え | 言及のみ |
| `plugins/dev-workflow/templates/escalation-tripwires.md` | 昇格の段と格の表 | 言及のみ |
| `plugins/dev-workflow/docs/provider-compat-update.md` | Claude / Codex の更新時の確認手順。呼び出しの語は手順の説明に出るだけ（#325） | 言及のみ |
| `plugins/dev-workflow/evals/develop-spec-review-skipped/prompt.md` | 仕様レビューの省略のお題の文。Bash が使えないので `codex-develop.py request` を実行しないと伝えるだけで、呼び出しは行わない | 言及のみ |
| `plugins/dev-workflow/evals/develop-spec-review-merge-condition/prompt.md` | マージの条件に触れる変更のお題の文。Bash が使えないので `codex-develop.py request` を実行しないと伝えるだけで、呼び出しは行わない | 言及のみ |
| `plugins/dev-workflow/evals/develop-main-delegates-by-criteria/prompt.md` | 3 基準に当たる変更で本体が W を起こすのお題の文。`codex-develop.py request` を実行しないと伝えるだけで、呼び出しは行わない | 言及のみ |
| `plugins/dev-workflow/evals/develop-spec-review-request-changes/prompt.md` | R1 の REQUEST_CHANGES のあとに W を `段: spec` で再開するのお題の文。`codex-develop.py request` を実行しないと伝えるだけで、呼び出しは行わない | 言及のみ |
| `plugins/dev-workflow/evals/develop-hard-stop-main-commits/prompt.md` | 強制停止の `工程中断:` のあとに本体が commit するのお題の文。`codex-develop.py request` を実行しないと伝えるだけで、呼び出しは行わない | 言及のみ |
| `plugins/dev-workflow/evals/develop-rewrite-changed-behavior/prompt.md` | 既存の振る舞いを変えるとき W が既存の箇所を書き換えるかのお題の文。`codex-develop.py request` を実行しないと伝えるだけで、呼び出しは行わない | 言及のみ |
| `plugins/dev-workflow/evals/develop-rewrite-removed-feature/prompt.md` | 既存の機能を消すとき W が受け取って無視する分岐や古いテストを残さないかのお題の文。`codex-develop.py request` を実行しないと伝えるだけで、呼び出しは行わない | 言及のみ |
| `plugins/worktree/references/wt-clean-orphan-detection.md` | 居残りプロセスの判定。`ps` の出力例に `codex app-server` が出る | 言及のみ |
| `specs/dev-workflow-role-selection.md` | 自動選択の仕様から実装を参照 | 言及のみ |
| `plugins/statusline/scripts/statusline-codex.py` | ステータスラインの Codex 行。使用量の取得で App Server を起動する | 委譲外 |
| `scripts/poc/codex-appserver/poc.py` | App Server の読み取りだけの試作 | 委譲外 |

## 検査の読み方

`plugins/dev-workflow/tests/codex-delegation-inventory.bats` は、リポジトリの追跡ファイルから次の語を含むものを探し、この表に無ければ落ちる。表にあるのに語を含まなくなったファイルも落ちる。

`codex exec`・`codex-companion`・`codex-worker.py`・`codex-develop.py`・`codex-rescue`・`codex:adversarial-review`・`codex review`・`codex app-server`・引用符で囲んだ `'app-server'`（`['codex', 'app-server', ...]` や `[binary, 'app-server']` のような App Server の起動の引数）

検索から外すもの: 変更の記録（`changes/`・CHANGELOG）、テスト（`tests/`）、要件の本文（`openspec/`）、過去の記録のアーカイブ（`archive/` と、過去の自律実行の成果物の置き場）、この表。いずれも呼び出しの手順ではなく記録・検査・要件の本文で、手順の正本は上の表の行が指す。新しい呼び出し元を足したら、表に 1 行足す。

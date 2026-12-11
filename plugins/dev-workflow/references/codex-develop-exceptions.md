# Codex develop の例外依頼

一時書き込みレビュー・V・引き継ぎ判定・論点なし確認を処理するときに読む。

- 一時書き込みが必要な関連テスト（bats、`mktemp` を使う bash、`TMPDIR` / `BATS_TMPDIR`、pytest 等）も通常の PR レビューで自己再実行する。`request --phase review --request-kind temp-write-review` は互換入力で、通常 review と同じ role/executor/model/effort/account を解決する。開始時の指定を保持し、Claude 固定へ切り替えない。Codex の review / impl-review は砂場なしで親の一時領域を使い、対象編集・commit/push/GitHub 投稿は禁止する。自己再実行不能は理由付きの未完了として返し、CI/W の結果では代用しない。
- 残る 3 例外は V の `--phase implement --request-kind visual-check` と、判定の `--phase decider --request-kind carryover-judge` / `--request-kind no-point-check`。開始時の指定を保持して request を通し、`status: blocked` / `launchable: false`（exit 2）なら起こさず、dispatch に phase・request_kind・role・理由（error）・selection と構成/hash を記録する。Claude 不使用では起動不可。未実行を合格にしない。

V が起動不可なら本体は「実行不能」と request の error を (3b) の W に渡す。画面証拠を作らず既存の動作確認の保留へ進む。

引き継ぎ判定の入力は G の return の前 HEAD・新しい HEAD・前の宣言・EVIDENCE_PR_CHANGED= のファイルだけから作り、作業の文脈は渡さない。

## V（画面確認役）の起こし方

develop の (3a) の return が `画面確認: 要る — <開く URL か起動手順> / <見る点>` のときに使う（`画面確認: 不要` なら V を起こさず (3b) へ）。request が許可したときだけ、V を [op:role-start](develop-operations.md#op-role-start)（担当種別 `general-purpose`）・返却 model、名前 `V-<記録先番号>-<n>`、description `V: screen check for #N` で起こす。W の `画面確認:` の行と worktree パスを渡し、`isolation` は付けない。

V の合格は観測を (3b) の W に渡す。不合格なら (3a) に戻し、同じ画面確認の 2 回目の不合格は本体が失敗ループと数える。V は再開せず、再確認は新しい V を起こす。

## 通常レビューへの復帰

旧一時書き込みレビュー待ちにはこの節を適用する。主の再実行は求めない。待ちの所有者は本体。G は役を起こさず、固定 HEAD・不足する確認・理由を本体へ返す。

本体が以下を実行する。HEAD が変わった場合は既存の handover の再開確認に従い、古い結果を流用しない。

1. 同じ固定 HEAD を確認し、W と別 thread の通常 review を `request --phase review --request-kind normal` で依頼する。コード/三表レビューと関連テスト・lint の自己再実行を完了させる。CI/W の結果では代用しない。独立性・三表・全体テストを手元で回さない規則は維持する。
2. 本体は Codex worker の exit 0 / completed / error_kind=null / review_integrity.valid=true を確認してから G に渡す。比較結果の欠落・無効、実行失敗、自己再実行不能は合格にしない。旧 worker 結果は更新版で取り直す。輸送成功だけでも品質合格にはしない。
3. 独立レビュー完了結果と証拠 URL を fresh G に渡す。G も比較の有効性を確認し、手順 5 に直行しない。本体は待ちの解消を記録して `needs-approval` を外す。別の保留理由があれば `needs-approval` を維持し、理由を明記する。

## 判定役の非起動

引き継ぎ判定・論点なし確認の request が起動不可なら、本体は error を dispatch に記録する。引き継ぎ判定は `skills/pr-review-gate/stages/carryover-judge.md` 3-c の書式で `引き継ぎ判定: 判断できない` と `理由:` に error を、論点なし確認は `skills/pr-review-gate/stages/no-point-check.md` 6-0 の書式で `論点なしの確認: 判断できない` と `根拠:` に error を PR に代理投稿する。その記録 URL を fresh G（合格処理）に渡す。request の拒否を共有枠 depleted の理由に置き換えない。

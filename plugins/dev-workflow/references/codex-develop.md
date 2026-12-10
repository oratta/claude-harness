# develop 操作の入口

工程順、仕様化判断、レビュー回数、テスト、PR宣言、ゲート条件は `skills/develop/SKILL.md` とrolesが正本。本体は工程管理だけを行う。

[操作台帳](develop-operations.md) を読み、本体に応じて [Claude 対応](develop-providers/claude.md) または [Codex 対応](develop-providers/codex.md) を使う。hostと役executorを区別する。

## 起動と role 解決

引数なしの追加依頼でも各 phase で profile なしの request を使って自動選択する。開始時に明示したprofile・旧形式・account-homeの対応は維持する。各 role の直前に [op:role-start](develop-operations.md#op-role-start) を実行し、同じroleの再開は [op:role-resume](develop-operations.md#op-role-resume) を通す。工程ラベルは役指示を選び、別のworkflowを作らない。

事前分類は `skills/develop/references/pre-classification.md`、上限の優先順位は `skills/develop/references/decision-criteria.md`、明示入力は [explicit](codex-develop-explicit.md)、例外分類は [exceptions](codex-develop-exceptions.md) を読む。利用上限以外の失敗は別provider/accountへ代行せず、同じthreadを別accountで続けない。利用上限で止まった役は待たずに `--stopped` と `--stop-reason` で `request` を呼び直し、返った回し先で同じ工程を新しく起こす（手順は [providers/claude](develop-providers/claude.md) の利用上限で止まった役の段落）。

開始・dispatch前は [op:usage-record](develop-operations.md#op-usage-record)、同じ実読込rootと版検査は [op:plugin-root](develop-operations.md#op-plugin-root)、設定は [op:idle-config](develop-operations.md#op-idle-config)、workspaceは [op:workspace-prepare](develop-operations.md#op-workspace-prepare) を使う。

結果は [op:record-result](develop-operations.md#op-record-result) で記録し、輸送成功と品質合格を分ける。PR reviewerのexit 0 / completed / error_kind=null / review_integrity.valid=trueと最終verdictを別に確認し、無効・比較欠落は取り直す。Gは自分で独立役を起こさずneeds-reviewerを返し、本体が結果を段ごとにfreshなGへ渡す。全Gの起動指示に `レビュー経路: adapter` を書く。起動指示にその行が無いGは従来経路の規則を使う。

同じworktreeで二つの作業を同時に動かさない。中断でJSONを受け取れなければ、記録先と差分から同じ工程をfreshでやり直す。完了待ち・停止は [op:role-wait](develop-operations.md#op-role-wait) / [op:role-stop](develop-operations.md#op-role-stop)。保存requestのreplayや永続transport stateを設けない。

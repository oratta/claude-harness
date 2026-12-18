# 仕様の目次

分野ごとに、その分野の仕様書を指す。仕様書には、その機能で壊してはいけない決まりと、それを確かめるテストだけを書く。分野はリポジトリの境目（パッケージ、無ければソースのある最上位のディレクトリ）から develop の `spec-setup.sh` が決め、仕様書の名前は、作業役が目次を読んで `specs/<分野>-<機能>.md` に決める（入口のファイルを持つ仕様書があればそれに足す）。

- capability-registry — plugins/capability-registry/
  - 仕様書はまだない
- casting — plugins/casting/
  - 仕様書はまだない
- cost-ledger — plugins/cost-ledger/
  - 仕様書はまだない
- dev-workflow — plugins/dev-workflow/
  - [dev-workflow の Codex の hook が使う配布元の照合](dev-workflow-codex-hook-source.md)
  - [dev-workflow の役の投げ先](dev-workflow-role-selection.md)
  - [dev-workflow の仕様の流れ](dev-workflow-spec-flow.md)
  - [dev-workflow の関係するテストの選び方](dev-workflow-related-tests.md)
  - [dev-workflow の子の分け方（段とまとめ）](dev-workflow-epic-granularity.md)
  - [dev-workflow の実績の記録と集計](dev-workflow-develop-record.md)
  - [dev-workflow の idle compaction の観測収集](dev-workflow-idle-compaction-observation.md)
  - [dev-workflow の破壊的 git 操作の hook が、ジョブに渡したリポジトリへの操作を通すこと](dev-workflow-git-destructive-guard.md)
  - [dev-workflow の auto-merge の聖域](dev-workflow-auto-merge.md)
  - [dev-workflow のエピックの子の見張りと返事](dev-workflow-epic-dispatch.md)
  - [dev-workflow のエピックの禁止の一覧](dev-workflow-epic-denylist.md)
  - [dev-workflow のエピックの状態の表示](dev-workflow-epic-status.md)
  - [dev-workflow の主の返事の確かめ（エピックの子のセッション）](dev-workflow-owner-reply-check-child-session.md)
  - [dev-workflow の安定版（stable ブランチとタグ）](dev-workflow-stable-release.md)
  - [dev-workflow の途中計測（上限超の通知と経過時間の通知）](dev-workflow-context-tripwire.md)
  - [dev-workflow の develop の本文の大きさ](dev-workflow-develop-skill.md)
  - [dev-workflow の PR トークン上限の判断](dev-workflow-pr-token-cap.md)
  - [dev-workflow の PR の CI の見張り](dev-workflow-ci-watch.md)
  - [dev-workflow の usage-probe が観測に付けるアカウントの印](dev-workflow-usage-probe.md)
- infra — plugins/infra/
  - 仕様書はまだない
- product-handover — plugins/product-handover/
  - 仕様書はまだない
- statusline — plugins/statusline/
  - 仕様書はまだない
- tool-defer — plugins/tool-defer/
  - 仕様書はまだない
- worktree — plugins/worktree/
  - 仕様書はまだない

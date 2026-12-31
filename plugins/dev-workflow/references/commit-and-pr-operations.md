# commit と PR の運用判定

`rules/git-commit-policy.md`（常時注入される要点）から詳細を移した先。最初の commit を打つ前に、このリポジトリが PR 運用かローカル main 運用かを決めるために読む。運用の判定と自律実行の線引きの要点はルール側にも残してある。承認なしに実行してはいけない破壊的操作の一覧は `rules/destructive-git-guard.md` が正本なので、ここには再掲しない。

## プロジェクトタイプ判定

worktree セットアップ済み / `gh pr list` で過去 PR あり / PR テンプレ・CONTRIBUTING あり → **PR 運用**。どれも無ければ **ローカル main 運用**。迷ったら一度だけ聞いて `CLAUDE.md` か `.claude/rules/` に記録し、以降は聞かない。

| 運用 | どこまで自律実行してよいか | 明示承認が要るもの |
|---|---|---|
| PR 運用 | 作業完了（テスト・lint 済み。worktree なら `/wt-clean` 完了）後、feature branch への push と `gh pr create` まで | マージ（`gh pr merge` / main 更新） |
| ローカル main 運用 | feature branch での commit まで。PR は作らない | feature → main のマージと `git push origin main` |

## PR を作成したら pr-review-gate を通す

PR 運用のリポでは、PR を作成し**変更が出揃った時点**で `dev-workflow:pr-review-gate` スキルを読み込んでゲート（別コンテキストのレビュー・リスク宣言・動作確認の証拠添付・ドキュメント文字列の整合確認・`agent-review:passed`）を通す。ゲート通過後に commit を積んだら、宣言・証拠・`agent-review:passed` を取り直す（手順の正本はスキル側）。

auto-merge 配備リポ（`.github/workflows/auto-merge.yml` があるリポ）では、**ゲート通過 → auto-merge の機械マージが唯一のマージ経路**。これは「マージは明示承認」の例外ではなく、その承認をゲート＋ロボット判定が担う形（LLM が `gh pr merge` 等で直接マージすることは引き続き禁止）。どのリポでも、今の HEAD の合格を確かめられない PR の直接マージは `hooks/merge-gate-guard.sh` が実行の前に止める（オーナーとの対話では確認画面、ほかでは拒否。拒否されたら打ち直さず、PR の URL を添えて親かオーナーに頼む）。機械マージから人間マージに切り替わる条件（聖域パス・保留ラベル等）の正本は各リポの auto-merge workflow 側。エピックの子の PR で聖域接触だけで `human-merge` が付いたものは、親の判断の印（`parent-merge-approved` ラベルと、1 行目 `親のマージ判断: 可`・`親が見た HEAD: <今の HEAD>` の行を持つコメント）で、auto-merge が `human-merge` を見送りの理由から外せる（マージ条件そのもののパスに触れる PR は外さない）。マージするのはこの経路でも auto-merge の側で、LLM の直接マージの禁止は変わらない。条件の正本は各リポの `docs/auto-merge.md`、親が印を付ける手順は develop の skills/develop/references/epic-merge-wait.md の **マージ待ちの子**。

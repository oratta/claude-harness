# Proposal

## Why

PR #1911（#1900）で分割と合流の基準を「単独で取り消せるユーザー体験の変更」に変えたが、旧い基準（独立してマージできる PR が 2 本以上・容量による分割案）の文言が入口に残り、合流の候補の定義と作業中の確認が食い違い、承認待ちの子を親が承認前に起動できる。どの入口から読んでも同じ基準で作り・合流させ・起動できるようにする（#1912。#1913・#1914 を合流した）。

## What Changes

- README・issueify・develop の手順書・`workflow-execution.md`・昇格トリップワイヤー・変更の記録・spec に残る旧い基準の文言を揃える（振る舞いは変えない）
- 合流は照らす対象・作業中の確認・足せる先の順に当て、照らす対象から、いまの PR の記録先 issue 自身と、sub-issue を持つ子を外す
- 作業中の子は `needs-approval` が付いていても作業中の確認に残す。承認待ちで除くのは作業中でない子だけにする
- 作業中の確認の段落を「基準に合った子がすべて作業中なら足さず」に揃える
- 親は、`needs-approval` の付いた未起動の子を、依存が解けても承認まで起動しない
- 計算器の exit 2 の禁止を「計画の結果として」に絞り、引数の誤りの 2 を対象外と書く（コードは変えない）

## Capabilities

### New Capabilities

なし

### Modified Capabilities

- `dev-workflow-develop`: 注意書きの優先先の引用を今の段 C に合わせる。承認待ちの未起動の子を起動しない要件を足し、待ちを終える条件に反映する
- `dev-workflow-pr-review-gate`: 合流の 4 手順・候補・承認待ちの子の除き方・作業中の確認を直す
- `epic-granularity`: exit 2 の禁止の範囲を「計画の結果として」に絞る
- `dev-workflow-shared-references`: Workflow 実行の型の入口から、規模の大きさでは発火しないトリップワイヤー 1 を外す

## Impact

`openspec/specs/dev-workflow-escalation-tripwires/spec.md` は Scenario の題名 1 行だけを直接直す（要件は変えない。理由は design の決定 6）。

文書と文書の検査（bats・`tests/fixtures/gate-contracts/prose.json`・読込予算）だけで、スクリプトは変えない。`skills/pr-review-gate/`（マージ条件のパス）を含むので、PR は主がマージする。常時注入の予算 `tests/injection-budget.txt` は動かさない。

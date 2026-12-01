# Proposal
## Why
共有 develop 手順に Claude 本体の具体的操作が散在し、Codex 本体では同じ手順を実行できない。操作の意味を台帳に集め、具体的方法を本体別に参照する設計 Y を採用する。
## What Changes
- 共有本文は操作名で参照し、Claude/Codex の対応 2 ファイルへ具体的方法を置く。工程順・独立レビュー・承認・消費上限は維持する。
- 固定対象一覧、Claude 専用語の本文禁止、操作名の両対応一致を検査する。
- `/develop` と `$develop` の共通入口を設け、既存の 5 分岐・PR 照会・alias を保つ。Codex のエピック実行は #1855 導入まで理由付き停止する。
- main に入った起動 transport・例外/レビュー・版検査・共通ルール配布・hook を対応表から参照する。
- Claude 本体で Draft PR 作成とゲート通過、Codex 本体で `$develop` の実読込・入口確認を記録し、既存回帰と変更記録を揃える。
## Capabilities
### New Capabilities
- `develop-provider-operations`: 操作台帳、本体別対応、固定対象と本文/操作名のずれ検査。
### Modified Capabilities
- `dev-workflow-issue-entry`: 共通入口から既存の分岐と記録先を確定する。
- `manual-codex-develop`: host と role executor を分け、対応表から既存 transport を使う。
## Impact
対象は target-inventory.md の merge 後 98 パスと新設の台帳・両対応・共通入口・検査。実際の本文候補は 43 ファイル。gate の SKILL.md・declarations.md も共通本文・聖域として含む。聖域は同一覧に明記する。実装は PR 1 本、子 issue を作らない。14 group・担当別断片・hash 凍結・段階移行は不要なので削除する。この段は仕様のみ。#1850 の Orca 検証、#1855 のエピック実行、既存 transport の再実装、上限や係数の変更は含めない。

# dev-workflow の develop の本文の大きさ

## 目的

develop の本体が起動のたびに読む `plugins/dev-workflow/skills/develop/SKILL.md` を小さく保ち、起動時に要る骨格を先頭に置いて、読み直しのたびに払う分を増やさないための決まり。

## 壊してはいけない決まり

- SKILL.md のバイト数は `tests/develop-startup-budget.txt` の予算以内で、予算は実測の 1.1 倍以内に下げてある。テスト: tests/develop-startup-budget.bats「real: every measured file is within budget and the budget is not slack」
- 起動時の骨格は `<!-- startup-core-end -->` までの 5000 バイト以内に置く。テスト: tests/develop-orchestrator-reference-budget.bats「real: mandatory entries skeleton status routes and resolver ownership」 テスト: tests/develop-orchestrator-reference-budget.bats「regress: skeleton pushed beyond first 5000 bytes fails」

## 守らないもの

- 本文の各節が目的・理由・完了条件の形で書かれているか（PR のレビューが見る）
- 本文から消した文に当たる挙動が保たれているか（hook と PR のレビューが見る）
- SKILL.md から参照文書へ移した決まりの文が手順書のどこかに残っていること（テストを持たず、PR のレビューが見る）

## 入口

- tests/develop-startup-budget.txt
- tests/develop-orchestrator-reference-budget.txt

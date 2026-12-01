# Proposal

## Why

`epic-dispatch.sh launch` は依存（blocked_by）と同時上限だけを見て子を起動するので、手で書かれた子 issue を並べたエピックでは、同じファイルを変える子どうしが並列に動いて衝突する。2026-11-28 のエピック genetta-inc/flatmate#2216 では、依存の無い子 10 件を一度に起動し、#1853 と #1863 が `codex-worker.py` で衝突した。手直しと CI・ゲートの取り直しのトークンを使わないよう、重なる子は順番に終わらせる（#1877）。

## What Changes

- `launch` は、起動する子の触る予定のファイル（子 issue の「触るファイル」の欄）を、動いている子の予定とブランチの差分に突き合わせ、重なれば起動せず理由つきの `deferred` の行を出す。同じ回に渡した子どうしでは先の子を起動する
- 欄が読めない子は、同じリポジトリのほかの子と同時に動かさない
- すでに並列で動いている子どうしの重なりは、止めずに stderr で親に知らせる
- エピックの子 issue では「触るファイル」を必須にし、本体は読めない子に書き足してから渡す
- サブエージェント方式と nested の W の並列でも同じ判定をする

## Capabilities

### New Capabilities

なし

### Modified Capabilities

- `dev-workflow-develop`: `launch` の重なりの判定・欄の読み方・手順書の規則を足し、`deferred` の意味を広げる
- `dev-workflow-epic-state`: `worktree` が空の自分の記録がある子も、作成の前に重なりの判定を受ける
- `dev-workflow-issueify`: 「触るファイル・関数」の見出しの書式と、エピックの子での必須化

## Impact

- `plugins/dev-workflow/scripts/epic-dispatch.sh` と `tests/epic-dispatch.bats`
- 手順書 `epic.md`・`epic-loop.md`・`epic-worker-slots.md`・`epic-subagent.md`、`skills/issueify/SKILL.md`
- `tests/develop-epic-scene-budget.txt`（場面別の追加読込量）
- 新しい依存は無い。`gh api` の呼び出しが、同じリポジトリの候補と動いている子の 1 件につき 1 回増える

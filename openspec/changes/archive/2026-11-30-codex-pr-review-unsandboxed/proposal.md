# Proposal

## Why

Codex の PR レビュー役は読み取り専用のため、一時ファイルを作る関連テストを自分で流せない。Claude のレビュアーと同じ条件で再実行できるようにし、全工程 Codex の構成でも主の再実行を必要としない形にする（oratta/claude-harness#1895）。

## What Changes

- `impl-review` と同じ entry を使う `review` を `danger-full-access` にする。レビュー対象を編集しないことは指示で守り、対象 worktree の HEAD と git status の前後比較で変化を検出する。
- **BREAKING** PR レビューの結果に機械可読の比較結果を足す。変化・比較失敗のレビューは exit 2 とし、合格の根拠にしない。
- `temp-write-review` を通常の PR レビューと同じ投げ先へ解決する。Claude 固定の例外扱いと、主の再実行証拠を求める限定例外を廃止する。
- 他の読む役（spec-review / decider / explore / summarize）の権限、残る例外 3 種、品質工程は維持する。
- 既存テストと関連文書を揃え、実 Codex の worker 経由の再実行証拠を PR に残す。版は上げない。

## Capabilities

### New Capabilities

なし。

### Modified Capabilities

- `codex-worker`: PR レビュー役の砂場、実測の条件、対象比較と結果 JSON。
- `manual-codex-develop`: 通常・一時書き込みレビューの解決、レビュー結果を G へ渡す条件、既存の保留からの復帰。
- `codex-role-profiles`: Claude 不在時の残る例外 3 種と、一時書き込みレビューの扱いの整合。
- `dev-workflow-pr-review-gate`: PR レビュアー自身による関連テストの再実行と、対象が変わった結果の除外。

## Impact

主な変更先は `codex-worker.py`、`codex-develop.py`、両スクリプトの既存テスト、`test_codex_worktree_docs.py`、`CODEX-WORKER.md`、`references/codex-develop.md`・`codex-develop-exceptions.md`、`docs/codex-develop.md`、reviewer-brief / hold-resume / review-run / gate-result / handover の該当箇所、`plugins/dev-workflow/changes/1895.md`。具体的な範囲は tasks.md に記す。依存パッケージ・profile の model/account は変更しない。#1856 等の他の子 issue の機能は含めない。

主が許容したリスクは、レビュー役が対象外も書き換えうることと、検出が対象 worktree の HEAD・git status の差に限られること。根拠は issue の決定コメント https://github.com/oratta/claude-harness/issues/1895#issuecomment-7267982768 。粒度計算は再実行せず、最新の本体判断どおり PR 1 本で進める。累計上限は変更しない。

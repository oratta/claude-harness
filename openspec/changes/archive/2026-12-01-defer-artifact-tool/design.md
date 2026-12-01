# Design

## Context

動機は proposal.md の Why。制約は次のとおり。

- Claude Code 2.1.333 は 1 つの hooks.json に `hooks` と `modules` を並べても両方を読む。codex-cli 0.163.0 は最上位の未知キーを拒否し（``unknown field `modules`, expected `description` or `hooks` ``）、ファイル全体を捨てる。dev-workflow の hook は 17 件から 0 件になった（PR #1905 の F1。一時 `CODEX_HOME` の `hooks/list` と、実 CLI での導入で確認）
- 消える hook には `git-destructive-guard.sh`・`rm-permission-guard.sh`・`git-guard-base-write-guard.sh` が含まれる
- `codex-worker.py` の役は `hooks/codex/hooks.json` を使うので影響を受けない

## Goals / Non-Goals

**Goals:**
- 起動直後のトークンを 10,000 以上減らす（issue の受け入れ条件 1）
- Claude Code と Codex のどちらでも、既存の hook の登録を 1 件も失わない

**Non-Goals:**
- Codex での遅延読み込み（mod は Claude Code だけの仕組み）
- `tool-defer` の自動導入
- `.hooks` の内側の検査、`hooks/codex/hooks.json` の検査
- `Artifact` 以外のツールの遅延

## Decisions

### 置き場は新プラグイン `plugins/tool-defer/`

hook を 1 つも持たないプラグインに mod だけを置けば、Codex が hooks.json を捨てても失う hook が無い。issue の概要の「置けない場合だけ別プラグインにする」に当たる。名前に `claude-` を付けないのは、`claude plugin validate` の予約名に当たるため。

| 採らない案 | 理由 |
|---|---|
| dev-workflow の plugin.json の `hooks` で別ファイル（`./hooks/mods.json`）を指す | Codex は既定の hooks.json の代わりにそれを読み、同じく 0 件になる（F1 で確認） |
| statusline・worktree に相乗り | どちらも command hook を持つ。Codex で有効にした利用者の hook が同じ形で消える |
| casting・infra・product-handover に相乗り | 目的が無関係。casting は Codex で有効なので起動ごとに警告が出る。infra・product-handover は結局新しい導入が要る |
| dev-workflow の `dependencies` で自動導入 | Codex 側の manifest の扱いが未確認で、範囲も広がる |

### 検査はリポジトリ直下の `tests/` に置く

capability-registry・cost-ledger も Codex で有効で、同じ壊れ方をする。dev-workflow のテストにすると他のプラグインを守れない。検査を直下に置くので dev-workflow の差分はゼロになり、`plugins/dev-workflow/changes/1903.md` も残さない。

`modules` と `hooks` を名指しで禁じるだけでなく最上位キーを許可一覧にするのは、Codex が未知キーを一律に拒否し、次に足される別のキーでも同じことが起きるため。`modules` があるファイルでも `hooks` を許さないことで、同居の禁止が同じ式で書ける。

### 既存の capability に足さない

`codex-hook-coverage` は dev-workflow と capability-registry の登録の分類が対象で、mod は対象外。`harness-public-private-split` の `NONDEV_SCOPE` は部品名を列挙した検索範囲なので、新プラグインを足さない。

## Risks / Trade-offs

- [dev-workflow を更新しただけの利用者には効かない] → README と `changes/1903.md` に導入コマンドを書き、PR 本文に「マージ後にすること」として載せる
- [Codex で `tool-defer` を有効にすると起動ごとに警告が 1 行出る] → README に Claude Code 専用と書く。他のプラグインの hook は残る
- [`--bare` や配信側の切り替えで mod が読まれない] → 今までどおり説明文が起動時に入るだけで、壊れない
- [Codex が将来 `modules` を受け付けると、規則が過剰になる] → そのとき要件を緩める

## Migration Plan

マージ後に `claude plugin marketplace update oratta-claude-harness` と `claude plugin install tool-defer@oratta-claude-harness` を、測る子を起動する前に実行する（主の設定の変更なので、実行役は行わない）。戻すときは `tool-defer` を uninstall する。

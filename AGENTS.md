# AGENTS.md — oratta-claude-harness

このリポジトリは Claude Code プラグインの配布元（marketplace）で、install すると `~/.claude/plugins/marketplaces/oratta-claude-harness/` に clone が置かれる。
その clone は Claude Code が自動更新するインストール成果物であって、**開発場所ではない**。開発は marketplace dir の外に置いた別の clone とその worktree で行う。

このファイルは `CLAUDE.md` と同内容で、Codex CLI などの他コーディングエージェントから参照される。両ファイルを同期して保つこと。

仕様（壊してはいけない決まりとそれを確かめるテスト）は `specs/index.md`（目次）からたどる。

## 開発場所

- 開発用 clone は marketplace dir の外に置く。場所は PC ごとに違うのでパスを文書やスクリプトに固定で書かず、環境変数 **`CLAUDE_HARNESS_DEV_DIR`**（`~/.claude/settings.json` の `env`）で解決する。worktree はその clone から生やす
- marketplace dir では **feature ブランチを checkout しない・編集しない**。常に main のまま自動更新に任せる（feature ブランチにすると自動更新や `scripts/sync.sh` の pull がそのブランチ上で走り、実行時に読まれる `~/.claude/plugins/cache/` にマージ前の内容が入る）
- 他のプロジェクトで作業中に harness を直したくなったときの手順、マージ前の `claude --plugin-dir` での動作確認、マージ後の反映、変更の記録（`plugins/<name>/changes/`）、状態が壊れたときの復旧、旧運用からの移行は `docs/worktree-recovery.md` を参照

## PR 運用ルール

Draft PR は早い段階で作る。目的は作業のバックアップではなく、レビューと可視化（何が進行中かを remote 側から見える状態にすること）。

- worktree 作成と同時に **Draft PR を作る**（`/wt-setup --with-pr` 推奨）
- 細かい単位で commit → push し、PR を逐次更新する
- 動作確認まで終わったら **Ready for Review** に切り替えて merge する
- main への直接 push は禁止（明示承認が必要）
- PR はマージ前ならクローズしても取り戻せる。Draft 状態は破壊的でない

## LLM ログ保存先

**LLM 会話ログはこのリポジトリの配下に置かない**（`./LLM/` を含む。marketplace dir 側・開発用 clone 側とも）。marketplace dir は自動更新で再 clone されると untracked ファイルごと消えるし、開発用 clone でもログは tracked の対象ではない。

- 保存先は環境変数 **`LLM_LOG_DIR`** を参照する。未設定なら **ユーザーに保存先を確認する**（デフォルトパスを勝手に決めて書き込まない。個人のディレクトリ構成を git に残さないため）
- 日報・週報など LLM ログを扱う skill を呼び出すときも、この優先順位でパスを解決する

CI の設計指針は `docs/ci-design.md` を参照。

## AI への指示文の直し方

指示文（`rules/`・`CLAUDE.md`・スキル・手順書）は、強調語（必ず・絶対・MUST）を足さず、次の 3 段で直す。強調しても破られたときに止まらないため。

1. 破られると困り、機械で判定できるものは、hook か CI で止めて文の強調を外す
2. 判断が要るものは、いつ・なぜの文にする
3. 無くても困らないものは消す

指示文の決まりを足す前に、`CONTRIBUTING.md`「決まりを足す前に回数を数える」を読む。

openspec の変更フォルダ（`openspec/changes/`）と archive は作らず、古い仕様（`openspec/specs/`）も更新せず、決まりは `specs/` の紙とテストに残す（破った PR は CI が落とす）。

## 常時注入の予算

常時注入される固定分（`rules/` / `CLAUDE.md` / `output-styles/` / 各種 `description`）の合計は、`tests/injection-budget.bats` が `tests/injection-budget.txt` の予算と突き合わせ、増えすぎても減らしすぎても落ちる。予算ファイルは聖域（機械マージの対象外）なので、値を動かす PR は本文に理由（何を削ろうとして、なぜその値にするか）を書くこと。

## 適用範囲

この開発場所と PR 運用のルールは **「Claude Code プラグインの配布元リポジトリ（install 先が自動更新される）」** だから必要なもので、一般の作業 repo には適用しない。

# Proposal

## Why

Claude のセッションやサブエージェントが Bash ツールで裏に回した `tail -n +1 -f <ログ> | grep -m1 '<終了の行>'` が、裏のシェルを TaskStop で止めたあとも親が launchd のまま残る（genetta-inc/flatmate#2385。Mac mini の実測で 5 本、最古 15 日。出どころは dev-workflow:reviewer サブエージェントが自分で書いた待ち合わせのコマンド）。#470 のセッション終了時の後始末（`session-proc-reaper.sh`）は、目印 `CLAUDE_SESSION_PROC_MARK` を環境変数で持つプロセスとその子孫しか止めない。`/usr/bin/tail` や `/bin/sh` のような OS 付属の実行ファイルは `ps -E` で環境変数が読めず、ツールのシェル（`/bin/zsh -c ...`）自身も環境変数には目印を持たない（目印はシェルの引数の中で export される）。シェルが止められると tail の親は launchd になり、目印からも親からもたどれなくなる。このため、セッションを何度終えてもこの tail は止まらない。

## What Changes

- Bash ツールが裏で走らせたシェル（`run_in_background` か、時間切れで裏に回ったもの）の子孫のうち環境変数が読めないもの（tail 等。目印でたどれないもの）を、そのシェルが生きている間に PID と開始時刻の組で記録する。目印を持つもの（dev サーバー等）は記録せず、今までどおり目印で止まる。今の呼び出しのシェルは、シェルの引数から取り出したコマンドの部分と呼び出しのコマンドの完全一致で決める。記録は PostToolUse（Bash）のフックで行い、記録したサブエージェント（`agent_id`。メインは `main`）も一緒に残す
- セッション終了時の後始末と落ちたセッションの掃除は、今までの「目印を持つプロセスとその子孫」に加えて、記録した PID のうち同じ開始時刻でまだ生きているものを止める
- 新しく SubagentStop のフックを足す（入力の `agent_id` で記録の持ち主と照らす）。サブエージェントが終わったら、そのサブエージェントが記録したプロセスのうち、記録したときのシェルがもう終わっているもの（裏のタスクが TaskStop・完了で終わったもの）だけを止める。シェルがまだ動いているものと、メインのセッションが記録したものは止めない
- 止め方は今までと同じ（自分のユーザーのプロセスに限り、PID を 1 本ずつ、信号の直前に同じ PID が同じ開始時刻であることを確かめて TERM → 待ち → KILL）。`pkill -f` / `killall` もプロセスグループ単位の信号も使わない
- 記録とログの置き場所は今のログと同じディレクトリ（`${CLAUDE_PLUGIN_DATA}`、無ければ `~/.claude/logs`）。記録は処理し終えたら消す
- `references/session-devserver-cleanup.md` に、記録の仕組み・止まるもの止まらないもの・SubagentStop で止める範囲を書き足す
- 変更の記録 `plugins/worktree/changes/<この PR の番号>.md` を書く（版は上げない）

## Capabilities

### New Capabilities

（なし）

### Modified Capabilities

- `session-devserver-cleanup`: 止める対象に「裏に回したツールのシェルの子孫として記録した PID」を加える。記録、SubagentStop での停止、記録の整合確認（開始時刻）と後片付けの要件を足す。「目印を持たないプロセスと環境変数を読めないプロセスは止めない」の要件の守備範囲を、記録したものを例外として書き直す

## Impact

- 変えるファイル（oratta/claude-harness）: `plugins/worktree/scripts/session-proc-reaper.sh`（記録と、記録からの停止）、`plugins/worktree/scripts/session-proc-mark.sh`（PostToolUse から呼ばれたときに記録する）、`plugins/worktree/scripts/session-proc-end.sh`（SubagentStop から呼ばれたときの停止）、`plugins/worktree/hooks/hooks.json`（PostToolUse の Bash と SubagentStop を足す）、`plugins/worktree/tests/session-proc-cleanup.bats`、`plugins/worktree/references/session-devserver-cleanup.md`、`plugins/worktree/changes/<PR 番号>.md`
- 聖域: `hooks.json`・`session-proc-mark.sh`・`session-proc-end.sh` は聖域パス（`.github/workflows/auto-merge.yml` の SACRED）。主の承認（2026-11-27 Discord #開発「両方進めていいよ」。genetta-inc/flatmate#2385 のコメント）の範囲「tail -f の取り残しを止めるための worktree plugin の reaper・mark/end・hooks.json の変更」に収める。新しいフックの入口は聖域に載っている mark/end の 2 本に置き、新しいスクリプトファイルを作らない（作ると SACRED の一覧＝`.github/workflows/` を直す必要が出て、承認の範囲を超える）。PostToolUse を足すことは承認文の案 A の「記録し」の手段にあたる（hooks.json の変更として承認の範囲内と読む）
- 性能: PostToolUse（Bash）のフックはすべての Bash 呼び出し（全プロジェクト・全サブエージェント）で走る。裏に回っていない呼び出しは JSON を解かずに文字列の判定だけで抜ける
- 他プロジェクト・他ユーザーのプロセスは記録に入らない（記録するのは自分のセッションのツールのシェルの子孫だけ）

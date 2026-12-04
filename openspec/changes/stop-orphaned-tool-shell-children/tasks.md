## 1. 前提の確認（実装の前）

- [ ] 1.1 PostToolUse（Bash）の入力の形を、会話ログ（`~/.claude/projects/**/*.jsonl` の `toolUseResult`。`run_in_background` で起動したものと、時間切れで裏に回ったもの（`timedOutAfterMs` があるもの）の両方）と Claude Code の hooks の文書で確かめ、記録の条件（`backgroundTaskId` か `"run_in_background": true` を含む）で両方の経路を拾えるかを記録先にコメントする。新しい Claude Code のセッションは起動しない（実物で走ることの確認は 6.3 の実機確認で行い、時間切れの経路で走らなければ references に限界として書く）。触る範囲: なし（確認のみ）
- [ ] 1.2 ツールのシェルの引数の形（`eval '<コマンド>'` の引用の仕方、改行の表示 `\012`）を、引用符・改行を含むコマンドで `ps -ww -o command=` から確かめ、design の決定 4 の突き合わせ方で 1 本に決まることを確かめる。結果を記録先にコメントする。触る範囲: なし（確認のみ）

## 2. 記録（PostToolUse）

- [ ] 2.1 reaper に、持ち主の直接の子でグループのリーダーのシェルのうち引数が指定のコマンドを含むものを返す関数と、シェルの子孫を既存の打ち切りの規則で選んで `session-proc-ledger/<mark>` に追記する関数（`--record` 相当。持ち主の欄・シェルの PID と開始時刻を書く。0 本は `record-miss`）を足す。固定出力（`SESSION_REAPER_PS_FIXTURE_DIR`）で、ちょうど 1 本・2 本以上・0 本・目印を空にした子の打ち切り・シェル自身を記録しないことを bats で確かめる。触る範囲: plugins/worktree/scripts/session-proc-reaper.sh:38-87（ps の出どころ。PGID と開始時刻の列を足す）、plugins/worktree/scripts/session-proc-reaper.sh:148-209（srp_select_targets の打ち切りを流用）、plugins/worktree/scripts/session-proc-reaper.sh:1-36（冒頭の説明と定数）、plugins/worktree/tests/session-proc-cleanup.bats:1-117（setup と固定出力の用意）
- [ ] 2.2 `session-proc-mark.sh` を、入力の `hook_event_name` が PostToolUse のときは記録だけする形にする（入力を先に読み、`backgroundTaskId` も `"run_in_background": true` も含まなければ reaper を source せずに exit 0。PostToolUse では掃除のスタンプを見ない。JSON は perl の JSON::PP で解く）。SessionStart の動きは変えない。前景の入力で何も書かず出力も無いこと、裏の入力で記録されること、SessionStart の既存テストが通ることを bats で確かめる。触る範囲: plugins/worktree/scripts/session-proc-mark.sh:1-53、plugins/worktree/tests/session-proc-cleanup.bats:325-412（mark.sh と掃除の間隔のテスト）
- [ ] 2.3 `hooks.json` に PostToolUse（matcher `Bash`、`session-proc-mark.sh`、timeout 10）を足す。hooks.json のテストに PostToolUse の登録を足す。触る範囲: plugins/worktree/hooks/hooks.json:1-48、plugins/worktree/tests/session-proc-cleanup.bats:662-674（hooks.json のテスト）

## 3. 記録からの停止（セッション終了・掃除）

- [ ] 3.1 reaper の止める対象に、記録から「同じ PID・同じ開始時刻・同じコマンド名で生きているもの」を加える（kind `ledger`。信号の直前の読み直しも同じ条件）。`--session-end` は持ち主の終了を確かめて止めたあとに記録のファイルを消し、持ち主が生きていれば消さない。`--sweep` は持ち主のいない目印の記録を、目印を持つプロセスが無くても処理して消す。固定出力と実プロセスで、記録した `/usr/bin/tail` が親を失ったあと session-end と sweep で止まること・PID の開始時刻が違えば止めないこと・持ち主が生きている記録を止めないことを bats で確かめる。触る範囲: plugins/worktree/scripts/session-proc-reaper.sh:250-300（srp_still_same・srp_stop_targets）、plugins/worktree/scripts/session-proc-reaper.sh:318-371（srp_run_session_end・srp_run_sweep・srp_main）、plugins/worktree/tests/session-proc-cleanup.bats:415-470（sweep・session-end のテスト）、plugins/worktree/tests/session-proc-cleanup.bats:488-660（実プロセスのテスト。偽の持ち主の下に偽のツールのシェルを起動する補助を足す）

## 4. サブエージェント終了時の停止（SubagentStop）

- [ ] 4.1 reaper に `--subagent-stop <mark> <agent_id>` を足す（持ち主の欄が一致し、シェルがもういない記録だけを止める。記録のファイルは書き換えない。記録が 1 件も無ければログに書かない。持ち主の終了は待たない）。`session-proc-end.sh` を、入力の `hook_event_name` が SubagentStop のときは `agent_id` を取り出してこれを切り離して起動する形にする（SessionEnd の動きは変えない）。`hooks.json` に SubagentStop（`session-proc-end.sh`、timeout 5）を足す。bats で、シェルが終わった `a1` の記録だけが止まり、シェルが生きている記録・`main`・`-`・`a2` の記録が残ること、フックが 1.5 秒以内に戻ることを確かめる。触る範囲: plugins/worktree/scripts/session-proc-reaper.sh:318-371、plugins/worktree/scripts/session-proc-end.sh:1-36、plugins/worktree/hooks/hooks.json:36-46（SessionEnd の後に足す）、plugins/worktree/tests/session-proc-cleanup.bats:605-674（hook の戻りの速さと hooks.json のテスト）

## 5. 文書と記録

- [ ] 5.1 `references/session-devserver-cleanup.md` に、記録の仕組み（いつ・何を・どこに）、SubagentStop で止める範囲、止まらないもの（前景の `&`・記録後に生まれた子・1.1 で確かめた限界）、ログの `record-miss` と `trigger=subagent-stop` の読み方を書き足す。`plugins/worktree/changes/<この PR の番号>.md` を書く（PR 番号は (3b) で PR を作ってから付ける。版は上げない）。確かめ方: `bash scripts/lint.sh` が通り、references の記述が spec の要件と食い違わないことを読み合わせる。触る範囲: plugins/worktree/references/session-devserver-cleanup.md:11-72、plugins/worktree/changes/<PR 番号>.md（新規）

## 6. 全体の確認

- [ ] 6.1 `bats plugins/worktree/tests/session-proc-cleanup.bats plugins/worktree/tests/orphan-proc-guard.bats plugins/worktree/tests/hooks.bats` と shellcheck（`bash scripts/lint.sh`）が通る。テストが止めるのはテスト自身が起動した PID だけで、`pkill -f` / `killall` を使っていないことを `grep -nE 'pkill|killall' plugins/worktree/tests/session-proc-cleanup.bats plugins/worktree/scripts/session-proc-*.sh` が 0 件であることで確かめる。触る範囲: なし（確認のみ）
- [ ] 6.2 聖域の再検査: `git diff --name-only origin/main...HEAD` のうち SACRED（`.github/workflows/auto-merge.yml`）に当たるパスが `plugins/worktree/hooks/hooks.json`・`plugins/worktree/scripts/session-proc-mark.sh`・`plugins/worktree/scripts/session-proc-end.sh` だけで、変更が tail の取り残しを止める記録と停止に限られることを確かめる。外れたら push せず記録先に書いて止まる。触る範囲: なし（確認のみ）
- [ ] 6.3 受け入れ条件 3 の実機確認は design.md「受け入れ条件 3 の確かめ方」の手順で、主か本体が新しいセッションで行う（W は (3a) の return の `画面確認:` 行で要と伝える）。結果は genetta-inc/flatmate#2385 にコメントする。触る範囲: なし（確認のみ）

## Workflow follow-up

- (3b) で PR を作ったら、`plugins/worktree/changes/<PR 番号>.md` のファイル名を PR 番号にそろえる
- archive で `openspec/specs/session-devserver-cleanup/spec.md` に差分を反映する

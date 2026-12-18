## 1. 前提の確認（実装の前）

- [x] 1.1 フックの入力の形を、会話ログ（`~/.claude/projects/**/*.jsonl`）と Claude Code の hooks の文書と既存のフックの実例（dev-workflow の `context-tripwire.sh` 等）で確かめ、記録先にコメントする。確かめるのは次の 3 点。(a) PostToolUse（Bash）の入力で、`run_in_background` で起動したものと時間切れで裏に回ったもの（`timedOutAfterMs` があるもの）の両方に `backgroundTaskId` がどこにどの形で入るか（時間切れの経路で PostToolUse が走ることは仕様レビューが会話ログで確認済みなので、走るかどうかは確かめ直さない）。(b) `run_in_background` が入力の JSON にどの形（空白の有無）で入るか。(c) SubagentStop の入力に `agent_id` があり、同じサブエージェントの PostToolUse の `agent_id` と同じ値か（無いか違えば、SubagentStop では止めず記録はセッション終了時に止まる形のまま進め、受け入れ条件 2 の「サブエージェントの終了時」を果たせないことを記録先に書いて return で報告する）。新しい Claude Code のセッションは起動しない（実物の確認は 6.3）。触る範囲: なし（確認のみ）
- [x] 1.2 ツールのシェルの引数の形（`eval '<コマンド>'` の引用の仕方、改行の表示 `\012`）を、引用符・改行を含むコマンドで `ps -ww -o command=` から確かめ、design の決定 4 の取り出し方（最初の `eval '` と最後の `' < /dev/null` で挟まれた部分）で取り出した部分が、`'` を `'"'"'` に置き換えた `tool_input.command` と完全に一致することを確かめる。結果を記録先にコメントする。触る範囲: なし（確認のみ）

## 2. 記録（PostToolUse）

- [x] 2.1 reaper に、持ち主の直接の子でグループのリーダーのシェルの引数から `eval '` と `' < /dev/null` で挟まれた部分を取り出し、引用の形にした指定のコマンドと完全に一致するもの（無ければ正規化した取り出した部分どうしの完全一致）を返す関数と、シェルの子孫のうち環境変数が読めないものだけを経由して届く読めないものを `session-proc-ledger/<mark>` に追記する関数（`--record` 相当。持ち主の欄・シェルの PID と開始時刻を書く。0 本は `record-miss`）を足す。固定出力（`SESSION_REAPER_PS_FIXTURE_DIR`）で、ちょうど 1 本・2 本以上・0 本・自分のシェルが無く別のシェルの取り出した部分がコマンドを一部に含む（`make` に対して `make test`）ときは `record-miss`・引用符と改行を含むコマンドの一致・目印を空にした子の打ち切り・目印を持つ node とその配下の読めない `/bin/sh` を記録しない・シェル自身を記録しないことを bats で確かめる。触る範囲: plugins/worktree/scripts/session-proc-reaper.sh:38-87（ps の出どころ。PGID と開始時刻の列を足す）、plugins/worktree/scripts/session-proc-reaper.sh:148-209（srp_select_targets の打ち切りを流用）、plugins/worktree/scripts/session-proc-reaper.sh:1-36（冒頭の説明と定数）、plugins/worktree/tests/session-proc-cleanup.bats:1-117（setup と固定出力の用意）
- [x] 2.2 `session-proc-mark.sh` を、入力の `hook_event_name` が PostToolUse のときは記録だけする形にする（入力を先に読み、`"backgroundTaskId"` も空白の有無を問わない `"run_in_background"[[:space:]]*:[[:space:]]*true` も当たらなければ reaper を source せずに exit 0。当たったら JSON を解いて確かめ直す。裏の呼び出しでも出力せず exit 0。PostToolUse では掃除のスタンプを見ない。JSON は perl の JSON::PP で解く）。SessionStart の動きは変えない。前景の入力で何も書かず出力も無いこと、裏の入力（`"run_in_background": true` の形と、空白を詰めた `"run_in_background":true` の形と、`backgroundTaskId` を含む形の 3 つの固定入力）で記録され出力も無いこと、SessionStart の既存テストが通ることを bats で確かめる。触る範囲: plugins/worktree/scripts/session-proc-mark.sh:1-53、plugins/worktree/tests/session-proc-cleanup.bats:325-412（mark.sh と掃除の間隔のテスト）
- [x] 2.3 `hooks.json` に PostToolUse（matcher `Bash`、`session-proc-mark.sh`、timeout 10）を足す。hooks.json のテストに PostToolUse の登録を足す。触る範囲: plugins/worktree/hooks/hooks.json:1-48、plugins/worktree/tests/session-proc-cleanup.bats:662-674（hooks.json のテスト）

## 3. 記録からの停止（セッション終了・掃除）

- [x] 3.1 reaper の止める対象に、記録から「同じ PID・同じ開始時刻・同じコマンド名で生きているもの」を加える（kind `ledger`。信号の直前の読み直しも同じ条件）。`--session-end` は持ち主の終了を確かめて止めたあとに記録のファイルを消し、持ち主が生きていれば消さない。`--sweep` は持ち主のいない目印の記録を、目印を持つプロセスが無くても処理して消す。固定出力と実プロセスで、記録した `/usr/bin/tail` が親を失ったあと session-end と sweep で止まること・PID の開始時刻が違えば止めないこと・持ち主が生きている記録を止めないことを bats で確かめる。触る範囲: plugins/worktree/scripts/session-proc-reaper.sh:250-300（srp_still_same・srp_stop_targets）、plugins/worktree/scripts/session-proc-reaper.sh:318-371（srp_run_session_end・srp_run_sweep・srp_main）、plugins/worktree/tests/session-proc-cleanup.bats:415-470（sweep・session-end のテスト）、plugins/worktree/tests/session-proc-cleanup.bats:488-660（実プロセスのテスト。偽の持ち主の下に偽のツールのシェルを起動する補助を足す）

## 4. サブエージェント終了時の停止（SubagentStop）

- [x] 4.1 reaper に `--subagent-stop <mark> <agent_id>` を足す（持ち主の欄が一致し、シェルがもういない記録だけを止める。記録のファイルは書き換えない。記録が 1 件も無ければログに書かない。持ち主の終了は待たない）。`session-proc-end.sh` を、入力の `hook_event_name` が SubagentStop のときは `agent_id` を取り出してこれを切り離して起動する形にする（SessionEnd の動きは変えない）。`hooks.json` に SubagentStop（`session-proc-end.sh`、timeout 5）を足す。bats で、シェルが終わった `a1` の記録だけが止まり、シェルが生きている記録・`main`・`-`・`a2` の記録が残ること、入力に `agent_id` が無いときは何も止めずログにも書かないこと、フックが 1.5 秒以内に戻ることを確かめる。触る範囲: plugins/worktree/scripts/session-proc-reaper.sh:318-371、plugins/worktree/scripts/session-proc-end.sh:1-36、plugins/worktree/hooks/hooks.json:36-46（SessionEnd の後に足す）、plugins/worktree/tests/session-proc-cleanup.bats:605-674（hook の戻りの速さと hooks.json のテスト）

## 5. 文書と記録

- [x] 5.1 `references/session-devserver-cleanup.md` に、記録の仕組み（いつ・何を・どこに）、SubagentStop で止める範囲、止まらないもの（前景の `&`・記録後に生まれた子・目印を持つ dev サーバーとその配下は SubagentStop では止まらずセッション終了時に止まること・1.1 で確かめた限界があればそれ）、ログの `record-miss` と `trigger=subagent-stop` の読み方を書き足す。`plugins/worktree/changes/<この PR の番号>.md` を書く（PR 番号は (3b) で PR を作ってから付ける。版は上げない）。確かめ方: `bash scripts/lint.sh` が通り、references の記述が spec の要件と食い違わないことを読み合わせる。触る範囲: plugins/worktree/references/session-devserver-cleanup.md:11-72、plugins/worktree/changes/<PR 番号>.md（新規）

## 6. 全体の確認

- [x] 6.1 `bats plugins/worktree/tests/session-proc-cleanup.bats plugins/worktree/tests/orphan-proc-guard.bats plugins/worktree/tests/hooks.bats` と shellcheck（`bash scripts/lint.sh`）が通る。テストが止めるのはテスト自身が起動した PID だけで、`pkill -f` / `killall` を使っていないことを `grep -nE 'pkill|killall' plugins/worktree/tests/session-proc-cleanup.bats plugins/worktree/scripts/session-proc-*.sh` が 0 件であることで確かめる。触る範囲: なし（確認のみ）
- [x] 6.2 聖域の再検査: `git diff --name-only origin/main...HEAD` のうち SACRED（`.github/workflows/auto-merge.yml`）に当たるパスが `plugins/worktree/hooks/hooks.json`・`plugins/worktree/scripts/session-proc-mark.sh`・`plugins/worktree/scripts/session-proc-end.sh` だけで、変更が tail の取り残しを止める記録と停止に限られることを確かめる。外れたら push せず記録先に書いて止まる。触る範囲: なし（確認のみ）
- [x] 6.3 受け入れ条件 3 の実機確認は design.md「受け入れ条件 3 の確かめ方」の手順で、主か本体が新しいセッションで行う（W は (3a) の return の `画面確認:` 行で要と伝える）。結果は genetta-inc/flatmate#2385 にコメントする。触る範囲: なし（確認のみ）
  - 結果（2026-12-04、V が `claude --plugin-dir` の新しいセッションで確認）: サブエージェントとメインの TaskStop のあと、このセッションの tail は PPID 1 で 0 本、ログに `trigger=subagent-stop` と `trigger=session-end` の行が出た（どちらも止める対象なしの `none`）。言い切れない点: 今回は TaskStop が tail まで止めたので取り残しが起きず、記録から TERM を送る経路は実機では通っていない（bats の実プロセスのテストでだけ確認）。元の不具合（PPID 1 の tail）は今回再現しなかった

## Workflow follow-up

- (3b) で PR を作ったら、`plugins/worktree/changes/<PR 番号>.md` のファイル名を PR 番号にそろえる
- archive で `openspec/specs/session-devserver-cleanup/spec.md` に差分を反映する

# dev-workflow のサブエージェントの停止の検査

## 目的

強制停止（コンテキストの上限でツールを拒否された状態）で止まったサブエージェントの報告を、終わった報告と取り違えないようにする。入力は、Claude Code が渡す停止時の payload と、`context-tripwire.sh` が TMPDIR の下に残す強制停止の印。未完了の背景タスクを残した停止の拒否（同じスクリプトの前段）と回数が混ざらないことも守る。

## 壊してはいけない決まり

- 強制停止のあとの報告の 1 行目が `工程中断: <理由>` でなければ停止を拒否し、1 行目の書き方・全文を書き直すこと・拒否の回数を理由文に出す。テスト: plugins/dev-workflow/tests/subagent-stop-guard.bats「report: after a hard stop a wrong first line is sent back with what to write and the count」
- 正しい 1 行目（前の空行は無視する）は通し、印を消す。テスト: plugins/dev-workflow/tests/subagent-stop-guard.bats「report: after a hard stop the right first line passes and clears the mark」
- 強制停止を受けていないサブエージェントの報告は見ない。上限超の通知だけを受けた場合と、別のサブエージェントやセッションに印がある場合を含む。テスト: plugins/dev-workflow/tests/subagent-stop-guard.bats「report: without a hard stop the first line is not checked」
- 差し戻しは 3 回までで、次は stderr に 1 行残して通す。停止までに強制停止を何度受けても回数は戻らず、通したあとは 1 回目から数える。テスト: plugins/dev-workflow/tests/subagent-stop-guard.bats「report: sent back up to 3 times across repeated hard stops, then passed and counted anew」
- 背景タスクの検査を先に行い、それが通すか見送ったあとで 1 行目を見る。両方の違反が続いても拒否は合わせて 6 回で終わる。テスト: plugins/dev-workflow/tests/subagent-stop-guard.bats「report: with an unfinished task too, 3 task refusals then 3 send-backs, then passed」 テスト: plugins/dev-workflow/tests/subagent-stop-guard.bats「report: the first line is still checked when the task check is skipped」
- 強制停止の印か差し戻しの回数を読み書きできないとき、印を消せないとき、payload に最後の発言が無いときは、効いていないことを終了コード 1 と stderr の 1 行で知らせて通す。`DEV_WORKFLOW_STOP_GUARD=off` はこの検査も止める。テスト: plugins/dev-workflow/tests/subagent-stop-guard.bats「report: an unreadable or unwritable count, or a payload without the message, tells and passes」 テスト: plugins/dev-workflow/tests/subagent-stop-guard.bats「report: a mark that cannot be removed tells and passes」 テスト: plugins/dev-workflow/tests/subagent-stop-guard.bats「report: DEV_WORKFLOW_STOP_GUARD=off passes a wrong first line」
- DEVELOP_ROLE の役のセッションも Stop で同じ検査を受け、メインのセッションは受けない。テスト: plugins/dev-workflow/tests/subagent-stop-guard.bats「report: a role session is checked on Stop, the main session is not」
- 背景タスクの検査を見送って通したときと、解除して通したときは、背景タスクの拒否の回数を残す。テスト: plugins/dev-workflow/tests/subagent-stop-guard.bats「counter: kept when the judgment is skipped, then a later refusal continues at 2/3」 テスト: plugins/dev-workflow/tests/subagent-stop-guard.bats「counter: kept when DEV_WORKFLOW_STOP_GUARD=off passes, then a later refusal continues at 2/3」
- 背景タスクの検査が効いていないとき（`background_tasks` が配列でない、実行中のタスクがあるのに会話記録か拒否の回数を読み書きできない）、入力を読めないとき、想定外の例外のときも、同じ形で知らせて停止を通す。差し戻しの JSON も出すときは、終了コード 0 のまま同じ JSON の `systemMessage` で知らせる。拒否の回数を消せないことも知らせ、回数が負なら 1 回目として数え直して拒否し、知らせる。失敗が 2 つ以上あれば 1 行にまとめ、上限に達して通した行より前に出す。テスト: plugins/dev-workflow/tests/subagent-stop-guard.bats「fail-open: a payload without background_tasks tells and passes」 テスト: plugins/dev-workflow/tests/subagent-stop-guard.bats「failure: a transcript or a counter that cannot be opened tells」 テスト: plugins/dev-workflow/tests/subagent-stop-guard.bats「counter: a count that cannot be removed tells and passes」 テスト: plugins/dev-workflow/tests/subagent-stop-guard.bats「counter: a negative count is told in the refusal and counted anew as the first one」 テスト: plugins/dev-workflow/tests/subagent-stop-guard.bats「failure: an unexpected exception tells in one line」 テスト: plugins/dev-workflow/tests/subagent-stop-guard.bats「report: the first line is still checked when the task check is skipped」 テスト: plugins/dev-workflow/tests/subagent-stop-guard.bats「report: two failures in one stop are told in one line」 テスト: plugins/dev-workflow/tests/subagent-stop-guard.bats「report: a failure is told on the first line, before the line about the limit」
- メインの停止は入力が壊れていても知らせず、実行中のタスクが無い停止では会話記録を探さない。テスト: plugins/dev-workflow/tests/subagent-stop-guard.bats「failure: a child or role payload that cannot be read tells, the main session stays silent」 テスト: plugins/dev-workflow/tests/subagent-stop-guard.bats「failure: transcript_path is only needed once a task is running」

## 守らないもの

- 3 回差し戻しても直らない報告、印を書けない環境、サブエージェントが印を意図して消すこと
- 強制停止のあと文脈が縮んで作業を終えられた報告を見分けること（この場合も `工程中断:` を求める）
- 1 行目に書かれた理由の中身の当否

## 入口

- plugins/dev-workflow/scripts/subagent-stop-guard.sh

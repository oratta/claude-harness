# hook が中で失敗したときの知らせ方

## 目的

プラグインの hook が、部品の故障・読めない入力・想定外の例外で働けないとき、守りが効いていないことに主が気づけるようにする。書き方の正本は `plugins/dev-workflow/references/hook-failure.md`。hook を持つほかのプラグイン（capability-registry・cost-ledger・infra・worktree・statusline）にも同じ決まりを当てる。

入力の守備範囲: 出どころは Claude Code が hook の stdin に渡す JSON だけ。拾いたい誤りは、判定に使う値を取り出せず、判定しないまま黙って通すこと。

## 壊してはいけない決まり

- hook が中で失敗したら、効いていないことを主の画面に出る形（終了コード 1 と stderr の 1 行、または出力する JSON の `systemMessage`）で知らせる。通す／止めるの向きは変えない。テスト: plugins/dev-workflow/tests/hook-failure.bats「unexpected exception: the first stderr line names the hook and the cause, and the action is not blocked」 テスト: plugins/dev-workflow/tests/hook-failure.bats「session-tripwires: a missing or broken usage_view.py keeps the context and reports it in systemMessage」 テスト: plugins/dev-workflow/tests/agent-model-guard.bats「role cap: a broken table skips the cap check, so worker fable is still denied by the Fable check, opus passes, and both tell it」 テスト: plugins/dev-workflow/tests/git-destructive-guard.bats「fail-open: unreadable input passes and is reported」 テスト: plugins/dev-workflow/tests/git-destructive-guard.bats「failure: an unexpected exception passes and is reported with its cause」 テスト: plugins/dev-workflow/tests/git-destructive-guard.bats「failure: a count file that cannot be read or replaced keeps deny as the first one and is reported」 テスト: plugins/dev-workflow/tests/git-destructive-guard.bats「failure: the permit is still used when only permit-log.jsonl cannot be written, and it is reported」 テスト: plugins/dev-workflow/tests/git-destructive-guard.bats「failure: an exception inside the permit check denies, drops the permit and is reported」 テスト: plugins/dev-workflow/tests/git-destructive-guard.bats「failure: a negative denial count is reported and counted anew as the first one」 テスト: plugins/dev-workflow/tests/git-destructive-guard.bats「failure: a permit that exists but cannot be taken or read denies, is dropped and is reported」
- 新しい hook は、失敗したら知らせたうえで通す。取り消せない操作を止める hook だけ、失敗したら止める（exit 2 か `onFailure: "block"`）。テスト: plugins/dev-workflow/tests/hook-failure.bats「unexpected exception: the first stderr line names the hook and the cause, and the action is not blocked」
- ツールの呼び出しごと・応答ごとに判定まで進む hook は、部品やコマンドの欠落による同じ失敗を 1 セッションに 1 回だけ知らせる。サブエージェントからの呼び出しと、控えを置けないときは毎回知らせる。サブエージェントと、画面の無い役のセッション（`claude -p`）でだけ判定まで進む hook は、この決まりの対象にしない（毎回知らせてよい）。テスト: plugins/dev-workflow/tests/hook-failure.bats「secret-guard: a missing python3 or body is told once per session, and off stays silent」 テスト: plugins/dev-workflow/tests/hook-failure.bats「browser-guard: a missing python3 is told once per session, and an exception is told」 テスト: plugins/dev-workflow/tests/hook-failure.bats「ledger-hook: a missing python3 or part and an unwritable ledger are told once per session」
- 入力は、判定に使う値を取り出せないときだけ失敗に数える。値を取り出せる不完全な JSON と、対象外の入力は知らせない。テスト: plugins/dev-workflow/tests/prompt-tripwires-refresh.bats「(d) malformed stdin JSON works while the session id can be extracted, and is told otherwise」 テスト: plugins/dev-workflow/tests/hook-failure.bats「pr-token-guard: unreadable input is told, and out-of-scope input stays silent」
- 失敗の知らせをほかの hook に任せてよいのは、任せる先がどの設定でも動くときだけ。dev-workflow の python3 の欠落は、切るスイッチも設定も無い `team-mode-warning.sh` が知らせ、ほかのプラグインの hook は自分で知らせる。テスト: plugins/dev-workflow/tests/hook-failure.bats「no python3: only team-mode-warning reports it, and the other dev-workflow hooks pass silently」 テスト: plugins/dev-workflow/tests/hook-failure.bats「cost-ledger backfill and gate-report: a missing python3, gh or .py is told, and a disabled or unconfigured hook stays silent」
- 正常な場面で起きること（会話記録に使用量がまだ無い・開始時刻が無い・表に無いモデル・背景タスクが空）は失敗に数えない。テスト: plugins/dev-workflow/tests/context-tripwire.bats「failure: normal calls never carry the notice (no usage yet, no start time, unknown model)」 テスト: plugins/dev-workflow/tests/subagent-stop-guard.bats「pass: an empty background_tasks array」 テスト: plugins/dev-workflow/tests/git-destructive-guard.bats「failure: nothing is reported while everything works or the check does not apply」

## 守らないもの

- 取り消せない操作を止める新しい hook が、失敗したときに本当に止まること（上のテストが見るのは通す側だけ。止める hook を足すときに、その hook のテストで確かめる）
- サブエージェントの中だけで起きる想定外の例外、再開（resume）のときの部品の確かめ、セッションの分岐（`source` が `fork`）での dev-workflow の python3 の欠落が、主の画面に出ること
- 切り離して裏で動かす処理の失敗と、JSON の正しさ。すべての不正入力の検出は完了条件にしない

## 入口

- plugins/dev-workflow/references/hook-failure.md
- plugins/dev-workflow/scripts/session-tripwires.sh
- plugins/dev-workflow/scripts/team-mode-warning.sh

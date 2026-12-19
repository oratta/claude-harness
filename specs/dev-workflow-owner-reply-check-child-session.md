# dev-workflow の主の返事の確かめ（エピックの子のセッション）

## 目的

`owner-reply-check.sh` が会話の返事を主の許容と数えるときに、エピックの子のセッションでは、別のエージェントが端末に打ち込んだ文を主の許容として通さないための決まり。

## 壊してはいけない決まり

- 会話ログに子を起動する指示の行（`<command-args>` の形、展開前の `/develop`・`/dev-workflow:develop`・`$develop` で始まる生の形、queued_command の prompt を含む）が 1 行でもあれば子のセッションとし、端末の入力（`origin.kind` が human の行・`origin` の無い行・queued_command の行）を主の発言と数えない。数えられる一致が 0 件なら終了コード 2 で、既定の使い方と `--locate` で同じ。テスト: plugins/dev-workflow/tests/owner-reply-check.bats「owner-reply #1848: a headless text typed into a child session does not count (exit 2 with a reason)」 テスト: plugins/dev-workflow/tests/owner-reply-check.bats「owner-reply #1848: lines without origin and queued commands in a child session do not count」 テスト: plugins/dev-workflow/tests/owner-reply-check.bats「owner-reply #1848: raw launch prompts (before expansion) also mark a child session」
- 子のセッションでも、許可した送信者のチャンネルの行は数え、同じ原文が端末とチャンネルの両方にあればチャンネルの行だけを返して終了コード 0。テスト: plugins/dev-workflow/tests/owner-reply-check.bats「owner-reply #1848: an allowed sender's channel message still counts in a child session」 テスト: plugins/dev-workflow/tests/owner-reply-check.bats「owner-reply #1848: the same text typed and sent through the channel returns only the channel line」
- 子を起動する指示の行が無いセッションは、数える行と終了コードを変えない。テスト: plugins/dev-workflow/tests/owner-reply-check.bats「owner-reply #1848: a session without a launch instruction is judged as before (typed text still matches)」
- Codex の rollout に子を起動する入力があれば、本人入力を数えず終了コード 2。テスト: plugins/dev-workflow/tests/test_codex_session_read.py「test_owner_child_session_does_not_count_owner_input」

## 守らないもの

- 子を起動する指示の行が無いセッション（主が自分で開いたセッション・常駐エージェント・エピックの親など）に打ち込まれた文。会話ログの外の情報（cwd や状態の記録）では子を判定しない。穴を塞ぎ切ることを完了条件にしない

## 入口

- plugins/dev-workflow/scripts/owner-reply-check.sh

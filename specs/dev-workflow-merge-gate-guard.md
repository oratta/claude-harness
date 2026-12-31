# レビューゲートに合格していない PR の直接マージを止める hook

## 目的

レビューゲートに合格する前や、合格したあとに commit を積んだ PR を誤って直接マージするのを防ぐ。

守備範囲: Claude Code の PreToolUse が渡す Bash のコマンド文字列と作業ディレクトリ、GitHub から取得する PR の HEAD・ラベル・コメント。直接マージは `gh pr merge`（`--auto` を含む）、PR の merge への REST PUT、GraphQL の `mergePullRequest` と `enablePullRequestAutoMerge`。

## 壊してはいけない決まり

- 今の HEAD の合格を確かめた直接マージは何も出さず終了コード 0 で通す。PR は番号・URL・ブランチ名・引数なしで指定できる。 テスト: plugins/dev-workflow/tests/merge-gate-guard.bats「pass: a PR that passed the gate, however it is named」
- 合格には `agent-review:passed` があり、`agent-review:pending`・`agent-review:failed`・`needs-approval` が無いことを求める。ゲートを使っていないリポジトリも同じ条件で止める。 テスト: plugins/dev-workflow/tests/merge-gate-guard.bats「stop: a PR that has not passed, with what is missing」
- 記録の合格条件は同梱の `auto-merge.yml` の `passed-head-binding` の判定が求める記録を正とする。今の HEAD と全ページのコメントを渡し、判定が `ok` のときだけ記録は合格とする。古い HEAD や関係者以外のコメントが残っていても、今の HEAD の記録がそろえば通す。同梱の判定を変更すると hook の結果も従う。 テスト: plugins/dev-workflow/tests/merge-gate-guard.bats「pass: a renewed gate passes even with old and outsider comments left」 テスト: plugins/dev-workflow/tests/merge-gate-guard.bats「records: a new condition in auto-merge.yml takes effect without touching the hook」
- 今の HEAD のリスク宣言が主のリスク許容を要する場合、成立する許容の記録が無いか、最後の主の回答が許容でなければ止める。リスク宣言の種類を読めない場合も止める。判定が `ok` を返さなければ、直し方を含め判定が出した行をすべてそのまま `ask` と `deny` の理由に載せる。 テスト: plugins/dev-workflow/tests/merge-gate-guard.bats「stop: a declaration that needs the owner's acceptance without a valid one」 テスト: plugins/dev-workflow/tests/merge-gate-guard.bats「records: the same comments get the same result as auto-merge, and every line of it is shown」
- 判定が「足りない記録」を返し、かつ関係者（OWNER・MEMBER・COLLABORATOR）のコメントに今の HEAD と違う `対象 HEAD:` の行があるときに「合格が今の HEAD のものでない」と書く。この見分けは理由の文面にだけ使う。マージより前に同じコマンド内で `git push` があれば、確認した HEAD とマージされる HEAD が違いうるため止める。 テスト: plugins/dev-workflow/tests/merge-gate-guard.bats「stop: commits pushed after the pass」
- 同じコマンドに複数の直接マージがあれば、すべての合格を求める。対象は `-R`、コマンド内の `cd` と文字のまま代入された変数も見て決める。GraphQL や動的に渡される番号など、対象を決められなければ理由を伝えて止める。 テスト: plugins/dev-workflow/tests/merge-gate-guard.bats「stop: every merge in the command needs a pass」 テスト: plugins/dev-workflow/tests/merge-gate-guard.bats「target: -R, cd and variables in the same command name the PR」 テスト: plugins/dev-workflow/tests/merge-gate-guard.bats「stop: a PR that cannot be read from the command, without asking GitHub」
- 直接マージと見分けたあと、通信・認証・権限・時間切れ・PR 不在・応答の不備などで合格を確かめられなければ、原因を書いて止める。`gh` を起動できない、`jq` や同梱の判定の欠落・故障、想定外の例外などの内部故障では、同じ JSON の `systemMessage` でも知らせ、終了コード 0 で終える。 テスト: plugins/dev-workflow/tests/merge-gate-guard.bats「stop: the pass cannot be confirmed」 テスト: plugins/dev-workflow/tests/merge-gate-guard.bats「stop: an internal failure after the merge is recognized is also told」 テスト: plugins/dev-workflow/tests/merge-gate-guard.bats「stop: the record check cannot run, which is also told」
- 直接マージと見分ける前に入力や部品を読めなければ、標準エラーの 1 行と終了コード 1 で知らせて通す。部品の欠落はセッションに 1 回、サブエージェントでは毎回知らせる。python3 が無ければ黙って通す。 テスト: plugins/dev-workflow/tests/merge-gate-guard.bats「failure: unreadable input and a broken part pass with one line; no python3 is silent」
- 主の対話（`default`・`acceptEdits`・`plan`・`bypassPermissions`）では `ask` を返し、hook が直し方を足す。サブエージェント、develop の役、`DEV_WORKFLOW_UNATTENDED` または `DEV_WORKFLOW_GIT_GUARD_NO_ASK` の印がある場合や、それ以外の権限モードでは `deny` を返し、打ち直さず親か主に引き継ぐよう案内する。分かれば PR の URL、分からなければ元のコマンドと理由を渡す。環境変数の印は前後の空白を除いた空文字と `0` を除く。 テスト: plugins/dev-workflow/tests/merge-gate-guard.bats「decision: ask for the owner's session, deny with a handover elsewhere」
- 検索・コメント投稿・commit メッセージなどでマージに触れるだけのコマンド、`--help`、`--disable-auto`、merge の GET、`git merge`、`gh pr view` は照会せず通す。 テスト: plugins/dev-workflow/tests/merge-gate-guard.bats「pass: text that only mentions a merge, without asking GitHub」
- hook の環境に `DEV_WORKFLOW_MERGE_GUARD=off` があれば何も調べず通す。コマンドの前に書いた指定では切れない。起動時の知らせは [守りが設定で切れていることの、開始時の知らせ](dev-workflow-guard-status-notice.md) に従う。 テスト: plugins/dev-workflow/tests/merge-gate-guard.bats「switch: off in the hook environment passes; a prefix in the command does not」

## 守らないもの

- `bash -c`・`eval`・スクリプトファイル・コマンド置換の中でのマージ、gh の別名、`curl`、GitHub の MCP ツール、引用符が閉じていないなど読めないコマンド
- main への直接 push（`git-destructive-guard.sh` の範囲）
- 判定後に別の場所から積まれた commit や付け外しされたラベル、`--auto` の予約後に積まれた commit
- 記録の中身の正しさ、対象リポジトリに配られた自動マージと同梱版との差、CI の成否、`human-merge` など人に委ねるラベル
- hook 自体の時間切れ

## 入口

- plugins/dev-workflow/hooks/merge-gate-guard.sh

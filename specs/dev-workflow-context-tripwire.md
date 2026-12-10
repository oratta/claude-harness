# dev-workflow の途中計測（上限超の通知と経過時間の通知）

## 目的

サブエージェント（と DEVELOP_ROLE の役）が、コンテキストの使用量と最初の起動からの経過時間を数字で見て、今の工程を終えられるかを自分で判断できるようにする。入力は対象トランスクリプト（assistant の usage と先頭のレコードの `timestamp`）と、閾値の環境変数 `DEV_WORKFLOW_CONTEXT_CAP`・`DEV_WORKFLOW_CONTEXT_HARD_CAP`、hook が TMPDIR の下に書く区切りの記録。

経過時間の通知の守備範囲: 拾いたい誤りは、開始時刻からの分数を誤って見せること（10 分未満で見せる・分数が実際とずれる）、同じ区切りで通知を二度出すこと、経過時間の判定が上限超の通知・強制停止・再検証通知を消したり変えたりすること。

## 壊してはいけない決まり

- 上限超の通知は計測値と cap を数字で見せ、残りで今の工程を終えられるかの判断を求める。hard > cap のときは hard と強制停止の線までの残りのトークン数を数字で見せる。テスト: plugins/dev-workflow/tests/context-tripwire.bats「remaining: between cap and hard the notification shows usage, cap, hard and the remaining tokens」
- 計測値が hard と同じなら残りは 0 で、拒否の予告を書かず、編集のツールも拒否しない（拒否の境界は hard を超えたときのまま）。テスト: plugins/dev-workflow/tests/context-tripwire.bats「remaining: at exactly the hard cap the remaining is 0, no denial is announced and edits still pass」
- 拒否の予告は hard > cap かつ計測値 > hard のときだけ書き、残りは 0。PreToolUse の拒否は今までどおり。テスト: plugins/dev-workflow/tests/context-tripwire.bats「remaining: above the hard cap the notification announces denial and PreToolUse still denies」 テスト: plugins/dev-workflow/tests/context-tripwire.bats「notify: over the cap emits hookSpecificOutput.additionalContext and exits 0」
- hard <= cap では強制停止が働かない旨を示し、残りの数字と拒否の予告を書かない。テスト: plugins/dev-workflow/tests/context-tripwire.bats「remaining: with hard <= cap the notification says the hard stop is off and shows no remaining or denial」
- サブエージェントと DEVELOP_ROLE の役には、最初の起動（対象トランスクリプトの先頭のレコードの `timestamp`）から 10 分の区切りごとに一度だけ、PostToolUse で経過の分数を見せる。10 分未満では見せず、いくつかの区切りを一度にまたいだら今の分数で 1 回だけ見せる。メインスレッドには見せない。テスト: plugins/dev-workflow/tests/context-tripwire.bats「elapsed: the first PostToolUse after 10 minutes shows the elapsed minutes once and records the slot」 テスト: plugins/dev-workflow/tests/context-tripwire.bats「elapsed: crossing the next slot shows it again, and several slots at once show only the current minutes」 テスト: plugins/dev-workflow/tests/context-tripwire.bats「elapsed: under 10 minutes nothing is shown」 テスト: plugins/dev-workflow/tests/context-tripwire.bats「elapsed: a role session (DEVELOP_ROLE) gets the notice from its own transcript」 テスト: plugins/dev-workflow/tests/context-tripwire.bats「elapsed: the main thread gets nothing even with a timestamped transcript」
- 経過時間の通知だけではツールを拒否せず、PreToolUse では見せない。テスト: plugins/dev-workflow/tests/context-tripwire.bats「elapsed: the elapsed notice never denies and is not shown on PreToolUse」
- 使用量や閾値が得られなくても、開始時刻が読めれば経過時間の通知は見せる（stderr の診断は今までどおり）。テスト: plugins/dev-workflow/tests/context-tripwire.bats「elapsed: shown even when the transcript has no usage」 テスト: plugins/dev-workflow/tests/context-tripwire.bats「elapsed: shown even when the thresholds cannot be resolved, with the reason kept on stderr」 テスト: plugins/dev-workflow/tests/context-tripwire.bats「elapsed: shown even when the resolver cannot be loaded」 テスト: plugins/dev-workflow/tests/context-tripwire.bats「elapsed axis F1: every PostToolUse condition carries the elapsed notice, PreToolUse and off never do」
- 開始時刻か区切りの記録が読めない・書けないときは経過時間の通知だけを出さず、ほかの判定は変えない（読めない記録は上書きしない）。テスト: plugins/dev-workflow/tests/context-tripwire.bats「elapsed: an existing slot record that cannot be read or parsed suppresses the notice and is not overwritten」 テスト: plugins/dev-workflow/tests/context-tripwire.bats「elapsed: a slot record that cannot be written suppresses the notice」 テスト: plugins/dev-workflow/tests/context-tripwire.bats「elapsed: missing, unparsable or future timestamps show nothing and keep the other judgments」
- 区切りの確認から記録まではセッションと agent ごとに排他にし、並んだ呼び出しでも同じ区切りは一度だけ見せる。排他は待たずに取り、取れなければ経過時間の通知だけを見送る。テスト: plugins/dev-workflow/tests/context-tripwire.bats「elapsed fix: two PostToolUse calls racing on the same slot show the notice only once」 テスト: plugins/dev-workflow/tests/context-tripwire.bats「elapsed fix: a held lock skips only the elapsed notice without waiting, and other judgments stay」
- 記録の start と slot は比べる前に確かめ（初回扱いは記録のファイルが無いときだけで、`null` などオブジェクトでない記録も読めない記録として上書きしない）、UTC にできない開始時刻・指定された TMPDIR（空文字を含む。既定の一時領域を選ぶのは未設定のときだけ）に置けない記録・symlink や他人の持ち物の置き場では経過時間の通知だけを見送る。置き場は持ち主だけが使える権限で作る。先頭のレコードは長さで切らずに読む。テスト: plugins/dev-workflow/tests/context-tripwire.bats「elapsed fix: a slot record without a valid start or a positive integer slot suppresses the notice and is kept」 テスト: plugins/dev-workflow/tests/context-tripwire.bats「elapsed fix: a start time that cannot be converted to UTC drops only the elapsed notice」 テスト: plugins/dev-workflow/tests/context-tripwire.bats「elapsed fix: an unusable TMPDIR skips the notice instead of falling back to another temp dir」 テスト: plugins/dev-workflow/tests/context-tripwire.bats「elapsed fix: a symlinked lock file or state directory skips the notice and touches nothing behind it」 テスト: plugins/dev-workflow/tests/context-tripwire.bats「elapsed fix: the state directory is created private to the owner」 テスト: plugins/dev-workflow/tests/context-tripwire.bats「elapsed fix: a first record larger than 1 MiB still gives its timestamp」 テスト: plugins/dev-workflow/tests/context-tripwire.bats「elapsed axis F3: only a missing slot record is a first time; every other read result is checked and never overwritten」 テスト: plugins/dev-workflow/tests/context-tripwire.bats「elapsed axis F6: only an unset TMPDIR picks the default temp dir; every unusable TMPDIR skips only the elapsed notice」
- 他の通知と重なったら、1 つの `additionalContext` に上限超の通知、経過時間の通知、再検証通知の順で、出るものだけを並べる（PreToolUse と全解除では経過時間の通知を出さない）。テスト: plugins/dev-workflow/tests/context-tripwire.bats「elapsed: with the cap notice and the revalidation notice the paragraphs are ordered cap, elapsed, revalidation」 テスト: plugins/dev-workflow/tests/context-tripwire.bats「elapsed axis F1: every PostToolUse condition carries the elapsed notice, PreToolUse and off never do」

## 守らないもの

- 区切りの記録を他のプロセスが書き換えること、時計が戻ること、トランスクリプトの先頭が実際の起動と違うこと
- 再開されたサブエージェントの経過時間から待っていた時間を除くこと（最初の起動からの分数として見せる）
- 通知の文面の言い回し（数字と判断を求める形が残っていればよい）

## 入口

- plugins/dev-workflow/scripts/context-tripwire.sh

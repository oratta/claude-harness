## MODIFIED Requirements

### Requirement: tmux の部品は子を独立した Claude Code のセッションとして tmux のウィンドウに起動する

この要件の Claude 固有の画面・ログ・引数の規定は、子 CLI が未指定または Claude の場合の既定動作である。Codex の指定時は要件「子の CLI を明示して同じ操作で扱う」「子の会話を provider ごとに同じ読取契約へ対応させる」に従い、端末と状態の既存出力契約を保たなければならない（MUST）。

`plugins/dev-workflow/scripts/epic-launch-tmux.sh` は、要件「起動部品は epic-launch-<名前>.sh の 1 本ずつで、同じサブコマンドと出力の契約を持つ」の 13 個のサブコマンドを、`tmux` と `git` だけで実装しなければならない（MUST）。親が tmux で常駐していること（環境変数 `TMUX` が空でなく、`tmux` が PATH にある）を前提とし、`orca` を呼んではならない（MUST NOT）。開発に固有の語を入れてはならない（MUST NOT）。

| サブコマンド | tmux の部品の動き |
|---|---|
| `available` | `tmux` が PATH にあり `TMUX` が空でなければ exit 0。使えなければ stderr に `tmux is not available (run inside a tmux session)` を出して exit 1 |
| `here` | `available` と同じ条件なら `{"repo_id":"","worktree_id":""}` を出して exit 0、そうでなければ exit 1 |
| `prepare` | 何もせず exit 0 |
| `list`・`repos` | 何も出さず exit 0（記録が正本で、部品は子を知らない） |
| `unregistered` | stdout に `ok` |
| `create` | `repo_id` は読まない。ワークツリーは `git -C <clone か親のワークツリー> worktree add -b worktree-issue-<N> <リポジトリの最上位>/.claude/worktrees/issue-<N> origin/<起点>`（worktree プラグインの置き場と名前の決まり `<repo>/.claude/worktrees/<name>`・`worktree-<name>` に合わせる）。同じ名前のブランチかワークツリーが既にあれば作らず exit 1。作れたら `{"path","branch"}` の 1 行 |
| `start` | 同じ tmux サーバーに `tmux new-window -d -P -F '#{pane_id}' -c <ワークツリー>` でシェルを開き（起動コマンドを `new-window` に直接渡さない。対話でないシェルでは `cld` のシェル関数が解けないため）、起動コマンドを `send-keys -l` で打ち込んで Enter を送る。画面（`capture-pane`）の最下部（空行を除いた末尾の数行。行数は部品の先頭の定数）に Claude Code の入力待ちの印が出て、同じ最下部に許可・選択・信頼の確認画面の印が出ていない状態になるまで `EPIC_DISPATCH_READY_TIMEOUT_MS` を上限に待ち、最初の指示を `send-keys -l` で送って Enter（`send-keys` の `C-m`）を送る。起動して間もない Claude Code は最初の Enter を取りこぼすことがあるので、届くまで 4 秒ごとに Enter だけを重ねる（文は打ち直さない）。重ねる前に毎回画面の最下部を読み、確認画面の印が無く、送った文の先頭がまだ入力欄に残っているときだけ重ね、一度でも満たさなければ重ね送りをやめる（会話ログの確認は続ける。確認画面に Enter が選択として届くのを避けるため）。入力待ちの印（`? for shortcuts` など）が最下部に出ているかは重ねる条件にしない（既定のモードで入力欄に文が残ると、この印が消えて、印を条件にすると Enter を一度も重ねないため）。最初の指示を打つ前にも、最下部が入力待ちで確認画面が出ていないことを確かめ、そうでなければ何も打たずに `failed send` とする。印の文言（入力待ち・確認画面とも）は Claude Code 2.1.305 の画面で決めた定数で、版で変わると、入力待ちの印が当たらず `failed ready` で止まる（誤送信しない側）か、確認画面の印を見逃す（守る範囲の外）。送信が届いたかは、子のワークツリーの会話ログ（`${CLAUDE_PROJECTS_DIR:-${CLAUDE_CONFIG_DIR:-~/.claude}/projects}/<パスの英数字以外を - にした名前>/*.jsonl`）に、送る直前に控えた時刻より後の user の行が現れ、その本文が送った文の先頭 40 文字（40 文字に満たなければ全体。送った文が `/<コマンド>` で始まるときは、会話ログでコマンド名が `<command-name>` に展開されるので、コマンド名のうしろの引数の先頭 40 文字）を含むことを `EPIC_DISPATCH_SUBMIT_WAIT` 秒を上限に確かめる（時刻だけでなく本文と照合するので、別のセッションが同じログに書いた入力とは区別できる。検出できないのは、先頭 40 文字より後ろの欠けと、送った文と同じ先頭を持つ別の入力が同時に入ったときである）。届けば `started <ペイン ID>`、段ごとの失敗は `failed terminal|ready|send <ペイン ID>`（exit 1） |
| `deliver` | ウィンドウ（ペイン）の一覧を `tmux list-panes -a` で 1 回だけ読み、`#{pane_current_path}` が子のワークツリーのペインを探す。Claude Code が動いていること（`#{pane_current_command}` と画面の入力待ち）を確かめたペインがちょうど 1 つなら、同じ送り方で文を送り、会話ログで（`start` と同じ本文の照合で）届いたことを確かめて `sent`。ペインが無い、または `relaunch` が 1 なら、あるペインを `kill-pane` してから `start` と同じ手順で起動し直し、`relaunched <ペイン ID>`。シェルだけのペインしか無い・候補が 2 つ以上のときは `relaunch` が 0 なら `failed ambiguous-terminal` |
| `keepalive` | 引数・stdout/exit は共通の契約に従う。`tmux list-panes -a` の `pane_current_path`・`pane_current_command` と `tmux capture-pane -p -e -t <ペイン ID>` で既存の一意の Claude Code のペイン、前景の入力待ち、空欄、選択画面でないことを共通の画面判定に従って観測し、送信直前にも再確認する。`pane_current_command` が `bash` 等でも Claude Code の画面を確認できれば候補とし、シェル名だけでは除外しない。文字列は `tmux send-keys -t <ペイン ID> -l -- <text>`、Enter は `tmux send-keys -t <ペイン ID> C-m` で一度だけ送る。子の会話ログで `start` と同じ時刻・本文照合を `EPIC_DISPATCH_SUBMIT_WAIT` 秒の範囲で行い、到達すれば `sent`、未確認は `failed send`。観測は list-panes/capture-pane と会話ログの読み取りだけ、変更操作は既存ペインへのこの文字列と Enter の送信だけとし、new-window/kill-pane/git worktree/入力消去/Enter の再送は行わない |
| `close` | 子のワークツリーのペインを `tmux kill-pane` で閉じる。ペインが無ければ成功。閉じられなければ 1 回だけ閉じ直して、駄目なら exit 1 |
| `remove` | 子のワークツリーが属するリポジトリの本体のワークツリー（`git -C <ワークツリー> rev-parse --git-common-dir` の親）で `git worktree remove <ワークツリー>`（`--force` を付けない。ワークツリーの中から自分自身を消さない）。消せなければ理由の語 `rm-failed` を 1 行出して exit 1。`close` の成功後に `reap` が呼ぶ（`close` が失敗した子は `reap` が `kept close-failed` にして `remove` を呼ばない）。`epic-dispatch.sh` の `kept` の子を本体が確かめて消す操作（要件「別セッション方式の既存要件は…」）も同じ形で、本体が `bash epic-launch-tmux.sh remove <path>` を呼ぶ |
| `mirror` | 何もせず exit 0 |

この要件の検査（ペイン・画面・会話ログ・`git` の出力の分類）の守備範囲は次のとおりである。入力の出どころは、`epic-dispatch.sh` が検査済みで渡す引数と、`tmux`（`list-panes`・`capture-pane`・`new-window -P`）・`git`・子の会話ログの出力である。拾いたい誤りは、シェルのペインに指示を打ち込んで実行してしまうこと、Claude Code の入力待ちの表示が変わって黙って誤送信すること（`failed ready` にする）、送信が届いていないのに `started`・`sent` と言うこと、同じ名前のブランチ・ワークツリーを上書きすること、未コミットの変更があるワークツリーを消すことである。次は通してよく、この要件では止めない: 入力待ちの判定が画面の末尾の部分一致であること／`list-panes` の出力に改行を含むパスは無いと信じること／会話ログの user 行以外の形／送った文の先頭 40 文字より後ろの欠けと、同じ先頭を持つ別の入力が同時に入った場合（検出できない範囲として上の `start` の行に書いた）。`keepalive` は入力待ち・空欄の両方を観測できなければ送らず、画面の判定が未対応なら `skipped unknown-state`、読み取り失敗や壊れた出力なら `failed observe`（一覧なら `failed terminal-list`）とする。観測と送信の間の並行入力までは排除できない。tmux・画面・ログの崩れ方をすべて塞ぎ切ることは、この要件の完了条件としない。

送信の前に、送り先のペインで Claude Code が動いていることを確かめなければならない（MUST。シェルに指示を打ち込んで実行してしまう事故を避けるため）。送った文字列は `send-keys -l`（リテラル）で渡し、キー名として解釈させてはならない（MUST NOT）。

`start`・`deliver` が失敗したとき（`failed terminal`・`failed ready`・`failed send`）は、Orca の部品と同じく、共通手順が参照する作り直しか送り直しの案内を stderr に出さなければならない（MUST）。出す順は、先に確かめるコマンド、次にやり直す手順とする（確かめる前にやり直すと、動いている子を二重に起動する・届いている指示を二重に送る）。`failed send` は、ペインの入力欄を見る `tmux capture-pane -p -t <ペイン ID>` を先に出し、そのあとに `epic-launch-tmux.sh deliver <ワークツリー> 0 <送る文> <起動コマンド> <起動し直しの指示>` を `resend:` として出す。Codex 子の一時スクリプトを使った試行の `resend:` では、既存ペインへの送り直しを案内し、試行で使ったスクリプトのパスを含めてはならない（MUST NOT）。

`failed terminal`・`failed ready` は、ワークツリーのペインを一覧する `tmux list-panes -a` を先に出し、残ったペインで子が動いていないと確認した場合にそのペインを閉じる `tmux kill-pane -t <ペイン ID>` を案内する。次に `epic-launch-tmux.sh start <ワークツリー> <起動コマンド> <最初の指示> <子の呼び方>` を `create:` として出す。Codex 子の一時スクリプトを使った試行では、代わりに、端末の確認後に dispatch の起動準備で新しい一時スクリプトを作り、同じ子の既存ワークツリーで失敗した初回起動または reply 再起動をやり直す手順を `create:` として出さなければならない（MUST）。その案内には失敗した試行のスクリプトのパスを含めてはならない（MUST NOT）。記録とワークツリーは残るので通常の `launch` の再実行は `skipped` になることも添える。案内に出すコマンドの引数は単一引用符で囲む（MUST）。

`failed send` の案内（`start`・`deliver` とも）には、`failed send` でもペイン（画面）とワークツリーは閉じず消さずに残っていて、中の入力欄に文が残っていることがあると書かなければならない（MUST。送り直す前に画面を見るべき理由になる）。

#### Scenario: tmux の部品の送信失敗は確認のコマンドを先に、送り直しのコマンドを後に出す
- **WHEN** `epic-launch-tmux.sh start` が最初の指示を送ったが会話ログに現れず `failed send` で終わる
- **THEN** stderr に `tmux capture-pane -p -t <ペイン ID>` の行があり、そのあとの行に `deliver <ワークツリー> 0 <送る文> ...` を含む `resend:` の行がある

#### Scenario: tmux の Codex 子が入力待ちに達しない
- **WHEN** 一時スクリプトを使った Codex 子の初回起動または reply 再起動で、tmux が入力待ちを確認できず `failed ready` を返す
- **THEN** stderr にペインの確認コマンドが先にあり、その後の `create:` は新しい一時スクリプトを準備して同じワークツリーで再試行する手順を示す。案内に失敗した試行のスクリプトのパスは現れず、試行の回収後にはそのスクリプトが削除されている

#### Scenario: tmux の部品は orca を呼ばない
- **WHEN** `orca` のスタブが呼ばれたら失敗する環境で、tmux の部品の全サブコマンドを実行する
- **THEN** `orca` は 1 回も呼ばれない

#### Scenario: start は起動コマンドをシェルに打ち込む
- **WHEN** tmux のスタブがある環境で `epic-launch-tmux.sh start /work/issue-5 'cld --model opus' '/develop #5' 5` を実行する
- **THEN** `tmux new-window -d -P -F '#{pane_id}' -c /work/issue-5` が引数にコマンドを付けずに 1 回呼ばれ、起動コマンドと最初の指示が `send-keys -l` で順に送られ、会話ログに送信後の user の行が現れたら stdout は `started <ペイン ID>`、exit 0 である

#### Scenario: シェルだけのペインには送らない
- **WHEN** 子のワークツリーのペインの `#{pane_current_command}` が `zsh` で、`relaunch` が 0 の環境で `deliver` を実行する
- **THEN** 何も送らず、stdout は `failed ambiguous-terminal`、exit 1 である

#### Scenario: remove は --force を付けない
- **WHEN** `epic-launch-tmux.sh remove /work/issue-5` を実行する
- **THEN** `git worktree remove /work/issue-5` が `--force` なしで 1 回呼ばれる

#### Scenario: 送信確認は本文と照合する
- **WHEN** 送った時刻より後に会話ログへ現れた user の行の本文が、送った指示の先頭 40 文字を含まない環境で `start` を実行する
- **THEN** `EPIC_DISPATCH_SUBMIT_WAIT` 秒待ったあと stdout は `failed send <ペイン ID>`、exit 1 である

#### Scenario: 別リポジトリの子は空の repo_id と clone で作られる
- **WHEN** `epic-launch-tmux.sh create /other/clone '' 5 main /work/parent` を実行する
- **THEN** `git -C /other/clone worktree add -b worktree-issue-5 /other/clone/.claude/worktrees/issue-5 origin/main` が呼ばれ（親のリポジトリには作らない）、stdout は `{"path","branch"}` の 1 行、exit 0 である。同じ引数で Orca の部品の `create` は呼ばれない

#### Scenario: 登録の無い別リポジトリの clone でも別リポジトリの子を起動できる
- **WHEN** `TMUX` が空でない環境で、`EPIC_DISPATCH_CLONES` に clone を書いた別リポジトリの子を `launch` に渡す
- **THEN** `unregistered` の `ok` で `not-in-orca` にならず、clone にワークツリーができて `launched <child>` になる

#### Scenario: keepalive は既存ペイン以外を変更しない
- **WHEN** tmux の keepalive で、ペイン無し・シェルだけ・複数候補・実行中・入力済み・選択画面・状態不明をそれぞれ観測する
- **THEN** `skipped <共通契約の理由>` と exit 0 を返し、send-keys/new-window/kill-pane/git worktree を呼ばない。送信可能な場合は list-panes/capture-pane・リテラル送信と C-m 一回・会話ログの確認だけで完結し、Orca は呼ばない

#### Scenario: tmux の薄字の提案文は空欄とみなせる
- **WHEN** `capture-pane -p -e` で前景の入力待ちを確認し、`❯ ` の後に薄字 `\e[2m` の提案文だけがある場合と、人が入力した文字がある場合をそれぞれ観測する
- **THEN** 提案文だけなら空欄とみなして送信してよい。人の入力があれば `skipped input-not-empty`（exit 0）で文字列も Enter も送らない

#### Scenario: シェル名だけで Claude Code の画面を除外しない
- **WHEN** keepalive の候補ペインの pane_current_command が bash だが、画面では Claude Code の前景の入力待ち・空欄を確認でき、他の送信条件を満たす
- **THEN** コマンド名だけでシェルのみと判断せず送信可能とする。Claude Code の画面を確認できないシェルだけのペインには送らない

#### Scenario: keepalive の送信直前に状態が変わる
- **WHEN** 初回は入力待ち・空欄だったが、送信直前の再観測では入力済みまたは選択画面になっている
- **THEN** `skipped input-not-empty` または `skipped dialog`（exit 0）となり、文字列も Enter も送らず入力を保持する

#### Scenario: CLAUDE_CONFIG_DIR の下の会話ログで送信を確かめる
- **GIVEN** `CLAUDE_PROJECTS_DIR` が未設定で、`CLAUDE_CONFIG_DIR` が一時ディレクトリを指す。tmux のスタブは `new-window`・`send-keys` を受け付け、`capture-pane` が入力待ちの印を返す。送る直前に控えた時刻より後に、`CLAUDE_CONFIG_DIR` の下の `projects/<ワークツリーのパスの英数字以外を - にした名前>/*.jsonl` へ、本文が送った文の先頭を含む user の行が書かれる。`HOME` の下には会話ログが無い
- **WHEN** `epic-launch-tmux.sh start <ワークツリー> <起動コマンド> <最初の指示> <子の呼び方>` を実行する
- **THEN** 会話ログに届いたと判定し、`started <ペイン ID>` を出して exit 0 で終わる（`failed send` にならない）

#### Scenario: 既定のモードの画面でも Enter だけが重なる
- **WHEN** 最下部に入力待ちの印（`? for shortcuts`・`shift+tab to cycle`）が出ておらず、確認画面の印も無く、送った文の先頭が入力欄に残ったまま、最初の入力が会話ログに届かない
- **THEN** `send-keys -l` で文を打つのは 1 回で、`C-m` は 4 秒ごとに重なる

#### Scenario: failed send の案内は画面とワークツリーが残ることを書く（start）
- **WHEN** `epic-launch-tmux.sh start` の最初の指示が再試行でも会話ログに現れない
- **THEN** stdout は `failed send <ペイン ID>`、exit 1 で、stderr にペインとワークツリーが残っていることが書かれ、`capture-pane` の行が `resend:` の行より先にある

#### Scenario: failed send の案内は画面とワークツリーが残ることを書く（deliver）
- **WHEN** `epic-launch-tmux.sh deliver <ワークツリー> 0 <文> ...` の文が再試行でも会話ログに現れない
- **THEN** stdout は `failed send`（ペイン ID なし）、exit 1 で、stderr にペインとワークツリーが残っていることが書かれる

#### Scenario: Codex を指定した tmux の子
- **WHEN** 子 CLI が Codex の記録を tmux で起動・返事・声かけ・終了する
- **THEN** Codex の入力待ち/確認画面/会話到達で検証し、Claude のログや起動引数を使わず、started/sent/failed/skipped と終了処理は既存契約を維持する

### Requirement: 止まった子への声かけは本体の会話ログ 1 本で判定する

親の `wait` が止まった子（`stop` が `stopped-seen`）へ出すキャッシュの声かけの可否は、子の会話ログの置き場に複数の `.jsonl` があっても、本体の会話のログ 1 本だけで判定しなければならない（MUST）。次の Claude 形式による選択は、保存した子 CLI が Claude または欄の無い旧記録の場合の既定契約である。本体のログは次の順で 1 本に決める（MUST）。(1) 置き場の直下の `*.jsonl` のうち、`entrypoint` が `cli` ちょうどで `isSidechain` が true でない assistant の行を持つファイルを候補にする。(2) 候補のうち、全行の `timestamp` の最大値が最も新しい 1 本を選ぶ。最大値が最も新しいファイルが 2 本以上あるとき、または最大値を決められないときは決めない。(3) 記録の `stop_uuid` が空のときは決めない。空でないときは、選んだファイルがその uuid の行を持たなければ決めない。

Codex 明示時は保存 account home/cwd/thread と現行 turn の対応を共用読取口で確認した rollout 一本を選び、停止発言の実イベント ID を stop_uuid との対応として検証しなければならない（MUST）。Claude の entrypoint/isSidechain が無いことでは除外せず、別 thread の新しいログで補完してはならない（MUST NOT）。本 capability の声かけと起動し直しに関する Claude 固有ログの選択・cache_creation 読取は Claude の場合に適用し、Codex の判定にはこの一本の正規化した入力・発言・終端・実時刻と Codex の期限根拠を使う。session は従来どおり端末ハンドルであり、Codex の thread ID と混同しない。対応不明・複数候補・停止 ID 不一致なら本体ログなしとし、既存の skipped no-transcript で送らない。

守備範囲: 入力は保存した CLI/account/cwd/thread/turn/停止 ID とその provider の実ログ一本。別会話の停止・活動・キャッシュを混ぜる誤りを防ぐ。Claude の旧記録は従来の選択で通し、Codex に Claude の私有フィールドが無い入力も通す。ログ改変・送信直前の並行入力・将来の全形式を塞ぎ切ることを完了条件にしない。

#### Scenario: 置き場に複数のログがあっても本体のログで送る
- **WHEN** 子の会話ログの置き場に、`entrypoint` が `cli` の本体のログ、`entrypoint` が `sdk-py` の短いログ、古い `cli` の過去のセッションのログがあり、本体のログが最も新しく、ほかの送る条件を満たす
- **THEN** 起動部品の `keepalive` が 1 回呼ばれ、記録の `keepalive` は `<時刻> sent` になる

#### Scenario: 最終活動が同時刻の候補は決めない
- **WHEN** 2 本の `cli` のログの `timestamp` の最大値が同じで、どちらも記録の `stop_uuid` を持つ
- **THEN** 起動部品の `keepalive` は呼ばれず、`skipped no-transcript` になる

#### Scenario: Codex の停止発言と現行会話を対応させる
- **WHEN** 保存した Codex account/cwd/thread/turn に一致する rollout が一本あり、その停止発言 ID を照合でき、ほかの送る条件を満たす
- **THEN** その一本だけで判定する。別 thread の新しい活動を期限根拠にせず、停止 ID 不一致や複数候補なら skipped no-transcript で送らない

### Requirement: 声かけの判定は選んだ 1 本のログだけから読む

声かけの判定に使う会話ログの読み取り（質問、主の答え、最後のリクエスト）は、選んだ 1 本だけから行わなければならない（MUST）。子 CLI が Claude または未指定の場合、最後のキャッシュの書き込みの時刻と枠の長さもその 1 本からだけ読み、ほかのログのキャッシュの書き込みを採用してはならない（MUST NOT）。子 CLI が明示 Codex の場合、選んだ rollout の最後の確認済み本体リクエストを使い、送信の可否は `dev-workflow-develop` の「子の声かけには最後のリクエストと停止期間の期限を適用する」または「作業待ちの声かけは同じ待ちの初回開始から最大12時間に限る」に従う（MUST）。親の `wait` の待ち時間の上限の既定を決める読み取りは対象外で、親 CLI が Claude または未指定の場合は今までどおり置き場の全ログを読む。

#### Scenario: キャッシュの書き込みは選んだログのものだけを使う
- **WHEN** 子 CLI が Claude または未指定で、本体のログの最後のキャッシュの書き込みは 5 分の枠で、過去の `cli` のログに 1 時間の枠の書き込みがある
- **THEN** 起動部品の `keepalive` は呼ばれず、`skipped cache-unknown` になる

### Requirement: 会話ログによる skipped の理由は次の語に限る

会話ログによって送らないときの `skipped` の理由は次の語に限る（MUST）。`no-transcript`（本体のログなし）・`cache-unknown`（子 CLI が Claude または未指定で、選んだログの最後のキャッシュの書き込みが 1 時間の枠でないか読めない）・`cache-future`（子 CLI が Claude または未指定で、その時刻が今より未来）・`expired`（停止済み子は止まりから `EPIC_DISPATCH_OWNER_WAIT_SEC` 秒（既定43200）以上、または基点を読めない。作業待ちは初回開始が不正・未来、または初回開始から min(43200, 同設定) 秒以上）・`answered`（親が通した判断がある、または主が答えた。作業待ちでは記録後の通常入力・元作業通知・新しい通常発言も含む）・`no-question`（停止済み子だけ）・`out-of-window`（最後のリクエストからの経過が送る範囲にない）・`too-large`（停止済み子の会話量が起動し直しの閾値以上。作業待ちには適用しない）・`pending`（前の声かけに返事が来ていない）。

#### Scenario: 送らなかった理由が記録から読める
- **WHEN** 起動部品が `skipped dialog` を返す、止まりから 43200 秒を過ぎている、画面は送れるが親が通した判断が既にある、をそれぞれ用意する
- **THEN** 記録の `keepalive` はそれぞれ `skipped dialog`、`skipped expired`、`skipped answered` で終わる

### Requirement: 作業待ちの送信は登録された現行 CLI 一本で判定する

作業待ち送信は登録された一本の現行 CLI 会話を読み、最後の通常の子発言が保存済みと同じ作業待ち行・状態行であることを要求する（MUST）。記録の session は端末ハンドルであり会話選択に使ってはならない（MUST NOT）。成功リクエスト・前回未応答・後続入力/通知の判定はこの一本だけから読み、会話が曖昧・不正・欠落・別セッションの場合は送らない（MUST NOT）。停止済み子の stop_uuid による既存の選択は変更してはならない（MUST NOT）。

子 CLI が Claude または未指定の場合は turn_input.transcript_path と session_id が指す会話を読み、TTL もこの一本だけから判定し、sidechain/SDK しか無い場合は送らない（MUST）。子の発言と usage は sessionId 一致かつ entrypoint=cli の行だけを数え（MUST）、入力の行は sessionId が別のときだけ除き、sessionId や entrypoint が欠けていても入力として数えて送らない側に倒す（MUST）。

子 CLI が明示 Codex の場合は保存 account home/cwd/thread と現行 turn を照合した rollout 一本を共用読取口で読み、保存した作業待ち行・状態行をその rollout の正規化した発言と照合する（MUST）。Claude 形式の usage・sessionId・entrypoint は要求せず、`dev-workflow-develop` の「作業待ちの声かけは同じ待ちの初回開始から最大12時間に限る」の送信条件に従う（MUST）。

#### Scenario: stop_uuid を要求せず現行ログを選ぶ
- **WHEN** Claude または CLI 未指定の子の有効な作業待ちに turn_input.transcript_path の現行 CLI ログがあり、session_id と marker/状態が一致するが stop_uuid は無い。別の古い CLI と SDK のログもある
- **THEN** 現行一本だけで判定し、別ログの usage は採用しない。stop_uuid が無いだけでは作業待ちを拒否しない

#### Scenario: 読めない現在を過去ログで補わない
- **WHEN** Claude または CLI 未指定の子について、現行 path が欠落・読取不能、session_id 不一致、通常発言の marker と記録が不一致、または現在の有効な CLI usage が無いが、古いログに1h書込がある
- **THEN** 作業待ち送信を0回にし、過去ログから TTL や最後の発言を借りない

#### Scenario: 項目の欠けた入力は数え、欠けた子の発言は数えない
- **WHEN** Claude または CLI 未指定の子について、現行ログの作業待ちの発言のあとに、sessionId や entrypoint の無い通常入力・元作業の通知がある。別の場合として、作業待ちの発言や usage の行が entrypoint=cli でないか sessionId を欠く
- **THEN** 前者は記録後の入力として `skipped answered`、後者はその行を子の発言・usage に数えず、作業待ちの発言が見つからなければ `skipped no-transcript` で、どちらも送信0回

#### Scenario: 送らない理由は決まった順で一つだけ書く
- **WHEN** 作業待ち送信の判定で複数の理由に同時に当たる
- **THEN** expired（初回開始の不正・未来・上限以上）、子 CLI に応じた現行ログの欠落・読取不能による no-transcript、answered、記録と同じ作業待ちの発言が無い no-transcript、pending、cache-unknown（Claude または CLI 未指定の子のみ）、cache-future（Claude または CLI 未指定の子のみ）、out-of-window（読めないか未来の成功リクエストを含む）の順で最初に当たった理由だけを記録する

### Requirement: 子の文書は毎ターンの状態行と既存の停止理由を両立する

`epic-child-stop.md` は対象の子の通常ターンすべてで最後に状態行を書くことを規定する（MUST）。主の答え・承認・操作が必要なら `主の返事待ち`、問いのない区切りや依存待ちは `作業報告`、用が済めば `完了` とする。既存の停止コメントの条件と項目、`止まった理由:`・見込みの行は保ち、状態行をその末尾部分の最後に置く（MUST）。声かけだけは一行応答の例外とする（MUST）。

Codex 本体向けの手順は `nested` の子が各通常ターンの冒頭で同じ正本を参照し、最終発言の最終非空行を送る直前に確認するよう指示する（MUST）。候補試験の共通開始手順と役起動の中断分岐も同じ案内へつなぐ。親は有効な状態行が無い発言から主の返事待ち・作業報告・完了を推定しない。

毎ターンの状態行の案内は、ゲート合格後に主へ PR のマージを頼んでループを終える子を `develop/SKILL.md` の「ループの終わり」へ直接案内し、最終発言の先頭と末尾を確認させる（MUST）。最初の行は `主がこのセッションで次にすること: <対象 PR の画面でマージする操作>` とし、最終非空行は引用・コードの外に `状態: 主の返事待ち — <対象 PR のマージ待ち>` とする（MUST）。本文に PR の完全 URL を添え、マージ後に子タブでの返事は不要と伝える。未マージの子は `mark waiting` / `mark done` を呼ばない（MUST NOT）。

#### Scenario: 定型の止まりでも理由を残す
- **WHEN** マージ待ち・PR トークン上限・CI の止まりについて子の文書を読む
- **THEN** 従来の `止まった理由:` の形と必要な見込みの行があり、その後ろに状態行を置くと書かれている。既存の7項目の停止コメントや親経由の許容の検証を保つ

#### Scenario: 依存待ちは作業報告として終了する
- **WHEN** 依存待ちの手順を読む
- **THEN** 依存の登録・確認・投稿の成功後は `止まった理由: 依存待ち: <依存先 URL>` のあとに `状態: 作業報告 — <依存先と再開条件の短い要約>` を置く。移行失敗で主の操作が必要なら `主の返事待ち` にする。親に印を付ける操作を子に追加しない

#### Scenario: 区切りと完了と声かけの書き分けがある
- **WHEN** 子の毎ターンの書き方を読む
- **THEN** 通常の区切りは `作業報告`、用が済めば `完了`、主に答えを求めるときは `主の返事待ち` とし、予約文への一行応答に状態行を追加しない

#### Scenario: Codex 子が役の起動検証に失敗してターンを終える
- **WHEN** 起動検証の作り直しに失敗し、別セッションの Codex 子が中断を報告して終える
- **THEN** 原因と再開条件を報告したうえで、主の操作や判断を求めるなら `主の返事待ち`、求めないなら `作業報告` の有効な状態行を置く。親は現行ターンの有効な返事待ちを既存契約で扱い、状態行の無い発言を停止・完了として取り込まない

#### Scenario: Codex 子がゲート合格後にマージを頼む
- **WHEN** 初回、reply 再起動または通常の返事で始まったターンで、別セッションの Codex 子が主へ未マージの PR のマージを頼んでループを終える
- **THEN** 先頭のマージ依頼、PR の完全 URL、既存の定型の停止理由、末尾の `主の返事待ち` が揃う。ゲートの合格や報告の送信で子に完了の印を付けない
- **AND** 親は現世代・送り手に応じて `--watch-stopped` の既存の停止または `owner-away` の経路を使う。記録先が開いている間は完了とせず、close の処理または、`completed` で閉じた後に既存の終了・経過時間・停止受領の条件を満たす `--watch-done` の完了推定に従う

## ADDED Requirements

### Requirement: 子の CLI を明示して同じ操作で扱う
別セッション方式の子は Claude/Codex の CLI を明示でき、未指定と旧記録は Claude としなければならない（MUST）。CLI は launcher と独立して保存し、返事・再起動・終了・見張りで保存値を使わなければならない（MUST）。Codex は cdx と明示 $develop を使い、Claude 専用引数を渡してはならない（MUST NOT）。

Codex は cdx の実選択 account/home・読込元/指紋・実 thread を子の記録へ対応付け、再開も保存 home に固定しなければならない（MUST）。

守備範囲: 入力は launch の CLI 指定と現在の子の記録。CLI の混同と再開時の選び直しを防ぐ。欄の無い旧記録は通す。指定外の CLI は起動前に拒否する。起動 CLI の版の全差異を検出することを完了条件にしない。

#### Scenario: 既定の子は変わらない
- **WHEN** CLI を指定せず launch または旧記録への reply を行う
- **THEN** 既存の cld と Claude の引数・入力・ログ・状態の処理を使う

#### Scenario: 親と違う CLI の子を二つの端末で扱う
- **WHEN** Claude または Codex の親が Codex 子を Orca/tmux で起動する
- **THEN** cdx を使い Claude 専用の settings/model 引数を付けず、初回 $develop と reply が入力として確定した証拠を得てから成功を返す。親の CLI が違っても保存した子の CLI は変わらない

#### Scenario: 一時登録簿から候補版の子を起こす
- **WHEN** CLAUDE_ACCOUNTS_FILE が候補版だけを持つ試験用 home の登録簿を指し、親の通常 home も存在する
- **THEN** cdx の実選択 account/home と候補版の読込元・指紋・子 thread が対応付く。通常 home を使わず、reply/relaunch の後も同じ account/home を保つ
- **THEN** 親の CODEX_HOME を選択結果とみなさず、再開は保存 home だけの一時登録簿を既存指定で渡す。保存 home が不適格なら停止し、別 home へ選び直さない

#### Scenario: 不明な指定を渡す
- **WHEN** 子 CLI に対応していない値を渡す
- **THEN** 子を作成・起動せず理由を返し、Claude へ暗黙に置き換えない

### Requirement: Orca と tmux の Codex 子に既存 hook の起動設定を届ける

Codex 子を起動または再起動する dispatch は、同じ実行元 plugin の runtime helper で既存 guard のパスと依存を検証し、4 変数を Orca/tmux の子の起動コマンドから Codex CLI に届けなければならない（MUST）。承認済み一時 home の試験で明示した CLI の信頼引数を既存引数とともに渡さなければならない（MUST）。信頼省略を通常 home の既定にしてはならない（MUST NOT）。

起動前検査の守備範囲は、起動元 plugin の helper が解決する hook 定義・adapter・guard と依存ファイル、検査時の `PATH` 上の実行系である。依存の欠落・読み取り不能・配布元不明と、親の指定による別 guard の採用を防ぐ。検査時に読めた依存が後から消える配置は通り得る。検査後の変更や実行時失敗を防ぎ切ることを完了条件にしてはならない（MUST NOT）。

#### Scenario: 別のシェルで子を起動または再起動する
- **WHEN** 親の guard 環境を継承しない Orca または tmux のシェルから Codex 子を起動する、または保存 account/home で起動し直す
- **THEN** 4 変数はその起動試行の dispatch と同じ plugin の検証済みパスになり、空白・引用符を含むパスも値を保つ。信頼引数が明示されている承認済みの試験では Codex CLI の引数に届く

#### Scenario: guard の依存を解決できない
- **WHEN** 起動または再起動で guard のパスが欠ける、依存が読めない、または配布元を確認できない
- **THEN** 非ゼロと理由を返す。初回は `launcher create` を呼ばず、Orca の `worktree create` による空の端末も作らない。再起動では既存端末を閉じない。いずれも新たな端末の作成や入力送信を行わない。既存プロセスへ送るだけの通常 reply にこの事前検査を要求しない

#### Scenario: 実機で各 launcher の最初のツールを確認する
- **WHEN** 承認済みの試験用 home を使って Orca と tmux で Codex 子をそれぞれ起動する
- **THEN** 子の最初のツールに対する既存 guard の拒否を現行 thread/turn と対応付け、未検査の出力が無いことを確認する。証拠を取得できない子の試験は未達とする

### Requirement: Orca と tmux の Codex 子に親の手順版の比較元を届ける

Codex 子の初回起動・再起動では、dispatch が親側で解決した比較元の絶対パスを引用し、コマンド内代入で子の `cdx` に渡さなければならない（MUST）。再起動前の保存 home の適格性検査にも同じ値を渡す。ローカルで解決できなければ端末の変更前に理由付きの非ゼロで止める。

親の事前検査は、親の `CLAUDE_HARNESS_DEV_DIR` を入力とし、未設定・空、ローカルで使えない Git checkout、`origin` の設定漏れを検出しなければならない（MUST）。ローカルで読めて `origin` も設定済みの checkout は、ネットワーク障害で `origin/main` を取得できない場合でも事前検査を通し、取得と版の適格性判定を既存の `cdx` に任せる。取得失敗をすべて親で予測することを完了条件にしてはならない（MUST NOT）。

#### Scenario: 親の比較元を継承しない別シェル
- **WHEN** Orca または tmux の子シェルに比較元が未設定か親と異なる値があり、親が Codex 子を初回起動または再起動する
- **THEN** 子の `cdx` が親で解決した比較元を受け取る。パスの空白と引用符を保ち、親の相対指定は親の cwd を基準とする。再起動前の適格性検査と実起動は同じ比較元と保存 account/home を使う

#### Scenario: 親で比較元が解決できない
- **WHEN** 親の指定が未設定、空、存在しない、Git checkout として読み取れない、または checkout に `origin` の設定が無い
- **THEN** 初回の worktree・端末作成、再起動の既存端末の終了・新規作成、いずれの入力送信も行わず、比較元の設定を案内して非ゼロを返す。起動しない通常 reply と Claude 経路にはこの検査を要求しない

#### Scenario: 実機の子が試験用 home を選ぶ
- **WHEN** 有効な候補版と試験用の登録簿を使い、Orca と tmux の各子を起動または reply で再起動する
- **THEN** 一時登録簿、dispatch が選択と到達を照合して保存した account/home・端末・thread、現行 thread の入力を対応付ける。再起動では保存 account/home と返事を受け付けた新しい thread を確認する。端末の選択行の採取は必須にせず、対応を確認できない子の試験は未達とする

### Requirement: Orca と tmux の Codex 子は短い端末入力で起動する

dispatch は Codex 子の初回起動と reply による再起動で、起動コマンドを試行専用の一時スクリプトに書き、Orca と tmux のどちらにもその絶対パスを実行する一行を渡さなければならない（MUST）。端末入力に使う行はクォート後のバイト数と Enter 相当の 1 バイトの合計が 1,024 バイト未満でなければならない（MUST）。スクリプトは実行する利用者だけが読める状態で作成し、試行結果の回収後に削除しなければならない（MUST）。

守備範囲: 長さ検査の入力は、dispatch が初回起動または reply 再起動の前に組み立て、launcher に渡すクォート後の最終行である。Enter 相当の 1 バイトを加えたバイト数が 1,024 以上なら起動前に止める。たとえば、元の起動コマンドが 1,024 バイト以上でも、最終行が Enter 込みで 1,023 バイトなら長さ検査を通す。検査後に起きる端末・CLI の失敗をすべて予測することは完了条件に含めない。

#### Scenario: 代入を含む起動コマンドが端末の行入力上限を超える
- **WHEN** guard と比較元などを含む元のコマンドが 1,024 バイト以上になる条件で、Orca または tmux の Codex 子を初回起動または再起動する
- **THEN** launcher に渡す起動行は Enter 相当の 1 バイトを加えても 1,024 バイト未満となり、子の cwd でスクリプトが実行される。空白・引用符を含む値や起動引数が `cdx` に届き、再起動では保存 account/home が使われる

#### Scenario: 起動ファイルを準備できない
- **WHEN** 一時ディレクトリまたはスクリプトを作成・書き込みできない、またはクォート後の起動行が Enter 込みで 1,024 バイト以上になる
- **THEN** 理由を示して非ゼロを返し、作りかけの一時ファイルを片付ける。初回は worktree と端末の作成前、再起動は既存端末の終了・新規作成前に停止し、入力も送らない

### Requirement: Orca と tmux は警告付きの Codex 画面でも空の入力欄を確認する

新規送信は、前景画面末尾で空欄、モデル名と作業パスの状態行、既知のショートカットを順に確認した場合だけ許す（MUST）。空欄は `›` のみ、または既知の ANSI 薄字の案内とする。ANSI と draft 項目が無い Orca の `source=screen` に限り、現行入力欄の一行が `› Ask Codex to do anything` と完全一致すれば空欄とみなす。観測できる非空欄・非空 draft・確認画面・処理中には文も Enter も送らない（MUST NOT）。

守備範囲は観測できる非空欄への誤送信の防止。パスや題名が折り返し、警告が付く空欄も通す。Orca で案内と同じ文字列を打った場合は区別できない。画面の模倣、観測後の並行入力、将来の形式を塞ぎ切ることは完了条件に含めない。

#### Scenario: 空の入力欄の下でパスが折り返す
- **WHEN** 現行入力欄に `›` のみか既知の ANSI 薄字の案内だけがあり、その下の状態行のパスが折り返し、最下行に `← for agents · ? for shortcuts` がある。非空の Orca `draft`、確認画面、処理中の印はいずれも観測されない。ショートカットに続いて既知の形式の警告件数が表示されることもある
- **THEN** どちらの端末も `ready` と判定し、通常の送信前確認と会話ログによる到達確認へ進める

#### Scenario: Orca の画面に ANSI と draft が無い
- **WHEN** Orca の `source=screen` に ANSI も draft 項目も無く、現行入力欄が案内文だけの一行で、その下に状態表示とショートカット付きの最下行がある
- **THEN** `ready` とする。案内への部分一致、別の非空欄、折り返した入力、履歴にだけある案内はこの扱いを受けない。tmux の非装飾の案内と、ショートカットの無い画面にも適用しない

#### Scenario: 警告付きの最下行があっても入力できない
- **WHEN** 新しい文を送る前にショートカット付きの最下行と状態行を観測し、入力欄または Orca の draft に文がある、`Trust this folder?` などの確認画面が出ている、または Codex が処理中である
- **THEN** それぞれ `skipped input-not-empty`、`skipped dialog`、`skipped busy` と判定し、文も Enter も送らない

#### Scenario: 画面末尾の入力欄を確認できない
- **WHEN** 新しい文を送る前に、空の入力欄の印が会話履歴にだけある、または末尾のショートカットはあるが状態行とその続きの組を確認できず、既知の確認画面・処理中・入力済みを示す印も無い
- **THEN** `skipped unknown-state` とし、文も Enter も送らない

### Requirement: Orca と tmux は会話の題名が付いた Codex の状態表示でも空の入力欄を確認する

新しい文を送る前の Orca と tmux の共通の画面判定は、現在の入力欄と既知の最下行のショートカットの間を状態表示として扱い、最初の非空行でモデル名と作業パスの印を確認しなければならない（MUST）。その続きには作業パスや会話の題名を折り返した行を許し、空白・日本語の有無や採取時の幅で制限してはならない（MUST NOT）。現在の入力欄の位置と空欄を確かめ、既知の最下行、Orca の draft、確認画面、処理中の印については既存の送信前の条件を満たさなければならない（MUST）。

守備範囲は、両端末の画面末尾と Orca の draft を使い、空欄を確認できない端末への誤送信と、折り返した題名による入力待ちの見落としを防ぐこととする。題名付きでも状態表示全体が 1 行、または 2 行に折り返す画面を通し、題名なしでパスが折り返し警告件数が付く画面も通す。画面の意図的な模倣、最終観測後の並行入力、将来の表示形式まで塞ぎ切ることを完了条件に含めない。

#### Scenario: 空の入力欄の下に会話の題名を含む状態表示がある
- **WHEN** 空欄の下に題名付きの状態表示があり、1 行に収まる場合と、空白と日本語を含む続きが 1 行または 2 行に折り返す場合を観測する。既知の最下行には警告件数が続く場合もある
- **THEN** いずれも `ready` とし、送信直前にも同じ規則で判定する。親の reply は現行 thread に新しい入力として到達したことを照合する

#### Scenario: 題名付きでも現在の入力欄に送信できない
- **WHEN** 新しい文を送る前に題名付きの状態表示が見え、入力済みの文、非空の Orca draft、確認画面、処理中の印、既知の最下行の欠落のいずれかがある
- **THEN** `ready` にせず、文も Enter も送らない。既知の最下行が欠け、他の非送信理由を示す印が無い場合は `skipped unknown-state` とする

### Requirement: Codex 子の送信先は選んだ端末の配下の対話プロセスに限る

初回入力・reply・keepalive の前に、選んだ tmux ペインまたは Orca 端末の配下で、子の作業フォルダを使う対話 Codex を一意に確認しなければならない（MUST）。常駐 `codex app-server` とその配下の補助プロセスは除外する（MUST）。一意に確認できなければ送信を失敗とし、文も Enter も送らない（MUST NOT）。到達の判定には同じ端末とプロセスの再確認に加え、既存の home・会話・入力イベントの照合を要する（MUST）。

守備範囲は、端末の識別情報と OS のプロセス観測を使い、常駐サーバーとの取り違えや別端末への誤送信を防ぐこととする。対象端末配下の対話 Codex は、同じ作業フォルダに他のプロセスがいても通す。観測情報の意図的な偽装、最終観測後の端末やプロセスの差し替え、将来の全プロセス構成まで塞ぎ切ることを完了条件に含めない。

#### Scenario: 常駐サーバーが子と同じ作業フォルダにいる
- **WHEN** 選んだ端末の配下に対話の Codex が一つあり、同じ作業フォルダに常駐サーバーとその補助プロセス、別端末の対話 Codex がいる
- **THEN** 選んだ端末の対話の Codex に対して既存の送信前確認を行い、その子の会話の入力を確認してから到達と扱う

#### Scenario: 対話の Codex と送信先端末の対応を確かめられない
- **WHEN** 作業フォルダから見える Codex が一つでも選んだ端末の配下であることを確認できない、またはその端末に複数の対話 Codex 候補がある
- **THEN** 文も Enter も送らず、既存の送信失敗とし、到達を記録しない

### Requirement: Codex 子の home は対話プロセスが開いているファイルから一意に特定する

Orca と tmux の Codex 子への初回入力・reply（完了通知を含む）・keepalive では、選んだ端末配下の対話プロセスが開いている `<home>/sessions/…/rollout-*.jsonl` または `<home>/*_N.sqlite` に該当する各パスから home の候補を得て正規化する（MUST）。一意の候補を起動時に選んだ home または保存済み home と照合し、候補なし・複数・不一致なら送信前に失敗する（MUST）。追加 Enter の直前と到達確認にも同じ home 判定と既存の端末・プロセス・会話の照合を適用する（MUST）。

守備範囲は、対象 PID が判定時に開いているファイルのパスを使い、別 home への誤送信と `state_N.sqlite` を閉じた正しい子の誤拒否を防ぐこと。会話ログ（rollout）のパスだけで同じ home を特定できる場合も通す。観測後のファイルの開閉の追跡と将来の全ファイル形式への対応は完了条件に含めない。

#### Scenario: 長く入力待ちの子が state DB を閉じている
- **WHEN** 選んだ端末の Codex 子が入力待ちで、`state_N.sqlite` を開いておらず、開いている rollout または別のバージョン付き DB が保存済み home だけを指し、保存 thread と既存の送信条件が一致する
- **THEN** 初回の通知をその端末に送り、同じ thread の送信後の入力イベントを確認して到達と扱う

#### Scenario: 初回入力前の子が rollout をまだ開いていない
- **WHEN** 選んだ端末の Codex 子がまだ rollout を開いておらず、開いているバージョン付き DB が選択済み home だけを指し、既存の送信条件を満たす
- **THEN** 初回入力を送り、同じ端末・プロセスの新しい rollout で到達を確認する

#### Scenario: 送信前に開いているファイルから対象の home を確定できない
- **WHEN** 文を送る前の照合で、home の候補が無い、DB 同士または DB と rollout が異なる home を指す、あるいは唯一の候補が選択済みまたは保存済み home と異なる
- **THEN** 文も Enter も送らず既存の送信失敗を返し、到達を記録しない

#### Scenario: 文の送信後の再照合で対象の home を確定できない
- **WHEN** 文を送った後、追加 Enter の直前または到達確認で再照合し、home の候補が無い、複数ある、あるいは唯一の候補が選択済みまたは保存済み home と異なる
- **THEN** 追加 Enter を送らず、到達を記録しない

### Requirement: Codex 子に残った入力は条件を確認して Enter を追加する

Orca と tmux の初回・reply・再起動では文を一度だけ送る。期限内に、同じ端末・対話プロセスの現行入力欄に直前の文全体が残り、確認画面・処理中・送信後のターン開始が無いと直前に確認できる場合だけ Enter を単独で一度追加する（MUST）。到達は現行 thread の入力で照合する（MUST）。keepalive は一回送信とする（MUST）。

守備範囲は、直前の文の残留を回復し、観測できる二重送信と確認画面への誤送信を防ぐこと。警告だけの最下行と折り返した reply も、現行欄で全文を照合できれば通す。履歴の一致、案内と区別できない文、入力受理や時間切れだけでは通さない。画面の模倣、観測後の並行入力、未知の画面を塞ぎ切ることは完了条件に含めない。

#### Scenario: 最初の Enter が入力を確定しない
- **WHEN** 空欄への送信後、tmux または Orca の同じ端末・対話プロセスで、現行入力欄に短い初回文または折り返した reply 全体が残り、送信後のターン開始・確認画面・処理中の印が無い。状態表示に題名が付き、最下行に警告件数だけがある場合も同じ条件で観測する
- **THEN** 確認時間内に Enter だけを一度追加し、文を打ち直さず、現行 thread に入力が一回だけ届いたことを照合する

#### Scenario: 入力済みの画面または端末が変わる
- **WHEN** 入力欄の文が変わった、文が履歴にだけ見える、案内と区別できない、入力欄が不明、異なるプロセスになった、確認画面が出た、または送信後のターン開始や処理中を観測する
- **THEN** Enter を追加せず、既存の到達照合で成功を確認できた場合だけ成功を返す

#### Scenario: Orca の送信受理しか観測できない
- **WHEN** Orca が入力を受理したと返したが、ターン開始も現行入力欄での残留も確認できない
- **THEN** 文も Enter も送り直さず、既存の到達照合で成功を確認できた場合だけ成功を返す

### Requirement: 候補版の完走試験では Codex 子の開始入力に候補証跡を渡す

Orca と tmux の Codex 子の完走試験では、親が明示した `verified.json` の絶対パス、そこから得た `preview_worktree`・`candidate_head`・`worker_run`、子 issue の完全 URL を初回・reply 再起動の `$develop` 入力に載せる（MUST）。同じ入力で、環境確認・候補照合・開始時の版検査・委譲より前に、実読込 plugin root の単発試験と共通の開始手順を読むよう指示する（MUST）。入力には短い参照を使い、共通本文と固定コマンドは共通手順に置く（MUST）。証跡を明示した場合、読めないか必須値を得られなければ端末操作前に理由付きで止める（MUST）。

守備範囲は、完走試験の候補指定の欠落と、候補元・子の cwd・比較元・記録先の取り違えの防止。別 repo の子にも同じ候補を渡す。候補を指定しない通常起動と、起動を伴わない reply は従来どおり通す。全ファイルの真正性、検査後の変更、試験外の起動経路まで塞ぎ切ることは完了条件に含めない。

#### Scenario: 別の作業フォルダで子を起動または再起動する
- **WHEN** 候補と別の作業フォルダで動く Codex 子を、親が証跡を明示して起動または reply で再起動する。候補と比較用 checkout が異なり、証跡のパスに空白があることもある
- **THEN** 子の現行 thread の開始入力に候補の四項目、子 issue の完全 URL、共通手順を読む短い指示が届く。値を選択時の比較元や子の cwd で補わない。再起動では保存した account/home を使い、親 reply の本文を保つ
- **AND** 起動行のバイト上限と、現行入力欄での全文残留を条件に Enter を一度だけ追加する契約を適用する

#### Scenario: 明示した証跡を読めない
- **WHEN** 起動または reply 再起動の前に、完走試験に明示した証跡を読めない、または必要な値が欠ける
- **THEN** 通常起動へ切り替えず、既存端末の終了・新規作成と入力送信を行う前に、理由付きの非ゼロを返す

### Requirement: Codex 子の入力と終端を同じ状態契約で記録する
Codex の子も観測した実セッションの入力と終端から、既存の世代・session・sender と三つの終了状態を同じ排他更新で保存しなければならない（MUST）。Claude hook の適用を仮定してはならない（MUST NOT）。対象の worktree/thread/turn を確認できないイベントや旧セッションで状態を書き換えてはならない（MUST NOT）。

守備範囲: 入力元は保存した子と provider の実イベント/ログ。別セッションの誤更新、通知の owner 誤分類、未終端の完了扱いを防ぐ。同じセッションの通知で前の sender を引き継ぐ既存処理は通す。ログの意図的改変やすべての将来形式を検出することを完了条件にしない。

#### Scenario: Codex の子が返事待ちまたは完了で終わる
- **WHEN** Codex 子の現行 turn が主の返事待ちまたは完了で終わる
- **THEN** 現行世代の終了状態が保存され、wait が stopped または done として扱える。別の role の worker の終了では子の状態を変えない

#### Scenario: 通知と主の通常入力の違いを保つ
- **WHEN** parent/startup 起点の通知後の返事待ちと、主が子タブで打った入力起点の返事待ちをそれぞれ観測する
- **THEN** 前者は stopped、後者は既存の owner-away の扱いとなり、通知を主本人の承認にしない。五つの接頭辞の達成分は既存テストの証拠で足り、origin.kind の追加読取を必須にしない

### Requirement: 子の会話を provider ごとに同じ読取契約へ対応させる
見張り・主の返事の判定・子ログ・声かけは、保存した CLI/account/session の実会話を読み、同じ停止・入力・作業中・終端の意味に対応させなければならない（MUST）。声かけは前景入力待ち・空欄・確認画面なしを観測できる場合だけ行い、予約文の往復を主の入力や承認にしてはならない（MUST NOT）。

守備範囲: 入力は記録した一本の本体ログと現行の端末観測。別 thread・引用・通知の承認化、未到達の成功扱いを防ぐ。既定の Claude の私有形式はそのまま通す。送信直前の観測後の並行入力とログ改変まで排除することを完了条件にしない。

#### Scenario: Codex の主の返事を拾う
- **WHEN** 主が Codex の子タブに実入力し、現行 turn のログへ届く
- **THEN** 親の wait と返事照合がその入力を拾い、停止 UUID/入力 ID と時刻を対応させる。親経由の返事は既存の真正性検証を別に通す

#### Scenario: 不明な画面または会話
- **WHEN** Codex の画面・ログが読めない、複数の本体候補、または入力済み/確認画面である
- **THEN** 既存の failed/skipped 理由で送信を保留し、入力消去・盲目的な Enter・Claude 形式への推測をしない

# 親の開始と通常進行（develop）

親の開始・復元時に読む。subagent は `references/epic-subagent.md` を読んで進む。別リポジトリの子は先に `references/epic-multirepo.md` を読む。親にも SKILL.md の 4 つの規則を当て、子の PR の差分・コードの調査は子の W かサブエージェントに任せる（`parent-merge-inputs.sh` の出力を貼る手順は対象外）。

**開始時（両方式共通）**: 既存の完了条件の節はそのまま使い、確認を増やさない。無ければ本文のユーザーストーリー・依頼の範囲で決め、子の起動前に本文へ記す。本文だけで決められない場合だけ主に聞き、答えを記すまで起動しない。

**子を起動する前（両方式共通）**: 回し始めは `references/epic.md`「開いた issue の振り分け」を、`launch` のたび（手順 3・4 の渡し直しを含む）とサブエージェント方式で W を起こすたびは同「回し方: 同じ箇所を触る子の順番」を先に通す。

**足された子の記録との照合**（両方式共通）: 再開時・各 `launch`・W の起動前に、未起動の開いた子（`gh api --paginate repos/<owner>/<repo>/issues/<E>/sub_issues`）と、`author_association` が `OWNER`・`MEMBER`・`COLLABORATOR` の親 issue コメントを照合する。

`起動待ち（主の判断待ち）: #<N>` があり、`起動の承認: #<N>` も `親の判断: 子 #<N> を起動した` も無ければ、主に聞き、`launch`・W の起動を保留する。会話での承認は `起動の承認` を記録してから使う。
記録が無い子も、本文の子の一覧に無い（一覧が無ければ最初の `回し方:` より後に作成）か `合流: 新しい子 #<N>` があれば、ゲート役が作った子も含め `起動待ち` を記録して主に聞く。起動済み・開始時の子は止めない。

**経路の決め方**: `gh api repos/<owner>/<repo>/issues/<N>/dependencies/blocked_by` で blocked されていない子を選び、`scripts/epic-dispatch.sh route <子>...` に渡す。Orca 管理下で `orca` が PATH にあれば `orca`、Orca 管理外で `TMUX` が空でなく `tmux` が PATH にあれば `tmux`、残りは `subagent`（**サブエージェント方式**）。別セッション方式は `scripts/epic-launch-<名前>.sh`。`EPIC_DISPATCH_LAUNCHER=orca` か `tmux` で固定（使えなければ `subagent`、それ以外の指定は使い方を出して exit 1）。子が 0 件なら `subagent`、エピックの子セッションなら件数を問わず `nested`。

最初の `/develop <エピック番号>` で経路を固定し、親 issue に `回し方: Orca（並列可能な子 k 件）`・`回し方: tmux（並列可能な子 k 件）`・`回し方: サブエージェント（並列可能な子 k 件）` を 1 行コメント。別セッションでの再開は `回し方:` で始まる最新コメントを引き継ぎ、記録が無い場合だけ `route` する。Orca・tmux は `launch`・`adopt` に `EPIC_DISPATCH_LAUNCHER=<そのコメントの部品名（小文字の orca か tmux）>` を付ける。`launch`・`adopt` が部品を使えず exit 1 なら stderr を添えて主に報告し、混在を避けるため振り替えずに止まる。`reply`・`notify-closed`・`reap`・`wait --resolve` は記録の `launcher` を使うので部品名は渡さない。

unmanned（`--unmanned`）と channel は `route` を呼ばずサブエージェント方式。unmanned は 1 サイクル 1 仕事で背景待機に戻らない。channel は `回し方: サブエージェント（channel モード）` を記録する。最新の `回し方:` が Orca か tmux のエピックを channel で再開したら、`launch` も W の起動もせずチャンネルで報告して止まる。別 CLI セッションには `DEV_WORKFLOW_UNATTENDED` が届かず返事待ちを拾えないので、channel では起こさずチャンネルで聞く。

**エピックである子を外す**: blocked されていない子で `gh api repos/{owner}/{repo}/issues/<N> --jq .sub_issues_summary.total` が 1 以上なら `route`・`launch`・サブエージェント方式から外す（`null`・空は 0）。0 件でも `route` は呼ぶ（unmanned と channel、経路を引き継ぐ再開は呼ばない）。`nested` 以外と確定したら、外した子ごとに `後で別に起動するエピック: #N` と親 issue に 1 行コメントする。経路を引き継いだ再開も `launch` の前に同じ確認を行う。

**承認待ちの子を外す**: `needs-approval` の付いた未起動の子は、初回・渡し直し・再開・依存待ちの復元・`epic-stop.md` 手順 8 のどれでも `launch`・W の対象外。未起動とは、`launch` の記録が無いか `worktree` が空で、`develop 開始` か `実行モード:` の行を持つコメントも無いこと（再開時は `adopt` 後に確認）。親が主の承認を受けてラベルを外し依存が解ければ渡せる。本文で「起動条件を満たす子」は、依存が解けた開いた子から、エピック・承認待ちの子・追加時の承認をまだ得ていない未起動の子を除いたものを指す（起動済みの子は承認の記録が無くても除かない。`launch` の `skipped` で見張りに戻すため）。

**別セッション方式**: 起動部品は Orca か tmux。手順 1〜8 は共通。独立 CLI が `/develop #<N>` を 1 ループ回し、親は子の W / R1 / G を起こさない。[op:role-resume](../../../references/develop-operations.md#op-role-resume) は使えないので、指示はすべて `--note` で渡し、異なる注意が要る子は `launch` を分ける。`launch` は `--note` の文を子 issue にも `親エピックからの注意書き: #<エピック番号>` で始まるコメントを残す。子側の検査は `references/epic.md`。

**子の状態の正本**（別セッション方式）: 完了・レビュー待ち・主の返事待ちと受領は `epic-dispatch.sh` の記録（`${EPIC_STATE_ROOT:-~/.claude/epic-state}/<owner>.<repo>-<エピック番号>/` に子ごと 1 ファイル）で決まる。`launch`・`adopt` が作り、`mark`・`wait`・`dismiss` が更新、`reap`・`clear` が消す。`wait` は会話ログ由来の止まりも `stop_uuid` と `stop_at` つきで記す。Orca の列とコメントは記録後の写し（tmux に写しは無い）。手で変えても `wait`・`reap`・`pending-owner` に効かない。

**部品ごとの欄**: 両部品は同じ手順 1〜8・完了条件・状態記録を使う。

| 点 | Orca の部品（`epic-launch-orca.sh`） | tmux の部品（`epic-launch-tmux.sh`） |
|---|---|---|
| 子の起こし方 | Orca の子ワークツリーを作り、端末に起動コマンドと最初の指示を送る | `<リポジトリ>/.claude/worktrees/issue-<N>` にワークツリーを作り、新しい tmux ウィンドウに起動コマンドを打ち、入力待ちの画面になってから最初の指示を打つ。送信は子の会話ログに指示が現れたことで確かめる |
| 使える条件 | `orca` が PATH にあり Orca 管理下 | 親が tmux の中にいる（`TMUX` が空でない）。リポジトリの登録は要らず、別のリポジトリの子も clone があれば起こせる |
| `kept <N> <理由>` を確かめたあとで消す操作 | Orca の worktree を消す（`--force` なし。コマンドは手順 3 に書いた） | `bash <epic-dispatch.sh と同じディレクトリ>/epic-launch-tmux.sh remove <path>`（`git worktree remove`。`--force` なし）。手順 3 |
| 止まった子への `reply`・完了を促す返事 | Orca の部品が端末へ送る | `send-keys -l` で子のペインへ打つ。シェルだけのペインには送らず、起動し直す |
| 設定の誤りの報告 | `not in an Orca-managed worktree` は「親ワークツリーで開き直す」と報告する | 該当しない（`wait` は記録だけを読む）。失敗は手順 6。開き直しを案内しない |

## 主への報告

**報告後の見張り**: 別セッション方式の親は、子の途中結果や主への依頼を出す直前に [Codex の op:epic-watch](../../../references/develop-providers/codex.md#op-epic-watch) または [Claude の op:epic-watch](../../../references/develop-providers/claude.md#op-epic-watch) の復帰条件を確認する。全員が主待ちでも依頼は途中報告で届け、報告後は [op:epic-watch](../../../references/develop-operations.md#op-epic-watch) へ戻る。最終発言を書き直すときも、ターンを終える条件に従う。

両方式の報告は `~/.claude/output-styles/readable.md` 節 3 に従い、結論のあとに同ファイル冒頭の前提を書く（「主への報告」の規定）。確認が要らず操作・判断が不要なら 1 行目は `主がすること: なし`。判断・確認・操作を求めるなら 1 行目は依頼形の題名、2 行目の `アクション:` に画面や入力欄と操作を書く。別セッション方式の最初の報告には `epic-denylist.sh notice --epic <E>` の出力を載せる。子の完了報告の先頭 `主がこのセッションで次にすること:` は子のタブ向け。

**状態表**: 主に聞くことがあるか、子の状態が前回から変わった報告にだけ付ける。表・URL・片付いたものを報告の区切りより下に置く。区切りより上の依頼は最優先の 1 件。依頼が無ければ `アクション:` は書かない。`references/reply-after-idle.md` の親の表に従う旧親の再開案内（記録失敗時の停止報告を含む）だけは状態表と `child-log` 確認を省き、手順 7 の復元後に新親が行う。通常の報告や短時間の通知・返事の処理後はこの例外に含めない。

- 表の上に、確かめた時刻（JST）を書く
- 行は、まだ閉じていない全部の子 issue と、親自身（エピックの番号）を 1 行ずつ
- 列は `issue 番号・内容・ステータス・確認内容・推奨・答え方` の 6 つ。確認内容は主に聞いていることの中身、答え方はどの画面で何を打つか。答えが要らない行は `なし`
- 表の下に、答えが要る子の issue の URL を 1 行 1 本で置く。子の停止の記録の URL は、1 行目で聞く 1 件にだけ書き、聞いていない子の分は並べない（誤送信時に URL だけで子の照合が通らないようにする）
- その下に「前回の報告から片付いたもの」を書く（子のタブで答え済みの件を含む）
- channel モードでは、答え方の列もチャンネルで返す内容にし、チャンネル以外の画面やタブは書かない

**親の判断で通した PR・止まり**: 前回の報告からエピックに残した `親の判断: 子 #N 通した` と `親の判断: 子 #<N> を起動した` の行を、1 件 1 行で、通した中身（何を進めたか）と子 issue か PR の URL を添えて報告の節に並べる。運用の形・構造の分け方・将来の拡張に効く設計の分かれ目を親か子が決めた件は、決めた内容と他の案も書く。`論点なしの確認: 通す` の記録はこの節に載せない。0 件なら節ごと書かない。

表の前に別セッション方式は [op:child-log-read](../../../references/develop-operations.md#op-child-log-read) で `scripts/epic-dispatch.sh child-log <子>...` で会話ログ末尾を読む（`launch` に渡した子。別リポジトリは `<owner>/<repo>#N`）。停止記録に映らない子のタブでの返事も反映し、issue の記録と食い違えば会話ログを優先する。頭が `親エピック #` の返事やツール結果は主の発言に数えない。冒頭で状態が取れなければ親がログを読む。`unreadable <子>`（状態記録が無い・読めない・一意でない、ログが読めない）は推測せず `確かめられなかった`。サブエージェント方式は `child-log` を使わず親の会話から書く。

未起動で `launch` に渡していない後回し・依存待ちの子は `child-log` に渡さず `未起動（<理由>）`。追加の承認待ちとラベルによる承認待ちは `未起動（主の判断待ち）`。重なりは `未起動（#N と <ファイル> が重なる）` とし、相手が主の返事待ちのときだけ括弧の中の末尾に `。#N は主の返事待ち`、依存待ちのときだけ `。#N は依存待ち` を足す。

子の PR のマージ通知・主の「マージした」・状況の質問では先に `scripts/epic-status.sh <エピック番号>` を実行し、出力を状態表の材料にする（`child-log` も読み、食い違えば会話ログを優先。`不明` と別リポジトリの子は従来どおり確かめる）。計上は手順 4。

報告・状態表の文の良し悪しや穴の封鎖は完了条件にしない。

## 起床の入口

手順 3〜8 と主の返事の処理より先に `references/reply-after-idle.md`「親への適用」を読む。時間分類・時刻の測り方・優先順の正本はその節だけとする。停止済み子の声かけを扱う前に `references/epic-keepalive-watch.md` を読む。

**依存待ちの照合（通常進行・手順 4・7 に優先）**: `stopped` / `pending` は主の返事待ちより先に、子 issue の最新の `子の停止: 依存待ち` コメント・今回の発言・現在の `dependencies/blocked_by` を照合する。マーカーだけで登録・解消を認定しない。依存待ちは動いている子から外す。`pending-owner` でも同様に復元し、主への問い・`told` を作らない。worktree・停止記録・途中経過を保持し、`mark done` / `reap` をせず、`--watch-stopped` / `--watch-done` の対象から外す。

前提が進むようにする。誰かが進めていれば（開いた PR・担当・動いている子のセッション。Draft PR だけを待つときも）`wait` の位置引数（別リポジトリは `owner/repo#N`）で見張り、誰も進めていなければエピックの子に入れて起動する（別リポジトリでも。`references/epic.md` の途中で足した子）。見張る前提の `closed` は依存再評価だけに使い、子のマージ報告・notify-closed / reap に回さない。依存待ちが残る間は、動く子・片付け待ちが 0 件でも `clear` せず見張り続ける（下の 3・4・7・待ちの終了条件・完了時の片付けより優先）。

手順 4 の closed 後と 7 の復元時に依存と保存した再開条件を読み直す。全て解けた未起動の子は起動条件を満たせば `launch`。既存 worktree の子はその後、空き枠まで `scripts/epic-dispatch.sh reply --relaunch --as parent <epic> <child> '<依存先の完了と保存した再開手順>'` で起こす。空きは `scripts/epic-dispatch.sh in-use` の `free`（親ワークツリーを共有する全エピック分。`launch` がないターンも取得可）から `launched` と取得後に起こした子（主の返事待ち・マージ待ちを除く）を引く。`reply` は枠を見ず、直後は `launch` の集計にも入らないため、残りは依存待ちに置き 3・4 で枠が空いたら再試行する。

`relaunched <N>` と送信結果（`/develop #<子>`・続行指示）を確認して動いている子に戻す。主が既に再開した子は既存端末へ `sent <N>`、送信失敗は `skipped <N> busy`。どちらも動いている子に残し、busy は次の止まりで送り直す。`skipped` 単独で再起動成功としない。`not_planned` は手順 4 の見送り。依存が読めなければ未解消。`failed` は手順 6 で報告し終了記録・原因・次の操作を残す。

**clear の扱い**（手順 3・4・7 と完了時に共通）: 動いている子も片付け待ちの子も 0 件なら、依存待ちの照合と「待ちをやめてよい条件」の終了前確認を行い、待ちに戻らない場合だけ、`scripts/epic-dispatch.sh clear <エピック番号>` を 1 回実行して、待ちを終える。完了条件を確認して報告する（後回し・承認待ちだけが残るときの報告は手順 2）。`cleared`・`none` は何もせず、exit 1 は stderr を添えて報告する（宛先は主）。エピックが閉じるのは待たない。

## 通常進行の手順

**出力語の分類**: 意味は `scripts/epic-dispatch.sh --help`。

- `reply`: `sent`・`relaunched`・`skipped <N> busy` は 2 へ（busy は次の止まりで送り直す）。`failed` は停止報告。
- `wait`: 複数行はすべて処理する。`stopped` は手順 8、`owner-away` は `references/epic-stop.md` の owner-away の節、`expired` は手順 9、`error` は手順 6。`unrecorded` は 2、`closed`・`done`・`timeout` は該当手順、`split-merged` は手順 10 へ。
- `reap`: exit 1 は停止報告。`kept` は手順 3 の判断に従う。
- `dismiss`・`told`: `dismissed`・`told`・`skipped <N> not-stopped`・`skipped <N> uuid-mismatch` は手順 8、`failed <N>` は手順 6。
- `pending-owner`・`child-log`・`mark`・`clear`: 行に従って進む（`unreadable` は `確かめられなかった`）。stdout が空の exit 1 は停止報告。

マージ済み・残作業なしなら、印・推定の `done` を手順 3 で片付け、「終えて」だけの `reply` は省く。waiting と stopped（未受領）は `reap` が `not-done` で残す。親の `mark done` 代行・記録の直接編集は禁止。

1. `scripts/epic-dispatch.sh launch [--note <text>] [--base <branch>] <エピック番号> <子>...` を [op:child-session](../../../references/develop-operations.md#op-child-session) で呼ぶ。起点は `origin/main`。既定が main 以外なら `--base <既定ブランチ>`。環境変数 `EPIC_DISPATCH_BASE` でも指定でき、`--base` が優先。両者は 1 回の `launch` の全子に掛かるので、別リポジトリ・混在の起点は先に `references/epic-multirepo.md` を読む。

   子ごと 1 行。`deferred <N>` は枠不足の**後回しの子**（**同時に動く子の上限**）。`deferred <N> overlap <相手>=<パス>…` は記録のある開いた相手（停止中を含む）とのファイル重複、`deferred <N> files-unreadable <相手>…` は予定ファイルが読めない場合（`=(unreadable)` は相手側）。枠は使わず、相手が閉じたら渡し直せる。再開も起動条件を満たす子を渡し、起動済みは `skipped` で分かる。

   候補の `## 触るファイル` が無いか読めなければ補ってから `launch`。相手の欄も無いか読めず、差分に加え予定を比べるなら補う。stderr の `could not diff the worktree of` は欄では解けないのでパスつきで主に報告する。`the worktree of <相手> is gone` なら追記・報告はせず、その行の `reap <owner>/<repo>#<番号>` で記録を消す（手順 3）。相手が候補を間接的に待つなら、相手から候補へ直接依存を張って渡し直す。直接待つ相手との重なりは後回しにならない。`overlap between running children` は知らせなので子を止めない。`note not posted to #<N>` は stderr の本文を子 issue に投稿する。

2. `launched` と `skipped` の子を動いている子とする。開いた主の返事待ち・マージ待ちも位置引数に残す。後回しの子は動いている子にも片付け待ちにも入れず、位置引数にも `--watch-done` にも渡さない。両集合が空で後回しが残る場合は `launch` の stderr の `max parallel ...` と理由つきの `deferred` を添えて報告する（主へ。未知の worktree が枠を塞ぐ）。依存の前提を見張り中なら報告後も続ける。両集合が空で承認待ちとその後続だけが残る場合、主にその番号を報告する（`deferred` は出ない）。見張り終了は下の条件に従う。

   片付け待ちは `launch` に渡して `deferred` 以外を返したことのある子（閉じた子も）から、`子 #N のワークツリーを残した` の記録がある子、このセッションの `reaped <N>`（`branch-kept` を含む）・`gone <N>` と手順 3 で確かめて消した子を除く。除外後の `launched <N>` は戻す。

   動く子か片付け待ちがあれば `scripts/epic-dispatch.sh wait --watch-done <片付け待ちの子> ... --resolve <エピック番号> --watch-stopped <動いている子>...` を [op:epic-watch](../../../references/develop-operations.md#op-epic-watch) で実行する。`--watch-done <N>` は子ごと。復帰条件は「報告後の見張り」（[Codex の op:epic-watch](../../../references/develop-providers/codex.md#op-epic-watch)）。新しい返事で中止した待ちと通知は同じ操作で回収し全行処理する。位置引数なしで片付け待ちだけなら、3・7 から戻ったときも [op:cache-keepalive](../../../references/develop-operations.md#op-cache-keepalive) の片付け待ち用上限を渡す。

   完了の印なしで `completed` になってからと、最後の活動（サブエージェントのログも含む）からの両方が `EPIC_DISPATCH_DONE_IDLE_SEC`（秒・既定 1800）以上なら、`wait` は LLM を使わず `done <N>` を推定する。対象外は `status` が `waiting`・未受領の `stopped`・ログなし。受領済みの `stopped-seen` は対象。主にマージを頼んで終えた子に `mark done` の機会が無い場合も片付けられる。

   `--resolve <エピック番号>` は各停止を [op:child-state-sync](../../../references/develop-operations.md#op-child-state-sync) で現世代と照合して判断する（`scripts/stop-judge.sh` がモデルを 1 回呼ぶ。基準は `references/parent-pass-criteria.md`）。通せば返事と `親の判断: 子 #N 通した` を残し親を起こさない。通せなければ子 issue に `親の判断:` を残し `stopped` を返す。`unrecorded <N>...` はこのオプションだけで出る。主に上げず、stderr の再投稿コマンドで親 issue に `親の判断: 子 #N 通した` を記録し、読めなければ `親の判断: 子 #N 通した — 理由は記録できなかった 発言 <止まりの uuid か 不明>` を投稿する（今回の停止記録 URL があれば末尾に足す。uuid は手順 8 の `child-log --last`）。その後 2 に戻る。

   待ちに入る通知は通常 `主がすること: なし`。同じターンの問い（手順 4〜6・8）があれば 1 行目に題名、2 行目に `アクション:` を再掲し、問いを上書きしない。このセッションで最初に待ちに入る通知で一度だけ（新セッションでの再開も同じ。渡し直しの `launch` や手順 5 の掛け直しでは繰り返さない）、権限確認画面や読めないログで親が気づけない子がいるので子のタブも見るよう伝える。

3. `done <N>...` は推定でも子の印でも `scripts/epic-dispatch.sh reap <N>...` を 1 回呼ぶ。同じ子の `closed` は手順 4 を先に処理する。安全確認は `reap` が行い、子の印を承認とし、wt-clean や個別確認は使わない。出力は子ごと 1 行。`reaped <N>`・`gone <N>` は片付け待ちから外し、`reaped <N> branch-kept` は `子 #N のローカルブランチを残した` を記録する。`kept <N> not-done` は待ちを続ける。

   それ以外の `kept <N> <理由>` で消せるのは、(a) 残した理由が解消し、`git -C <path> status --porcelain` が空、かつ `<path>/LLM` が無い（`LLM/` は status に出ないので別に見る）、(b) HEAD が起点（`EPIC_DISPATCH_BASE`／`--base`、既定 main）のリモート先端に含まれるか、マージ済み PR の HEAD に入っている（`headRefOid` または tree が一致。squash は tree）の両方を親が確かめたときだけ。主に消すか聞かない。`LLM/` は残す。

   `ambiguous` は対象不明なので確かめず残す。`state-unreadable` は記録が読めないので確かめず残し、`子 #N のワークツリーを残した（state-unreadable） — <reap の stderr に出た記録のパス>` を記録する。`close-failed` は 1 回閉じ直しても端末が閉じず子が動いている可能性があるので確かめず残し、`子 #N のワークツリーを残した（close-failed） — <reap の stderr の owner action の行>` を記録する（主に画面と操作を渡す）。

   条件を満たせば `orca worktree rm --worktree path:<path>` か `epic-launch-tmux.sh remove <path>`（`--force` なし）で消し（worktree プラグインの hook に止められたら、しるしが終わった会話のログだけのときに限り、示された番号を付けて 1 回打ち直す）、`子 #N のワークツリーを確かめて消した（<理由>）` を記録して片付け待ちから外す。特定不能・条件不足・`rm` の失敗なら `子 #N のワークツリーを残した（<理由>） — <満たさなかったこと／rm 失敗／特定できない>` を記録して残す。

   後回しが残れば、2 に戻る前に起動条件を満たす子を最初と同じ `--note` で `launch` に渡し直す（後回しの子に注意書きは無い。起動済みは `skipped`、枠不足は `deferred`）。見張り対象があれば 2、空なら **clear の扱い** に従う。

4. `closed <N>...` では下の子エピック除外を行い、`gh api repos/{owner}/{repo}/issues/<N> --jq .state_reason` を子ごとに読む。前提の見張りで得た closed は「依存待ちの照合」へ。`completed` の issue の `closed` で 1 回だけ `子 #N マージ → 残り k 件` を記録する（本文の最初の参照が `Refs` の区切りの PR は完了・進捗に数えず、この行も書かない）。

   依存が解けた子の `launch` が失敗しても完了を促し損ねないよう、先に completed ごとに `scripts/epic-dispatch.sh notify-closed <エピック番号> <N>` を 1 回呼ぶ（`references/reply-after-idle.md` の表で起動し直すなら `--relaunch`）。完了の印が無い子に、止まった印を問わず「記録先は閉じた。完了報告を書き、mark done で終える」を送り、`親の判断: 子 #N 通した` を記録する。完了の印があれば送らない。

   `notified <N>`・`skipped <N> <理由>` は対応不要。`skipped <N> busy` は報告せず `--watch-done` の推定に任せる。届かなかった子も片付け待ちで止まった後の `done <N>` 推定を待ち、主に状態変更を頼まない。`unrecorded <N>` は stderr の再投稿コマンドで記録し主に上げない。`failed <N> <段>` は stderr の送り直し・作り直しの情報を添えて報告する。

   completed ごとに `gh pr list -R <子のリポジトリ> --state merged --search "<N> in:body"` から、最初の参照が子への `Closes` か `Fixes` の PR を選ぶ。子を閉じた PR が無い子（PR を伴わない調査・主が手で閉じた子）では `write` を呼ばず、区切りの PR（`Refs`）の URL も渡さない。あれば `scripts/develop-record.py write --repo <子のリポジトリ> --record <N> --pr <URL>` を 1 回呼び、子のタブでマージを確認しなかった子の実績を残す。`skipped` は既存、exit 1 はエピックに 1 行残して続ける。`PR トークン上限:` があれば `references/parent-pass-criteria.md` の「PR トークン上限の判断基準」に従い、実物の行を G の仕分け欄と `pr-split-check.sh` 出力に照合する（子の要約・見込みは使わない）。

   `completed` 以外（`not_planned` など）は `子 #N 見送り（<state_reason>）→ 残り k 件` を残し、`notify-closed` は呼ばない。依存 API は閉じた理由を問わず blocked を外すので、この子を前提とした後続を起動せず、主に報告する。

   同じ出力の見送りの後続を全件除く。completed 後は依存を読み直し、起動条件を満たす子を件数によらず `launch`。見送りだけでも後回しが残れば見送った子の後続を除いて手順 3 と同じに渡す。後回しには同じ `--note` を付け、枠超過は `deferred`。動く子が残れば 2 へ。開いた子が無ければ手順 2 の片付け待ちを 1 回 `reap` し、手順 3 どおり扱う。残る片付け待ちが `kept <N> not-done` だけなら位置引数なしで `--watch-done` と片付け待ち用上限を渡す。0 件なら **clear の扱い** に従う。完了条件の確認と報告は片付け待ちで遅らせない。この待ちの `timeout` は「待ちをやめてよい条件」の確認後に残った番号を報告して終了（停止があれば待ちに戻る）。

5. `timeout <N>...` は `references/reply-after-idle.md`「親への適用」で期限の根拠を確認する。純粋な timeout（位置引数あり。手順 2・4 の片付け待ちだけは除く）なら子 issue・エピックを読まず報告せず、直前と同じ引数の `wait` を [op:epic-watch](../../../references/develop-operations.md#op-epic-watch) で 1 回掛け直す。`--timeout` を足すと会話キャッシュの期限による再計算が効かないので足さない（「親の待ちの費用（#1324）」）。発言する場合も `主がすること: なし` の 1 行だけ。未回答の問いがあればこの行も問いの再掲も書かない（問いを済んだと誤読させないため）。

   interactive の `/develop` の子が子のタブで聞き、`子の停止: 主の返事待ち` を残さなかった止まりは `wait --watch-stopped` が会話ログから拾う。`DEV_WORKFLOW_GIT_GUARD_NO_ASK=1` の子は git ガードの確認画面で止まらず、承認依頼の `主の返事待ち` は保存された現世代の状態だけで `stopped` になる。発言の全文は、拒否後の承認依頼でターンを終えるとログが読める場合に拾える。状態の記録が無いターン・印の無い権限確認画面・読めないログは検知できない（手順 2 の最初の通知で一度伝える）。

   動いている子が残る限り、timeout の回数では終了しない（**待ちをやめてよい条件**）。位置引数の子が全員伝え済み（手順 8 で `told`、その後に再開も新たな停止も無い）なら、上限で timeout を返さず `EPIC_DISPATCH_OWNER_WAIT_SEC`（秒、既定 43200＝12 時間）まで待ち、`expired <N>...`（手順 9）を返す。子がタブで再開すれば通常どおり上限で `timeout` を返す。

6. `wait` の `error gh ...`・`error workspaces` と `launch` の `failed <N>` は報告して止まる。途中の worktree で二重起動しないよう、サブエージェント方式や別の部品へ自動で振り替えない。未送信なら stderr の確認コマンドで未着を確かめ、報告にも載せた送り直しコマンドを使う。端末未作成なら stderr の確認コマンドで既存端末が無いことを確かめ、作り直しコマンドの返すハンドルへ stderr の送信コマンドで送る。`epic-launch-tmux.sh start` は送信も行うので再送しない。どちらも子が動いてから再開する。

   `launch` の exit 1 で子を作らず `failed` の行も無い場合と、`adopt` の stdout が空の exit 1 は stderr を添えて報告する。`--watch-done` か `--watch-stopped` つきの `wait`・`reap`・`pending-owner` の stdout が空の exit 1（`jq is not on PATH`・`not in a git worktree`）と、stderr の `usage:` は設定の誤りとして stderr を添えて報告して止まる。Orca の `not in an Orca-managed worktree` は「親ワークツリーで開き直す」（tmux では出ない）、`cannot read the epic repository from origin` は「親ワークツリーの origin を GitHub の URL にする」と報告する。別リポジトリの `failed` は `references/epic-multirepo.md`「epic-loop.md 手順６の読み替え」。

7. `回し方: Orca` か `回し方: tmux` で再開するなら `launch`・`adopt` に `EPIC_DISPATCH_LAUNCHER=<部品名>` を付ける。長時間後は先に develop の入口と手順書を読み、復元中の送信・通知を保留して真正性を確認した主の返事を優先する。

   `launch` に渡した子（「子の状態の正本」の記録とエピックのコメントの和。閉じた子も）で `scripts/epic-dispatch.sh adopt <エピック番号> <子>...` を 1 回呼び、未記録の子を部品の印から取り込む。`adopted`・`skipped`・`none` は対応不要。`failed <N> ambiguous`（exit 1 を含む）と `failed <N> state-unreadable` は子を残して進み、主に聞かず親 issue に `子 #N の記録を取り込めなかった（ambiguous）`・`子 #N の記録を取り込めなかった（state-unreadable）` を記録する。理由の無い `failed <N>` や stdout が空の exit 1 は手順 6。stderr を添えて主に報告して止まる（記録・部品・一覧・origin の失敗）。

   `launch` より先に同じ子で `reap` を 1 回呼ぶ（`子 #N のワークツリーを残した` の子も含め、待ちの終了後の印を拾う）。手順 3 どおり `reaped`・`gone` は集合から外す。その後、以前渡した開いた子で `scripts/epic-dispatch.sh pending-owner <子>...` を呼ぶ。記録の `stop` が `stopped-seen` のままの子は `pending <N>`、`stop_uuid` があれば `pending <N> <uuid>`。ログが進んだ子は返らない。`references/epic-stop.md` の手順 8 と「pending-owner の復元」を読んで照合・解決・報告・told を行う。

   後回しの子は保存せず、起動条件を満たす開いた子を `launch` した出力の `deferred` で復元する。長時間後は adopt・reap・pending-owner と uuid（空なら停止記録 URL）で復元→ログ確認→区切りより下の状態表の順（「主への報告」）。

   未処理の主の返事は保存した元セッション ID・発言 uuid で元発言を、手順 8 の停止 uuid（空なら最新の停止記録 URL）で対象を照合する。主本人の原文と一致した返事→通知→純粋な timeout の順で扱う。引き継ぎコメントの写しだけで許容とせず、旧親への打ち直しは求めない。同じ uuid（空なら同じ停止記録 URL）への送信済みの判断は再送しない。記録済みの完了も二重処理しない。closed / done / stopped / unrecorded は現在の状態と照らす。

   `launch` と返事・通知を処理し、手順 2 の対象も片付け待ちも空なら **clear の扱い**。復元報告後は [op:epic-watch](../../../references/develop-operations.md#op-epic-watch) に戻り、対象が残れば手順 2。再起動だけで監視を終えない。片付け待ちだけの timeout は条件 (d) と終了直前の確認を維持し、新たな 6 時間待ちに入らない。

依存待ちは先に照合する。残る `stopped`・`pending` は `references/epic-stop.md` の手順 8 を読む（その前に下の **範囲の広がり** を見る）。

9. `expired <N>...` で起こされたら（主に伝え済みの止まりだけが残ったまま、`EPIC_DISPATCH_OWNER_WAIT_SEC` 秒（既定 12 時間）主の返事が無かった）、子を調べ直さず、返事を送らず、`wait` を掛けない。`reply-after-idle.md`「親への適用」の項目で再開の記録（起床理由は `expired <N>...`）をエピックに追記し、主に 1 通だけ「見張りを止めた。子 #N の問いに子のタブで答えたら、`/develop <エピック番号>` で親を再開する」と伝えてターンを終える（下の **待ちをやめてよい条件** の (f)）。記録に失敗したら再開できるとは伝えず、エラーと未保存の内容を主に示して止まる。

10. `split-merged <N>...` で起こされたら（子が `mark split-wait` で残した区切りの PR が、マージされた）、子ごとに `scripts/epic-dispatch.sh reply --as parent <エピック番号> <N> '<区切りの PR の URL> がマージされた。handover.md の区切りの PR のマージの分岐から続ける'` を [op:child-session](../../../references/develop-operations.md#op-child-session) で 1 回送る（PR の URL は `wait` の stderr の `split-merged <N> <PR の URL>` の行から取る）。主に頼まず、主は子のタブで何も打たない。`sent`・`relaunched` なら手順 2 の `wait` に戻り、`failed` は手順 6 で扱う。

**範囲の広がり**（手順 8・10。別セッション方式のみ）: 停止処理前に、`stopped` なら本文に `Closes`・`Fixes`・`Refs` の `#<子の番号>` がある開いた PR、`split-merged` なら stderr の `split-merged <N> <PR の URL>` の PR を調べる。子 issue の受け入れ条件・親が書いた `## 触るファイル` に対し、`gh pr view <PR> --json files --jq '.files[].path'` と、最新の仕分け（先頭の `## ` を外した 1 行目が `仕分け` で始まる PR コメント）の「この PR で直す」を見る。
範囲外なら `scripts/epic-dispatch.sh reply --as parent <エピック番号> <N> '範囲外: <何が>（<根拠の URL>）。別 issue に切り出し、この PR は受け入れ条件の範囲に戻す。止まった件は切り出したあとに止まり直すか確かめる'` を送り、`範囲外の指示: 子 #<N> <何が>` をエピックに残す。手順 8 はこの返事で残りの処理をせず 2 へ。手順 10 は返事の末尾に足して 1 回で送る。

**範囲外の判定の守備範囲**: 範囲外のファイルや修正指摘を拾う。差分は読まないので同じファイル内の範囲外変更は対象外。PR が無い、純粋な timeout・closed、書式の違う仕分けも対象外。受け入れ条件に必要と読めるファイルなど、範囲外と判断できない件は指示せず、穴の封鎖は完了条件にしない。

`closed` のときは、親 issue に `後で別に起動するエピック: #N` の行がある子を動いている子から外す（起動前にも除外する。別起動の子エピックを待ち続けないため）。

**待ちをやめてよい条件**: 親が `wait` せずターンを終えるのは次の場合に限る。timeout の反復（手順 5）、変化なし、長い待ち、主への報告（手順 8 後は 2）、主の返事待ち、親の予算や時間では終えない。

- (a) 動いている子と片付け待ちが 0 件で `clear` 済み（手順 3・4・7 と完了条件。終了前確認は clear より先）。
- (b) 両方 0 件で後回し・承認待ちとその後続だけ（手順 2。承認待ちの番号も報告）。
- (c) 手順 6・7 の `error`・`failed` や `adopt` 失敗を報告して止まる。
- (d) 片付け待ちだけの `wait`（位置引数なし、手順 2・4）が `timeout`。
- (e) 主が終了を指示、または実行・復帰・同一ターンでの回収が不能か、期限の根拠が読めず停止（理由を記録。Codex の回収不能時は [Codex の op:epic-watch](../../../references/develop-providers/codex.md#op-epic-watch) の中断手順）。
- (f) `expired <N>...` で手順 9 を完了（伝え済みの止まりだけなので終了前確認は不要）。

(a)〜(d) の終了前確認は、以前 `launch` に渡した開いた子が対象（未起動の承認待ちは除き、起動済みの主待ちは含む）。対象が 0 件なら呼ばず「確かめる子が無かった」と報告する（(a)(d) はふつう該当。引数なしは使い方を出して exit 1）。対象があれば次を順に確認する。

1) `scripts/epic-dispatch.sh wait --interval 0 --timeout 0 --watch-stopped <開いた子>...`。1 回だけ、`--resolve`・`--watch-done` を付けず `done` は出ない。未受領の止まりを受領済みにして `stopped <N>...`、閉じた子を `closed <N>...` と返す（exit 0）。該当なしは `timeout <開いた子>...`（exit 2）。読み取り・排他・書き込みに失敗しても同じ timeout と exit 2 で、理由が stderr に出る。
2) `scripts/epic-dispatch.sh pending-owner <開いた子>...`。受領後も再開していない子を `pending <N>`（exit 0）で返す。記録なしの停止の手がかりとして、開いた子の `needs-approval` ラベルも見る。

停止なしと判断できるのは (1) が `timeout <子>...`（exit 2）、(2) が exit 0 で手順 7 の照合後に `pending <N>` が残らず、両方の stderr が空で `needs-approval` も無い場合だけ。停止なしと判断したら確認結果と残った子の番号を終了報告に書く。どちらかが exit 1 または stderr が空でなければ、確認できなかった番号（stderr のパスから特定。無理なら対象全部）と stderr を終了報告に書く。

`stopped`・`closed`・照合後の `pending <N>`・`needs-approval` を見つけたら、(a)(b)(d) は手順 4・8 で処理（pending は手順 7 と同じ）し、主に上げても 2 に戻る。(c) は戻らず、見つけた `stopped`・`pending`・`needs-approval` を報告する。(1) で受領済みにした止まりは次の再開時に手順 7 が拾う。

**同時に動く子の上限**: `EPIC_DISPATCH_MAX_PARALLEL` は 1 以上の整数（空・0・数字以外なら `launch` は使い方を出して exit 1）。未設定時は物理メモリ GiB ÷ 4 の切り捨て（最小 1、読めなければ 2）。Linux の `MemTotal` は少なめで、4 の倍数ちょうどの機は 1 段下がる（16 GiB で 3）。実値は `scripts/epic-dispatch.sh max-parallel`。同時に重いビルドを走らせるなら下げる。

今の親 worktree の `launch` が作った子のうち `done`・closed・主の返事待ちで止まった子を除いて数える（state 不明は数える）。主の返事待ちで全体を止めないため、動かない子に枠を使わない。上限で `deferred`。別セッションの子は親が止められず、戻ると一時超過する。W の再開は親が空き枠を見て行う。

子の起動時には [op:child-session](../../../references/develop-operations.md#op-child-session) の CLI 別の権限設定を使う。確認画面は手順 5。本体は子の PR を `gh pr merge` や merge API で直接マージしない。マージは子セッション内の人の承認か自動マージ（`.github/workflows/auto-merge.yml`）。`human-merge` 付きの自動マージは、親が `epic-merge-wait.md`「マージ待ちの子」で判断の印を付けたときだけ。

時間がたった子への返事の前（親が長く待ったあとも）に、`references/reply-after-idle.md` でそのまま送るか起動し直すか決め、`references/epic-stop.md` の手順 8 に従う。

## 完了時の片付けと報告

集約時は `references/epic-granularity.md` の精算・進捗計上を確認し、未精算なら閉じない。

別セッション方式で動く子が無くなったときの報告前に、エピックの状態ディレクトリが `clear` で消えていることを確かめる。残存時は **clear の扱い**。

動いている子が無くなったときの報告（エピックのコメントと主への完了報告）には、親 issue の `後で別に起動するエピック:` の番号をすべて載せる。子エピックが閉じるまで全子 PR のマージは未達。親エピックは閉じない。

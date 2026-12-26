#!/usr/bin/env bash
# エピックの子の経路判定・起動・待ち受けを LLM なしで行う。develop の本体（エピックの解決
# セッション）が skills/develop/references/epic-loop.md の手順どおりに呼ぶ。出力語の意味は --help が出す。
#
#   epic-dispatch.sh route <child>...
#   epic-dispatch.sh launch [--note <text>] [--base <branch>] [--cli <claude|codex>] <epic> <child>...
#   epic-dispatch.sh retry-start <epic> <child> <original-prompt>
#   epic-dispatch.sh reply [--relaunch [--cli <claude|codex>]] --as <parent|owner> <epic> <child> <text>
#   epic-dispatch.sh notify-closed [--relaunch] <epic> <child>
#   epic-dispatch.sh wait [--codex <home> <cwd> <thread>] [--interval <sec>] [--timeout <sec>] [--watch-done <child>]... [--watch-stopped] [--resolve <epic>] [<child>...]
#   epic-dispatch.sh mark <done|waiting|stopped|resumed> <issue>
#     （stopped / resumed は更新前の版の子のために受け続けるだけで、子の義務ではない）
#   epic-dispatch.sh mark split-wait <issue> <PR の URL>
#     （区切りの PR のマージを主に頼んで止まる子が呼ぶ。記録に split_wait = {url, turn: 今の turn_input の
#     {generation, session_id}} を書く。turn_input が無ければ `skipped <N> no-turn`。URL は
#     https://github.com/<owner>/<repo>/pull/<N> の形だけ受ける。#2011）
#   epic-dispatch.sh reap <child>...
#   epic-dispatch.sh pending-owner <child>...
#   epic-dispatch.sh dismiss <child>...
#   epic-dispatch.sh told <child> <uuid>
#   epic-dispatch.sh child-log [--last] <child>...
#   epic-dispatch.sh adopt <epic> <child>...
#   epic-dispatch.sh clear <epic>
#   epic-dispatch.sh max-parallel
#   epic-dispatch.sh in-use
#
# Orca のコマンドはこのスクリプトから直接呼ばず、同じディレクトリの起動部品 epic-launch-orca.sh の
#   サブコマンドを別のプロセスとして呼ぶ（develop の手順書には orca のコマンドを書かない）。下の各コマンドの説明に
#   書いた orca の呼び出しは、起動部品が同じ順と回数で行う。
# 子の状態の正本は状態の記録（${EPIC_STATE_ROOT:-~/.claude/epic-state}/<o>.<r>-<E>/<o>.<r>-<N>.json。
#   読み書き・排他・照合の関数は同じディレクトリの epic-state.sh）。Orca の画面の印（ボードの列・コメント欄）は、
#   記録を書いたあとに写すだけで、判定には使わない（写しの失敗は stderr に出して成功扱い）。
#   <child> は番号だけか <owner>/<repo>#<N>（エピックと同じリポジトリなら番号と同じ扱い。出力は受けた形のまま）。
#   エピックの <owner>/<repo> を origin から読むのは launch・adopt・clear だけ（GitHub の 3 つの形。読めなければ
#   stderr に `cannot read the epic repository from origin: <URL か no origin>` で exit 1）。親の見張りと子の側は
#   記録の epic・repo を使う。親の側は今のワークツリー（git rev-parse --show-toplevel）を parent_worktree に
#   持つ記録だけを見る（番号だけは number と epic のリポジトリ、<owner>/<repo>#<N> は child で当てる）。
#   子の側は今のワークツリーを worktree に持つ記録を自分の記録とする。
# route: 子の番号の検査のあと、子の件数によらず最初に「エピックの子のセッションか」を見る。
#   EPIC_DISPATCH_PARENT_EPIC が空でなければ（並列起動された子のセッション）orca を呼ばずに `nested`。
#   空でも、今のワークツリーを worktree に持つ記録があれば（子のワークツリーで起動し直したセッション）`nested`。
#   `nested` のときは stderr に `parent epic: <#E か o/r#E>`（環境変数の値か、記録の epic）。
#   jq が無い・記録が読めないときは子ではないとして進む。Orca の parentWorktreeId は見ない。
#   子でなければ、子が 1 件以上・`orca worktree current --json` が exit 0（今いるのが Orca 管理の
#   ワークツリー）なら stdout に `orca`、それ以外（子 0 件を含む）は `subagent`。どれも exit 0。current は 1 回だけ呼ぶ
# launch: `orca worktree current --json` → `git rev-parse --show-toplevel` → `git fetch origin <base>`
#   → `orca worktree set --worktree path:<親> --issue <epic>` → `orca worktree list --json` →
#   子ごとに `orca worktree create`（同じ repoId・同じ linkedIssue・archive されていない
#   ワークツリーがあれば作らない。--agent も --prompt も渡さない。作る前に記録（status running・worktree 空）を
#   書き、作成に失敗したら消す。作れたら worktree・branch を書き足し、送信まで済めば session に端末のハンドルを書く。
#   作ったあとで端末・起動待ち・送信に失敗したら記録を残して launch_failed に terminal / ready / send、
#   create が path を返さなければ create を書く。記録があって worktree が空でなければ skipped、空なら上書きして作る。
#   自分の記録が読めなければ `failed <N> state-unreadable`、エピックと別のリポジトリの子は作らず
#   `failed <child> other-repo`（どちらも枠を使わない）。create は空のシェルの端末を 1 つ作るので、
#   `orca terminal list` でそれがちょうど 1 つならそこへ下の <起動コマンド> を `terminal send --enter` で打ち込み、
#   端末が Claude Code になるまで list で待つ。0 個のときだけ下の terminal create で作る。2 個以上・list 失敗は failed）→ --note があれば
#   `gh issue comment <N> --body <親エピックからの注意書き: #<epic>・空行・注意書き>`（失敗しても起動は
#   続け、stderr に `note not posted to #<N>` と手で投稿するコマンドを出す）→ `orca terminal create
#   --worktree path:<子> --command "EPIC_DISPATCH_PARENT_EPIC=<epic>
#   <cmd> --settings '{"idleCompaction":false}' --model <model>"`
#   （<cmd> の既定は bin/cld の絶対パス、EPIC_DISPATCH_CLAUDE_CMD で変える。親の環境に CLD_DEFAULT_ARGS があれば
#   EPIC_DISPATCH_PARENT_EPIC=<epic> の直後に CLD_DEFAULT_ARGS='<値>' の代入として渡す。起動の前に epic-denylist.sh で
#   エピックの禁止の一覧（無ければ default で作る）からその子のコピーを書き、EPIC_DISPATCH_PARENT_EPIC=<epic> の直後に
#   EPIC_DENYLIST_FILE='<コピーの絶対パス>' の代入として渡す（書けなければ付けずに stderr に出す。reply の起動し直しも同じ）。
#   EPIC_DENYLIST_FILE の後ろ・CLD_DEFAULT_ARGS より前に DEV_WORKFLOW_GIT_GUARD_NO_ASK=1 を付け、破壊的 git 操作を
#   確認画面でなく deny にする（Claude の子だけ。reply の起動し直しも同じ）。<model> の既定は opus、
#   EPIC_DISPATCH_MODEL で変える。どちらも空なら使い方を出して exit 1。--settings は子のアイドル時の
#   コンパクトをそのプロセスだけ切る（通常の自動コンパクトは止めない。Claude Code v2.1.290 以降。
#   根拠は skills/develop/references/reply-after-idle.md）。
#   作れなければ、既存の端末が無いことの確認・作り直し・送信のコマンドを stderr に出す）→ `orca terminal wait --for tui-idle` →
#   `orca terminal send --text <指示> --enter --wait-submit <秒>`。stdout は子ごとに `launched <N>`
#   （send の stages に turn_started がある）/ `skipped <N>` / `failed <N>` / `deferred <N>`（上限で後回し）/
#   `deferred <N> overlap <相手>=<パス>,...` / `deferred <N> files-unreadable <相手>...` の 1 行。failed で
#   ハンドルが取れていれば送り直しのコマンドを stderr に出す。orca 自身の出力は stderr。
#   <base> の既定は main（EPIC_DISPATCH_BASE、--base が優先）。起動完了待ちの上限（ミリ秒）と
#   送信の観測時間（秒）の既定は 60000 / 30（EPIC_DISPATCH_READY_TIMEOUT_MS / EPIC_DISPATCH_SUBMIT_WAIT）
#   exit 0 = failed なし / 1 = failed あり、または orca・jq が無い・current / origin / fetch / set / list の
#   失敗（このときは子を 1 件も作らず、記録も書かない）。呼ぶ順は current → rev-parse → 子の判定 →
#   remote get-url origin → fetch → set → list
#   上限（max-parallel と同じ値）: list のあと、全エピックのディレクトリを横断して parent_worktree が今のワークツリーの
#   記録のうち、status が done でなく、stop が stopped / stopped-seen でなく、
#   `gh api <記録の repo の issues/<N>> --jq .state` が closed でないものを「枠を使っている子」と数える（gh の失敗・
#   open / closed 以外は数え、stderr にその子を出す。ほかの読めない記録も 1 枠に数える。記録の無い Orca の子は
#   数えない）。stderr に `max parallel <上限> (<出どころ>); in use <数>: #<N>...`（並びは置き場のディレクトリの順）。
#   死んだ子（#2167）: running で止まった印の無い記録の子が、worktree を cwd に持つプロセスも tmux のペインも閾値内の会話ログの
#   活動も無く、全部の確認ができたときは、`stop: stopped` と `dead` を書いて枠から外す。重なりの相手には open の PR か
#   commit 済みの差分があるときだけ残し、触るファイルの欄ではなく commit 済みの差分と open の PR の変更ファイルで比べる。
#   確かめられないときは書き換えず数える。in-use は書き換えず `#<N>(dead)` と出す
#   空き枠 = max(0, 上限 − 使用中)。子ごとに skipped の判定のあと、空き枠が 0 なら create も注意書きも
#   行わずに `deferred <N>`（exit code に影響しない）。create に進んだ子は結果によらず空き枠を 1 減らす。
#   触るファイルの重なり: 空き枠の判定の前に、子 issue の本文（`gh api <issue> --jq .body`）の「触るファイル」「触る範囲」の
#   欄のパスを、重なりの相手（全エピックを横断して parent_worktree が今のワークツリーで、done でなく、worktree が空でなく、
#   issue が closed でない同じリポジトリの記録の子。止まった子を含む。この回にワークツリーを作れた子と、記録の worktree を埋めた子も加える）の欄と
#   `git -C <worktree> diff --name-only origin/<base>...HEAD` に突き合わせ、重なれば理由の付いた deferred にして枠も記録も
#   使わない。欄の無い候補は files-unreadable、差分を読めない相手と、この回に作った欄の無い子は `<相手>=(unreadable)`
#   （stderr の `could not diff the worktree of <子>: <worktree> (...)` / `could not read the touched files of <子>`）。
#   欄の無い記録の相手は差分だけで比べる（stderr の `could not read the touched files of <子>; comparing its committed changes only`）。
#   記録の worktree のディレクトリが無い子は比べず（枠には数える）、stderr に `the worktree of <子> is gone: <worktree>; ...
#   (remove the record with: epic-dispatch.sh reap <記録の child>)` を出す（記録は消さない）。相手の open の
#   dependencies/blocked_by に候補が直接あれば、その相手とは比べない。相手どうしの差分が他方の欄か差分と重なれば
#   stderr に `overlap between running children: <相手> and <相手>: <パス>,...`（止めない）
#   上限の値が誤っていれば引数の検査のあと orca も git も呼ばずに使い方を出して exit 1
#   EPIC_DISPATCH_PARENT_EPIC が空でなければ、引数の検査のあと orca も git も呼ばずに
#   stderr に理由を出して exit 1（子ワークツリーを作らない）。空でも、rev-parse の直後に route と
#   同じ記録の判定をし、子なら origin も fetch も set も create も呼ばずに exit 1
#   （どちらの理由も `child epics are not expanded here` を含む）
# wait: 子ごとに `gh api repos/{owner}/{repo}/issues/<N> --jq .state` を見るポーリングを繰り返し、
#   stdout に 1 行を出して終わる（--watch-done・--watch-stopped を付けたときは、下のとおり該当する行だけ複数行になる。
#   止まりの検知は子の状態の記録で決める。会話ログは、判断に渡す JSON を作る・新しいセッションで再開した子の見分け・完了の推定にだけ読む）。
#   `closed <N>...`（閉じていた子）exit 0 / `timeout <N>...`（閉じていない子）exit 2 /
#   `error gh <N>...`（失敗したポーリングが 3 回続いた。3 回目で失敗した子）exit 1
#   失敗したポーリング = 1 件以上の子が失敗（gh が非 0、または出力が open / closed 以外）し、
#   閉じた子が 1 件も無いポーリング。失敗の無いポーリングで数え直す。
#   --watch-stopped のときは、間隔の待ちを EPIC_DISPATCH_FAST_INTERVAL 秒（既定 15。0 なら刻まない。間隔以上でも刻まない）
#   に刻み、刻みの間に子の記録だけを読む短い確認をする（gh・会話ログ・--resolve の判断・orca・keepalive は呼ばず、
#   何も書かない）。待ちの初めに無かった子が、新しい止まり・owner-away の条件・--watch-done の子の done の印に当たったら、
#   残りの待ちを打ち切って通常の確認（上の全部）を 1 回する。出力と記録の書き換えは通常の確認だけが行う（#2010）。
#   間隔・上限は秒。間隔の既定は 300（EPIC_DISPATCH_INTERVAL、フラグが優先）。上限は --timeout、なければ
#   空でない EPIC_DISPATCH_TIMEOUT。どちらも無いときだけ、待つ前に親のワークツリーの会話キャッシュの有効期限
#   （cache_ttl_of）で決める: 5m なら 21600、1h か判定できなければ 3000。このときだけ待つ前に stderr へ
#   `wait limit <秒> (parent cache <5m|1h|unknown>)` を 1 行出す（上限を明示したときは出さない）。
#   ポーリングのあとで「経過 >= 上限」か「経過 + 間隔 > 上限」なら眠らずに timeout
#   （--timeout 0 は間隔によらず 1 回だけ確かめる）。timeout のとき、最後のポーリングに失敗があれば溜めた stderr を出す
#   子 issue の state は、記録の repo がエピックと同じ子と記録の無い子は repos/{owner}/{repo}、違う子は repos/<repo> で読む。
#   --watch-done <N> を 1 つ以上付けたときだけ、ポーリングごとに渡された子の記録を 1 回ずつ読み、
#   status が done なら「印が付いた」とする。閉じた子・印が付いた子がいれば `closed <N>...` と `done <N>...` を
#   この順に（1 行か 2 行）出して exit 0。読めない記録はそのポーリングを失敗したポーリングに数え、
#   3 回続いて gh の失敗が無ければ `error workspaces`。位置引数 0 件も可（timeout は `timeout` だけ）。
#   --watch-done の子で status が done でないものは、ポーリングごとに完了を推定する（LLM なし）。条件は、
#   status が running・stop が stopped（親がまだ受けていない止まり）でない（stopped-seen は対象）・記録の worktree のトランスクリプト（下の
#   wait --resolve と同じ置き場の *.jsonl）が 1 本以上あり、全ファイルを通して timestamp を持つ行（種類を問わない）の
#   最大値が EPIC_DISPATCH_DONE_IDLE_SEC（秒・既定 1800）以上前・子 issue（位置引数の子と同じ呼び先）が closed で
#   state_reason が completed・その closed_at から EPIC_DISPATCH_DONE_IDLE_SEC 以上たった、の 6 つすべて。
#   サブエージェントのトランスクリプト（<置き場>/<セッション>/subagents/*.jsonl）の行も最後の活動に数える。
#   gh（state・state_reason・closed_at を 1 回で読む）はほかの 4 つを満たした子にだけ 1 回呼び、その失敗は推定せず
#   失敗したポーリングにも数えない。満たせば排他の中で running と stopped でないことを確かめ直して status を
#   done にし、done_inferred_at（UTC の時刻）と done_inferred_last_activity（最後の活動の timestamp）を足して
#   Orca の印へ写し、stderr に `inferred done <N>: ...` を出して、子が付けた done と同じ `done <N>...` の行に入れる。
#   排他が取れない・書けないときは失敗したポーリングに数える。
#   --watch-stopped（値なし）を付け、位置引数の子が 1 件以上あるときは、閉じていない位置引数の子のうち
#   記録の stop が stopped のものを排他つきで stopped-seen に書き換え（そのあと Orca の印へ写す）、書けたら
#   「止まった子」とする（書けなければ失敗したポーリングに数える）。出力は `closed <N>...`・
#   `done <N>...`・`stopped <N>...`・`owner-away <N>...` を該当するものだけこの順に（1〜4 行）出し、末尾に `split-merged <N>...` を（該当すれば）足して exit 0。
#   split-merged: 記録の split_wait の組が今の turn_input の組と同じで、その PR（gh api repos/<o>/<r>/pulls/<P>。
#   URL の repo が記録の repo と同じときだけ読む）が merged・base の repo が記録の repo・head.ref が記録の branch の
#   子は、記録を受領済みの止まり（stop を stopped-seen、stop_turn を今の組）にし、split_merged に組を残して
#   split_wait を消し、stderr に `split-merged <N> <PR の URL>` を出し、stopped・owner-away には出さず
#   `split-merged <N>...` にだけ出す（#2011）。PR が open・
#   マージされずに閉じた・組が古い（gh を呼ばない）ときは何もしない。gh の失敗は失敗したポーリングに数える。
#   主が子のタブに打ち込んだ入力から始まった主の返事待ち（turn_input.sender が owner・有効な turn_state の値が主の返事待ち）は
#   止まりに数えない。turn_state.recorded_at から EPIC_DISPATCH_OWNER_AWAY_SEC（非負整数・既定 1800 秒）以上たち、
#   主の新しい入力が無ければ、排他つきで記録の owner_away_told に今回のターンを書いてから `owner-away <N>...` を
#   unrecorded の次の行に出して exit 0（同じターンでは二度出さない）。子には何も送らず、端末を閉じず、起動し直さず、
#   stop・stop_uuid も変えず、--resolve・声かけ・長い待ちにも渡さない（#1745。references/epic-stop.md）。
#   ただし子の最新の本体の会話ログが turn_state.session_id と違うセッションで、その last_input_at が
#   turn_state.recorded_at より新しい（新しいセッションで再開した）子は知らせず、owner_away_told も書かない（#1815）。
#   --watch-done も --watch-stopped（子 1 件以上）も無ければ記録を読まない。
#   --resolve <epic>（--watch-stopped と位置引数の子が 1 件以上あるときだけ働く）を付けると、止まった子ごとに
#   判断のコマンド（EPIC_DISPATCH_JUDGE。既定は同じディレクトリの stop-judge.sh）を `<epic> <child> <止まりの
#   JSON のパス>` で 1 回呼ぶ（会話ログを読めなかった止まりは JSON が無いので `<epic> <child>`）。
#   `判断: 通す` で返事が空でなければ reply --as parent と同じ処理で送り、sent / relaunched ならエピックに
#   `親の判断: 子 #<N> 通した — <理由> 発言 <uuid か 不明>`（記録の URL があれば末尾に足す）を投稿して
#   出力から外す（投稿に失敗したら `unrecorded` に入れ、stderr に投稿し直しのコマンド）。
#   `判断: 問いではない` は記録の stop を resumed に戻し、stderr に `問いではない <N> <理由>` を出して出力から外す
#   （子にも issue にも何も送らない）。`判断: 親が動く`（通してよいが推奨が親の操作を含む）は子に送らず、
#   子 issue に `親の判断: 親の操作が要る`・止まりの発言・停止の記録・理由・`送るはずだった返事: <返事か なし>` を
#   投稿して `stopped` に残す（親が epic-stop.md 手順 8 で操作をしてから返事を送る）。`判断: 主に上げる` は子 issue に `親の判断: 主に上げる`、判断の失敗・
#   形の崩れは `親の判断: 判断できなかった`、通すで送信の失敗は `親の判断: 通すが送れなかった` を、2 行目
#   `止まりの発言: <uuid か 不明>`、3 行目 `停止の記録: <URL か なし か 不明>` 付きで投稿して
#   `stopped` に残す（投稿に失敗したら stderr に投稿し直しのコマンド）。出力は closed / done / stopped /
#   unrecorded / owner-away の順の 1〜5 行（末尾に split-merged の行が足されることがある）。--resolve が無ければ判断を呼ばず、unrecorded も出さない。
#   --resolve の値が無い・数字でない、または返事の送り方の環境変数が誤っていれば使い方を出して exit 1
#   長い待ち: --watch-stopped で間隔と上限が 0 より大きいとき、失敗の無いポーリングで位置引数の子の全員が
#   主に伝え済みの止まり（記録の stop が stopped-seen・status が done でない・stop_uuid が空でなく、文字列の
#   told_uuid と同じ。told サブコマンドが書く）なら、普通の上限で timeout を出さず、入ってから
#   EPIC_DISPATCH_OWNER_WAIT_SEC（秒・既定 43200）で `expired <N>...` を出して exit 0（「経過 >= 上限」か
#   「経過 + 間隔 > 上限」で眠らずに出す）。値が非負の整数でなければ（空も）gh を呼ぶ前に使い方を出して exit 1。
#   成功したポーリングで外れたら（伝え済みでない子が混ざる・再開・新しい止まり）入った時刻を捨てて普通の判定に戻る。
#   入ったあとの失敗したポーリングでは入った時刻を保ち、上限の判定をせずに次へ進む（連続 3 回の error は同じ）。
#   声かけ（keepalive）は長い待ちのあいだも続け、声かけの期限も同じ EPIC_DISPATCH_OWNER_WAIT_SEC。
#   --resolve があれば、入ったポーリングでエピックと各子の updated_at と材料の版（本文と、OWNER・MEMBER・
#   COLLABORATOR で 1 行目が `親の判断: ` でないコメントの [id, updated_at] のハッシュ）を控え、以後は updated_at が
#   変わったときだけ版を読み、版が変わった子（エピックなら全員）を上の --resolve と同じ判断に 1 回かける。
#   判断の結果は出力に足さない（通して投稿できなかった子だけ `unrecorded <N>...` で exit 0）。読めなければ判断を
#   次のポーリングに回し、失敗したポーリングには数えない
#   jq が無い・今のワークツリーを読めない（rev-parse の失敗）なら stdout に何も出さず exit 1
# reply: 今のワークツリーを parent_worktree に持つ <child> の記録が 1 件で（その worktree が子のワークツリー）、
#   端末があり（明示・自動判定の起動し直しなし）、子のセッションの端末（agentIdentity が claude の端末、無ければタイトルに
#   Claude Code を含む端末がちょうど 1 つ。どちらでも決まらず端末がちょうど 1 つなら、その画面を 1 回読み、下端に
#   Claude Code の入力枠があればその端末）が決まれば、頭（--as parent は `親エピック #<epic> の判断（主の承認ではない）: `、
#   owner は `主の返事（親エピック #<epic> 経由）: `）を付けた文を送り、ターンの開始まで確かめて `sent <child>`。
#   端末が 0 か明示・自動判定で起動し直すなら（起動し直しは先に端末を全部閉じて）launch と同じ起動コマンドで端末を作り、
#   `/develop #<child> （エピック #<epic> の子。返事を受けて起動し直し） <頭付きの文>` を送って `relaunched <child>`
#   （別のリポジトリの子は `/develop <子の owner>/<repo>#<N> （エピック #<epic> の子。エピックのリポジトリ <owner>/<repo>。
#   返事を受けて起動し直し） <頭付きの文>`）。
#   端末はあるが子のセッションの端末を決められない（シェルの端末だけ・1 端末の画面を読めない・下端に入力枠が無いも含む）
#   ときは `failed <child> ambiguous-terminal`。記録が 0 件は `failed <child> no-worktree`、2 件以上は
#   `failed <child> ambiguous-worktree`、読めない記録は `failed <child> state-unreadable`。送信 / 作成 / 閉じるの失敗は `failed <child> <段>` で exit 1
#   （送り直しか作り直しのコマンドを stderr に出す）。引数の誤りは orca を呼ばずに使い方を出して exit 1。
#   子が止まっていない（主が子のタブで答えて再開済み・owner-away を含む）ときも捨てず、起動し直さずに今の端末へ送る
#   （notify-closed と同じ。送る段が失敗したら `skipped <child> busy` で exit 0。答え済みの返事は子が無視する）
#   --cli <claude|codex>（--relaunch と一緒にだけ。#2117）は止まっている子をその CLI で起動し直し、成功したときだけ記録の
#   child_cli を変えて前の CLI 専用の欄を外す（Codex へは launch --cli codex と同じくアカウントを選び直す）。止まっていない
#   子には今の端末へも送らず `skipped <child> not-stopped` で exit 0。記録と同じ CLI なら --cli なしと同じ
#   死亡印の子（#2167）が生きている、または生死を決めきれないときは、--relaunch でも端末を閉じず今の端末へ送る
#   （別の CLI への --cli は `skipped <child> not-stopped`）。生きていて送れたら `dead` と止まった印を外す（決めきれないときは残す）
# notify-closed: 子 issue の state が closed でなければ `skipped <child> not-closed`、state_reason が completed で
#   なければ `skipped <child> not-completed`（gh の失敗は `failed <child> issue`）。今のワークツリーを parent_worktree に
#   持つ <child> の記録が 0 件なら `skipped <child> no-worktree`、2 件以上は `failed <child> ambiguous-worktree`、
#   読めない記録は `failed <child> state-unreadable`。記録の status が done なら
#   `skipped <child> already-done`。止まった印の有無によらず（stop が空・stopped・stopped-seen・resumed、
#   status が running・waiting のどれでも）、完了の印の無い子に送る。reply --as parent と同じ処理で「記録先の issue #<child> は completed で
#   閉じた。完了報告を書き、mark done で終える（停止の記録: <URL>）」を送り（URL は OWNER / MEMBER / COLLABORATOR の
#   最新の `子の停止: 主の返事待ち` のコメント、無ければ子 issue の URL）、送れたらエピックに
#   `親の判断: 子 #<child> 通した — 記録先が completed で閉じたので、完了報告と mark done を促した <URL>`（記録に stop_uuid があれば URL の前に `発言 <uuid> ` を足す）を投稿して
#   `notified <child>`（投稿に失敗したら `unrecorded <child>` と stderr に投稿し直しのコマンド）。--relaunch は送る直前の
#   止まりの確かめで止まっていると決まった子にだけ効き、止まっていない子は端末を閉じず今の端末に送る。skipped / notified /
#   unrecorded は exit 0、送信の失敗は `failed <child> <段>` で exit 1。ただし止まっていない子への送信の段（send）の
#   失敗は、ターンの途中で入力が待ち行列に入ったものとして `skipped <child> busy`（exit 0）にする。skipped のときはどこにも投稿しない
# mark: stopped / resumed は更新前の版の子のために受け続けるだけで、子の義務ではない（止まりは wait が会話ログで検知する）。
#   今のワークツリーを worktree に持つ自分の記録の number（<owner>/<repo>#<N> なら repo も）が <issue> の
#   ときだけ、排他つきで done / waiting は status を done / waiting に、stopped は stop を stopped に、resumed は
#   stop が stopped / stopped-seen のときだけ resumed に書き換え（それ以外は `skipped <issue> not-stopped`）、
#   split-wait は split_wait に PR の URL と今の turn_input の組を書き（turn_input が無ければ `skipped <issue> no-turn`。
#   Orca の印へは写さない）、書けたら Orca の印（--workspace-status completed / in-review、--comment epic-stopped / epic-resumed）へ写す。
#   stdout は `marked <issue> <kind>`（exit 0）/ `failed <issue>`（書けない・自分の記録が 2 件以上。exit 1）/
#   `skipped <issue> not-linked`（記録が別の子）/ `skipped <issue> no-workspace`（記録が無い・jq が無い。exit 0）。
#   EPIC_DISPATCH_PARENT_EPIC は見ない
# reap: 子ごとに、今のワークツリーを parent_worktree に持つ記録 1 件（無い・worktree のディレクトリが無いなら
#   `gone <N>`。後者は記録を消す。読めない記録は `kept <N> state-unreadable`）・status が done・git status がきれい・LLM/ が無い・ブランチ上・マージ済み PR の headRefOid と HEAD が一致
#   （`--head <ブランチ>` で一致しなければ、`--state merged --search <HEAD>` でブランチ名を問わず探す）、
#   （一致しなくても、そのブランチに PR が状態を問わず無く・issue が閉じていて・HEAD が
#   `git ls-remote origin refs/heads/${EPIC_DISPATCH_BASE:-main}` のリモートの今の先端に含まれる子は通す。
#   手元の追跡参照は使わない。理由は pr-lookup-failed / issue-lookup-failed / base-lookup-failed /
#   unmerged-commits / git-failed）、
#   の順に確かめ、全部通れば `orca terminal close --all`（失敗したら `orca terminal list` を stderr に出し
#   EPIC_DISPATCH_REAP_CLOSE_RETRY_WAIT 秒・既定 10 待って 1 回だけ閉じ直す。それでも失敗なら rm せず
#   `kept <N> close-failed` と stderr に主がする操作）→ 閉じたあとに <子のパス>/LLM があれば rm せず
#   `kept <N> llm-logs` → `orca worktree rm`（--force なし・再試行なし。
#   stderr に `terminal sweep failed` を含む失敗は `kept <N> rm-failed-terminal-sweep`）→
#   残ったローカルブランチは先端が HEAD と同じときだけ、ワークツリーが `git worktree list` から外れるのを
#   上限つきで待って（EPIC_DISPATCH_REAP_DETACH_TIMEOUT 秒・既定 30、_INTERVAL 秒・既定 1）
#   期待 OID つきの `git update-ref -d refs/heads/<ブランチ> <HEAD>`。stdout は子ごとに
#   `reaped <N>` / `reaped <N> branch-kept` / `gone <N>` / `kept <N> <理由>` の 1 行で exit 0。reaped の子は記録を消す。
#   orca・jq が無い・今のワークツリーを読めなければ何も消さず stdout 空で exit 1。EPIC_DISPATCH_PARENT_EPIC は見ない
# pending-owner: 読み取り専用。子ごとに、今のワークツリーを parent_worktree に持つ記録の stop が stopped-seen
#   （親が受けたまま、会話ログが進んでいない）なら `pending <N>`（stop_uuid があれば `pending <N> <uuid>`）を
#   1 行ずつ出して exit 0（記録も Orca の印も書かない）。stop_uuid のある子は、会話ログが stop_uuid の発言より進んで
#   いれば出さない（会話ログを読めなければ出す）。読めない記録の子は飛ばす。起動し直した親が、主の返事待ちの子を出し直す対象を集める。
#   jq が無い・今のワークツリーを読めなければ stdout 空で exit 1
# dismiss: 親が問いでないと判断した止まりを戻す。子ごとに、今のワークツリーを parent_worktree に持つ記録を探し、
#   排他の中で stop が stopped-seen で stop_uuid が空でないことを確かめて stop を resumed に書き、Orca の印へ写して
#   `dismissed <N>` を出す（stop_uuid・stop_at は変えない）。それ以外は `skipped <N> not-stopped`、読めない記録は
#   `failed <N> state-unreadable`、2 件以上は `failed <N> ambiguous-worktree`、書けなければ `failed <N>`。
#   failed があれば exit 1、無ければ exit 0。子にも issue にも送らない。jq が無い・今のワークツリーを読めなければ
#   stdout 空で exit 1
# told: 親が主に上げた止まりを伝え済みとして記録に書く（<子> <止まりの uuid>）。今のワークツリーを parent_worktree に
#   持つ記録を探し、排他の中で stop が stopped-seen・status が done でない・stop_uuid が空でなく引数と同じことを確かめて
#   told_uuid（その uuid）と told_at（UTC）を書き、`told <N>` を出して exit 0（stop・stop_uuid・stop_at は変えず、
#   Orca の印へも写さず、子にも issue にも送らない）。stop_uuid が違うか空なら `skipped <N> uuid-mismatch`、記録が無い・
#   stop が stopped-seen でない・status が done なら `skipped <N> not-stopped`（どちらも exit 0）、読めない記録は
#   `failed <N> state-unreadable`、2 件以上は `failed <N> ambiguous-worktree`、書けなければ `failed <N>`（exit 1）。
#   引数が 2 つでない・子の形の誤り・空の uuid は使い方を出して exit 1。jq が無い・今のワークツリーを読めなければ
#   stdout 空で exit 1。wait --watch-stopped は位置引数の子が全員この伝え済みの止まりのあいだ長い待ちに入る
# adopt: 記録の無い子ごとに、`orca worktree list --json` の、repoId が今のワークツリーと同じ・linkedIssue が子・
#   archive されていない・parentWorktreeId が今のワークツリーの id のワークツリーを探す。ちょうど 1 つなら path・
#   branch と、workspaceStatus（completed → done、in-review → waiting、ほか → running）と comment（epic-stopped →
#   stopped、epic-stopped-seen → stopped-seen、epic-resumed → resumed、ほか → 空）を写し、base を
#   EPIC_DISPATCH_BASE（空なら main）、launcher を orca、session と launch_failed を空にした記録を作って
#   `adopted <N>`。読める記録があれば `skipped <N>`、読めない記録なら `failed <N> state-unreadable`、該当が無ければ（別リポジトリの子を含む）`none <N>`、2 つ以上は
#   `failed <N> ambiguous`、記録を書けなければ `failed <N>`。orca・jq が無い・Orca 管理外・一覧を読めない・origin を読めなければ stdout 空で exit 1。
#   failed があれば exit 1
# clear: <epic>（^[0-9]+$）の状態ディレクトリ（EPIC_STATE_ROOT 直下の <o>.<r>-<E>）を、残っている記録の子を stderr に
#   出してから消して `cleared <epic>`、無ければ `none <epic>`（どちらも exit 0）。EPIC_STATE_ROOT が空・/ や $HOME
#   そのもの・名前が / か .. を含む・シンボリックリンク・origin を読めないときは何も消さずに exit 1
# max-parallel: 同時に枠を使う子の上限を stdout に数字 1 行で出して exit 0（orca / gh / git を呼ばない）。
#   EPIC_DISPATCH_MAX_PARALLEL（1 以上の整数。空・0・数字以外は使い方を出して exit 1）があればその値、
#   無ければ物理メモリの GiB（`sysctl -n hw.memsize` のバイト、読めなければ
#   EPIC_DISPATCH_MEMINFO_FILE（テスト用。既定 /proc/meminfo）の MemTotal の kB）を 4 で割って切り捨て、最小 1。
#   どちらも読めなければ 2 で、stderr に `physical memory not readable`。launch も同じ値を使う
# reply の両送り手（明示 --relaunch なし）と wait --resolve が通す返事は、送る前に references/reply-after-idle.md の子の表で起動し直すかを決める:
#   子のトランスクリプト（${CLAUDE_PROJECTS_DIR:-${CLAUDE_CONFIG_DIR:-~/.claude}/projects}/<ワークツリーのパスの英数字以外を - にした名前>/*.jsonl、
#   ちょうど 1 本。置き場の求め方は wait --watch-done の完了の推定と共有する）の最後の assistant の timestamp が EPIC_DISPATCH_RELAUNCH_IDLE_SEC（既定 3600）秒以上前なら、
#   compact_boundary の有無と会話量によらず --relaunch 相当。
#   同じファイルの subagent-context.sh --file の context_tokens が EPIC_DISPATCH_RELAUNCH_FORCE_TOKENS（既定 150000）以上でも起動し直す。
#   両条件は独立し、どちらも真と確認できなければそのまま送る。両閾値は未設定時だけ既定を使い、空か数字でなければ使い方を出して exit 1。
#   --watch-done があるとき、EPIC_DISPATCH_DONE_IDLE_SEC が空か数字でなければ gh を呼ばずに使い方を出して exit 1
# 引数の誤り（launch は epic か子が無い、wait は子も --watch-done も 0 件（--watch-stopped だけも含む）、
#   mark の種別（done / waiting / stopped / resumed / split-wait 以外）・引数の数・split-wait の URL の形、
#   reap は子が 0 件、番号が数字でない、フラグ値の誤り）は
#   stderr に使い方を出して exit 1。route は子 0 件でも subagent（エピックの子のセッションなら nested）。
#
# 設計と守備範囲（引数を渡すのは本体で、人が手で打つことは想定しない）は
# openspec の dev-workflow-develop spec「epic-dispatch.sh はエピックの子の経路判定・起動・待ち受けを
# LLM なしで行う」「epic-dispatch.sh は完了の印を付け、印の付いた子のワークスペースを片付ける」
# 「エピックの子への注意書きと子であることを、起動し直したセッションにも引き継ぐ」
# 「端末を作れなかった子と指示が届かなかった子の案内は、二重起動を避ける確認を先に出す」
# 「epic-dispatch.sh は子が止まった印を付け、wait が止まった子を返す」
# 「epic-dispatch.sh の wait は止まった子を判断し、通すものには返事を送って待ちを続ける」
# 「epic-dispatch.sh reply は子の端末に送り手を付けた返事を届ける」
# 「Orca 経路の親は、止まった印のまま completed で閉じた子に完了を促す返事を送る」
# 「epic-dispatch.sh は同時に枠を使う子の上限を環境変数か物理メモリから決める」
# 「epic-dispatch.sh launch は空いた枠の分だけ子を起動し、残りを deferred で出す」
# 「epic-dispatch.sh wait は完了の印の無いまま記録先が閉じて動きの止まった子を完了と推定する」と、
# 状態の記録（置き場・項目・排他・adopt・clear・launch の書く順・枠の数え方）は openspec の
# dev-workflow-epic-state spec が正本。
set -uo pipefail

# 状態の記録の読み書き（置き場・排他・照合）は epic-state.sh に置く
# shellcheck source=epic-state.sh
. "${BASH_SOURCE[0]%/*}/epic-state.sh"

usage() {
  cat >&2 <<'EOF'
usage:
  epic-dispatch.sh retry-start <epic> <child> <original-prompt>
  epic-dispatch.sh route <child>...
  epic-dispatch.sh launch [--note <text>] [--base <branch>] [--cli <claude|codex>] <epic> <child>...
  epic-dispatch.sh reply [--relaunch [--cli <claude|codex>]] --as <parent|owner> <epic> <child> <text>
  epic-dispatch.sh notify-closed [--relaunch] <epic> <child>
  epic-dispatch.sh wait [--codex <home> <cwd> <thread>] [--interval <sec>] [--timeout <sec>] [--watch-done <child>]... [--watch-stopped] [--resolve <epic>] [<child>...]
  epic-dispatch.sh mark <done|waiting|stopped|resumed> <issue>
  epic-dispatch.sh mark split-wait <issue> <PR の URL>
  epic-dispatch.sh reap <child>...
  epic-dispatch.sh pending-owner <child>...
  epic-dispatch.sh dismiss <child>...
  epic-dispatch.sh told <child> <uuid>
  epic-dispatch.sh child-log [--last] <child>...
  epic-dispatch.sh adopt <epic> <child>...
  epic-dispatch.sh clear <epic>
  epic-dispatch.sh max-parallel
  epic-dispatch.sh in-use
EOF
  exit 1
}

# --help / -h: サブコマンドの書式と、stdout の結果行の語頭（出力語）の意味を stdout に出して exit 0。
# gh・orca・git を呼ばず、状態の記録も読み書きしない（es_check_env より前に呼ぶ）。
# 結果行の語頭を足したら、ここにも語を足す（tests/epic-dispatch.bats が固定リストと突き合わせる）
help_text() {
  # cat を呼ばない（PATH に何も無くても出せる）
  local t
  IFS= read -r -d '' t <<'HELP' || true
epic-dispatch.sh: エピックの子の経路判定・起動・待ち受け・片付けを LLM なしで行う。

結果行は stdout に出す。語頭が出力語で、<N> は子の番号、<理由> は 1 語。エラーの説明は stderr に出る。
サブコマンドを知らない・引数が足りないときは、使い方を stderr に出して exit 1（stdout は空）。

route <child>...
  経路を 1 語で返す。exit 0。
  nested     エピックの子のセッションの中（さらに展開しない）
  orca       orca が PATH にあり、Orca 管理のワークツリーにいる
  tmux       Orca 管理外で、環境変数 TMUX があり tmux が PATH にある
  subagent   どちらでもない（サブエージェント方式）。子が 0 件のときも subagent
  EPIC_DISPATCH_LAUNCHER=orca|tmux で部品を固定できる（使えなければ subagent）。

launch [--note <text>] [--base <branch>] [--cli <claude|codex>] <epic> <child>...
  --cli の既定は claude。codex は bin/cdx と CDX_DEFAULT_ARGS を使う。返事・再起動は記録の CLI に従う。
  子ごとに 1 行。exit 0、1 件でも failed なら 1。
  launched <N>         最初の指示を子の入力欄に送り、ターンの開始まで確かめた
  skipped <N>          既存 worktree があれば二重起動しない
  failed <N> [<理由>]  起動できなかった（ワークツリーを作ったあとなら記録に段を残し、stderr に作り直しのコマンドが出る）
  deferred <N>         同時上限に達して起動しなかった後回しの子
  deferred <N> overlap <相手>=<パス>,...  まだ閉じていない相手の子と触るファイルが重なる後回しの子（枠を使わない。
                       相手の触るファイルを読めないときは <相手>=(unreadable)。欄の無い相手は差分だけで比べる。
                       worktree のディレクトリが無い相手は比べず、stderr に reap <owner>/<repo>#<番号> のコマンドを出す）
  deferred <N> files-unreadable <相手>...  触るファイルの欄を読めず、ほかの子と同時に動かせない後回しの子
  同時上限: 環境変数 EPIC_DISPATCH_MAX_PARALLEL（1 以上の整数）。無ければ物理メモリの GiB を 4 で割って切り捨てた値
  （最小 1。メモリ量を読めなければ 2）。実際の値は max-parallel が出す。

reply [--relaunch [--cli <claude|codex>]] --as <parent|owner> <epic> <child> <text>
  子の端末に返事を届ける。1 行。exit 0、failed なら 1。
  --cli は --relaunch と一緒にだけ使い、止まっている子をその CLI に切り替えて起動し直す。起動し直せたときだけ記録の
  child_cli を変え、前の CLI 専用の欄（codex_ で始まる欄）を外す。止まっていない子は切り替えず skipped <N> not-stopped
  死亡と記録した子が生きている、または生死を決めきれないときは、--relaunch でも閉じず今の端末へ送る
  （別の CLI への --cli は skipped <N> not-stopped）
  sent <N>          子のセッションへ送った
  relaunched <N>    明示 --relaunch・reply の自動判定・端末なしで起動し直した
  skipped <N> busy  止まっていない子に送ろうとして送る段が失敗した（ターンが終われば届く）
  failed <N> <理由>

notify-closed [--relaunch] <epic> <child>
  記録先が completed で閉じた子に、完了報告と mark done を促す。1 行。exit 0、failed なら 1。
  notified <N>        子に送り、エピックに「親の判断」の 1 行を残した
  unrecorded <N>      子には届いたが、エピックへの 1 行を残せなかった（stderr に投稿し直しのコマンド）
  skipped <N> <理由>  何も送らない（not-closed・not-completed・no-worktree・already-done）。止まった印の有無によらず、
                      完了の印の無い子に送る（--relaunch は止まっている子にだけ効く）。busy は止まっていない子への
                      送信が失敗した（ターンの途中で入力が待ち行列に入った。エピックに投稿しない）
  failed <N> <段>     送れなかった（stderr に送り直しか作り直しのコマンド）

wait [--codex <home> <cwd> <thread>] [--interval <sec>] [--timeout <sec>] [--watch-done <child>]... [--watch-stopped] [--resolve <epic>] [<child>...]
  --codex は親の会話を明示する。確認したキャッシュの残り秒で明示上限も制限する。
  子の変化を待つ。起こす行は該当する語だけ（複数行ありうる）。子の番号が空白区切りで続く。
  closed <N>...      記録先の issue が閉じた。exit 0
  done <N>...        子が完了の印を付けた、または --watch-done の子の完了を推定した。exit 0
  stopped <N>...     子が主の返事待ちで止まった（--watch-stopped）。exit 0
  unrecorded <N>...  --resolve で子には返事を送ったが、エピックへの 1 行を残せなかった。exit 0
  owner-away <N>...  主が子のタブに打ち込んだ入力から始まった主の返事待ちが EPIC_DISPATCH_OWNER_AWAY_SEC（既定 1800 秒）続いた（--watch-stopped）。wait は子に何も送らない（親は主が親のタブで答えたら reply で送ってよい）。同じターンでは一度だけ。exit 0
  （--watch-stopped の間隔の待ちは EPIC_DISPATCH_FAST_INTERVAL 秒（既定 15。0 で刻まない）に刻み、子の記録だけを読む短い確認で、新しい止まり・owner-away・done の印が出たら通常の確認を早める）
  split-merged <N>... 子が mark split-wait で残した区切りの PR が、同じターンのうちにマージされた（--watch-stopped）。
                     記録は受領済みの止まりにし、その子は stopped・owner-away に出さない。stderr に split-merged <N> <PR の URL>。
                     親が reply --as parent で続きを送る。exit 0
  expired <N>...     主に伝え済みの止まりだけが続き、EPIC_DISPATCH_OWNER_WAIT_SEC（既定 43200 秒）たった。exit 0
  timeout [<N>...]   上限に達した。exit 2。上限は --timeout か EPIC_DISPATCH_TIMEOUT。どちらも無ければ親の会話キャッシュの有効期限から決める
  error gh <N>... / error workspaces  3 回続けて確認に失敗した（stderr に理由）。exit 1
  keepalive          出力語ではなく、長い待ちのあいだ止まった子に送る固定の声かけ。結果は子の記録に残る

mark <done|waiting|stopped|resumed> <issue>
mark split-wait <issue> <PR の URL>
  今いるワークツリーの記録に印を付ける。exit 0、失敗は 1。
  split-wait は区切りの PR のマージを主に頼んで止まる子が呼び、PR の URL と今のターンの組を記録に書く。
  marked <N> <kind>   印を付けた
  skipped <N> <理由>  付けない（no-workspace・not-linked・not-stopped・no-turn（split-wait でターンの記録が無い））

reap <child>...
  完了の印が付いた子の端末を閉じ、ワークツリーとローカルブランチを消す。子ごとに 1 行。exit 0。
  reaped <N> [branch-kept]  片付けた（branch-kept はローカルブランチを残した）
  gone <N>                  すでに無い（記録を消した）
  kept <N> <理由>           消さずに残した。理由は not-done・dirty・llm-logs・unmerged-commits・ambiguous・state-unreadable・
                            close-failed・launcher-unavailable・no-branch・git-failed・pr-lookup-failed・issue-lookup-failed・
                            base-lookup-failed・rm-failed など

pending-owner <child>...
  主の返事待ちを受けたまま子が再開していない子を返す（読み取り専用）。exit 0。
  pending <N> [<uuid>]  止まりの発言の uuid が分かれば続く

dismiss <child>...
  止まりの印を解いて再開扱いにする。子ごとに 1 行。exit 0、failed があれば 1。
  dismissed <N>
  skipped <N> not-stopped  止まりの印が無く何もしない
  failed <N>               印を解けなかった

told <child> <uuid>
  止まりを主に伝え済みとして記録する。1 行。exit 0、failed なら 1。
  told <N>
  skipped <N> uuid-mismatch  止まりの発言の uuid が記録と違う（何も記録しない）
  skipped <N> not-stopped    止まりの印が無く何も記録しない
  failed <N>                 記録できなかった

child-log [--last] <child>...
  子の会話ログの末尾を読む（読み取り専用）。子ごとに 1 行。exit 0（jq が無い・ワークツリーを読めないときは stdout 空で 1）。
  列（タブ区切り）: <子> / 主の最後の発言の時刻（JST） / その冒頭 80 文字 / 子の最後の発言の時刻 / その冒頭（無いものは -）
  unreadable <N>  記録が無い・読めない・一意に決まらない、会話ログが読めない、python3 が無い
  --last は子ごとに JSON を 1 行出す（child・uuid・at・stop_uuid・last_input_at・questions・text）

adopt <epic> <child>...
  未記録の子を起動部品の印から取り込む。子ごとに 1 行。exit 0、failed があれば 1。
  adopted <N>  記録を作った
  skipped <N>  すでに記録がある
  none <N>     取り込める対象が無い
  failed <N> [ambiguous|state-unreadable]

clear <epic>
  エピックの状態の記録の置き場を消す。1 行。exit 0。
  cleared <epic>  消した
  none <epic>     置き場が無かった

max-parallel
  同時に動く子の上限（整数 1 行）を出す。exit 0。

in-use
  launch と同じ数え方で、同じ親ワークツリーの全エピックの子の枠の使用数と空きを 1 行で出す。exit 0。

子の起動コマンド（launch・reply が組み立てる）:
  [CLD_DEFAULT_ARGS=...] <コマンド> --settings '{"idleCompaction":false}' --model '<model>'
  コマンド: 環境変数 EPIC_DISPATCH_CLAUDE_CMD（既定は bin/cld の絶対パス。クォートせずそのまま置くので引数付きも可）
  model: 環境変数 EPIC_DISPATCH_MODEL（既定 opus）
  idleCompaction を切るのは、子のアイドル時のコンパクトをそのプロセスだけ止めるため。
HELP
  printf '%s\n' "$t"
}

is_num() { [[ "$1" =~ ^[0-9]+$ ]]; }

# 子の引数がすべて番号だけか <owner>/<repo>#<N> であることを確かめる（1 件でも違えば使い方を出して exit 1）
check_children() {
  local n
  for n in "$@"; do
    es_valid_arg "$n" || { echo "not an issue number or <owner>/<repo>#<number>: $n" >&2; usage; }
  done
}

# エピックへのコメントに書く子の呼び方（番号だけは #N、<owner>/<repo>#<N> はそのまま）
child_label() { case "$1" in *"#"*) printf '%s' "$1" ;; *) printf '#%s' "$1" ;; esac; }

# gh issue comment に渡す子 issue の指し方（番号だけは番号、<owner>/<repo>#<N> は issue の URL）
child_ref() { case "$1" in *"#"*) printf 'https://github.com/%s/issues/%s' "${1%%#*}" "${1##*#}" ;; *) printf '%s' "$1" ;; esac; }

# 今のワークツリーの最上位のパス（読めなければ空で 1）
toplevel() { git rev-parse --show-toplevel 2>/dev/null; }

# 親の側: 子の引数に当たる記録を探す（<親のパス> <子の引数>）。ES_HIT にパス。戻り値は es_pick と同じ
# （0 = 1 件 / 1 = 0 件 / 2 = 2 件以上 / 3 = 読めない記録）
child_record() { es_pick "$(es_find_for_parent "$1" "$2")"; }

# 親の側の前提: jq と今のワークツリーの最上位のパス（PARENT_TOP に入れる）。無ければ stderr に理由を出して exit 1
PARENT_TOP=""
# reply --cli で切り替える先の CLI（#2117）。空なら記録の CLI のまま。deliver_reply が読む
REPLY_CLI=""
# reply --cli が止まりの確かめに使う記録の写しの置き場（cmd_reply が作り、終わるときに消す）
REPLY_PROBE_DIR=""
need_parent() {
  command -v jq >/dev/null 2>&1 || { echo "jq is not on PATH" >&2; exit 1; }
  PARENT_TOP="$(toplevel)" && [ -n "$PARENT_TOP" ] \
    || { echo "not in a git worktree (git rev-parse --show-toplevel failed)" >&2; exit 1; }
}

# 子 issue を gh api で読むパス（<子の引数> <記録のパスか空>）。記録の repo がエピックと同じ子と、番号だけで渡した
# 記録の無い子は今のまま repos/{owner}/{repo}（gh が今のワークツリーのリポジトリに置き換える）。記録の repo が
# エピックと違う子は repos/<repo>、<owner>/<repo>#<N> で渡した記録の無い子は引数のリポジトリ
issue_api() {
  local n="$1" rec="${2-}" r="" e="" num
  num="${n##*#}"
  if [ -n "$rec" ]; then
    r="$(es_get "$rec" repo)"; e="$(es_get "$rec" epic)"
  fi
  if [ -n "$r" ] && [ -n "$e" ]; then
    if [ "$r" != "${e%%#*}" ]; then printf 'repos/%s/issues/%s' "$r" "$num"; return 0; fi
  elif [ "$n" != "$num" ]; then
    printf 'repos/%s/issues/%s' "$(es_lower "${n%%#*}")" "$num"; return 0
  fi
  printf 'repos/{owner}/{repo}/issues/%s' "$num"
}

# 起動部品（子のワークツリー・セッション・画面の印を扱う。Orca の部品 epic-launch-orca.sh と tmux の部品
# epic-launch-tmux.sh）を別のプロセスとして呼ぶ（<部品の名前> <サブコマンド> <引数...>）。待ち時間は、ここで検査して
# 既定を当てた値を同じ名前の環境変数で渡す（ready / submit は agent_setup、close_wait は reap が入れる。空なら部品の既定）
LAUNCHER_DIR="${BASH_SOURCE[0]%/*}"
close_wait=""
# 作業待ちの声かけ（keepalive_background）の一呼び出しだけが 1 にする。親の環境の値は持ち越さない
KEEPALIVE_BG_ALLOW=""
launcher_run() {
  local name="$1"
  shift
  EPIC_DISPATCH_READY_TIMEOUT_MS="${ready-}" EPIC_DISPATCH_SUBMIT_WAIT="${submit-}" \
    EPIC_DISPATCH_REAP_CLOSE_RETRY_WAIT="$close_wait" \
    EPIC_DISPATCH_CHILD_CLI="${child_cli:-claude}" \
    EPIC_CODEX_RETRY="${codex_retry-}" EPIC_CODEX_ATTEMPT="${codex_attempt-}" EPIC_CODEX_HOME="${codex_home-}" \
    EPIC_CODEX_THREAD="${codex_thread-}" EPIC_CODEX_HANDLE="${codex_handle-}" \
    EPIC_CODEX_TURN="${codex_turn-}" EPIC_CODEX_KEEPALIVE_DEADLINE="${codex_keepalive_deadline-}" \
    EPIC_DISPATCH_KEEPALIVE_BACKGROUND_WAIT="${KEEPALIVE_BG_ALLOW-}" bash "$LAUNCHER_DIR/epic-launch-$name.sh" "$@"
}

# 今の操作が使う部品の名前（launch / adopt は pick_launcher、記録に従う操作は子の記録の launcher で決める）。
# 既定は orca
LAUNCHER_NAME=orca
launcher() { launcher_run "$LAUNCHER_NAME" "$@"; }

# 環境変数 EPIC_DISPATCH_LAUNCHER は orca・tmux・空のどれか（違えば理由を stderr に出して 1）
launcher_env_check() {
  case "${EPIC_DISPATCH_LAUNCHER-}" in
    ''|orca|tmux) return 0 ;;
  esac
  echo "EPIC_DISPATCH_LAUNCHER must be orca or tmux (got: ${EPIC_DISPATCH_LAUNCHER})" >&2
  return 1
}

# 新しい子を起こす操作（launch / adopt）の部品を選ぶ。EPIC_DISPATCH_LAUNCHER が orca / tmux ならその部品、
# 空なら Orca の部品の here が成功したとき orca、tmux の部品の here が成功したとき tmux、どれも当たらなければ orca
# （使えるかは呼び出し側が available で確かめる）。選ぶために読んだ here の出力は PICKED_HERE に残し、
# 呼び出し側が here を呼び直さずに使う（orca の呼び出しの回数を変えない）。launcher_env_check を済ませてから呼ぶ
PICKED_HERE=""
pick_launcher() {
  local out
  PICKED_HERE=""
  case "${EPIC_DISPATCH_LAUNCHER-}" in
    orca|tmux) LAUNCHER_NAME="$EPIC_DISPATCH_LAUNCHER"; return 0 ;;
  esac
  if out="$(launcher_run orca here 2>/dev/null)"; then
    LAUNCHER_NAME=orca; PICKED_HERE="$out"
  elif out="$(launcher_run tmux here 2>/dev/null)"; then
    LAUNCHER_NAME=tmux; PICKED_HERE="$out"
  else
    LAUNCHER_NAME=orca
  fi
  return 0
}

# 部品が使えるか（<名前>）。使えなければ部品が理由を stderr に出す（同じ部品の 2 回目からは出さずに答える）
# launcher_usable が間接参照で読み書きする
# shellcheck disable=SC2034
LAUNCHER_OK_orca=""
# shellcheck disable=SC2034
LAUNCHER_OK_tmux=""
launcher_usable() {
  local var="LAUNCHER_OK_$1"
  if [ -z "${!var}" ]; then
    if launcher_run "$1" available; then printf -v "$var" 1; else printf -v "$var" 0; fi
  fi
  [ "${!var}" = 1 ]
}

# 子の引数の記録の launcher の部品の名前を CHILD_LAUNCHER に入れる。記録が無い・読めない・2 件以上のときは orca
# （記録の無い子は Orca の部品を呼ぶ今の扱い）。need_parent を済ませてから呼ぶ
CHILD_LAUNCHER=orca
child_launcher_of() {
  CHILD_LAUNCHER=orca
  if child_record "$PARENT_TOP" "$1"; then CHILD_LAUNCHER="$(es_get "$ES_HIT" launcher)"; fi
  return 0
}

# 記録に従う操作の入口（reply / notify-closed / wait --resolve / reap）。対象の子の部品を記録から決め、使える部品が
# 1 本もなければ（stdout に何も出さず、部品の理由を stderr に出して）exit 1。一部の部品だけが使えないときは通し、
# その子だけを呼び出し側が launcher-unavailable にする。need_parent を済ませてから呼ぶ（<子の引数...>）
launchers_gate() {
  local n any=0 names=" " nm
  for n in "$@"; do
    child_launcher_of "$n"
    case "$names" in *" $CHILD_LAUNCHER "*) ;; *) names="$names$CHILD_LAUNCHER " ;; esac
  done
  for nm in $names; do
    if launcher_usable "$nm"; then any=1; fi
  done
  [ "$any" -eq 1 ] || exit 1
}

# 記録の launcher が orca なら、記録を書いたあとに起動部品の mirror で画面の印へ写す
# （<記録のパス> <current か子のワークツリー> <done|waiting|stopped|resumed|stopped-seen>）。
# 写せなくても成功扱い（部品が stderr に出す）。tmux の記録の子と使えない部品では何もしない
mirror_state() {
  [ "$(es_get "$1" launcher)" = orca ] || return 0
  launcher_run orca mirror "$2" "$3" "$1"
  return 0
}

# 今のワークツリーが記録の worktree に当たる（親の launch / adopt が作った子）なら、記録の epic を
# 親エピックの呼び方（エピックが子と同じリポジトリなら #<E>、違えば <owner>/<repo>#<E>）で出す。
# 当たらなければ何も出さない。jq が無い・記録が読めないときは子ではないとして何も出さない
parent_from_state() {
  local top f e r
  command -v jq >/dev/null 2>&1 || return 0
  [ -n "$ES_ROOT" ] || return 0
  top="$(toplevel)" || return 0
  f="$(es_find_by_worktree "$top" | head -n 1)"
  [ -n "$f" ] || return 0
  e="$(es_get "$f" epic)"; r="$(es_get "$f" repo)"
  [ -n "$e" ] || return 0
  if [ "${e%%#*}" = "$r" ]; then printf '#%s' "${e##*#}"; else printf '%s' "$e"; fi
}

cmd_route() {
  check_children "$@"
  launcher_env_check || usage
  # 並列起動された子のセッション（起動し直したものを含む）の中では、エピックをさらに展開しない。
  # 端末に付けた環境変数か、今のワークツリーを worktree に持つ状態の記録のどちらかで判定する
  local epic="" managed=0
  if [ -n "${EPIC_DISPATCH_PARENT_EPIC-}" ]; then
    case "$EPIC_DISPATCH_PARENT_EPIC" in *"#"*) epic="$EPIC_DISPATCH_PARENT_EPIC" ;; *) epic="#$EPIC_DISPATCH_PARENT_EPIC" ;; esac
  else
    epic="$(parent_from_state)"
  fi
  if [ -n "$epic" ]; then
    echo "parent epic: $epic" >&2
    echo nested
    return 0
  fi
  # 判定の順: EPIC_DISPATCH_LAUNCHER が orca / tmux ならその部品（使えない・here が失敗するなら subagent。使えない理由は stderr）、
  # Orca 管理下なら orca、tmux の中なら tmux、それ以外は subagent。子が 0 件なら subagent
  case "${EPIC_DISPATCH_LAUNCHER-}" in
    orca|tmux)
      # 指定した部品が使え、その部品の here も成功するときだけ（失敗しても別の部品には振り替えない）
      if [ "$#" -ge 1 ] && launcher_usable "$EPIC_DISPATCH_LAUNCHER" \
        && launcher_run "$EPIC_DISPATCH_LAUNCHER" here >/dev/null 2>&1; then
        echo "$EPIC_DISPATCH_LAUNCHER"
      else
        echo subagent
      fi
      return 0 ;;
  esac
  if launcher_run orca here >/dev/null 2>&1; then
    managed=1
  fi
  if [ "$#" -ge 1 ] && [ "$managed" -eq 1 ]; then
    echo orca
  elif [ "$#" -ge 1 ] && launcher_run tmux here >/dev/null 2>&1; then
    echo tmux
  else
    echo subagent
  fi
}

# シェルに貼れる形の単一引用符で囲む
shq() { printf "'%s'" "$(printf '%s' "$1" | sed "s/'/'\\\\''/g")"; }

# 子のセッションの起動コマンドと、起動完了待ち・送信の観測時間を環境変数から組み立てる（launch と reply が共用）。
# 結果は ready / submit / agent_cmd に入れる。値が誤っていれば stderr に理由を出して 1 を返す（orca は呼ばない）
ready=""; submit=""; agent_cmd=""; agent_rest=""; agent_notes=""
agent_timeouts() {
  ready="${EPIC_DISPATCH_READY_TIMEOUT_MS:-60000}" submit="${EPIC_DISPATCH_SUBMIT_WAIT:-30}"
  is_num "$ready" || { echo "EPIC_DISPATCH_READY_TIMEOUT_MS must be a non-negative integer: $ready" >&2; return 1; }
  is_num "$submit" || { echo "EPIC_DISPATCH_SUBMIT_WAIT must be a non-negative integer: $submit" >&2; return 1; }
}

agent_setup() {
  agent_timeouts || return 1
  local bin_dir
  bin_dir="$(cd "$(dirname "$0")/.." 2>/dev/null && pwd)/bin"
  agent_notes=""
  develop_cmd=/develop
  if [ "$2" = codex ]; then
    [ -x "$bin_dir/cdx" ] || { echo "bin/cdx is not executable at $bin_dir/cdx" >&2; return 1; }
    local cdx_assign=""
    if [ "${CDX_DEFAULT_ARGS+set}" = set ]; then
      cdx_assign="CDX_DEFAULT_ARGS=$(shq "$CDX_DEFAULT_ARGS") "
    fi
    # The launch script must hand its foreground process to cdx and then Codex.
    agent_rest="${cdx_assign}exec $(shq "$bin_dir/cdx")"
    develop_cmd='$develop'
    agent_cmd_for "$1"
    return 0
  fi
  local model="${EPIC_DISPATCH_MODEL-opus}"
  [ -n "$model" ] || { echo "EPIC_DISPATCH_MODEL must not be empty" >&2; return 1; }
  # 既定は bin/cld の絶対パス（ログイン zsh のシェル関数 cld に頼らない。非ログインのシェルでも解ける）。
  # 空白の有無によらず単一引用符で包む。実行ファイルが無い古い clone では従来の cld に戻す
  local default_cmd="cld" bin_cld
  bin_cld="$bin_dir/cld"
  if [ -x "$bin_cld" ]; then
    default_cmd="$(shq "$bin_cld")"
  elif [ -z "${EPIC_DISPATCH_CLAUDE_CMD+set}" ]; then
    agent_notes="bin/cld is not executable at $bin_cld; falling back to the shell function cld (set EPIC_DISPATCH_CLAUDE_CMD if the child shell cannot resolve it)"
  fi
  local claude_cmd="${EPIC_DISPATCH_CLAUDE_CMD-$default_cmd}"
  [ -n "$claude_cmd" ] || { echo "EPIC_DISPATCH_CLAUDE_CMD must not be empty" >&2; return 1; }
  # 子のアイドル時のコンパクト（待っている間の自動コンパクト）はそのプロセスだけ切る。通常の自動コンパクトは止めない
  # （根拠は skills/develop/references/reply-after-idle.md）
  # 親の環境の CLD_DEFAULT_ARGS（子の既定フラグ。--dangerously-skip-permissions など）を、Orca の既存シェルへの送信でも
  # tmux の新しいウィンドウでも子の claude まで届くよう、EPIC_DISPATCH_PARENT_EPIC の直後の代入として渡す。
  # 値が無ければ付けない（子は許可の確認画面で止まる）
  local cld_assign=""
  [ -z "${CLD_DEFAULT_ARGS:-}" ] || cld_assign="CLD_DEFAULT_ARGS=$(shq "$CLD_DEFAULT_ARGS") "
  if [ -z "$cld_assign" ] && [ -z "${EPIC_DISPATCH_CLAUDE_CMD+set}" ]; then
    agent_notes="${agent_notes:+$agent_notes
}CLD_DEFAULT_ARGS is not set in this shell; the child starts without --dangerously-skip-permissions and will stop at the first permission prompt"
  fi
  # 破壊的 git 操作の確認画面は子のタブに出て記録に残らず、親の見張りが拾えない。確認画面を出さずに deny させる印を
  # Claude の子にだけ付ける（Codex の guard はもともと NO_ASK 固定。印のある子のメインの扱いは git-destructive-guard.sh）
  agent_rest="DEV_WORKFLOW_GIT_GUARD_NO_ASK=1 ${cld_assign}$claude_cmd --settings '{\"idleCompaction\":false}' --model $(shq "$model")"
  agent_cmd_for "$1"
}

# agent_setup が貯めた注意書きを stderr に出す。子を起動する launch だけが 1 回呼ぶ（reply・wait などでは出さない）
agent_warn() { [ -z "$agent_notes" ] || printf '%s\n' "$agent_notes" >&2; }

# 起動コマンドの EPIC_DISPATCH_PARENT_EPIC の値を差し替える（別のリポジトリのエピックの子は <owner>/<repo>#<E>）。
# denylist_for が子の禁止の一覧のコピーを書けていれば、その直後に EPIC_DENYLIST_FILE を付ける。
# agent_setup を済ませてから呼ぶ
agent_cmd_for() { agent_cmd="EPIC_DISPATCH_PARENT_EPIC=$1 ${denylist_assign}$agent_rest"; }

# 子を起動する前に、エピックの禁止の一覧（無ければ default で作る）からその子のコピーを書き、
# 起動コマンドに付ける代入を denylist_assign に入れる（<エピックの repo> <エピック番号> <子の repo> <子の番号>）。
# 書けなければ付けずに stderr に出して続ける（子の check は一覧が無いので禁止になり、親に返る）
denylist_assign=""
denylist_for() {
  local dl child p rc
  dl="$(dirname "$0")/epic-denylist.sh"
  denylist_assign=""
  if [ "$3" = "$1" ]; then child="$4"; else child="$3#$4"; fi
  bash "$dl" init --epic "$2" --repo "$1" >/dev/null 2>"${TMPDIR:-/tmp}/epic-denylist-init.$$"
  rc=$?
  [ "$rc" -eq 0 ] || sed 's/^/denylist: /' "${TMPDIR:-/tmp}/epic-denylist-init.$$" >&2
  rm -f "${TMPDIR:-/tmp}/epic-denylist-init.$$"
  if ! p="$(bash "$dl" copy --epic "$2" --repo "$1" --child "$child" 2>/dev/null)" || [ -z "$p" ]; then
    echo "could not write the denylist copy for $child; the child starts without EPIC_DENYLIST_FILE" >&2
    return 0
  fi
  denylist_assign="EPIC_DENYLIST_FILE=$(shq "$p") "
}

# The runtime beside dispatch verifies the parent distribution before terminal changes.
# The child's selected account home is independent of this source lookup.
codex_hook_preflight() {
  local runtime="$LAUNCHER_DIR/codex-hook-runtime.py"
  if [ ! -r "$runtime" ] || [ -L "$runtime" ]; then
    echo "hook_runtime_dependency_unavailable: $runtime" >&2
    return 1
  fi
  codex_guards="$(python3 -I "$runtime" --preflight)"
}

# cdx owns the fetch and version check. Resolve its comparison checkout in the parent cwd.
codex_comparison_preflight() {
  local checkout="${CLAUDE_HARNESS_DEV_DIR:-}"
  if [ -z "$checkout" ]; then
    echo 'Set CLAUDE_HARNESS_DEV_DIR to the Git checkout used for procedure comparison.' >&2
    return 1
  fi
  case "$checkout" in /*) ;; *) checkout="./$checkout" ;; esac
  if ! codex_comparison="$(cd -P -- "$checkout" 2>/dev/null && pwd -P)" ||
    [ "$(git -C "$codex_comparison" rev-parse --is-inside-work-tree 2>/dev/null)" != true ]; then
    echo 'CLAUDE_HARNESS_DEV_DIR must point to a readable Git checkout.' >&2
    return 1
  fi
  if ! git -C "$codex_comparison" remote get-url origin >/dev/null 2>&1; then
    echo 'Configure the origin remote in the Git checkout specified by CLAUDE_HARNESS_DEV_DIR.' >&2
    return 1
  fi
}

# Optional trial evidence belongs to the input, independent of the child shell.
codex_trial_preflight() {
  local proof="${EPIC_DISPATCH_CODEX_VERIFIED_JSON-}"
  [ "${EPIC_DISPATCH_CODEX_VERIFIED_JSON+x}" = x ] || return 0
  if [[ "$proof" != /* || "$proof" = *$'\n'* ]] ||
    ! codex_trial_fields="$(jq -ers --arg proof "$proof" '
      def absolute: type == "string" and startswith("/") and (test("[[:cntrl:]]") | not);
      select(length == 1) | .[0]
      | select((.cwd | absolute) and (.worker_run | absolute)
               and (.head | test("^[a-f0-9]{40}$")))
      | "preview_worktree=\(.cwd)\ncandidate_head=\(.head)\nworker_run=\(.worker_run)\nverified_json=\($proof)"
    ' "$proof" 2>/dev/null)"; then
    echo 'EPIC_DISPATCH_CODEX_VERIFIED_JSON must name readable verified.json evidence with absolute cwd and worker_run, and a candidate HEAD.' >&2
    return 1
  fi
}

codex_cleanup_attempt() {
  [ -n "${codex_attempt-}" ] || return 0
  rm -f "$codex_attempt/registry.json" "$codex_attempt/selection.json" \
    "$codex_attempt/delivery.json" "$codex_attempt/launch.sh"
  rmdir "$codex_attempt"
  codex_attempt=""
}

codex_prepare_attempt() {
  local rec="$1" mode="$2"
  local registry selection command bytes tmp="${TMPDIR:-/tmp}"
  local key value guard_assign=""
  for key in DEV_WORKFLOW_CODEX_GUARD_DIR DEV_WORKFLOW_CODEX_GIT_GUARD \
    DEV_WORKFLOW_CODEX_SECRET_GUARD DEV_WORKFLOW_CODEX_ASK_GUARD; do
    value="$(jq -er --arg key "$key" '.[$key]' <<< "$codex_guards")" || return 1
    guard_assign+="${key}=$(shq "$value") "
  done
  command="CLAUDE_HARNESS_DEV_DIR=$(shq "$codex_comparison") $guard_assign$agent_cmd"

  case "$tmp" in /*) ;; *) tmp="$PWD/$tmp" ;; esac
  if ! codex_attempt="$(umask 077; mktemp -d "$tmp/epic-codex.XXXXXXXX" 2>/dev/null)"; then
    echo 'could not create Codex launch directory' >&2
    return 1
  fi
  registry="${CLAUDE_ACCOUNTS_FILE:-${CLAUDE_CONFIG_DIR:-$HOME/.claude}/accounts.json}"
  case "$registry" in /*) ;; *) registry="$PWD/$registry" ;; esac
  selection="$codex_attempt/selection.json"
  if [ "$mode" = deliver ]; then
    registry="$codex_attempt/registry.json"
    python3 -B "$LAUNCHER_DIR/subscription-launch.py" epic-registry \
      "$(es_get "$rec" codex_account)" "$codex_home" "$registry" \
      && CLAUDE_ACCOUNTS_FILE="$registry" EPIC_CODEX_PREFLIGHT=1 EPIC_CODEX_SELECTION='' \
        bash -c "$command" >&2 || return 2
  fi
  if ! (umask 077; set -o noclobber; printf '%s\n' \
    "CLAUDE_ACCOUNTS_FILE=$(shq "$registry") EPIC_CODEX_SELECTION=$(shq "$selection") $command" \
    > "$codex_attempt/launch.sh") 2>/dev/null; then
    echo 'could not write Codex launch script' >&2
    return 1
  fi
  codex_line="bash $(shq "$codex_attempt/launch.sh")"
  bytes="$(printf '%s' "$codex_line" | LC_ALL=C wc -c)"
  if [ "$((bytes + 1))" -ge 1024 ]; then
    printf 'Codex launch line is %d bytes including Enter (must be under 1024 bytes)\n' "$((bytes + 1))" >&2
    return 1
  fi
}

codex_dispatch_hint() {
  local script arg
  script="$(cd "$LAUNCHER_DIR" && pwd -P)/epic-dispatch.sh"
  if [ "${EPIC_DISPATCH_CODEX_VERIFIED_JSON+x}" = x ]; then
    printf 'EPIC_DISPATCH_CODEX_VERIFIED_JSON=%s ' "$(shq "$EPIC_DISPATCH_CODEX_VERIFIED_JSON")"
  fi
  printf 'bash %s' "$(shq "$script")"
  for arg in "$@"; do printf ' %s' "$(shq "$arg")"; done
}

codex_relaunch() (
  local codex_attempt="" codex_line codex_retry codex_trial_fields="" rc codex_from_cli="${9:-codex}" select=deliver
  codex_trial_preflight || { echo 'failed launch-config'; return 1; }
  trap codex_cleanup_attempt EXIT
  # Claude からの切り替え（#2117）には保存したアカウントが無いので、launch と同じく選び直す
  [ "$codex_from_cli" = codex ] || select=start
  codex_prepare_attempt "$1" "$select"
  rc=$?
  case "$rc" in
    0) ;;
    2) echo 'failed saved-account'; return 1 ;;
    *) echo 'failed launch-config'; return 1 ;;
  esac
  if [ "$codex_from_cli" = codex ]; then
    codex_retry="$(codex_dispatch_hint reply --relaunch --as "$5" "$6" "$7" "$8")"
  else
    codex_retry="$(codex_dispatch_hint reply --relaunch --cli codex --as "$5" "$6" "$7" "$8")"
  fi
  # Claude からの切り替えは、端末を閉じる直前に元の Claude の記録で止まりを確かめ直す（#2117）
  codex_launch_attempt "$1" "$2" deliver "$3" "$4" "${10-}" "${11-}"
)

codex_launch_attempt() {
  local rec="$1" wt="$2" mode="$3" text="$4" prompt="$5" recheck_key="${6-}" recheck_expected="${7-}"
  local result handle record rc saved_account=""
  if [ -n "${codex_trial_fields:-}" ]; then
    local repo number suffix
    repo="$(es_get "$rec" repo)" && number="$(es_get "$rec" number)" || return 1
    suffix="$(printf '\n%s\nrecord_url=https://github.com/%s/issues/%s\n%s\n実読込 dev-workflow plugin root の references/codex-trial-start.md を読み、環境確認、固定照合、開始時の版検査、委譲の順に進む。' \
      "$codex_trial_fields" "$repo" "$number" \
      '環境変数は `printenv` / `env` で読まず、`echo "${名前:-unset}"` で 1 つずつ読む。')"
    if [ "$mode" = start ]; then text+="$suffix"; else prompt+="$suffix"; fi
  fi
  if [ "$mode" = deliver ]; then saved_account="$(es_get "$rec" codex_account)"; fi
  if [ "$mode" = start ]; then
    result="$(launcher start "$wt" "$codex_line" "$text" "$prompt")"
    rc=$?
  else
    if [ -n "$recheck_key" ]; then
      switch_recheck "$rec" "$recheck_key" "$recheck_expected"
      case $? in
        0) ;;
        2) echo 'skipped not-stopped'; return 2 ;;
        *) echo 'failed state-unreadable'; return 1 ;;
      esac
    fi
    result="$(launcher deliver "$wt" 1 "$text" "$codex_line" "$prompt")"
    rc=$?
  fi
  case "$result" in
    started\ *|relaunched\ *) handle="${result#* }" ;;
    *) printf '%s\n' "$result"; return 1 ;;
  esac
  [ "$rc" -eq 0 ] && [ -n "$handle" ] || { echo "failed terminal $handle"; return 1; }
  local real_wt
  real_wt="$(cd "$wt" && pwd -P)" || { echo "failed launch-identity $handle"; return 1; }
  record="$(jq -ces --arg wt "$real_wt" --arg home "${codex_home-}" --arg account "$saved_account" '
    select(length == 2) | .[0] as $s | .[1] as $d
    | select($d.worktree == $wt and $d.home == $s.home and ($home == "" or $s.home == $home))
    | select(($account == "" or $s.account == $account) and ($s.account | test("^[A-Za-z0-9-]{1,32}$"))
      and ($s.home | startswith("/")) and ($s.plugin_root | startswith("/"))
      and ($s.fingerprint | test("^sha256:[a-f0-9]{64}$"))
      and ($d.thread | test("^[a-f0-9]{8}(-[a-f0-9]{4}){3}-[a-f0-9]{12}$")))
    | {codex_account:$s.account, codex_home:$s.home, codex_plugin_root:$s.plugin_root,
       codex_plugin_fingerprint:$s.fingerprint, codex_thread_id:$d.thread}' \
    "$codex_attempt/selection.json" "$codex_attempt/delivery.json")" || { echo "failed launch-identity $handle"; return 1; }
  # 記録の CLI は起動前の CLI で確かめ、起動し直せたときだけ codex に書き換える（Claude からの切り替え。#2117）
  es_modify "$rec" 'select(.worktree == $wt and (.child_cli // "claude") == $from
    and (.session // "") == $old and (.codex_thread_id // "") == $thread)
    | . + $identity | .child_cli = "codex" | .session = $handle | .worktree = $real_wt | .launch_failed = ""' \
    --argjson identity "$record" --arg wt "$wt" --arg real_wt "$real_wt" --arg handle "$handle" \
    --arg from "${codex_from_cli:-codex}" \
    --arg old "${codex_handle-}" --arg thread "${codex_thread-}" >/dev/null \
    || { echo "failed state-save $handle"; return 1; }
  printf '%s\n' "$result"
}

# 同時に枠を使う子の上限を決める（launch と max-parallel が共用）。結果は max_par（数）と max_par_src
# （出どころ）に入れる。EPIC_DISPATCH_MAX_PARALLEL の値が誤っていれば stderr に理由を出して 1 を返す。
# sysctl は PATH で引く（テストのスタブを効かせるため。絶対パスで呼ばない）
max_par=""; max_par_src=""
max_parallel_setup() {
  if [ -n "${EPIC_DISPATCH_MAX_PARALLEL+set}" ]; then
    max_par="$EPIC_DISPATCH_MAX_PARALLEL"
    if ! is_num "$max_par" || [ "$(( 10#$max_par ))" -lt 1 ]; then
      echo "EPIC_DISPATCH_MAX_PARALLEL must be an integer of 1 or more: $max_par" >&2
      return 1
    fi
    max_par="$(( 10#$max_par ))" max_par_src="EPIC_DISPATCH_MAX_PARALLEL"
    return 0
  fi
  local bytes kb gib=""
  bytes="$(sysctl -n hw.memsize 2>/dev/null)" || bytes=""
  if is_num "$bytes"; then
    gib=$(( bytes / 1073741824 ))
  else
    kb="$(awk '$1 == "MemTotal:" { print $2; exit }' "${EPIC_DISPATCH_MEMINFO_FILE:-/proc/meminfo}" 2>/dev/null)" || kb=""
    is_num "$kb" && gib=$(( kb / 1048576 ))
  fi
  if [ -z "$gib" ]; then
    echo "physical memory not readable (sysctl -n hw.memsize, ${EPIC_DISPATCH_MEMINFO_FILE:-/proc/meminfo}); max parallel defaults to 2" >&2
    max_par=2 max_par_src="default; physical memory not readable"
    return 0
  fi
  max_par=$(( gib / 4 ))
  [ "$max_par" -ge 1 ] || max_par=1
  max_par_src="physical memory ${gib} GiB"
}

cmd_max_parallel() {
  [ "$#" -eq 0 ] || usage
  max_parallel_setup || usage
  echo "$max_par"
}

# --- 別のリポジトリの子の clone・Orca のリポジトリ・書き込み権の解決（cmd_launch が使う） ---

# EPIC_DISPATCH_CLONES（<owner>/<repo>=<絶対パス> を改行か ; で区切る）から <repo> の候補のパスを 1 行 1 件で出す。
# 絶対パスでない項目は無かったことにして stderr に出す
clones_env_candidates() {
  local repo="$1" item left right
  printf '%s\n' "${EPIC_DISPATCH_CLONES-}" | tr ';' '\n' | while IFS= read -r item; do
    item="${item#"${item%%[![:space:]]*}"}"; item="${item%"${item##*[![:space:]]}"}"
    [ -n "$item" ] || continue
    case "$item" in *=*) ;; *) echo "EPIC_DISPATCH_CLONES: ignoring an item without '=': $item" >&2; continue ;; esac
    left="$(es_lower "${item%%=*}")"; right="${item#*=}"
    case "$right" in
      /*) ;;
      *) echo "EPIC_DISPATCH_CLONES: ignoring $left: the path is not absolute: $right" >&2; continue ;;
    esac
    [ "$left" = "$repo" ] && printf '%s\n' "$right"
  done
}

# 標準入力のパスのうち、origin が <repo> を指すものを重複なしで出す
clone_matches() {
  local want="$1" p url got seen="|"
  while IFS= read -r p; do
    [ -n "$p" ] || continue
    [ "$p" = / ] || p="${p%/}"
    case "$seen" in *"|$p|"*) continue ;; esac
    seen="$seen$p|"
    url="$(git -C "$p" remote get-url origin 2>/dev/null)" || continue
    got="$(es_repo_from_url "$url")" || continue
    [ "$got" = "$want" ] && printf '%s\n' "$p"
  done
  return 0
}

# 起動部品に登録された clone の一覧（repos。1 行 1 件の {"id","path"}）を 1 回の launch で 1 回だけ読む
# （LAUNCHER_REPOS に入れる。読めなければ空）
LAUNCHER_REPOS=""; LAUNCHER_REPOS_READ=0
launcher_repos_load() {
  [ "$LAUNCHER_REPOS_READ" -eq 0 ] || return 0
  LAUNCHER_REPOS_READ=1
  LAUNCHER_REPOS="$(launcher repos)" || LAUNCHER_REPOS=""
}

# 別のリポジトリ <repo>（小文字の <owner>/<repo>）の clone・Orca のリポジトリ・書き込み権・既定ブランチを解決する。
# 結果は XR_CODE（ok か失敗の理由: no-clone / ambiguous-clone / 部品の unregistered の語（Orca は not-in-orca） / permission-lookup-failed / no-push /
# base-lookup-failed）・XR_CLONE・XR_ID（Orca のリポジトリの id）・XR_BASE（既定ブランチ）に入れる。
# 1 回の launch の中で同じリポジトリは 1 回だけ解決する（結果と stderr の案内は最初の 1 回）
XR_CODE=""; XR_CLONE=""; XR_ID=""; XR_BASE=""

# 文字列をシェル変数名に使える 16 進の列にする（バイトごとに 2 桁。a/b-c と a-b/c のような名前も別の値になる）。
# 連想配列は bash 4 からなので使わない（macOS の /bin/bash 3.2 でも動かす）
var_key() { printf '%s' "$1" | od -An -tx1 | tr -d ' \n'; }

xrepo_resolve() {
  local repo="$1" key var cached found cnt resp acct
  key="$(var_key "$repo")"
  var="XRC_$key"
  cached="${!var-}"
  if [ -n "$cached" ]; then
    IFS='|' read -r XR_CODE XR_CLONE XR_ID XR_BASE <<EOF
$cached
EOF
    return 0
  fi
  XR_CODE=ok; XR_CLONE=""; XR_ID=""; XR_BASE=""
  found="$(clones_env_candidates "$repo" | clone_matches "$repo")"
  cnt="$(printf '%s' "$found" | grep -c .)"
  if [ "$cnt" -eq 0 ]; then
    launcher_repos_load
    if [ -n "$LAUNCHER_REPOS" ]; then
      found="$(printf '%s\n' "$LAUNCHER_REPOS" | jq -r '.path | select(. != "")' | clone_matches "$repo")"
      cnt="$(printf '%s' "$found" | grep -c .)"
    fi
  fi
  if [ "$cnt" -ge 2 ]; then
    XR_CODE=ambiguous-clone
    echo "more than one clone of $repo matches (set EPIC_DISPATCH_CLONES to pick one):" >&2
    printf '%s\n' "$found" | sed 's/^/  /' >&2
  elif [ "$cnt" -eq 0 ]; then
    XR_CODE=no-clone
    {
      echo "no local clone of $repo was found. Tell launch where it is, once:"
      echo "  export EPIC_DISPATCH_CLONES='$repo=<absolute path of the clone>'"
      echo "If you have no clone yet:"
      echo "  git clone git@github.com:$repo.git <where you want it>"
    } >&2
  else
    XR_CLONE="$found"
    launcher_repos_load
    XR_ID="$(printf '%s\n' "$LAUNCHER_REPOS" | jq -r -s --arg p "$XR_CLONE" \
      '[.[] | select(.path == $p)] | .[0].id // empty' 2>/dev/null)"
    # 登録が無ければ、理由の語（Orca は not-in-orca）と登録の仕方は部品が出す
    # 登録の仕組みを持たない部品（tmux）は ok を返す。登録は要らないとして XR_ID は空のまま通す
    if [ -z "$XR_ID" ]; then
      XR_CODE="$(launcher unregistered "$XR_CLONE")"
      [ -n "$XR_CODE" ] || XR_CODE=unregistered
    fi
  fi
  if [ "$XR_CODE" = ok ]; then
    if ! resp="$(gh api "repos/$repo" 2>/dev/null)" \
      || ! printf '%s' "$resp" | jq -e '.permissions | type == "object"' >/dev/null 2>&1; then
      XR_CODE=permission-lookup-failed
    elif [ "$(printf '%s' "$resp" | jq -r '.permissions.push // false')" != true ]; then
      XR_CODE=no-push
    else
      XR_BASE="$(printf '%s' "$resp" | jq -r '.default_branch // empty')"
      [ -n "$XR_BASE" ] || XR_CODE="base-lookup-failed"
    fi
    if [ "$XR_CODE" != ok ]; then
      acct="$(gh api user --jq .login 2>/dev/null)" || acct="(unknown)"
      echo "$XR_CODE: gh api repos/$repo (authenticated as $acct)" >&2
    fi
  fi
  printf -v "$var" '%s|%s|%s|%s' "$XR_CODE" "$XR_CLONE" "$XR_ID" "$XR_BASE"
}

# --- launch: 触るファイルの重なり ---
# spec: dev-workflow-develop「launch は触る予定のファイルが重なる子を後回しにする」とそこから指す要件

# 子 issue の本文（標準入力）の「触るファイル」「触る範囲」の欄から、触る予定のパスを 1 行 1 件で出す。
# <子の issue 番号>。<番号>・<N>・<issue 番号>・<issue番号> はこの番号に置き換える（changes/<番号>.md を丸めると、
# 子ごとに別のファイルなのに全部の子と重なる）。`<issue 番号>` は空白を含むので語に分ける前に置き換える
ov_paths() {
  jq -Rrs --arg num "$1" '
    def section: gsub("\r"; "") | split("\n")
      | reduce .[] as $l ({level: 0, out: []};
          (($l | capture("^(?<h>#{1,6})[ \t]+(?<t>.*)$")) // null) as $h
          | if $h != null then
              (if .level > 0 and ($h.h | length) > .level then .
               elif ($h.t | test("^触る(ファイル|範囲)")) then .level = ($h.h | length)
               else .level = 0 end)
            elif .level > 0 then .out += [$l] else . end)
      | .out | join("\n");
    def norm: sub("[:：#].*$"; "") | sub("^(\\./)+"; "") | sub("(^|/)[^/]*[*?{<].*$"; "") | sub("/+$"; "");
    section | gsub("<(番号|N|issue ?番号)>"; $num) | gsub("https?://[^\\s　`、・,。()（）「」『』【】\\[\\]]+"; " ")
    | ([scan("`([^`\n]+)`")[0] | splits("[\\s　]+") | {w: ., dir: test("/")}]
       + [gsub("`[^`\n]+`"; " ") | splits("[\\s　、・,。()（）「」『』【】\\[\\]]+") | {w: ., dir: false}])
    | map(select((.w | test("^[/~]") or test("^[A-Za-z0-9-]+/[A-Za-z0-9._-]+#[0-9]")) | not)
          | .w |= norm
          | select(.w != "" and (.dir or (.w | test("\\.[A-Za-z0-9]{1,8}$")))) | .w)
    | unique | .[]' 2>/dev/null
}

# <パスの列> のうち <相手のパスの列> と重なるもの（一方の成分の並びが他方の連続した並びに現れる）をコンマ区切りで出す
ov_hits() {
  [ -n "$1" ] && [ -n "$2" ] || return 0
  printf '%s\n\n%s\n' "$1" "$2" | LC_ALL=C awk '
    !second && $0 == "" { second = 1; next }
    !second { p[++n] = $0; next }
    $0 != "" { y = "/" $0 "/"; for (i = 1; i <= n; i++) if (!(i in hit)) { x = "/" p[i] "/"
      if (index(y, x) || index(x, y)) hit[i] = 1 } }
    END { for (i = 1; i <= n; i++) if (i in hit) { printf "%s%s", sep, p[i]; sep = "," } }'
}

# 重なりの相手（同じ添字の配列。OV_UNREAD は 1 なら触るファイルを読めない子）
OV_COUNT=0; OV_REPO=(); OV_NUM=(); OV_API=(); OV_PLAN=(); OV_DIFF=(); OV_UNREAD=()
ov_add() {
  OV_REPO[OV_COUNT]="$1"; OV_NUM[OV_COUNT]="$2"; OV_API[OV_COUNT]="$3"
  OV_PLAN[OV_COUNT]="$4"; OV_DIFF[OV_COUNT]="$5"; OV_UNREAD[OV_COUNT]="$6"
  OV_COUNT=$(( OV_COUNT + 1 ))
}

# 子 issue（gh api のパス、stderr に書く名前[、stderr の行の末尾に足す語]）の触る予定のパス。
# 1 つも取れなければ stderr に出して 1
ov_plan() {
  local body plan=""
  body="$(gh api "$1" --jq .body)" && plan="$(printf '%s' "$body" | ov_paths "${1##*/}")"
  [ -n "$plan" ] || { echo "could not read the touched files of $2${3-}" >&2; return 1; }
  printf '%s\n' "$plan"
}

# 状態の記録 <rec> の子（gh api のパスは <api>）を、予定と commit 済みの差分を読んで重なりの相手に加える。
# worktree のディレクトリが無ければ、子は作業を続けられないので相手にせず（欄も差分も読まない）、記録を消す
# reap のコマンドを stderr に出す（記録は消さない。枠の数えは呼び出し側のまま）。差分を読めなければ読めない子に
# して stderr に出す（差分は欄の書き足しでは直らない）。予定だけを読めなければ差分だけで比べる。
# <エピックのリポジトリ> <rec> <api>
ov_add_record() {
  local rec="$2" api="$3" repo num label wt range plan="" diff unread=0 dead="${4-}"
  repo="$(es_lower "$(es_get "$rec" repo)")"; num="$(es_get "$rec" number)"
  label="$(ov_label "$1" "$repo" "$num")"
  wt="$(es_get "$rec" worktree)"; range="origin/$(es_get "$rec" base)...HEAD"
  if [ ! -d "$wt" ]; then
    echo "the worktree of $label is gone: $wt; not compared for overlap (remove the record with: epic-dispatch.sh reap $(es_get "$rec" child))" >&2
    return 0
  fi
  if diff="$(git -C "$wt" -c core.quotePath=false diff --name-only --no-renames "$range" 2>/dev/null)"; then
    # 死んだ子（#2167）は commit 済みの差分だけで比べ、差分も open の PR も無ければ相手にしない
    # （第 4 引数 dead:<PR 有り 1|無し 0>[:<PR 番号>]）。差分が空で open の PR があれば、その PR の変更ファイルと比べ、
    # PR のファイルを読めなければ比べられない子にする（重なりを確かめられないので後回しにされる）
    if [ -n "$dead" ]; then
      # 死んだ子は、ローカルの差分の有無にかかわらず、ブランチの open の PR 全件の変更ファイルを取り、ローカルの差分との和集合で比べる。
      # PR 番号の欠落・一覧や変更ファイルの取得の失敗は比べられない子にする
      local dpr dprnum="" prfiles prnums pn branch
      dpr="${dead#dead:}"; case "$dpr" in *:*) dprnum="${dpr#*:}"; dpr="${dpr%%:*}" ;; esac
      if [ "$dpr" = 1 ]; then
        branch="$(es_get "$rec" branch)"
        if [ -n "$dprnum" ] && prnums="$(gh pr list --repo "$repo" --head "$branch" --state open --json number,headRefName 2>/dev/null)" \
          && prnums="$(printf '%s' "$prnums" | jq -r --arg b "$branch" '.[] | select(.headRefName == $b) | .number' 2>/dev/null)"; then
          prnums="$(printf '%s\n%s\n' "$dprnum" "$prnums" | grep -E '^[0-9]+$' | sort -u)"
          for pn in $prnums; do
            if prfiles="$(gh api "repos/$repo/pulls/$pn/files" --paginate --jq '.[].filename' 2>/dev/null)"; then
              diff="$(printf '%s\n%s\n' "$diff" "$prfiles" | grep -v '^$' | sort -u)"
            else
              unread=1
            fi
          done
        else
          unread=1
        fi
        [ "$unread" = 0 ] || echo "could not read the files of the open PR of $label; not compared for overlap" >&2
      elif [ -z "$diff" ]; then
        return 0
      fi
    else
      plan="$(ov_plan "$api" "$label" "; comparing its committed changes only")" || plan=""
    fi
  else
    unread=1
    plan="$(ov_plan "$api" "$label")" || plan=""
    echo "could not diff the worktree of $label: $wt ($range)" >&2
  fi
  ov_add "$repo" "$num" "$api" "$plan" "$diff" "$unread"
}

# 出力に書く子の名前。エピックと同じリポジトリの子は番号、別のリポジトリの子は <owner>/<repo>#<番号>
ov_label() { if [ "$2" = "$1" ]; then printf '%s' "$3"; else printf '%s#%s' "$2" "$3"; fi; }

# すでに並列の子どうしの重なり（一方の差分と他方の予定か差分）を stderr に出す。<エピックのリポジトリ>
ov_warn_running() {
  local i j hits back
  for (( i = 0; i < OV_COUNT; i++ )); do
    for (( j = i + 1; j < OV_COUNT; j++ )); do
      [ "${OV_REPO[i]}" = "${OV_REPO[j]}" ] && [ "${OV_NUM[i]}" != "${OV_NUM[j]}" ] || continue
      hits="$(ov_hits "${OV_DIFF[i]}" "${OV_PLAN[j]}
${OV_DIFF[j]}")"
      back="$(ov_hits "${OV_DIFF[j]}" "${OV_PLAN[i]}")"
      hits="$hits${hits:+${back:+,}}$back"
      [ -z "$hits" ] || echo "overlap between running children: $(ov_label "$1" "${OV_REPO[i]}" "${OV_NUM[i]}") and $(ov_label "$1" "${OV_REPO[j]}" "${OV_NUM[j]}"): $hits" >&2
    done
  done
}

# 相手（gh api のパス <api>）の open の blocked_by に <repo> の <num> が直接あるか。読めなければ 1
ov_waits_for() {
  local out
  out="$(gh api "$1/dependencies/blocked_by" 2>/dev/null)" || return 1
  printf '%s' "$out" | jq -e --arg r "/repos/$2" --argjson n "$3" 'any(.[]; .state == "open" and .number == $n
    and ((.repository_url // "") | ascii_downcase | endswith($r)))' >/dev/null 2>&1
}

# 候補 <エピックのリポジトリ> <repo> <num> <api> を重なりの相手と突き合わせる。OV_REASON に後回しの理由
# （無ければ空）、OV_CPLAN に候補の予定、OV_CUNREAD に候補が読めない子なら 1 を入れる
OV_REASON=""; OV_CPLAN=""; OV_CUNREAD=0
ov_judge() {
  local i hits list=""
  OV_REASON=""; OV_CUNREAD=0
  OV_CPLAN="$(ov_plan "$4" "$(ov_label "$1" "$2" "$3")")" || OV_CUNREAD=1
  for (( i = 0; i < OV_COUNT; i++ )); do
    [ "${OV_REPO[i]}" = "$2" ] && [ "${OV_NUM[i]}" != "$3" ] || continue
    if [ "$OV_CUNREAD" -eq 1 ]; then
      hits=""
    elif [ "${OV_UNREAD[i]}" -eq 1 ]; then
      hits="=(unreadable)"
    else
      hits="$(ov_hits "$OV_CPLAN" "${OV_PLAN[i]}
${OV_DIFF[i]}")"
      [ -n "$hits" ] || continue
      hits="=$hits"
    fi
    # 候補の完了を待っている相手を理由に後回しにすると、どちらも進まなくなる
    ov_waits_for "${OV_API[i]}" "$2" "$3" && continue
    list="$list $(ov_label "$1" "${OV_REPO[i]}" "${OV_NUM[i]}")$hits"
  done
  [ -n "$list" ] || return 0
  if [ "$OV_CUNREAD" -eq 1 ]; then OV_REASON="files-unreadable$list"; else OV_REASON="overlap$list"; fi
}

# 枠を使っている子の数（in_use）・一覧（in_use_list）・記録ファイル（in_use_files）を、呼び出し側の変数に入れる。
# $1 = 親ワークツリー、$2 = 重なりの相手に足すエピックのリポジトリ（空なら足さない。in-use が読むだけのとき）
# 死んだ子の判定（#2167。<記録の JSON>）。記録に pane / pid は無いので、worktree の下を cwd に持つプロセス（lsof）・
# tmux のペイン・会話ログの最後の活動（EPIC_DISPATCH_DONE_IDLE_SEC 秒以内）のどれかが有れば生きているとみなす。
# dc_state に alive / dead / unknown（読めない情報があった）、dead のとき dc_pr（open の PR 有り 1・無し 0）と dc_reason を入れる。
# lsof が非 0 で終われば出力が部分的でも unknown。会話ログの活動時刻は保存された子 CLI で読み分け（Codex は record_log_json、
# Claude は last_activity）、時刻が取れなければ unknown。<記録の JSON> <記録のパス>
dead_child_check() {
  # 生きている根拠が 1 つでもあれば alive。根拠が無く、要る確認（プロセス・ペイン・ログ・PR）のどれかに失敗していれば unknown。
  # 全部確かめられて根拠が無いときだけ dead。1 つの確認の失敗や空の結果で打ち切らず、残りの根拠も見る。
  local rec="$1" rf="$2" wt branch repo out idle now act prs log cli fail=0
  dc_state=unknown dc_pr=0 dc_reason=""
  wt="$(printf '%s' "$rec" | jq -r '.worktree // empty')"
  [ -n "$wt" ] && [ -d "$wt" ] || return 0
  # 有効な cwd の行（n/...）が 1 件も無い出力は、確かめられなかったものとして扱う
  if command -v lsof >/dev/null 2>&1 && out="$(lsof -a -d cwd -F n 2>/dev/null)" && [[ $'\n'"$out" == *$'\n'n/* ]]; then
    if printf '%s\n' "$out" | awk -v w="$wt" 'substr($0,1,1)=="n" { p=substr($0,2); if (p==w || index(p, w "/")==1) f=1 } END { exit f?0:1 }'; then
      dc_state=alive; return 0
    fi
  else
    fail=1
  fi
  if command -v tmux >/dev/null 2>&1; then
    if out="$(LC_ALL=C tmux -u list-panes -a -F '#{pane_current_path}' 2>&1)" && [[ $'\n'"$out" == *$'\n'/* ]]; then
      if printf '%s\n' "$out" | awk -v w="$wt" '$0==w || index($0, w "/")==1 { f=1 } END { exit f?0:1 }'; then
        dc_state=alive; return 0
      fi
    else
      # -u は、C ロケールでも非 ASCII のパスを _ に置き換えさせないため（LC_ALL=C はエラー文の言語を固定する）
      # tmux のサーバーが無いと分かるときだけ「ペインは無い」。空の一覧やほかの失敗は確かめられなかったものにする
      case "$out" in
        *"no server running"*|*"(No such file or directory)"*) ;;
        *) fail=1 ;;
      esac
    fi
  fi
  idle="${EPIC_DISPATCH_DONE_IDLE_SEC:-1800}"; is_num "$idle" || idle=1800
  cli="$(es_child_cli "$rf" 2>/dev/null)" || cli=""
  act=""
  case "$cli" in
    codex)
      if log="$(record_log_json "$rf")"; then
        act="$(jq -er '.last_activity_epoch | select(. != null) | floor' <<< "$log" 2>/dev/null)" || act=""
      fi ;;
    claude)
      act="$(last_activity "$(transcript_dir "$wt")")" || act=""
      act="${act%% *}" ;;
  esac
  if is_num "$act"; then
    now="$(date +%s)"
    if [ $(( now - act )) -lt "$idle" ]; then dc_state=alive; return 0; fi
  else
    fail=1
  fi
  # ここまでで確かめられないものがあれば unknown に決まる。PR は読まない（区切りの PR だけがマージ済みの子で gh pr を呼ばない）
  [ "$fail" = 0 ] || return 0
  branch="$(printf '%s' "$rec" | jq -r '.branch // empty')"; repo="$(printf '%s' "$rec" | jq -r '.repo // empty')"
  prs="$(gh pr list --repo "$repo" --head "$branch" --state open --json number,headRefName 2>/dev/null)" || { dc_pr=0; return 0; }
  dc_pr="$(printf '%s' "$prs" | jq -r --arg b "$branch" '[.[]? | select(.headRefName == $b)] | if length > 0 then "1:\(.[0].number)" else "0" end' 2>/dev/null)" \
    && [ -n "$dc_pr" ] || { dc_pr=0; return 0; }
  dc_state=dead
  if [ "${dc_pr%%:*}" = 1 ]; then dc_reason="no process, open PR"; else dc_reason="no process, no PR"; fi
}

count_slots_in_use() {
  local parent="$1" erepo="$2" mode="${3-read}"
  # 枠を使っている子を状態の記録から数える。全エピックのディレクトリを横断し、parent_worktree が今のワークツリーの
  # 記録のうち、done・止まった印・閉じた子は数えない。state を読めない子と、ほかの読めない記録は 1 枠に数える
  local rf rec cst clabel capi cwt cstopped cdead new rc
  in_use=0 in_use_list="" in_use_files=" "
  for rf in "$ES_ROOT"/*/*.json; do
    [ -f "$rf" ] || continue
    if ! rec="$(es_read "$rf")"; then
      echo "unreadable state record (counted as in use): $rf" >&2
      in_use=$(( in_use + 1 )); in_use_list="$in_use_list $rf"; in_use_files="$in_use_files$rf "; continue
    fi
    printf '%s' "$rec" | jq -e --arg p "$parent" '.parent_worktree == $p and .status != "done"' >/dev/null 2>&1 || continue
    # 止まった子は枠を使わないが、差分がまだ起点に無いので重なりの相手にはする（worktree が空なら相手にもしない）
    cstopped=0
    case "$(printf '%s' "$rec" | jq -r '.stop')" in stopped|stopped-seen) cstopped=1 ;; esac
    cwt="$(printf '%s' "$rec" | jq -r '.worktree')"
    [ "$cstopped" -eq 0 ] || [ -n "$cwt" ] || continue
    clabel="$(printf '%s' "$rec" | jq -r 'if .repo == (.epic | split("#")[0]) then "#\(.number)" else .child end')"
    capi="$(issue_api "${clabel#\#}" "$rf")"
    cst="$(gh api "$capi" --jq .state)" || cst=""
    [ "$cst" = closed ] && continue
    # 死んだ子（#2167）: launch は止まった印と dead を書き、枠に数えない。in-use は書かずに (dead) と出すだけ
    cdead=""
    if printf '%s' "$rec" | jq -e '.dead != null and (.stop == "stopped" or .stop == "stopped-seen")' >/dev/null 2>&1; then
      dead_child_check "$rec" "$rf"
      if [ "$dc_state" = dead ]; then cdead="dead:$dc_pr"; else cdead="dead:1"; fi
      in_use_list="$in_use_list $clabel(dead)"
    elif [ "$cstopped" -eq 0 ] && [ "$cst" = open ] && printf '%s' "$rec" | jq -e '.status == "running" and ((.stop // "") == "")' >/dev/null 2>&1; then
      # 新しく死亡と判定するのは state が open と読めた子だけ（読めない子は下で 1 枠に数える）
      dead_child_check "$rec" "$rf"
      if [ "$dc_state" = dead ]; then
        if [ "$mode" = write ]; then
          new="$(es_modify "$rf" 'if .status == "running" and ((.stop // "") == "") then .stop = "stopped" | .dead = {at: $now, reason: $r} else empty end' --arg r "$dc_reason")"; rc=$?
          if [ "$rc" -eq 0 ]; then
            echo "marked ${clabel#\#} stopped (dead child: $dc_reason)" >&2
            cdead="dead:$dc_pr"; cstopped=1; rec="$new"
          fi
        else
          cdead="dead:$dc_pr"; cstopped=1
          in_use_list="$in_use_list $clabel(dead)"
        fi
      fi
    fi
    [ -z "$cwt" ] || [ -z "$erepo" ] || ov_add_record "$erepo" "$rf" "$capi" "$cdead"
    [ "$cstopped" -eq 0 ] || continue
    [ "$cst" = open ] || echo "could not read the state of $clabel; counting it as in use" >&2
    in_use=$(( in_use + 1 )); in_use_list="$in_use_list $clabel"; in_use_files="$in_use_files$rf "
  done
}

# in-use: launch と同じ数え方（全エピックのディレクトリを横断し、parent_worktree が今のワークツリーの記録）で枠の使用数を出す。
# launch を呼ばない起こし直しのターンで、同じ親ワークツリーの別エピックの子まで空きに数えるために使う（読むだけ）。
# stdout に `max parallel <上限>; in use <使用数>:<一覧>; free <空き>` の 1 行
cmd_in_use() {
  [ "$#" -eq 0 ] || usage
  max_parallel_setup || usage
  command -v jq >/dev/null 2>&1 || { echo "jq is not on PATH" >&2; exit 1; }
  local parent in_use=0 in_use_list="" in_use_files=" " free
  parent="$(git rev-parse --show-toplevel)" && [ -n "$parent" ] || { echo "git rev-parse failed" >&2; exit 1; }
  count_slots_in_use "$parent" ""
  free=$(( max_par - in_use )); [ "$free" -ge 0 ] || free=0
  echo "max parallel $max_par ($max_par_src); in use $in_use:$in_use_list; free $free"
}

cmd_launch() {
  local note="" base_opt="${EPIC_DISPATCH_BASE:-}" base child_cli=claude
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --note) [ "$#" -ge 2 ] || usage; note="$2"; shift 2 ;;
      --base) [ -n "${2-}" ] || usage; base_opt="$2"; shift 2 ;;
      --cli) [ "$#" -ge 2 ] || usage; child_cli="$2"; shift 2 ;;
      --*) usage ;;
      *) break ;;
    esac
  done
  [ "$#" -ge 2 ] || usage
  base="${base_opt:-main}"
  local epic="$1"; shift
  is_num "$epic" || { echo "not an issue number: $epic" >&2; usage; }
  check_children "$@"
  case "$child_cli" in claude|codex) ;; *) echo "--cli must be claude or codex" >&2; usage ;; esac
  agent_setup "$epic" "$child_cli" || usage
  agent_warn
  max_parallel_setup || usage
  if [ -n "${EPIC_DISPATCH_PARENT_EPIC-}" ]; then
    echo "this session is a child of epic #$EPIC_DISPATCH_PARENT_EPIC (EPIC_DISPATCH_PARENT_EPIC); child epics are not expanded here" >&2
    exit 1
  fi

  launcher_env_check || usage
  pick_launcher
  launcher available || exit 1
  command -v jq >/dev/null 2>&1 || { echo "jq is not on PATH" >&2; exit 1; }
  local codex_guards codex_comparison codex_attempt="" codex_line codex_retry codex_trial_fields=""
  if [ "$child_cli" = codex ]; then
    trap codex_cleanup_attempt EXIT
    codex_trial_preflight || exit 1
    codex_hook_preflight || exit 1
    codex_comparison_preflight || exit 1
  fi

  local current repo parent list erepo lname="$LAUNCHER_NAME" lname_label=Orca
  [ "$lname" = tmux ] && lname_label=tmux
  if [ -n "$PICKED_HERE" ]; then current="$PICKED_HERE"; else current="$(launcher here)" || exit 1; fi
  repo="$(printf '%s' "$current" | jq -r '.repo_id // empty')"
  # Orca の部品の repo_id は子を作るリポジトリを指す値で、空では進めない。tmux の部品は repo_id を持たない（空が正常）
  if [ "$lname" = orca ]; then
    [ -n "$repo" ] || { echo "orca worktree current --json has no repoId" >&2; exit 1; }
  fi
  parent="$(git rev-parse --show-toplevel)" && [ -n "$parent" ] || { echo "git rev-parse failed" >&2; exit 1; }
  # 起動し直した子のセッション（環境変数が無い）でも、子ワークツリーを作らず、今のワークツリーの issue も書き換えない。
  # 今のワークツリーを worktree に持つ記録があれば子（fetch と set より前のここで止まる）
  local own
  own="$(es_find_by_worktree "$parent" | head -n 1)"
  if [ -n "$own" ]; then
    echo "this session is a child of epic $(es_get "$own" epic) (state record $own); child epics are not expanded here" >&2
    exit 1
  fi
  # 記録を書く先のエピックのリポジトリ（origin が読めなければ何も作らない。set より前に読む）
  erepo="$(es_epic_repo)" || exit 1
  # 親の clone の fetch は、エピックと同じリポジトリの子が 1 件以上あるときだけ（別のリポジトリの子だけなら、
  # --base に親のリポジトリに無いブランチを指定しても launch 全体が失敗しない）
  local has_same=0 a
  for a in "$@"; do
    es_parse_arg "$a"
    if [ -z "$ES_ARG_REPO" ] || [ "$ES_ARG_REPO" = "$erepo" ]; then has_same=1; break; fi
  done
  if [ "$has_same" -eq 1 ]; then
    git fetch origin "$base" >&2 || { echo "git fetch origin $base failed" >&2; exit 1; }
  fi
  launcher prepare "$parent" "$epic" || exit 1
  # 起動部品が知っている子のワークツリー（1 行 1 件の JSON。読めなければ部品が理由を出す）
  list="$(launcher list)" || exit 1

  local in_use=0 in_use_list="" in_use_files=" " free
  count_slots_in_use "$parent" "$erepo" write
  echo "max parallel $max_par ($max_par_src); in use $in_use:$in_use_list" >&2
  free=$(( max_par - in_use )); [ "$free" -ge 0 ] || free=0
  ov_warn_running "$erepo"

  local n num f cur prompt body out rc child cbranch handle sent failed=0 seen=" " stage hit own
  local crepo xrepo cbase crid cclone
  for n in "$@"; do
    es_parse_arg "$n"; num="$ES_ARG_NUM"
    case "$seen" in
      *" ${ES_ARG_REPO:-$erepo}#$num "*) echo "skipped $n"; continue ;;
    esac
    seen="$seen${ES_ARG_REPO:-$erepo}#$num "
    crepo="${ES_ARG_REPO:-$erepo}"; xrepo=0
    [ "$crepo" = "$erepo" ] || xrepo=1
    f="$(es_path "$erepo" "$epic" "$crepo" "$num")"
    own=0
    if [ -e "$f" ]; then
      if ! cur="$(es_read "$f")"; then
        echo "unreadable state record: $f" >&2
        echo "failed $n state-unreadable"; failed=1; continue
      fi
      # 作ったワークツリーがある記録は起動済み。worktree が空の記録（書いたあとで殺された）は上書きして作る
      if [ -n "$(printf '%s' "$cur" | jq -r '.worktree')" ]; then
        echo "skipped $n"; continue
      fi
      # この記録は上の枠の数えで使用中に入っていることがある。その子自身は空き枠をもう 1 つ減らさない
      case "$in_use_files" in *" $f "*) own=1 ;; esac
    fi
    # 別のリポジトリの子は、clone・部品のリポジトリ・書き込み権・既定ブランチを解決する（記録を書く前。
    # 失敗は記録も枠も使わない）。同じリポジトリの子は今のまま（起点は base、Orca のリポジトリは親と同じ）
    cbase="$base"; crid="$repo"; cclone=""
    if [ "$xrepo" -eq 1 ]; then
      xrepo_resolve "$crepo"
      if [ "$XR_CODE" != ok ]; then
        echo "failed $n $XR_CODE"; failed=1; continue
      fi
      cclone="$XR_CLONE"; crid="$XR_ID"; cbase="${base_opt:-$XR_BASE}"
    fi
    # 記録の無い Orca のワークツリー（この変更の前に起動した子）も起動済み。取り込みは adopt。
    # worktree が空の自分の記録があれば、一覧がちょうど 1 つのときに path と branch を書き足してから skipped にする
    if printf '%s' "$list" | jq -e -s --arg r "$crid" --arg n "$num" \
      'any(.[]; .repo_id == $r and .issue == $n)' >/dev/null 2>&1; then
      if [ -e "$f" ]; then
        hit="$(printf '%s' "$list" | jq -c -s --arg r "$crid" --arg n "$num" \
          '[.[] | select(.repo_id == $r and .issue == $n)] | if length == 1 then .[0] else empty end' 2>/dev/null)"
        if [ -n "$hit" ]; then
          if ! es_modify "$f" '.worktree = $w | .branch = $b' --arg w "$(printf '%s' "$hit" | jq -r '.path')" \
            --arg b "$(printf '%s' "$hit" | jq -r '.branch')" >/dev/null; then
            echo "could not write the worktree to the state record: $f" >&2
          # worktree を埋めた子は、この回の残りの子の重なりの相手にする（条件は上の枠の数えのループと同じ）
          elif printf '%s' "$cur" | jq -e --arg p "$parent" '.parent_worktree == $p and .status != "done"' >/dev/null 2>&1 \
            && [ "$(gh api "$(issue_api "$n")" --jq .state)" != closed ]; then
            ov_add_record "$erepo" "$f" "$(issue_api "$n")"
          fi
        fi
      fi
      echo "skipped $n"
      continue
    fi
    # 重なりの相手と触るファイルが重なるか、触るファイルを読めなければ、枠も記録も使わずに後回しにする
    # （worktree が空の自分の記録は残す）
    ov_judge "$erepo" "$crepo" "$num" "$(issue_api "$n")"
    if [ -n "$OV_REASON" ]; then
      echo "deferred $n $OV_REASON"; continue
    fi
    # 空き枠が無ければ作らず注意書きも投稿しない。create に進む子は結果によらず 1 枠を使う
    # （worktree が空の自分の記録が既に枠に入っているときは、その 1 枠を使う）
    if [ "$own" -eq 0 ]; then
      if [ "$free" -le 0 ]; then
        echo "deferred $n"; continue
      fi
      free=$(( free - 1 ))
    fi
    # 子のワークツリーを作る前に記録を書く（作成に失敗したら消す）
    if ! es_write "$f" "$(es_new_record "$erepo" "$epic" "$crepo" "$num" "$lname" "$parent" "" "" "$cbase" running "" "$child_cli")"; then
      echo "could not write the state record: $f" >&2
      echo "failed $n"; failed=1; continue
    fi
    if [ "$xrepo" -eq 1 ]; then
      prompt="$develop_cmd $crepo#$num （エピック #$epic の子。エピックのリポジトリ ${erepo}。親ワークツリー $parent から ${lname_label} で起動）"
      denylist_for "$erepo" "$epic" "$crepo" "$num"
      agent_cmd_for "$erepo#$epic"
      # 子の clone の origin から起点を取る（失敗したら記録を消して作らない）
      if ! git -C "$cclone" fetch origin "$cbase" >&2; then
        echo "git -C $cclone fetch origin $cbase failed" >&2
        rm -f "$f"
        echo "failed $n"; failed=1; continue
      fi
    else
      prompt="$develop_cmd #$num （エピック #$epic の子。親ワークツリー $parent から ${lname_label} で起動）"
      # 前の子が別のリポジトリの子でも、起動コマンドをエピックの番号だけに戻す
      denylist_for "$erepo" "$epic" "$crepo" "$num"
      agent_cmd_for "$epic"
      # 同じリポジトリの子は親と同じリポジトリに作る（部品に repo_id を渡さない）
      crid=""
    fi
    [ -n "$note" ] && prompt="$prompt $note"
    if [ "$child_cli" = codex ]; then
      if ! codex_prepare_attempt "$f" start; then
        codex_cleanup_attempt
        rm -f "$f"
        echo "failed $n launch-config"; failed=1; continue
      fi
      codex_retry="$(codex_dispatch_hint retry-start "$epic" "$n" "$prompt")"
    fi
    # 子のワークツリーを作る（部品の出力は {"path","branch"} の 1 行。1 = 作れなかった / 2 = パスを読めない）
    out="$(launcher create "$cclone" "$crid" "$num" "$cbase" "$parent")"
    rc=$?
    if [ "$rc" -eq 1 ] || { [ "$rc" -ne 0 ] && [ "$rc" -ne 2 ]; }; then
      codex_cleanup_attempt
      rm -f "$f"
      echo "failed $n"; failed=1; continue
    fi
    # 注意書きを子 issue に残す（起動し直したセッションにも届く）。このあとの失敗でワークツリーが
    # 残れば次の launch では skipped になるので、端末より前に投稿する。失敗しても起動は続ける
    if [ -n "$note" ]; then
      if [ "$xrepo" -eq 1 ]; then
        body="$(printf '親エピックからの注意書き: %s#%s\n\n%s' "$erepo" "$epic" "$note")"
        if ! gh issue comment "$num" -R "$crepo" --body "$body" >&2; then
          echo "note not posted to $crepo#$num. post it with the command below:" >&2
          echo "gh issue comment $num -R $crepo --body $(shq "$body")" >&2
        fi
      else
        body="$(printf '親エピックからの注意書き: #%s\n\n%s' "$epic" "$note")"
        if ! gh issue comment "$num" --body "$body" >&2; then
          echo "note not posted to #$num. post it with the command below:" >&2
          echo "gh issue comment $num --body $(shq "$body")" >&2
        fi
      fi
    fi
    child=""
    [ "$rc" -eq 0 ] && child="$(printf '%s' "$out" | jq -r '.path // empty' 2>/dev/null)"
    if [ -z "$child" ]; then
      codex_cleanup_attempt
      echo "no worktree path for #$num in orca worktree create --json" >&2
      es_modify "$f" '.launch_failed = "create"' >/dev/null || true
      echo "failed $n"; failed=1; continue
    fi
    cbranch="$(printf '%s' "$out" | jq -r '.branch // empty' 2>/dev/null)"
    es_modify "$f" '.worktree = $w | .branch = $b' --arg w "$child" --arg b "$cbranch" >/dev/null \
      || echo "could not write the worktree to the state record: $f" >&2
    # ワークツリーまで作れた子は、この回の残りの子の重なりの相手にする（作りたてで差分は無いので予定だけ）
    ov_add "$crepo" "$num" "$(issue_api "$n")" "$OV_CPLAN" "" "$OV_CUNREAD"
    # セッションを起動して最初の指示を送る（部品の出力は `started <session>` か `failed <段> [<session>]`）
    handle=""; stage=""
    if [ "$child_cli" = codex ]; then
      sent="$(codex_launch_attempt "$f" "$child" start "$prompt" "$num")"
      codex_cleanup_attempt
    else
      sent="$(launcher start "$child" "$agent_cmd" "$prompt" "$num")"
    fi
    case "$sent" in
      "started "*)
        handle="${sent#started }"
        [ "$child_cli" = codex ] || es_modify "$f" '.session = $s | .launch_failed = ""' --arg s "$handle" >/dev/null \
          || echo "could not write the session to the state record: $f" >&2
        echo "launched $n"; continue ;;
      "failed "*)
        stage="${sent#failed }"
        case "$stage" in *" "*) handle="${stage#* }"; stage="${stage%% *}" ;; esac ;;
      *) stage=terminal ;;
    esac
    # ワークツリーを作ったあとの失敗は記録を残し、段を書く（次の launch では skipped）
    es_modify "$f" '.launch_failed = $st | .session = $s' --arg st "$stage" --arg s "$handle" >/dev/null \
      || echo "could not write launch_failed to the state record: $f" >&2
    echo "failed $n"; failed=1
  done
  exit "$failed"
}

# The parent inspects the failed terminal before retrying in the recorded worktree.
cmd_retry_start() (
  [ "$#" -eq 3 ] && is_num "$1" && [ -n "$3" ] || usage
  local epic="$1" n="$2" prompt="$3" child_cli=codex
  check_children "$n"
  need_parent
  local rec wt sent stage handle="" epic_ref repo parent_epic codex_handle
  local codex_guards codex_comparison codex_attempt="" codex_line codex_retry codex_trial_fields=""
  child_record "$PARENT_TOP" "$n" || { echo "failed $n no-worktree"; return 1; }
  rec="$ES_HIT"
  codex_handle="$(es_get "$rec" session)"
  wt="$(es_get "$rec" worktree)"
  epic_ref="$(es_get "$rec" epic)"
  repo="$(es_get "$rec" repo)"
  if [ -z "$wt" ] || [ "${epic_ref##*#}" != "$epic" ] || [ "$(es_child_cli "$rec")" != codex ] ||
    [ -n "$(es_get "$rec" codex_thread_id)" ]; then
    echo "failed $n retry-state"; return 1
  fi
  case "$(es_get "$rec" launch_failed)" in
    terminal|ready|create) ;;
    *) echo "failed $n retry-state"; return 1 ;;
  esac
  LAUNCHER_NAME="$(es_get "$rec" launcher)"
  launcher_usable "$LAUNCHER_NAME" || { echo "failed $n launcher-unavailable"; return 1; }
  parent_epic="$epic"
  [ "$repo" = "${epic_ref%%#*}" ] || parent_epic="$epic_ref"
  denylist_for "${epic_ref%%#*}" "$epic" "$repo" "$(es_get "$rec" number)"
  trap codex_cleanup_attempt EXIT
  if ! codex_trial_preflight || ! agent_setup "$parent_epic" codex || ! codex_hook_preflight || ! codex_comparison_preflight ||
    ! codex_prepare_attempt "$rec" start; then
    echo "failed $n launch-config"; return 1
  fi
  codex_retry="$(codex_dispatch_hint retry-start "$epic" "$n" "$prompt")"
  if sent="$(codex_launch_attempt "$rec" "$wt" start "$prompt" "$n")"; then
    echo "launched $n"; return 0
  fi
  stage="${sent#failed }"
  case "$stage" in *" "*) handle="${stage#* }"; stage="${stage%% *}" ;; esac
  es_modify "$rec" '.launch_failed = $st | .session = $s' --arg st "$stage" --arg s "$handle" >/dev/null ||
    echo "could not write launch_failed to the state record: $rec" >&2
  echo "failed $n"; return 1
)

# CLI を切り替える前後で比べる止まりの組（#2117）。止まり・止まりの発言・受領した組・入力の世代・CLI・セッション・thread
SWITCH_KEY='{stop: (.stop // ""), stop_uuid: (.stop_uuid // ""), stop_turn: (.stop_turn // null),
  input: (.turn_input // null | if type == "object" then {generation, session_id} else . end),
  child_cli: (.child_cli // "claude"), session: (.session // ""), thread: (.codex_thread_id // "")}'

# CLI を切り替える直前に、最初の確かめのときと同じ止まりのままかを確かめ直す（<実記録> <最初の SWITCH_KEY> <expected>。#2117）。
# expected（受領した組）が空の旧記録でも、止まりの組を比べて再開や新しい入力を見つける。会話ログの進みと依存待ちの例外は
# 最初の確かめと同じ。Codex の記録は実記録の今の写しを REPLY_PROBE_DIR に取り直して同期し、実記録には書かない。
# 写す前の実記録を SWITCH_LIVE、同期した写しを SWITCH_SYNCED に残す。止まったままなら 0、変わっていれば 2、読めなければ 1
SWITCH_LIVE=""; SWITCH_SYNCED=""
switch_recheck() {
  local f="$1" json="" uuid
  SWITCH_LIVE="$(es_read "$1")" || return 1
  if [ "$(jq -r '.child_cli // "claude"' <<< "$SWITCH_LIVE")" = codex ]; then
    f="$REPLY_PROBE_DIR/recheck.json"
    printf '%s\n' "$SWITCH_LIVE" > "$f" || return 1
    sync_child "$f" || return 1
  fi
  SWITCH_SYNCED="$(es_read "$f")" || return 1
  [ "$(jq -c "$SWITCH_KEY" <<< "$SWITCH_SYNCED")" = "$2" ] || return 2
  case "$(jq -r '.stop // ""' <<< "$SWITCH_SYNCED")" in
    stopped|stopped-seen) ;;
    *) return 2 ;;
  esac
  if [ -n "$3" ]; then wait_received "$f" "$3" >/dev/null || return 2; fi
  uuid="$(jq -r '.stop_uuid // ""' <<< "$SWITCH_SYNCED")"
  if [ "$(jq -r '.stop // ""' <<< "$SWITCH_SYNCED")" = stopped-seen ] && [ -n "$uuid" ] && ! received_dependency_stop "$f"; then
    json="$(record_log_json "$f")" || json=""
    if [ -n "$json" ] && log_moved "$json" "$uuid"; then return 2; fi
  fi
  if [ "$(jq -r '.child_cli // "claude"' <<< "$SWITCH_SYNCED")" = codex ]; then
    [ -n "$json" ] || json="$(record_log_json "$f")" || return 1
    jq -e '.turn_ended' <<< "$json" >/dev/null || return 2
  fi
  return 0
}

# 子の端末に、送り手を付けた返事を届ける（<relaunch 0|1> <parent|owner> <epic> <child> <text>）。
# 子のワークツリーは、親のワークツリー（PARENT_TOP）の記録の worktree から読む。need_parent と agent_timeouts を
# 済ませてから呼ぶ。stdout に `sent <child>` / `relaunched <child>` / `failed <child> <理由>` の
# 1 行を出し、failed なら 1 を返す。orca 自身の出力は stderr。reply・notify-closed・wait --resolve が共用する。
# 6 つ目は wait --resolve が渡す受領した組（stop_turn）。7 つ目の closed_notify が 1（reply と notify-closed が渡す。
# wait --resolve の自動の判断は止まり 1 回に対するものなので渡さない）のときは、
# 送る直前の止まりの確かめ（stop の値・stop_turn・会話ログの進み）で止まっていないと決まっても skipped にせず、
# relaunch を 0 にして送り続ける（完了の促しは止まった印の有無によらず要る）。止まっていない子はターンの途中か
# 主が子のタブで会話中でありうるので、--relaunch を当てて端末を閉じ起動し直すと作業と会話を失わせる。
# relaunch が 0 なら deliver は端末があれば子のセッションの端末に送るだけで閉じない（0 個なら作る）。
# そうして止まっていない子に送り、送信の段（send）だけが失敗したら `skipped <child> busy` を出して 2 を返す（#1841）
deliver_reply() {
  local relaunch="$1" as="$2" epic="$3" n="$4" text="$5"
  local msg rec path res prompt json erefs=" " xrepo_epic="" expected="${6-}" closed_notify="${7-}" not_stopped=0
  child_record "$PARENT_TOP" "$n"
  case $? in
    0) ;;
    2) echo "failed $n ambiguous-worktree"; return 1 ;;
    3) echo "failed $n state-unreadable"; return 1 ;;
    *) echo "failed $n no-worktree"; return 1 ;;
  esac
  rec="$ES_HIT"
  local child_cli from_cli switching=0
  child_cli="$(es_child_cli "$rec")" || { echo "failed $n state-unreadable"; return 1; }
  from_cli="$child_cli"
  [ -z "$REPLY_CLI" ] || [ "$REPLY_CLI" = "$child_cli" ] || switching=1
  path="$(es_get "$rec" worktree)"
  [ -n "$path" ] || { echo "failed $n no-worktree"; return 1; }
  # Codex から切り替えるときは、止まりの確かめを記録の写し（cmd_reply が作る REPLY_PROBE_DIR）で行い、
  # 止まっていなくて skipped を返す子の記録を書き換えない。同期は Claude へ一時変更するときにあわせて書く（#2117）
  local live_rec="$rec"
  if [ "$switching" = 1 ] && [ "$from_cli" = codex ]; then
    { [ -n "$REPLY_PROBE_DIR" ] && cp "$rec" "$REPLY_PROBE_DIR/record.json"; } || { echo "failed $n state-unreadable"; return 1; }
    rec="$REPLY_PROBE_DIR/record.json"
  fi
  sync_child "$rec" || { echo "failed $n state-unreadable"; return 1; }
  # 切り替えるときは、最初に確かめた止まりの組を固定し、端末を変える直前に同じ組のままかを確かめ直す（#2117）
  local first_key=""
  if [ "$switching" = 1 ]; then
    first_key="$(es_read "$rec" | jq -c "$SWITCH_KEY")" && [ -n "$first_key" ] || { echo "failed $n state-unreadable"; return 1; }
  fi
  # 送る直前に、子がまだ止まっているかを確かめる（主が子のタブで答えて再開済みなら、重ねて送らない）。
  # 止まっていなければ送らず `skipped <child> not-stopped` を出して 2 を返す
  # closed_notify が 1 なら、止まっていない子は skipped にせず relaunch を 0 にして送る
  case "$(es_get "$rec" stop)" in
    stopped|stopped-seen) ;;
    *) if [ "$closed_notify" = 1 ]; then relaunch=0; not_stopped=1; else echo "skipped $n not-stopped"; return 2; fi ;;
  esac
  # 死亡印を付けた子（#2167）が再び動いていれば、送る直前に確かめ直し、起動し直さず今の端末へ送る。
  # 送れたら（生きていることと送信の成功で再開を確かめたとして）排他の中で死亡印と対応する止まった印を外し、枠と重なりの集計に戻す
  # closed_notify は上書きしない（wait --resolve は受領した組を渡し、止まりが変わった子を not-stopped で飛ばす）。
  # 送る前の止まりの組（stop_turn・stop_uuid）を控え、送信後はそれが同じときだけ印を外す（送信中の新しい止まりを消さない）
  # 死亡印（dead）と止まりの組は、生存確認より前に同じ 1 回の読み取りから控える（確認中に書き換わった値を拾わない）
  local revived=0 revived_turn="" dead_snap=""
  # 死亡印の有無を読めなければ、起動し直さず送りもせず読み取りの失敗を返す。死亡印があって生死を決めきれない（unknown）ときは、
  # 今の端末を閉じずにそこへ送り、印は外さない（起動し直すのは全部確かめて dead のときだけ）
  dead_snap="$(es_read "$rec" 2>/dev/null)" || dead_snap=""
  if [ -z "$dead_snap" ] || ! printf '%s' "$dead_snap" | jq -e 'type == "object"' >/dev/null 2>&1; then
    echo "failed $n state-unreadable"; return 1
  elif printf '%s' "$dead_snap" | jq -e '.dead != null' >/dev/null 2>&1; then
    revived_turn="$(printf '%s' "$dead_snap" | jq -c '{dead: .dead, turn: [.stop_turn, (.stop_uuid // "")]}')" || revived_turn=""
    dead_child_check "$dead_snap" "$rec"
    # 生きているか決めきれない子は --cli でも切り替えない（今の端末へ送らず閉じない。#2117）
    if [ "$dc_state" != dead ] && [ "$switching" = 1 ]; then
      echo "skipped $n not-stopped"; return 2
    fi
    if [ "$dc_state" = alive ] && [ -n "$revived_turn" ]; then
      revived=1 && relaunch=0
    elif [ "$dc_state" != dead ]; then
      relaunch=0
    fi
  fi
  # 親の判断として送るときは、受領した組（stop_turn）が今も有効な停止かを状態記録で確かめる（ログは読まない）。
  # stop_turn の無い旧記録と、切り替えない --as owner は今までどおり。CLI を切り替えるときは送り手によらず確かめる
  # （主が子のタブで答えて入力だけが記録された子の端末を閉じない。#2117）
  if [ -z "$expected" ] && { [ "$as" = parent ] || [ "$switching" = 1 ]; }; then
    expected="$(es_read "$rec" 2>/dev/null | jq -ce '.stop_turn | select(type == "object")' 2>/dev/null)" || expected=""
    if [ -n "$expected" ]; then
      if ! wait_received "$rec" "$expected" >/dev/null; then
        if [ "$closed_notify" = 1 ]; then relaunch=0; not_stopped=1; else echo "skipped $n not-stopped"; return 2; fi
      fi
    fi
  fi
  # 記録がまだ stopped-seen でも、子が mark resumed を呼ばず会話ログだけで先へ進んでいる（止まりの発言より新しい発言か
  # 入力がある）ことがある。会話ログを読めたときだけ、その子も再開済みとして送らない（読めなければ今までどおり送る）。
  # 状態記録で有効な依存待ちの停止は、会話ログの進みで止めない（pending-owner と同じ）。
  if [ -z "${6-}" ] && [ "$(es_get "$rec" stop)" = stopped-seen ] && [ -n "$(es_get "$rec" stop_uuid)" ] \
    && ! received_dependency_stop "$rec"; then
    json="$(record_log_json "$rec")" || json=""
    if [ -n "$json" ] && log_moved "$json" "$(es_get "$rec" stop_uuid)"; then
      if [ "$closed_notify" = 1 ]; then relaunch=0; not_stopped=1; else echo "skipped $n not-stopped"; return 2; fi
    fi
  fi
  if [ "$child_cli" = codex ]; then
    json="$(record_log_json "$rec")" || { echo "failed $n state-unreadable"; return 1; }
    if ! jq -e '.turn_ended' <<< "$json" >/dev/null; then
      if [ "$closed_notify" = 1 ]; then relaunch=0; not_stopped=1; else echo "skipped $n not-stopped"; return 2; fi
    fi
  fi
  # 切り替えは止まっている子にだけ行う。止まっていない子には今の端末へも送らない（#2117）
  if [ "$switching" = 1 ] && [ "$not_stopped" = 1 ]; then echo "skipped $n not-stopped"; return 2; fi
  # 実記録へはここで同期を書かない。Claude へ一時変更する直前の確かめ直しで、取り直した写しの同期を書く（#2117）
  rec="$live_rec"
  # ここから先は切り替え先の CLI で起動し直す（止まりの確かめまでは記録の CLI のログを読んだ）
  [ "$switching" = 0 ] || child_cli="$REPLY_CLI"
  if [ "$relaunch" = auto ]; then
    if [ "$child_cli" = codex ]; then
      relaunch="$(codex_decide_relaunch "$json")"
    else
      relaunch="$(decide_relaunch "$path" "$(es_get "$rec" stop_uuid)")"
    fi
  fi
  # 返事は記録の launcher の部品で届ける。その部品が使えない子だけ launcher-unavailable
  LAUNCHER_NAME="$(es_get "$rec" launcher)"
  launcher_usable "$LAUNCHER_NAME" || { echo "failed $n launcher-unavailable"; return 1; }
  # 起動し直すときに渡す禁止の一覧のコピーを書く（記録のエピックのリポジトリと子のリポジトリから）
  local rec_epic
  rec_epic="$(es_get "$rec" epic)"
  case "$rec_epic" in
    *"#"*) denylist_for "${rec_epic%%#*}" "${rec_epic##*#}" "$(es_get "$rec" repo)" "$(es_get "$rec" number)" ;;
    *) denylist_assign="" ;;
  esac
  # 記録の repo がエピックのリポジトリと違う子は、返事の頭・起動コマンド・起動し直しの指示にエピックのリポジトリを足す
  agent_setup "$epic" "$child_cli" || { echo "failed $n launch-config"; return 1; }
  xrepo_epic="$(es_get "$rec" epic)"
  if [ -n "$xrepo_epic" ] && [ "$(es_get "$rec" repo)" != "${xrepo_epic%%#*}" ]; then
    erefs="（${xrepo_epic%%#*}）"
    agent_cmd_for "$xrepo_epic"
  else
    xrepo_epic=""
  fi
  case "$as" in
    parent) msg="親エピック #$epic${erefs}の判断（主の承認ではない）: $text" ;;
    *) msg="主の返事（親エピック #$epic${erefs}経由）: $text" ;;
  esac
  if [ -n "$xrepo_epic" ]; then
    prompt="$develop_cmd $(es_get "$rec" repo)#$(es_get "$rec" number) （エピック #$epic の子。エピックのリポジトリ ${xrepo_epic%%#*}。返事を受けて起動し直し） $msg"
  else
    prompt="$develop_cmd $(child_label "$n") （エピック #$epic の子。返事を受けて起動し直し） $msg"
  fi
  # 部品がセッションの一覧を 1 回だけ読み、子のセッションへ送るか、閉じて起動し直すかを決める
  # （出力は sent / relaunched <session> / failed <理由> の 1 行）
  if [ -n "$expected" ] && ! wait_received "$rec" "$expected" >/dev/null; then
    if [ "$switching" = 1 ]; then echo "skipped $n not-stopped"; return 2; fi
    if [ "$closed_notify" = 1 ]; then relaunch=0; not_stopped=1; else echo "skipped $n not-stopped"; return 2; fi
  fi
  if [ "$child_cli" = codex ]; then
    local codex_home codex_thread codex_handle codex_turn=""
    codex_home="$(es_get "$rec" codex_home)"
    codex_thread="$(es_get "$rec" codex_thread_id)"
    codex_handle="$(es_get "$rec" session)"
    # Claude からの切り替えには Codex のターンが無い（読むのは Claude のログ）
    if [ "$switching" = 0 ]; then
      codex_turn="$(jq -er '.turn_id' <<< "$json")" || { echo "failed $n state-unreadable"; return 1; }
    fi
    if [ "$relaunch" = 1 ]; then
      local codex_guards codex_comparison
      if ! codex_hook_preflight || ! codex_comparison_preflight; then
        echo "failed $n launch-config"; return 1
      fi
      res="$(codex_relaunch "$rec" "$path" "$msg" "$prompt" "$as" "$epic" "$n" "$text" "$from_cli" "$first_key" "$expected")"
    else
      [ -n "$codex_handle" ] || { echo "failed $n no-session"; return 1; }
      res="$(launcher deliver "$path" 0 "$msg" "$agent_cmd" "$prompt")"
    fi
  else
    local switch_before=""
    if [ "$switching" = 1 ]; then
      # Claude の入力フックは記録の CLI が claude の子の入力だけを記録するので、端末に送る前に記録の CLI を claude にし
      # Codex 専用の欄を外す（送信の最中に走る初回の入力を記録させる）。起動し直しに失敗したら呼ぶ前の記録に戻す（#2117）。
      # 変える直前に止まりを確かめ直し、実記録が確かめたときのまま（止まり・入力世代・CLI・セッション）のときだけ、
      # 取り直した写しの同期とあわせて書き換える
      switch_recheck "$rec" "$first_key" "$expected"
      case $? in
        0) ;;
        2) echo "skipped $n not-stopped"; return 2 ;;
        *) echo "failed $n state-unreadable"; return 1 ;;
      esac
      switch_before="$SWITCH_LIVE"
      es_modify "$rec" "def k: $SWITCH_KEY; select(k == (\$live | k))
        | . + (\$synced | {turn_input, turn_state} | with_entries(select(.value != null)))
        | .child_cli = \"claude\" | with_entries(select(.key | startswith(\"codex_\") | not))" \
        --argjson live "$SWITCH_LIVE" --argjson synced "$SWITCH_SYNCED" >/dev/null
      case $? in
        0) ;;
        4) echo "skipped $n not-stopped"; return 2 ;;
        *) echo "failed $n state-save"; return 1 ;;
      esac
    fi
    res="$(launcher deliver "$path" "$relaunch" "$msg" "$agent_cmd" "$prompt")"
    if [ -n "$switch_before" ] && [[ "$res" != "relaunched "* ]]; then
      es_modify "$rec" '$old' --argjson old "$switch_before" >/dev/null \
        || echo "could not restore the state record before the switch: $rec" >&2
    fi
  fi
  case "$res" in
    sent)
      if [ "$revived" = 1 ]; then
        es_modify "$rec" 'if .dead != null and (.stop == "stopped" or .stop == "stopped-seen") and (.dead == $prev.dead) and ([.stop_turn, (.stop_uuid // "")] == $prev.turn) then del(.dead) | .stop = "" else empty end' --argjson prev "$revived_turn" >/dev/null \
          || echo "could not clear the dead mark of $(child_label "$n"): $rec" >&2
      fi
      echo "sent $n"; return 0 ;;
    # Claude からの切り替えで、端末を閉じる直前の確かめ直しで止まっていなかった（#2117）
    "skipped not-stopped") echo "skipped $n not-stopped"; return 2 ;;
    "relaunched "*)
      # 起動し直した子のセッションの端末を記録に残す（見張りの判定には使わない。書けなくても送信は成功）
      if [ "$switching" = 1 ] && [ "$child_cli" = claude ]; then
        # Claude への切り替えは、起動し直せたときだけ記録の CLI を変え、Codex 専用の欄を外す（#2117）
        es_modify "$rec" '.child_cli = "claude" | .session = $s | .launch_failed = ""
          | with_entries(select(.key | startswith("codex_") | not))' --arg s "${res#relaunched }" >/dev/null \
          || { echo "failed $n state-save"; return 1; }
      else
        [ "$child_cli" = codex ] || es_modify "$rec" '.session = $s' --arg s "${res#relaunched }" >/dev/null || echo "could not write the session to the state record: $rec" >&2
      fi
      echo "relaunched $n"; return 0 ;;
    "failed "*)
      local reason="${res#failed }"
      if [ "$child_cli" = codex ] && [ "$switching" = 0 ] && [ "$relaunch" = 1 ] && [[ "$reason" = *" "* ]]; then
        es_modify "$rec" 'select(.session == $old and .codex_thread_id == $thread)
          | .session = $s | .launch_failed = $stage' \
          --arg old "$codex_handle" --arg thread "$codex_thread" \
          --arg s "${reason#* }" --arg stage "${reason%% *}" >/dev/null || true
      fi
      # 止まっていない子への完了の促しで送信の段だけが失敗したら、ターンの途中で待ち行列に入ったもの（#1841）。
      # 文面はターンが終われば届くので失敗にしない
      if [ "$not_stopped" = 1 ] && [ "$reason" = send ]; then echo "skipped $n busy"; return 2; fi
      echo "failed $n $reason"; return 1 ;;
    *)
      if [ "$not_stopped" = 1 ]; then echo "skipped $n busy"; return 2; fi
      echo "failed $n send"; return 1 ;;
  esac
}

cmd_reply() {
  local relaunch=0 as=""
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --relaunch) relaunch=1; shift ;;
      --as) [ "$#" -ge 2 ] || usage; as="$2"; shift 2 ;;
      --cli)
        # 空文字も省略と区別して使い方の誤りにする（値は claude か codex だけ）
        [ "$#" -ge 2 ] || usage
        case "$2" in claude|codex) ;; *) echo "--cli must be claude or codex" >&2; usage ;; esac
        REPLY_CLI="$2"; shift 2 ;;
      --*) usage ;;
      *) break ;;
    esac
  done
  case "$as" in parent|owner) ;; *) echo "--as must be parent or owner" >&2; usage ;; esac
  # --cli は起動し直すときだけ、子の CLI を切り替える（#2117）。記録と同じ CLI なら --relaunch と同じ
  [ -z "$REPLY_CLI" ] || [ "$relaunch" -eq 1 ] || { echo "--cli needs --relaunch" >&2; usage; }
  [ "$#" -eq 3 ] || usage
  is_num "$1" || { echo "not an issue number: $1" >&2; usage; }
  check_children "$2"
  [ -n "$3" ] || { echo "the reply text must not be empty" >&2; usage; }
  agent_timeouts || usage
  need_parent
  if [ "$relaunch" -eq 0 ]; then
    is_num "${EPIC_DISPATCH_RELAUNCH_FORCE_TOKENS-150000}" || { echo "EPIC_DISPATCH_RELAUNCH_FORCE_TOKENS must be a non-negative integer" >&2; usage; }
    is_num "${EPIC_DISPATCH_RELAUNCH_IDLE_SEC-3600}" || { echo "EPIC_DISPATCH_RELAUNCH_IDLE_SEC must be a non-negative integer" >&2; usage; }
    relaunch=auto
  fi
  launchers_gate "$2"
  if [ -n "$REPLY_CLI" ]; then
    REPLY_PROBE_DIR="$(mktemp -d)" || { echo "could not create a temporary directory" >&2; exit 1; }
    trap 'rm -rf "$REPLY_PROBE_DIR"' EXIT
  fi
  # 止まっていない子（主が子のタブで答えて再開済み・owner-away の子を含む）にも捨てずに今の端末へ送る（closed_notify と同じ経路）
  deliver_reply "$relaunch" "$as" "$1" "$2" "$3" "" 1
  case $? in 0|2) exit 0 ;; *) exit 1 ;; esac
}

# 完了の印の無いまま completed で閉じた子に（止まった印の有無によらず）、完了報告と mark done を促す返事を送り、
# エピックに 1 行残す。止まっていない子に --relaunch を当てないのは deliver_reply（closed_notify）が決める。stdout に notified / unrecorded / skipped <理由> / failed <段> の 1 行。
# 止まっていない子への送信の段の失敗は skipped <child> busy（exit 0。エピックに投稿しない）
cmd_notify_closed() {
  local relaunch=0
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --relaunch) relaunch=1; shift ;;
      --*) usage ;;
      *) break ;;
    esac
  done
  [ "$#" -eq 2 ] || usage
  is_num "$1" || { echo "not an issue number: $1" >&2; usage; }
  check_children "$2"
  local epic="$1" n="$2"
  agent_timeouts || usage
  need_parent
  local info state reason issue_url rec="" rrc api
  child_record "$PARENT_TOP" "$n"; rrc=$?
  [ "$rrc" -eq 0 ] && rec="$ES_HIT"
  api="$(issue_api "$n" "$rec")"
  if ! info="$(gh api "$api" --jq '[.state, (.state_reason // ""), .html_url] | join(" ")')"; then
    echo "could not read issue $(child_label "$n")" >&2
    echo "failed $n issue"; exit 1
  fi
  state="$(printf '%s' "$info" | awk '{print $1}')"
  reason="$(printf '%s' "$info" | awk 'NF == 3 {print $2}')"
  issue_url="$(printf '%s' "$info" | awk '{print $NF}')"
  case "$state" in
    closed) ;;
    open) echo "skipped $n not-closed"; exit 0 ;;
    *) echo "issue $(child_label "$n") state is not readable: $info" >&2; echo "failed $n issue"; exit 1 ;;
  esac
  [ "$reason" = completed ] || { echo "skipped $n not-completed"; exit 0; }
  case "$rrc" in
    0) ;;
    2) echo "failed $n ambiguous-worktree"; exit 1 ;;
    3) echo "failed $n state-unreadable"; exit 1 ;;
    *) echo "skipped $n no-worktree"; exit 0 ;;
  esac
  [ "$(es_get "$rec" status)" = "done" ] && { echo "skipped $n already-done"; exit 0; }
  launcher_usable "$(es_get "$rec" launcher)" || exit 1
  # 停止の記録は、信頼できる投稿者の最新の `子の停止: 主の返事待ち` のコメント（無ければ子 issue の URL）
  local url
  url="$(gh api "$api/comments" --paginate --jq \
    '.[] | select((.author_association == "OWNER" or .author_association == "MEMBER" or .author_association == "COLLABORATOR")
      and (((.body // "") | split("\n")[0] | rtrimstr("\r")) == "子の停止: 主の返事待ち")) | .html_url' 2>/dev/null \
    | awk 'NF { u = $0 } END { print u }')"
  [ -n "$url" ] || url="$issue_url"
  local text res line
  text="記録先の issue $(child_label "$n") は completed で閉じた。完了報告を書き、mark done で終える（停止の記録: ${url}）"
  res="$(deliver_reply "$relaunch" parent "$epic" "$n" "$text" "" 1)"
  case "$res" in
    "sent $n"|"relaunched $n") ;;
    "skipped $n busy") echo "$res"; exit 0 ;;
    *) echo "$res"; exit 1 ;;
  esac
  # エピックへの記録は送れたあとに残す（送る前に残すと、送れなかったときに送っていない判断が残る）
  local su
  su="$(es_get "$rec" stop_uuid)"
  line="親の判断: 子 $(child_label "$n") 通した — 記録先が completed で閉じたので、完了報告と mark done を促した ${su:+発言 $su }$url"
  if gh issue comment "$epic" --body "$line" >&2; then
    echo "notified $n"; exit 0
  fi
  repost_hint "$epic" "$line"
  echo "unrecorded $n"
  exit 0
}

# 今いるワークツリーを worktree に持つ自分の記録に印を付ける（done / waiting は status、stopped / resumed は stop）。
# 記録の number（<owner>/<repo>#<N> で渡したときは repo も）が引数と一致するときだけ書き、書けたら Orca の印へ写す
cmd_mark() {
  local kind="${1-}" n="${2-}" filter url=""
  if [ "$kind" = split-wait ]; then
    [ "$#" -eq 3 ] || usage
    url="$3"
    [[ "$url" =~ ^https://github\.com/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+/pull/[1-9][0-9]*$ ]] \
      || { echo "split-wait needs a pull request URL (https://github.com/<owner>/<repo>/pull/<N>): $url" >&2; usage; }
  else
    [ "$#" -eq 2 ] || usage
  fi
  case "$kind" in
    # 区切りの PR のマージ待ち（#2011）。今のターンの組と PR の URL を残す。送り手は問わない
    split-wait) filter='if (.turn_input | type) == "object" and (.turn_input.session_id | type) == "string"
      and (.turn_input.generation | type) == "number"
      then .split_wait = {url: $url, turn: (.turn_input | {generation, session_id})} else empty end' ;;
    done) filter='.status = "done"' ;;
    waiting) filter='.status = "waiting"' ;;
    stopped) filter='.stop = "stopped"' ;;
    resumed) filter='if .stop == "stopped" or .stop == "stopped-seen" then .stop = "resumed" else empty end' ;;
    *) usage ;;
  esac
  es_valid_arg "$n" || { echo "not an issue number or <owner>/<repo>#<number>: $n" >&2; usage; }
  local top found cnt f num repo rc
  if ! command -v jq >/dev/null 2>&1 || ! top="$(toplevel)" || [ -z "$top" ] || [ -z "$ES_ROOT" ]; then
    echo "skipped $n no-workspace"
    return 0
  fi
  found="$(es_find_by_worktree "$top")"
  if [ -z "$found" ]; then
    echo "skipped $n no-workspace"
    return 0
  fi
  cnt="$(printf '%s\n' "$found" | grep -c .)"
  if [ "$cnt" -gt 1 ]; then
    echo "more than one state record has this worktree ($top):" >&2
    printf '%s\n' "$found" >&2
    echo "failed $n"
    exit 1
  fi
  f="$found"
  es_parse_arg "$n"
  num="$(es_get "$f" number)"; repo="$(es_get "$f" repo)"
  if [ "$num" != "$ES_ARG_NUM" ] || { [ -n "$ES_ARG_REPO" ] && [ "$repo" != "$ES_ARG_REPO" ]; }; then
    echo "this worktree's state record is for ${repo}#${num}, not $n: $f" >&2
    echo "skipped $n not-linked"
    return 0
  fi
  es_modify "$f" "$filter" --arg url "$url" >/dev/null; rc=$?
  case "$rc" in
    0) ;;
    4) if [ "$kind" = split-wait ]; then echo "skipped $n no-turn"; else echo "skipped $n not-stopped"; fi; return 0 ;;
    *) echo "failed $n"; exit 1 ;;
  esac
  [ "$kind" = split-wait ] || mirror_state "$f" current "$kind"
  echo "marked $n $kind"
  return 0
}

# 投稿に失敗したコメントの、投稿し直しのコマンドを stderr に出す（<issue> <本文>）
repost_hint() {
  echo "comment not posted to #$1. post it again: gh issue comment $1 --body $(shq "$2")" >&2
}

# 子のワークツリー（<パス>）のトランスクリプトの置き場のディレクトリを出す。
# wait --resolve の起動し直しの判定と、wait --watch-done の完了の推定が使う
transcript_dir() {
  printf '%s/%s' "${CLAUDE_PROJECTS_DIR:-${CLAUDE_CONFIG_DIR:-$HOME/.claude}/projects}" "$(printf '%s' "$1" | sed 's/[^A-Za-z0-9]/-/g')"
}

# ワークツリー（<絶対パス>）の会話で最後にキャッシュを書いた行の有効期限を読む（#1324）。
# 置き場（transcript_dir）の直下の *.jsonl だけを読む（<セッション>/subagents/ は読まない）。使う行は type が assistant・
# entrypoint が cli ちょうど（対話の CLI のセッション。hook が SDK で起こしたセッションの sdk-py や claude -p の sdk-cli は、
# 親の有効期限と関係なく 5 分で書くことがあるので読まない。entrypoint の無い行も読まない）・isSidechain が true でない・
# timestamp が文字列・message.usage.cache_creation の ephemeral_5m_input_tokens と ephemeral_1h_input_tokens の和が正（数でない値は 0）の行のうち、timestamp が最も新しい 1 行。
# 判定できたら stdout に「<1h|5m> <その行の timestamp の epoch 秒>」を出して 0（1h の書き込みが正なら 1h、0 なら 5m）。
# epoch 秒は最後にキャッシュを書いた行の時刻で、最後のリクエストの時刻ではない（それが要るなら last_activity を使う）。
# 引数が空（置き場を求めると projects の直下を指す）・*.jsonl が無い・python3 が無い・使う行が無いときは何も出さずに 1。
# 第 2 引数に会話ログのファイルを渡すと、そのファイル 1 本だけを読む（止まった子への声かけの判定が本体のログだけを読むため）。
# 渡さないときは置き場の全ログを読む（wait の上限の既定が使う）。
# gh も LLM も呼ばず、stderr にも出さない。wait の上限の既定が使い、順番 2 の change が子のワークツリーに使う
cache_ttl_of() {
  [ -n "${1-}" ] || return 1
  local dir; dir="$(transcript_dir "$1")"
  if [ -n "${2-}" ]; then
    [ -f "$2" ] || return 1
  else
    ls "$dir"/*.jsonl >/dev/null 2>&1 || return 1
  fi
  command -v python3 >/dev/null 2>&1 || return 1
  DIR="$dir" ONLY_FILE="${2-}" python3 - <<'PY' 2>/dev/null
import datetime, glob, json, os
def num(v):
    return v if isinstance(v, (int, float)) and not isinstance(v, bool) and v > 0 else 0
best = None
for p in ([os.environ["ONLY_FILE"]] if os.environ.get("ONLY_FILE") else glob.glob(os.path.join(os.environ["DIR"], "*.jsonl"))):
    try:
        f = open(p, encoding="utf-8", errors="replace")
    except OSError:
        continue
    with f:
        for line in f:
            try:
                d = json.loads(line)
            except Exception:
                continue
            if not isinstance(d, dict) or d.get("type") != "assistant" or d.get("entrypoint") != "cli" or d.get("isSidechain") is True:
                continue
            ts = d.get("timestamp")
            if not isinstance(ts, str):
                continue
            msg = d.get("message")
            usage = msg.get("usage") if isinstance(msg, dict) else None
            cc = usage.get("cache_creation") if isinstance(usage, dict) else None
            if not isinstance(cc, dict):
                continue
            m5 = num(cc.get("ephemeral_5m_input_tokens"))
            h1 = num(cc.get("ephemeral_1h_input_tokens"))
            if m5 + h1 <= 0:
                continue
            try:
                t = datetime.datetime.fromisoformat(ts.replace("Z", "+00:00"))
            except ValueError:
                continue
            if t.tzinfo is None:
                t = t.replace(tzinfo=datetime.timezone.utc)
            if best is None or t.timestamp() > best[0]:
                best = (t.timestamp(), "1h" if h1 > 0 else "5m")
if best is None:
    raise SystemExit(1)
print(best[1], int(best[0]))
PY
}

# 本体の会話のログ 1 本のパスを出す（<置き場> <stop_uuid>）。決められなければ何も出さずに 1。
# 選び方（cli の assistant 行を持つ最新の 1 本。同時刻・stop_uuid が空・その uuid を持たないときは決めない）は
# child-log-read.py --main-log が持つ。声かけの判定と起動し直しの判定が使う
main_transcript() {
  command -v python3 >/dev/null 2>&1 || return 1
  python3 "$LAUNCHER_DIR/child-log-read.py" --main-log "$1" "${2-}" 2>/dev/null
}

# 通す返事を起動し直して送るかを決める（<子のワークツリーのパス> [<stop_uuid>]）。起動し直すなら 1、そのまま送るなら 0 を出す。
# 子の表（references/reply-after-idle.md）のとおり、会話量 >= 閾値 OR 経過時間 >= 閾値で起動し直す。
# compact_boundary の有無によらず、片方の計測失敗は他方を妨げない。両条件とも真と確認できなければ 0。
decide_relaunch() {
  local path="$1" uuid="${2-}" dir file last now measurement rc tokens
  local idle="${EPIC_DISPATCH_RELAUNCH_IDLE_SEC-3600}"
  local force="${EPIC_DISPATCH_RELAUNCH_FORCE_TOKENS-150000}"
  dir="$(transcript_dir "$path")"
  file="$(main_transcript "$dir" "$uuid")" || { echo 0; return 0; }
  measurement="$("${BASH_SOURCE[0]%/*}/subagent-context.sh" --file "$file" 2>/dev/null)"; rc=$?
  # exit 2 はサブエージェント用の上限超過。>= の判定には JSON の実測値を使う。
  if [ "$rc" -eq 0 ] || [ "$rc" -eq 2 ]; then
    tokens="$(printf '%s' "$measurement" | jq -r '.context_tokens // empty' 2>/dev/null)"
    if is_num "$tokens" && [ "$tokens" -ge "$force" ]; then
      echo 1; return 0
    fi
  fi
  command -v python3 >/dev/null 2>&1 || { echo 0; return 0; }
  last="$(FILE="$file" python3 - <<'PY' 2>/dev/null
import json, os, datetime
last = None
with open(os.environ["FILE"], encoding="utf-8") as f:
    for line in f:
        try:
            d = json.loads(line)
        except Exception:
            continue
        if isinstance(d, dict) and d.get("type") == "assistant" and isinstance(d.get("timestamp"), str):
            last = d["timestamp"]
if last is None:
    raise SystemExit(1)
print(int(datetime.datetime.fromisoformat(last.replace("Z", "+00:00")).timestamp()))
PY
)" || { echo 0; return 0; }
  is_num "$last" || { echo 0; return 0; }
  now="$(date +%s)"
  [ $((now - last)) -ge "$idle" ] && echo 1 || echo 0
}

codex_decide_relaunch() {
  local tokens last now
  tokens="$(jq -r '.request_input_tokens // empty' <<< "$1")"
  if is_num "$tokens" && [ "$tokens" -ge "${EPIC_DISPATCH_RELAUNCH_FORCE_TOKENS-150000}" ]; then
    echo 1; return 0
  fi
  last="$(jq -r '.request_epoch // empty' <<< "$1")"
  now="$(date +%s)"
  if is_num "$last" && [ $((now - last)) -ge "${EPIC_DISPATCH_RELAUNCH_IDLE_SEC-3600}" ]; then
    echo 1
  else
    echo 0
  fi
}

# トランスクリプトの置き場（<ディレクトリ>）の全部の .jsonl と、そのセッションのサブエージェントの
# トランスクリプト（<ディレクトリ>/<セッション>/subagents/*.jsonl）を通して、timestamp を持つ行（種類を問わない）の
# 最大値を「<epoch 秒> <元の文字列>」で出す。置き場の直下に .jsonl が無い・読めない・timestamp が 1 つも無い・
# python3 が無ければ 1
last_activity() {
  ls "$1"/*.jsonl >/dev/null 2>&1 || return 1
  command -v python3 >/dev/null 2>&1 || return 1
  DIR="$1" python3 - <<'PY' 2>/dev/null
import datetime, glob, json, os
best = None
for p in glob.glob(os.path.join(os.environ["DIR"], "*.jsonl")) + glob.glob(os.path.join(os.environ["DIR"], "*", "subagents", "*.jsonl")):
    with open(p, encoding="utf-8") as f:
        for line in f:
            try:
                d = json.loads(line)
            except Exception:
                continue
            if not isinstance(d, dict) or not isinstance(d.get("timestamp"), str):
                continue
            try:
                t = datetime.datetime.fromisoformat(d["timestamp"].replace("Z", "+00:00"))
            except ValueError:
                continue
            if t.tzinfo is None:
                t = t.replace(tzinfo=datetime.timezone.utc)
            if best is None or t.timestamp() > best[0]:
                best = (t.timestamp(), d["timestamp"])
if best is None:
    raise SystemExit(1)
print(int(best[0]), best[1])
PY
}

# wait --watch-done: 完了の印の無い子 1 件の完了を推定する（<子の引数> <記録のパス>）。
# 記録が running・親がまだ受けていない止まり（stopped）でない・トランスクリプトの最後の活動が EPIC_DISPATCH_DONE_IDLE_SEC 秒以上前・
# 子 issue が completed で閉じた・閉じてから EPIC_DISPATCH_DONE_IDLE_SEC 秒以上たった、のすべてなら、
# 排他の中で確かめ直して done と推定の項目を書く。親が受けた止まり（stopped-seen）の子も推定し、stop・stop_uuid は変えない。
# gh はローカルの条件を満たした子にだけ呼ぶ。gh の失敗と確かめ直しの外れは推定しない（失敗に数えない）。
# 戻り値 0 = 推定して書いた / 1 = 推定しない / 3 = 書けなかった（失敗したポーリングに数える）。
# gh と es_modify の stderr は呼び出し側（cmd_wait）の $errf に足す
infer_done() {
  local n="$1" f="$2" w facts last ts st state reason age log
  [ "$(es_get "$f" status)" = running ] || return 1
  [ "$(es_get "$f" stop)" = stopped ] && return 1
  w="$(es_get "$f" worktree)"
  [ -n "$w" ] || return 1
  if [ "$(es_child_cli "$f")" = codex ]; then
    log="$(record_log_json "$f")" || return 1
    facts="$(jq -er 'select(.turn_ended) | "\(.last_activity_epoch) \(.last_activity_at)"' <<< "$log")" || return 1
  else
    facts="$(last_activity "$(transcript_dir "$w")")" || return 1
  fi
  last="${facts%% *}"; ts="${facts#* }"
  is_num "$last" || return 1
  [ $(( $(date +%s) - last )) -ge "${EPIC_DISPATCH_DONE_IDLE_SEC-1800}" ] || return 1
  # 3 つ目は閉じてからの秒数（closed_at が無ければ空）
  st="$(gh api "$(issue_api "$n" "$f")" \
    --jq '[.state, (.state_reason // ""), (if .closed_at then (now - (.closed_at | fromdateiso8601) | floor | tostring) else "" end)] | join(" ")' \
    2>>"$errf")" || return 1
  read -r state reason age <<EOF_ST
$st
EOF_ST
  [ "$state $reason" = "closed completed" ] || return 1
  is_num "$age" || return 1
  [ "$age" -ge "${EPIC_DISPATCH_DONE_IDLE_SEC-1800}" ] || return 1
  es_modify "$f" 'if .status == "running" and .stop != "stopped"
    then .status = "done" | .done_inferred_at = $now | .done_inferred_last_activity = $ts else empty end' \
    --arg ts "$ts" >/dev/null 2>>"$errf"
  case $? in
    0) ;;
    4) return 1 ;;
    *) return 3 ;;
  esac
  mirror_state "$f" "$w" "done"
  echo "inferred done $n: issue closed as completed, no transcript activity since $ts" >&2
  return 0
}

# wait --resolve: 止まった子 1 件を判断のコマンドに渡し、結果どおりに送るか子 issue に残す
# （<epic> <child>）。need_parent と agent_timeouts を済ませてから呼ぶ。
# 戻り値 0 = 通して返事を送り、エピックに 1 行残した（出力から外す）/ 2 = 通して送ったが
# エピックに残せなかった（unrecorded）/ 1 = 主に上げる・親が動く・判断できなかった（stopped に残す。親が動くは
# 子 issue に `親の判断: 親の操作が要る` と送るはずだった返事を残し、子には送らない）。
# 「問いではない」は記録を resumed に戻して 0（親を起こさず、子にも issue にも何も送らない）
resolve_stopped() {
  local epic="$1" n="$2"
  local judge="${EPIC_DISPATCH_JUDGE:-$(dirname "$0")/stop-judge.sh}"
  local out rc l1 l2 l3 l4 reason="" reply="" url="" why="" res line body
  local head1="親の判断: 判断できなかった"
  local rec="" su="" stopjson turn check_rc
  stopjson="$STOP_DIR/$(var_key "$n")"
  child_record "$PARENT_TOP" "$n" || return 1
  rec="$ES_HIT"; su="$(es_get "$rec" stop_uuid)"
  # 受領した世代の有効な停止だけを判断へ渡す。明示的な reply の契約には適用しない。
  turn="$(wait_received "$rec")"; check_rc=$?
  case "$check_rc" in 0) ;; 3) return 1 ;; *) return 0 ;; esac
  # 状態記録の依存待ちの停止は、止まりの JSON の有無によらず判断へ渡さない（親の依存照合へ返す）。
  if received_dependency_stop "$rec"; then
    return 1
  fi
  # 依存待ちの終了は判断モデルへ渡さず、停止記録を保ったまま親の依存照合へ返す。
  # マーカーは合図だけで、登録・解消の証拠や実行する指示としては使わない。
  # フェンスの文脈を失わないよう、切り詰め前の全文で判定した結果を使う。
  if [ -e "$stopjson" ] && jq -e '.dependency_wait == true' "$stopjson" >/dev/null; then
    return 1
  fi
  # 会話ログを読めなかった止まりは JSON が無いので、引数を 2 つで呼ぶ
  if [ -e "$stopjson" ]; then
    out="$("$judge" "$epic" "$n" "$stopjson")"; rc=$?
  else
    out="$("$judge" "$epic" "$n")"; rc=$?
  fi
  # 判断中に子へ入力があった、または状態が無効になったら、判断全体を破棄する。
  wait_received "$rec" "$turn" >/dev/null; check_rc=$?
  case "$check_rc" in 0) ;; 3) return 1 ;; *) return 0 ;; esac
  l1="$(printf '%s\n' "$out" | sed -n 1p)"
  l2="$(printf '%s\n' "$out" | sed -n 2p)"
  l3="$(printf '%s\n' "$out" | sed -n 3p)"
  l4="$(printf '%s\n' "$out" | sed -n 4p)"
  # 停止の記録の URL は、判断の出力から読めたときだけ使う
  case "$l4" in "記録: "?*) url="${l4#記録: }" ;; esac
  case "$l2" in "理由: "*) reason="${l2#理由: }" ;; *) l2="" ;; esac
  case "$l3" in "返事: "*) reply="${l3#返事: }" ;; "返事:") ;; *) l3="" ;; esac
  if [ "$rc" -ne 0 ]; then
    why="判断のコマンドが exit $rc で終わった"
  elif [ -z "$l2" ] || [ -z "$l3" ] || [ -z "$url" ]; then
    why="判断の出力を 4 行の形で読めなかった"
  elif [ "$l1" = "判断: 主に上げる" ]; then
    body="$(printf '親の判断: 主に上げる\n止まりの発言: %s\n停止の記録: %s\n%s' "${su:-不明}" "$url" "$reason")"
    gh issue comment "$(child_ref "$n")" --body "$body" >&2 || repost_hint "$(child_ref "$n")" "$body"
    return 1
  elif [ "$l1" = "判断: 親が動く" ]; then
    # 通してよいが推奨が親の操作を含む。wait は操作をしないので子に送らず、親を stopped で起こす
    body="$(printf '親の判断: 親の操作が要る\n止まりの発言: %s\n停止の記録: %s\n%s\n送るはずだった返事: %s' \
      "${su:-不明}" "$url" "$reason" "${reply:-なし}")"
    gh issue comment "$(child_ref "$n")" --body "$body" >&2 || repost_hint "$(child_ref "$n")" "$body"
    return 1
  elif [ "$l1" = "判断: 問いではない" ]; then
    rc=3
    [ -z "$rec" ] || { stop_to_resumed "$rec" "$turn"; rc=$?; }
    # 4 は判断のあいだに止まりが外れていた場合で、戻すものが無い
    case "$rc" in
      0|4) printf '問いではない %s %s\n' "$n" "$reason" >&2; return 0 ;;
    esac
    why="判断は問いではないだが、記録を再開に戻せなかった"
  elif [ "$l1" != "判断: 通す" ]; then
    why="判断の出力の 1 行目が「判断: 通す」「判断: 主に上げる」「判断: 問いではない」「判断: 親が動く」のどれでもない"
  elif [ -z "$reply" ]; then
    why="判断は通すだが、返事の行が空"
  else
    wait_received "$rec" "$turn" >/dev/null; check_rc=$?
    case "$check_rc" in 0) ;; 3) return 1 ;; *) return 0 ;; esac
    res="$(deliver_reply auto parent "$epic" "$n" "$reply" "$turn")"
    case "$res" in
      # 送る直前に子が再開済みだった（主が子のタブで答えた）。送らず、エピックにも残さない
      "skipped $n not-stopped") return 0 ;;
      "sent $n"|"relaunched $n")
        # エピックへの記録は送れたあとに残す（送る前に残すと、送れなかったときに通していない判断が残る）
        line="親の判断: 子 $(child_label "$n") 通した — $reason 発言 ${su:-不明}"
        [ "$url" = なし ] || line="$line $url"
        if gh issue comment "$epic" --body "$line" >&2; then
          return 0
        fi
        repost_hint "$epic" "$line"
        return 2 ;;
    esac
    why="$(printf '返事を送れなかった: %s\n送るはずだった返事: %s' "$res" "$reply")"
    head1="親の判断: 通すが送れなかった"
  fi
  # 判断の出力そのものは公開の子 issue に貼らない（モデルの入力には gitignore 済みの配役表も入るので、
  # 出力に引用されうる）。見たいときのために stderr にだけ出す
  [ -n "$out" ] && printf 'judge output for #%s:\n%s\n' "$n" "$out" >&2
  body="$(printf '%s\n止まりの発言: %s\n停止の記録: %s\n%s' "$head1" "${su:-不明}" "${url:-不明}" "$why")"
  gh issue comment "$(child_ref "$n")" --body "$body" >&2 || repost_hint "$(child_ref "$n")" "$body"
  return 1
}

# Read-only eligibility check. TTL is the last write; request time includes cache
# hits. stop_at, or the stop comment when it is empty (not updated_at or a keepalive),
# anchors the limit (EPIC_DISPATCH_OWNER_WAIT_SEC, default 43200 s, the same as
# wait's long wait). A stop with stop_uuid needs no stop comment, and passes are
# matched by that uuid; a stop without one is matched by the stop comment's URL.
# Missing/ambiguous measurements fail closed without changing wait's exit reason.
keepalive_candidate() {
  local rec="$1" childcomments="$2" epiccomments="$3" now="$4" text="$5" wt ttl main="" reader=""
  wt="$(es_get "$rec" worktree)"
  [ -d "$wt" ] || { echo no-worktree; return 1; }
  # 本体の会話のログ 1 本だけで判定する（記録の session は端末のハンドルなのでログの選択に使わない）
  if [ "$(es_child_cli "$rec")" = codex ]; then
    reader="$LAUNCHER_DIR/codex-session-read.py"
  else
    main="$(main_transcript "$(transcript_dir "$wt")" "$(es_get "$rec" stop_uuid)")" || { echo no-transcript; return 1; }
    ttl="$(cache_ttl_of "$wt" "$main")" || { echo cache-unknown; return 1; }
    [ "${ttl%% *}" = 1h ] || { echo cache-unknown; return 1; }
    [ "${ttl#* }" -le "$now" ] 2>/dev/null || { echo cache-future; return 1; }
  fi
  REC="$rec" CHILD_COMMENTS="$childcomments" EPIC_COMMENTS="$epiccomments" \
    MAIN_LOG="$main" NOW="$now" KEEPALIVE_TEXT="$text" CODEX_READER="$reader" \
    OWNER_WAIT="$(num_or_default "${EPIC_DISPATCH_OWNER_WAIT_SEC-}" 43200)" \
    FORCE="${EPIC_DISPATCH_RELAUNCH_FORCE_TOKENS-150000}" IDLE="${EPIC_DISPATCH_RELAUNCH_IDLE_SEC-3600}" \
    python3 - <<'PY' 2>/dev/null
import datetime, glob, json, math, os, re, sys

def reject(reason="no-transcript"):
    # The reason word goes to stdout; the caller records it (spec: 声かけの判定結果は子の記録の keepalive に残す).
    print(reason)
    raise SystemExit(1)
def stamp(value):
    try:
        t = datetime.datetime.fromisoformat(value.replace("Z", "+00:00"))
        return (t if t.tzinfo else t.replace(tzinfo=datetime.timezone.utc)).timestamp()
    except (ValueError, TypeError, AttributeError):
        return None
def num(value):
    return value if isinstance(value, (int, float)) and not isinstance(value, bool) and math.isfinite(value) and value > 0 else 0
def text_of(c):
    if isinstance(c, str): return c
    if isinstance(c, list) and c and all(isinstance(b, dict) and b.get("type") == "text" for b in c):
        return "\n".join(str(b.get("text", "")) for b in c)
    return ""
def trusted(c):
    return isinstance(c, dict) and c.get("author_association") in ("OWNER", "MEMBER", "COLLABORATOR")
def pages(raw):
    result = []
    decoder = json.JSONDecoder()
    while raw.strip():
        page, end = decoder.raw_decode(raw.lstrip())
        if not isinstance(page, list): reject("gh-failed")
        result.extend(page)
        raw = raw.lstrip()[end:]
    return result

try:
    now = int(os.environ["NOW"])
    force, idle = os.environ["FORCE"], os.environ["IDLE"]
    codex_reader = os.environ["CODEX_READER"]
    if not force.isdecimal() or (not codex_reader and not idle.isdecimal()): reject("out-of-window")
    rec = json.load(open(os.environ["REC"]))
    if rec.get("stop") != "stopped-seen" or rec.get("status") == "done": reject("not-stopped")
    if rec.get("launch_failed"): reject("launch-failed")
    if not rec.get("session"): reject("no-session")
    child = pages(os.environ["CHILD_COMMENTS"])
    stops = [c for c in child if trusted(c) and c.get("body", "").splitlines()[:1] == ["子の停止: 主の返事待ち"]]
    stop = stops[-1] if stops else None
    uuid = rec.get("stop_uuid") or ""
    if codex_reader and not uuid: reject()
    if not uuid and stop is None: reject("expired")
    url = stop.get("html_url") if stop else None
    if not uuid and not url: reject("expired")
    stopped_at = stamp(rec.get("stop_at") or (stop or {}).get("created_at"))
    if stopped_at is None or not 0 <= now-stopped_at < int(os.environ["OWNER_WAIT"]): reject("expired")
    epic = pages(os.environ["EPIC_COMMENTS"])
    label = "#" + str(rec["number"]) if rec["repo"] == rec["epic"].split("#")[0] else rec["child"]
    for c in child + epic:
        if not trusted(c): continue
        body = c.get("body", "")
        lines = [line for line in body.splitlines() if line.startswith("親の判断: 子 " + label + " 通した")]
        if uuid:
            if any(re.search(" 発言 " + re.escape(uuid) + r"( |$)", line) for line in lines): reject("answered")
        elif url in body and (lines or (c in child and body.startswith("親の判断: 通した"))): reject("answered")
    if codex_reader:
        os.execv(sys.executable, [sys.executable, "-B", codex_reader, "--keepalive",
                os.environ["REC"], "stopped", str(now), os.environ["OWNER_WAIT"], force,
                os.environ["KEEPALIVE_TEXT"], str(math.ceil(stopped_at + int(os.environ["OWNER_WAIT"])))])
    # The main conversation's log was chosen by the caller (main_transcript); only that file is read.
    files = [os.environ["MAIN_LOG"]]
    last_request = None
    owner = question = None
    pending = False
    rows = []
    for line in open(files[0], encoding="utf-8"):
        try: d = json.loads(line)
        except ValueError: continue
        # child-log-read.py の read_rows と同じ読み方（辞書で、type が user・assistant・system・queue-operation の行だけ）
        if isinstance(d, dict) and d.get("type") in ("user", "assistant", "system", "queue-operation"): rows.append(d)
    def not_input(d, content, i):
        # Not the owner's reply (same reading as child-log-read.py is_notification / NOT_INPUT_PREFIXES / local_command):
        # background task notifications, ! lines and their output, and a command line Claude Code handled itself.
        origin = d.get("origin")
        if isinstance(origin, dict) and origin.get("kind") == "task-notification": return True
        st = content.lstrip()
        if st.startswith(("<task-notification", "<local-command-", "<bash-input>", "<bash-stdout>", "<bash-stderr>")): return True
        if "<command-name>" in st:
            for e in rows[i + 1:]:
                if not isinstance(e, dict) or e.get("type") == "queue-operation" or e.get("isSidechain"): continue
                if e.get("type") == "system": return e.get("subtype") == "local_command"
                m = e.get("message")
                following = text_of(m.get("content")) if isinstance(m, dict) else ""
                return e.get("type") == "user" and following.lstrip().startswith("<local-command-")
        return False
    for i, d in enumerate(rows):
        if not isinstance(d, dict) or d.get("isSidechain") or d.get("isMeta"): continue
        msg = d.get("message")
        if not isinstance(msg, dict): continue
        t = stamp(d.get("timestamp"))
        content = text_of(msg.get("content"))
        if d.get("type") == "user" and content.strip():
            if not_input(d, content, i): continue
            if content == os.environ["KEEPALIVE_TEXT"]:
                pending = True
            else:
                # Parent judgments count even though child-log's owner column
                # does not display them. A real answer must stop keepalives.
                if t is None: reject("answered")
                owner = t
                pending = False
        elif d.get("type") == "assistant":
            if content.strip():
                if pending:
                    # A malformed response resolves transport too. Display and
                    # stopped-seen remain governed by their existing contracts.
                    pending = False
                else:
                    question = t
            u = msg.get("usage")
            if d.get("entrypoint") != "cli" or d.get("isApiErrorMessage") or d.get("error") is not None or not isinstance(u, dict): continue
            tokens = sum(num(u.get(k)) for k in ("input_tokens", "cache_creation_input_tokens", "cache_read_input_tokens"))
            if tokens <= 0: continue
            if t is None or t > now: reject("out-of-window")
            if last_request is None or t >= last_request[0]: last_request = (t, tokens)
    if pending: reject("pending")
    if question is None: reject("no-question")
    if owner is not None and (owner > question or owner > stopped_at): reject("answered")
    if last_request is None: reject("out-of-window")
    t, tokens = last_request
    if tokens >= int(force): reject("too-large")
    if not 3000 <= now-t < min(3600, int(idle)): reject("out-of-window")
except (OSError, ValueError, KeyError, TypeError):
    reject()
PY
}

# Only a normal continuing poll calls this. Recheck local state and substantive
# input after remote reads, then use the launcher's own screen reobservation.
keepalive_child() {
  local n="$1" f wt name childcomments epiccomments epic repo enum text now out why turn child_cli uuid
  child_record "$PARENT_TOP" "$n" || return 0
  f="$ES_HIT"
  child_cli="$(es_child_cli "$f")" || return 0
  sync_child "$f" || { keepalive_note "$f" "skipped no-transcript"; return 0; }
  # 受領済みの返事待ちでなければ、作業待ちの別経路だけを見る（#1777。停止済み子の条件は流用しない）
  turn="$(wait_received "$f")" || { keepalive_background "$n" "$f"; return 0; }
  # 声かけは主の返事待ちだけ。依存待ちの停止には送らない。
  ! received_dependency_stop "$f" || { keepalive_note "$f" "skipped not-stopped"; return 0; }
  [ "$(es_get "$f" stop)" = stopped-seen ] || { keepalive_note "$f" "skipped not-stopped"; return 0; }
  [ "$(es_get "$f" status)" != "done" ] || { keepalive_note "$f" "skipped not-stopped"; return 0; }
  [ -z "$(es_get "$f" launch_failed)" ] || { keepalive_note "$f" "skipped launch-failed"; return 0; }
  [ -n "$(es_get "$f" session)" ] || { keepalive_note "$f" "skipped no-session"; return 0; }
  wt="$(es_get "$f" worktree)"; [ -d "$wt" ] || { keepalive_note "$f" "skipped no-worktree"; return 0; }
  name="$(es_get "$f" launcher)"
  case "$name" in orca|tmux) ;; *) keepalive_note "$f" "skipped unsupported-launcher"; return 0 ;; esac
  childcomments="$(gh api "$(issue_api "$n" "$f")/comments" --paginate)" || { keepalive_note "$f" "skipped gh-failed"; return 0; }
  epic="$(es_get "$f" epic)"; repo="${epic%#*}"; enum="${epic##*#}"
  epiccomments="$(gh api "repos/$repo/issues/$enum/comments" --paginate)" || { keepalive_note "$f" "skipped gh-failed"; return 0; }
  text="$(keepalive_text)" || return 0
  uuid="$(es_get "$f" stop_uuid)"
  now="$(date +%s)"
  why="$(keepalive_candidate "$f" "$childcomments" "$epiccomments" "$now" "$text")" \
    || { keepalive_note "$f" "skipped ${why:-no-transcript}"; return 0; }
  child_record "$PARENT_TOP" "$n" || return 0
  [ "$ES_HIT" = "$f" ] || return 0
  sync_child "$f" || { keepalive_note "$f" "skipped no-transcript"; return 0; }
  [ "$(es_get "$f" worktree)" = "$wt" ] || return 0
  [ "$(es_get "$f" launcher)" = "$name" ] || return 0
  why="$(keepalive_candidate "$f" "$childcomments" "$epiccomments" "$(date +%s)" "$text")" \
    || { keepalive_note "$f" "skipped ${why:-no-transcript}"; return 0; }
  wait_received "$f" "$turn" >/dev/null || { keepalive_note "$f" "skipped not-stopped"; return 0; }
  ! received_dependency_stop "$f" || { keepalive_note "$f" "skipped not-stopped"; return 0; }
  if [ "$child_cli" = codex ]; then
    [ "$uuid" = "$(es_get "$f" stop_uuid)" ] || { keepalive_note "$f" "skipped no-transcript"; return 0; }
    local eligible="${why#ok }"
    out="$(codex_keepalive_send "$f" "$name" "$wt" "$text" "${eligible% *}" "${eligible##* }")"
  else
    out="$(launcher_run "$name" keepalive "$wt" "$text")"
  fi
  case "$out" in
    sent) keepalive_note "$f" "sent" ;;
    skipped\ *) keepalive_note "$f" "$out" ;;
    *) echo "keepalive $n: ${out:-failed send}" >&2
       case "$out" in failed\ *) keepalive_note "$f" "$out" ;; *) keepalive_note "$f" "failed send" ;; esac ;;
  esac
  return 0
}

codex_keepalive_send() {
  local codex_home codex_thread codex_handle codex_turn="$5" codex_keepalive_deadline="${6-}"
  codex_home="$(es_get "$1" codex_home)"
  codex_thread="$(es_get "$1" codex_thread_id)"
  codex_handle="$(es_get "$1" session)"
  [ -n "$codex_home" ] && [ -n "$codex_thread" ] && [ -n "$codex_handle" ] \
    || { echo 'skipped no-transcript'; return 0; }
  launcher_run "$2" keepalive "$3" "$4"
}

# 作業待ちの子（#1777）への声かけ（<子> <記録>）。Stop が保存した background_wait・parent/startup の作業報告・
# Orca の登録セッションを記録で確かめ、turn_input.transcript_path の現行 CLI 1 本（keepalive_background_log）で、
# 最後の通常発言が同じ作業待ちの行と状態行であること・TTL 1h・最後の成功リクエストから 3000 以上 3600 秒未満・
# 初回開始から min(43200, EPIC_DISPATCH_OWNER_WAIT_SEC) 秒未満を確かめる。停止済み子の stop_uuid・停止コメント・
# 150k の除外は使わない。部品を呼ぶ直前に記録と会話を読み直し、どちらかが変わっていれば記録を書かずに見送る
# （同じポーリングで取り直して送らない）。Orca の画面の背景待機の許可はこの一呼び出しだけに渡す
keepalive_background() {
  local n="$1" f="$2" key key2 wt text now why why2 out eligible
  key="$(es_read "$f" 2>/dev/null | jq -ce "$WAIT_TURN_DEFS"'select(bg_turn) | bg_key' 2>/dev/null)" \
    || { keepalive_note "$f" "skipped not-stopped"; return 0; }
  [ -z "$(es_get "$f" launch_failed)" ] || { keepalive_note "$f" "skipped launch-failed"; return 0; }
  [ -n "$(es_get "$f" session)" ] || { keepalive_note "$f" "skipped no-session"; return 0; }
  wt="$(es_get "$f" worktree)"; [ -d "$wt" ] || { keepalive_note "$f" "skipped no-worktree"; return 0; }
  [ "$(es_get "$f" launcher)" = orca ] || { keepalive_note "$f" "skipped unsupported-launcher"; return 0; }
  text="$(keepalive_text background)" || return 0
  now="$(date +%s)"
  why="$(keepalive_background_log "$f" "$now" "$text")" || { keepalive_note "$f" "skipped ${why:-no-transcript}"; return 0; }
  if [ "$child_cli" != codex ]; then now="$(date +%s)"; fi
  child_record "$PARENT_TOP" "$n" || return 0
  [ "$ES_HIT" = "$f" ] || return 0
  sync_child "$f" || { keepalive_note "$f" "skipped no-transcript"; return 0; }
  key2="$(es_read "$f" 2>/dev/null | jq -ce "$WAIT_TURN_DEFS"'select(bg_turn) | bg_key' 2>/dev/null)" || return 0
  [ "$key2" = "$key" ] || return 0
  if [ "$child_cli" = codex ]; then now="$(date +%s)"; fi
  why2="$(keepalive_background_log "$f" "$now" "$text")" || return 0
  [ "$why2" = "$why" ] || return 0
  if [ "$child_cli" = codex ]; then
    eligible="${why2#ok }"
    out="$(codex_keepalive_send "$f" orca "$wt" "$text" "${eligible% *}" "${eligible##* }")"
  else
    out="$(KEEPALIVE_BG_ALLOW=1 launcher_run orca keepalive "$wt" "$text")"
  fi
  case "$out" in
    sent) keepalive_note "$f" "sent" ;;
    skipped\ *) keepalive_note "$f" "$out" ;;
    *) echo "keepalive $n: ${out:-failed send}" >&2
       case "$out" in failed\ *) keepalive_note "$f" "$out" ;; *) keepalive_note "$f" "failed send" ;; esac ;;
  esac
  return 0
}

# 作業待ちの会話の判定（<記録> <今の epoch 秒> <固定文>）。読取専用で、turn_input.transcript_path の 1 本だけを読み、
# sidechain / meta でない行のうち、発言と usage は sessionId が turn_input.session_id で entrypoint が cli の行だけを使う。
# 送れるなら stdout に `ok <行数> <バイト数>` を出して 0、送れなければ skipped の理由の語を出して 1
keepalive_background_log() {
  command -v python3 >/dev/null 2>&1 || { echo no-transcript; return 1; }
  if [ "$(es_child_cli "$1")" = codex ]; then
    python3 -B "$LAUNCHER_DIR/codex-session-read.py" --keepalive "$1" background "$2" \
      "$(num_or_default "${EPIC_DISPATCH_OWNER_WAIT_SEC-}" 43200)" 0 "$3" 2>/dev/null
    return $?
  fi
  REC="$1" NOW="$2" KEEPALIVE_TEXT="$3" \
    OWNER_WAIT="$(num_or_default "${EPIC_DISPATCH_OWNER_WAIT_SEC-}" 43200)" python3 - <<'PY' 2>/dev/null
import datetime, json, math, os, re

def reject(reason):
    print(reason)
    raise SystemExit(1)
def stamp(value):
    try:
        t = datetime.datetime.fromisoformat(value.replace("Z", "+00:00"))
        return (t if t.tzinfo else t.replace(tzinfo=datetime.timezone.utc)).timestamp()
    except (ValueError, TypeError, AttributeError):
        return None
def num(value):
    return value if isinstance(value, (int, float)) and not isinstance(value, bool) and math.isfinite(value) and value > 0 else 0
def blocks(msg):
    c = msg.get("content")
    if isinstance(c, str): return [{"type": "text", "text": c}]
    return [b for b in c if isinstance(b, dict)] if isinstance(c, list) else []
def text_of(msg):
    return "\n".join(str(b.get("text", "")) for b in blocks(msg) if b.get("type") == "text")

try:
    now = int(os.environ["NOW"])
    rec = json.load(open(os.environ["REC"]))
    inp, state = rec["turn_input"], rec["turn_state"]
    bg = state["background_wait"]
    started = stamp(bg["started_at"])
    # 基点は初回開始だけ（stop_at・更新時刻・声かけの時刻を使わない）。未来・不明・上限以上は送らない
    if started is None or not 0 <= now - started < min(43200, int(os.environ["OWNER_WAIT"])): reject("expired")
    path, sid = inp["transcript_path"], inp["session_id"]
    marker = "作業待ち: %s %s" % (bg["id"], bg["started_at"])
    status_line = "状態: %s — %s" % (state["value"], state["summary"])
    def is_marker(text):
        # Stop と同じく空行を飛ばし、最終行が記録の状態行、その直前が記録の作業待ちの行
        lines = [l for l in text.rstrip().splitlines() if l.strip()]
        if len(lines) < 2: return False
        m = re.fullmatch(r"状態: (主の返事待ち|作業報告|完了) — (.+)", lines[-1])
        return bool(m) and "状態: %s — %s" % (m[1], m[2].strip()) == status_line and lines[-2] == marker
    if not isinstance(path, str) or not os.path.isabs(path) or not os.path.isfile(path): reject("no-transcript")
    raw = open(path, "rb").read()
    seen = False      # 最後の通常発言が記録と同じ作業待ちの行と状態行
    after = False     # その後に通常入力・元作業の通知・新しい通常発言・ツールがある
    pending = False   # 作業待ちの固定文を送り、まだ返事が無い
    last_request = ttl = None
    future = False    # 時刻が読めないか今より未来の成功リクエストがある
    for line in raw.decode("utf-8", "replace").splitlines():
        try: d = json.loads(line)
        except ValueError: continue
        if not isinstance(d, dict) or d.get("type") not in ("user", "assistant"): continue
        if d.get("isSidechain") or d.get("isMeta"): continue
        # 子の発言と usage は同じ会話の CLI の行だけ。入力の側は欠けた項目があっても数える（送らない側に倒す）
        if d.get("type") == "assistant" and (d.get("sessionId") != sid or d.get("entrypoint") != "cli"): continue
        if d.get("type") == "user" and d.get("sessionId", sid) != sid: continue
        msg = d.get("message")
        if not isinstance(msg, dict): continue
        t = stamp(d.get("timestamp"))
        content = text_of(msg)
        if d.get("type") == "user":
            origin = d.get("origin")
            notice = (isinstance(origin, dict) and origin.get("kind") == "task-notification") \
                or content.lstrip().startswith("<task-notification")
            if notice:
                after = after or seen
            elif content.strip():
                if content == os.environ["KEEPALIVE_TEXT"]:
                    pending = True
                else:
                    after = after or seen
                    pending = False
            continue
        has_tool = any(b.get("type") == "tool_use" for b in blocks(msg))
        if has_tool:
            after = after or seen
        if content.strip():
            if pending:
                # 型違いでも返事の到着として扱う（一行・ツールなしの成功とは数えない）
                pending = False
            elif is_marker(content) and not has_tool:
                seen, after = True, False
            else:
                after = after or seen
                seen = False
        if d.get("isApiErrorMessage") or d.get("error") is not None: continue
        u = msg.get("usage")
        if not isinstance(u, dict): continue
        if sum(num(u.get(k)) for k in ("input_tokens", "cache_creation_input_tokens", "cache_read_input_tokens")) > 0:
            if t is None or t > now: future = True
            else: last_request = t if last_request is None else max(last_request, t)
        cc = u.get("cache_creation")
        if isinstance(cc, dict) and t is not None:
            h1, m5 = num(cc.get("ephemeral_1h_input_tokens")), num(cc.get("ephemeral_5m_input_tokens"))
            if h1 + m5 > 0 and (ttl is None or t >= ttl[1]): ttl = ("1h" if h1 > 0 else "5m", t)
    if after: reject("answered")
    if not seen: reject("no-transcript")
    if pending: reject("pending")
    if ttl is None or ttl[0] != "1h": reject("cache-unknown")
    if ttl[1] > now: reject("cache-future")
    if future or last_request is None or not 3000 <= now - last_request < 3600: reject("out-of-window")
    print("ok %d %d" % (raw.count(b"\n"), len(raw)))
except (OSError, ValueError, KeyError, TypeError):
    reject("no-transcript")
PY
}

# 声かけの判定結果（<記録> <結果>）を記録の keepalive に `<UTC の時刻> <結果>` で書く。結果が前回と同じなら書き直さない。
# 書けなくても判定・送信・wait の stdout と exit code は変えない（stderr に 1 行だけ出す）
keepalive_note() {
  local f="$1" result="$2" cur
  cur="$(es_get "$f" keepalive)"
  [ "${cur#* }" != "$result" ] || return 0
  es_modify "$f" '.keepalive = $v' --arg v "$(date -u +%Y-%m-%dT%H:%M:%SZ) $result" >/dev/null 2>&1 \
    || echo "could not write the keepalive result to the state record: $f" >&2
  return 0
}

# 記録（<f>）の子の会話ログを child-log-read.py で読む。読めなければ何も出さずに 1
sync_child() {
  [ "$(es_child_cli "$1")" = codex ] || return 0
  "$LAUNCHER_DIR/epic-child-state.sh" --sync-codex "$1"
}

record_log_json() {
  local f="$1" w
  shift
  w="$(es_get "$f" worktree)"
  [ -n "$w" ] || return 1
  command -v python3 >/dev/null 2>&1 || return 1
  if [ "$(es_child_cli "$f")" = codex ]; then
    python3 "$LAUNCHER_DIR/child-log-read.py" --codex "$(es_get "$f" codex_home)" "$w" \
      "$(es_get "$f" codex_thread_id)" "$@" 2>/dev/null
    return $?
  fi
  child_log_json "$(transcript_dir "$w")"
}

# Bind a stop to the final event of its saved Codex turn.
record_stop_log() {
  local turn sid
  if [ "$(es_child_cli "$1")" != codex ]; then
    record_log_json "$1"
    return $?
  fi
  turn="$(jq -er '.turn_input.codex_turn_id | select(type == "string" and length > 0)' <<< "$2")" || return 1
  sid="$(jq -r .turn_input.session_id <<< "$2")"
  record_log_json "$1" "$turn" | jq -ce --arg sid "$sid" --arg turn "$turn" '
    select(.session == $sid and .turn_id == $turn and .turn_ended
      and .uuid != "" and .uuid == .current_final_id)'
}

# 受けた止まり（stopped-seen で stop_uuid がある）を再開に書き換え、Orca の印へ写す（<記録>）。stop_uuid・stop_at は変えない。
# wait の再開の確かめ・--resolve の「問いではない」・dismiss が使う。戻り値は es_modify と同じ
stop_to_resumed() {
  local f="$1" rc=0 condition
  condition='(.stop_uuid // "") != ""'
  if [ -n "${2-}" ]; then
    condition='owner_question and turn_key == $expected and .stop_turn == $expected'
  fi
  es_modify "$f" "$WAIT_TURN_DEFS"'if .stop == "stopped-seen" and ('"$condition"')
    then .stop = "resumed" else empty end' --argjson expected "${2:-null}" \
    >/dev/null 2>>"$errf" || rc=$?
  [ "$rc" -ne 0 ] || mirror_state "$f" "$(es_get "$f" worktree)" resumed
  return "$rc"
}

# 会話ログの JSON が止まりの発言より進んでいるか（<JSON> <stop_uuid>）。wait の再開の確かめと pending-owner が使う
log_moved() {
  printf '%s' "$1" | jq -e --arg u "$2" '(.uuid != "" and .uuid != $u) or .input_after' >/dev/null
}

# #1670 の終了状態契約。世代は整数、時刻は UTC 秒精度で実在する日付。
# この述語は検知の排他更新にも使い、ログや印を停止の代用にしない。
WAIT_TURN_DEFS='
  def nonempty: type == "string" and length > 0;
  def integer($min): type == "number" and . >= $min and floor == . and (tojson | test("^[0-9]+$"));
  def utc: type == "string" and test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$")
    and (. as $t | try (fromdateiso8601 | todateiso8601 == $t) catch false);
  def valid_input:
    .turn_input as $i | ($i | type == "object")
    and ($i.generation | integer(1)) and ($i.session_id | nonempty)
    and (["owner","parent","startup"] | index($i.sender) != null)
    and ($i.received_at | utc) and ($i.transcript_path | nonempty and startswith("/"))
    and ($i.transcript_offset | integer(0)) and has("turn_state");
  # 停止対象の共通部分。dependency_wait は欠落か boolean のときだけ有効（記録全体の読取は拒まない）。
  def turn_valid:
    valid_input and .status != "done"
    and (.turn_state | type == "object")
    and (.turn_state.generation | integer(1)) and (.turn_state.session_id | nonempty)
    and .turn_state.generation == .turn_input.generation
    and .turn_state.session_id == .turn_input.session_id
    and ((.turn_state | has("dependency_wait") | not) or (.turn_state.dependency_wait | type == "boolean"))
    and (.turn_state.summary | nonempty and test("[^[:space:]]") and (test("[\\r\\n]") | not))
    and (.turn_state.recorded_at | utc);
  def turn_key: .turn_input | {generation,session_id};
  def stop_base: turn_valid and .turn_input.sender != "owner";
  # 主が打った入力から始まった主の返事待ち。時間がたてば owner-away で主に知らせる（子には何もしない。#1745）
  def owner_asked: turn_valid and .turn_input.sender == "owner" and .turn_state.value == "主の返事待ち";
  def owner_away($now; $sec):
    owner_asked and ((.turn_state.recorded_at | fromdateiso8601) + $sec <= $now)
    and ((.owner_away_told // null) != turn_key);
  def owner_question: stop_base and .turn_state.value == "主の返事待ち";
  def dependency_stop: stop_base and .turn_state.value == "作業報告" and .turn_state.dependency_wait == true;
  def target: owner_question or dependency_stop;
  # 区切りの PR のマージを wait が見て受領した組（#2011）。送り手が主のターンでも親が続きを送れる
  def split_merged: valid_input and (.split_merged // null) == turn_key;
  # #1777 作業待ち（Orca の外部起こし）。停止済み子の target とは別。Stop が保存した background_wait を厳密に読む。
  def bg_marker:
    (.turn_state.background_wait | type == "object" and (keys == ["id","started_at"])
      and (.id | type == "string" and test("^[A-Za-z0-9][A-Za-z0-9._:-]*$")) and (.started_at | utc));
  def bg_turn:
    turn_valid and .status == "running" and ((.stop // "") as $s | ["stopped","stopped-seen"] | index($s) == null)
    and (.turn_input.sender as $i | ["parent","startup"] | index($i) != null)
    and .turn_state.value == "作業報告" and ((.turn_state.dependency_wait // false) == false) and bg_marker;
  # 送る直前の読み直しで同じ候補かを比べる組（keepalive・updated_at は含めない）
  def bg_key: {epic, child, parent_worktree, worktree, launcher, session, launch_failed, status, stop,
    input: (.turn_input | {generation, session_id, sender, transcript_path}), wait: .turn_state.background_wait,
    state: (.turn_state | {generation, session_id, value, summary})};
'

# 受領済みで、同じ世代の有効な停止を現在も保っているか。一度の読取で照合する。
wait_received() {
  local current
  current="$(es_read "$1")" || return 3
  printf '%s\n' "$current" | jq -ce "$WAIT_TURN_DEFS"'
    select((target or split_merged) and .stop == "stopped-seen" and turn_key == .stop_turn)
    | turn_key | select($expected == null or . == $expected)' \
    --argjson expected "${2:-null}" 2>/dev/null
}

# 受領済みの組が依存待ちの停止か（<記録>）。種類は記録の turn_state だけで決め、ログは読まない。
received_dependency_stop() {
  es_read "$1" 2>/dev/null | jq -e "$WAIT_TURN_DEFS"'
    dependency_stop and .stop == "stopped-seen" and turn_key == .stop_turn' >/dev/null 2>&1
}

# 入力世代・セッションの更新を再開として記録する。uuid やログは参照しない。
resume_moved() {
  local n="$1" f rc=0
  child_record "$PARENT_TOP" "$n" 2>/dev/null || return 0
  f="$ES_HIT"
  sync_child "$f" 2>>"$errf" || return 3
  # 旧版の受領済み記録は再受領しない。owner 入力か受領より後の入力なら再開、現在の停止なら受領キーを補う。
  if es_read "$f" | jq -e "$WAIT_TURN_DEFS"'
    .stop == "stopped-seen" and .stop_turn == null and valid_input' >/dev/null 2>&1; then
    es_modify "$f" "$WAIT_TURN_DEFS"'
      if .stop == "stopped-seen" and .stop_turn == null and valid_input
      then if .turn_input.sender == "owner" or ((.stop_at // "") < .turn_input.received_at) then .stop = "resumed"
        elif target then .stop_turn = turn_key else empty end
      else empty end' >/dev/null 2>>"$errf" || rc=$?
    case "$rc" in
      0) [ "$(es_get "$f" stop)" != resumed ] || mirror_state "$f" "$(es_get "$f" worktree)" resumed ;;
      4) ;;
      *) return 3 ;;
    esac
  fi
  rc=0
  es_read "$f" | jq -e "$WAIT_TURN_DEFS"'
    .stop == "stopped-seen" and .stop_turn != null and valid_input
    and turn_key != .stop_turn' >/dev/null 2>&1 || return 0
  es_modify "$f" "$WAIT_TURN_DEFS"'
    if .stop == "stopped-seen" and .stop_turn != null and valid_input and turn_key != .stop_turn
    then .stop = "resumed" else empty end' >/dev/null 2>>"$errf" || rc=$?
  case "$rc" in
    0) mirror_state "$f" "$(es_get "$f" worktree)" resumed ;;
    4) ;;
    *) return 3 ;;
  esac
}

# 有効な停止だけを受領する。同じ世代・セッションは印・uuid が変わっても再受領しない。
# 排他更新では読んだ入力・終了状態を比較する。子所有の項目は書き換えない。
detect_stopped() {
  local n="$1" f="$2" snapshot json uuid="" marked=false rc=0
  # ログが後で読めても受領情報は更新し直さない。同じ組・セッションの uuid だけを補う。
  snapshot="$(es_read "$f" | jq -ce "$WAIT_TURN_DEFS"'
    select(target and .stop == "stopped-seen" and turn_key == .stop_turn and (.stop_uuid // "") == "")
    | {turn_input,turn_state}')" || snapshot=""
  if [ -n "$snapshot" ]; then
    json="$(record_stop_log "$f" "$snapshot")" || json=""
    uuid="$(printf '%s' "$json" | jq -r --arg sid "$(printf '%s' "$snapshot" | jq -r .turn_input.session_id)" '
      select(.session == $sid) | .uuid // empty')"
    if [ -n "$uuid" ]; then
      es_modify "$f" "$WAIT_TURN_DEFS"'
        if target and .stop == "stopped-seen" and turn_key == .stop_turn and (.stop_uuid // "") == ""
          and .turn_input == $snapshot.turn_input and .turn_state == $snapshot.turn_state
        then .stop_uuid = $uuid else empty end' --argjson snapshot "$snapshot" --arg uuid "$uuid" \
        >/dev/null 2>>"$errf" || rc=$?
      case "$rc" in 0|4) ;; *) return 3 ;; esac
    fi
    return 1
  fi
  snapshot="$(es_read "$f" | jq -ce "$WAIT_TURN_DEFS"'
    select(target and turn_key != .stop_turn) | {turn_input,turn_state}')" || return 1
  [ "$(es_get "$f" stop)" != stopped ] || marked=true
  if ! json="$(record_stop_log "$f" "$snapshot")"; then
    if [ "$(es_child_cli "$f")" = codex ]; then
      sync_child "$f" 2>>"$errf" || return 3
      return 1
    fi
    json=""
  fi
  [ -z "$json" ] || uuid="$(printf '%s' "$json" | jq -r .uuid)"
  es_modify "$f" "$WAIT_TURN_DEFS"'
    if target and turn_key != .stop_turn
      and .turn_input == $snapshot.turn_input and .turn_state == $snapshot.turn_state
    then .stop = "stopped-seen" | .stop_turn = turn_key | .stop_uuid = $uuid | .stop_at = $now
    else empty end' --argjson snapshot "$snapshot" --arg uuid "$uuid" >/dev/null 2>>"$errf" || rc=$?
  case "$rc" in
    0) ;;
    4) return 1 ;;
    *) return 3 ;;
  esac
  mirror_state "$f" "$(es_get "$f" worktree)" stopped-seen
  [ -z "$json" ] || write_stop_json "$n" "$json" "$marked"
  return 0
}

# 主が子のタブに打ち込んだ入力から始まった主の返事待ちが EPIC_DISPATCH_OWNER_AWAY_SEC 以上続いたかを見て、
# 一度だけ owner_away_told に今回のターンを書く（<子の引数> <記録>）。0 = 今回知らせる、1 = 知らせない、3 = 記録を書けなかった。
# 子に何も送らず、stop・stop_uuid も変えない。書く直前に入力が更新されていたら書かない。
# 記録の条件を満たした子だけ会話ログを読み、最新の本体のログの session が空でなく turn_state.session_id と違い、
# その last_input_at（小数秒は落とす）が turn_state.recorded_at より新しければ、新しいセッションで再開した子として
# 知らせず owner_away_told も書かない（1。書くと古いセッションに戻ったときに知らせが出なくなる）。
# ログを読めない・値が空なら今までどおり知らせる
detect_owner_away() {
  local f="$2" snapshot rc=0 nowsec sec="${EPIC_DISPATCH_OWNER_AWAY_SEC-1800}" json
  nowsec="$(date +%s)"
  snapshot="$(es_read "$f" | jq -ce --argjson now "$nowsec" --argjson sec "$sec" "$WAIT_TURN_DEFS"'
    select(owner_away($now; $sec)) | {turn_input,turn_state}')" || return 1
  [ -n "$snapshot" ] || return 1
  json="$(record_log_json "$f")" || json=""
  if [ -n "$json" ] && printf '%s' "$json" | jq -e --argjson snap "$snapshot" '
      def secs: sub("\\.[0-9]+"; "") | fromdateiso8601;
      (.session // "") as $s | (.last_input_at // "") as $li | ($snap.turn_state.recorded_at // "") as $ra
      | $s != "" and $s != ($snap.turn_state.session_id // "") and $li != "" and $ra != ""
        and (($li | secs) > ($ra | secs))' >/dev/null 2>&1; then
    return 1
  fi
  es_modify "$f" "$WAIT_TURN_DEFS"'
    if owner_away($nowsec; $sec) and .turn_input == $snapshot.turn_input and .turn_state == $snapshot.turn_state
    then .owner_away_told = turn_key else empty end' \
    --argjson snapshot "$snapshot" --argjson nowsec "$nowsec" --argjson sec "$sec" >/dev/null 2>>"$errf" || rc=$?
  case "$rc" in
    0) return 0 ;;
    4) return 1 ;;
    *) return 3 ;;
  esac
}

# 判断に渡す止まりの JSON を $STOP_DIR に書く（<子> <会話ログの JSON> <marked>）。detect_stopped と判断し直しが使う
write_stop_json() {
  local dependency_wait=false
  printf '%s' "$2" | "$(dirname "$0")/epic-child-state.sh" --dependency-wait && dependency_wait=true
  printf '%s' "$2" | jq -c --argjson max "$(stop_text_max)" --argjson marked "$3" \
    --argjson dependency_wait "$dependency_wait" \
    "$STOP_TEXT_CUT"' | .marked = $marked | .dependency_wait = $dependency_wait' > "$STOP_DIR/$(var_key "$1")"
}

# wait の長い待ちの判断し直し（--resolve）。基準と処理済みの版は、子の引数ごと（エピックは epic）に $RJ_DIR のファイルで持つ
# （rejudge_changed はコマンド置換の中で呼ぶので、シェルの変数には残せない）。
# 材料の版: issue の本文と、投稿者が OWNER・MEMBER・COLLABORATOR で 1 行目が「親の判断: 」で始まらないコメントの
# [id, updated_at] の並びのハッシュ（stop-judge.sh の trusted の絞り込みにそろえ、親自身の投稿は入れない）
RJ_DIR=""
rj_api() { # <epic|子の引数> <epic の番号>
  local rec=""
  if [ "$1" = epic ]; then printf 'repos/{owner}/{repo}/issues/%s' "$2"; return 0; fi
  if child_record "$PARENT_TOP" "$1" 2>/dev/null; then rec="$ES_HIT"; fi
  issue_api "$1" "$rec"
}
# issue の updated_at（<api>）。読めなければ 1
rj_updated() {
  local ua
  ua="$(gh api "$1" 2>/dev/null | jq -r '.updated_at // empty' 2>/dev/null)" && [ -n "$ua" ] || return 1
  printf '%s' "$ua"
}
# issue の「<updated_at> <版>」（<api>）。updated_at は版の本文と同じ応答から取る。読めなければ 1
rj_snapshot() {
  local raw ua cm ver
  raw="$(gh api "$1" 2>/dev/null)" || return 1
  ua="$(printf '%s' "$raw" | jq -r '.updated_at // empty' 2>/dev/null)" && [ -n "$ua" ] || return 1
  cm="$(gh api "$1/comments" --paginate 2>/dev/null)" || return 1
  cm="$(printf '%s' "$cm" | jq -s 'add // []' 2>/dev/null)" || return 1
  ver="$(jq -cn --argjson issue "$raw" --argjson cm "$cm" '{body: ($issue.body // ""),
      comments: [$cm[] | select(.author_association == "OWNER" or .author_association == "MEMBER" or .author_association == "COLLABORATOR")
        | select((.body // "") | split("\n")[0] | rtrimstr("\r") | startswith("親の判断: ") | not) | [.id, .updated_at]]}' \
    2>/dev/null | cksum | tr -d ' \t')" && [ -n "$ver" ] || return 1
  printf '%s %s' "$ua" "$ver"
}
rj_key() { printf '%s/%s' "$RJ_DIR" "$(var_key "$1")"; }
# 基準と処理済みの版を控える（<epic|子の引数> <updated_at> <版>）
rj_store() { printf '%s %s\n' "$2" "$3" > "$(rj_key "$1")"; }
# 長い待ちに入ったポーリングで、エピックと各子の基準と処理済みの版を読み直す（<epic の番号> <子>...）。
# 版を読めなかったものは処理済みの版を「-」（未判断）にして控え、読めるようになった版を判断にかける。そのとき
# updated_at だけ読めていれば基準に控え、それが動かないあいだ（材料が変わっていない）は判断しない
rejudge_init() {
  local epic="$1" k api snap ua
  shift
  [ -n "$RJ_DIR" ] || RJ_DIR="$(mktemp -d)" || { echo "could not create a temporary directory" >&2; exit 1; }
  rm -f "$RJ_DIR"/*
  for k in epic "$@"; do
    api="$(rj_api "$k" "$epic")"
    if snap="$(rj_snapshot "$api")"; then
      rj_store "$k" ${snap}
    else
      ua="$(rj_updated "$api")" || ua=-
      rj_store "$k" "$ua" -
    fi
  done
}
# 材料が変わったか（<epic|子の引数> <epic の番号>）。変わっていれば「<updated_at> <版>」を出して 0、変わっていない・
# 読めなければ 1。基準が無ければ未判断（基準も版も「-」）として扱う。版が同じなら前段の基準だけ進める
rj_changed() {
  local k="$1" api ua base=- ver=- snap
  api="$(rj_api "$k" "$2")"
  [ ! -e "$(rj_key "$k")" ] || read -r base ver < "$(rj_key "$k")"
  ua="$(rj_updated "$api")" || return 1
  [ "$ua" != "$base" ] || return 1
  snap="$(rj_snapshot "$api")" || return 1
  if [ "${snap#* }" = "$ver" ]; then
    rj_store "$k" "${snap%% *}" "$ver"
    return 1
  fi
  printf '%s' "$snap"
}
# 長い待ちの以後のポーリングで、材料の変わった子（エピックが変われば全員）を 1 回ずつ判断にかける（<epic の番号> <子>...）。
# 判断のあとの基準と処理済みの版は判断の直前に読んだ値にする。通して記録できなかった子を「 11 12」の形で出す
rejudge_changed() {
  local epic="$1" n snap esnap="" judge="" rec stop_snapshot json out="" pend=""
  shift
  [ -n "$RJ_DIR" ] || return 0
  # 判断の直前に読んだ子の値は「<子> <updated_at> <版>」の行で pend に溜め、判断のあとに控える
  if esnap="$(rj_changed epic "$epic")"; then judge="$*"; fi
  for n in "$@"; do
    if snap="$(rj_changed "$n" "$epic")"; then
      pend="$pend$n $snap
"
      case " $judge " in *" $n "*) ;; *) judge="$judge $n" ;; esac
    fi
  done
  for n in $judge; do
    rm -f "$STOP_DIR/$(var_key "$n")"
    if child_record "$PARENT_TOP" "$n" 2>/dev/null; then
      rec="$ES_HIT"
      wait_received "$rec" >/dev/null || continue
      # 判断し直すのは主の返事待ちだけ。依存待ちの停止は判断に渡さない。
      ! received_dependency_stop "$rec" || continue
      stop_snapshot="$(es_read "$rec" | jq -ce "$WAIT_TURN_DEFS"'
        select(owner_question and .stop == "stopped-seen" and turn_key == .stop_turn)')" || continue
      json="$(record_stop_log "$rec" "$stop_snapshot")" && [ -n "$json" ] && write_stop_json "$n" "$json" false
    fi
    resolve_stopped "$epic" "$n" >/dev/null
    [ "$?" -ne 2 ] || out="$out $n"
  done
  [ -z "$esnap" ] || rj_store epic ${esnap}
  printf '%s' "$pend" | while read -r n snap; do [ -z "$n" ] || rj_store "$n" ${snap}; done
  printf '%s' "$out"
}

# wait の長い待ち: 位置引数の子の全員の記録が主に伝え済みの止まり（stop が stopped-seen・status が done でない・
# stop_uuid が空でなく、文字列の told_uuid と同じ）か。記録の無い・読めない・2 件以上の子がいれば偽
all_told() {
  local n
  for n in "$@"; do
    child_record "$PARENT_TOP" "$n" 2>/dev/null || return 1
    es_read "$ES_HIT" 2>/dev/null | jq -e '.stop == "stopped-seen" and .status != "done"
      and ((.stop_uuid // "") | type == "string" and . != "")
      and ((.told_uuid | type) == "string") and .told_uuid == .stop_uuid' >/dev/null 2>&1 || return 1
  done
}

# 区切りの PR のマージ待ち（#2011。<子の引数> <記録>）。記録の split_wait の組が今の turn_input の組と同じで、
# その URL の PR（記録の repo の PR で、head が記録の branch）がマージ済みなら、排他つきで記録を受領済みの止まり
# （stop を stopped-seen、stop_turn を今の組）にし、split_merged に組を残して split_wait を消し、stderr に
# `split-merged <N> <PR の URL>` を出す（親が続きの文に URL を入れるため）。
# 0 = 今回起こす、1 = 起こさない、3 = 読めない・書けない。組が違えば gh を呼ばない
detect_split_merged() {
  local n="$1" f="$2" snap url prepo pnum pr rc=0
  snap="$(es_read "$f" | jq -ce "$WAIT_TURN_DEFS"'
    select(valid_input and .status != "done" and (.split_wait | type) == "object"
      and (.split_wait.url | type) == "string" and .split_wait.turn == turn_key)
    | {turn: turn_key, url: .split_wait.url, repo, branch}')" || return 1
  url="$(jq -r .url <<< "$snap")"
  [[ "$url" =~ ^https://github\.com/([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)/pull/([1-9][0-9]*)$ ]] || return 1
  prepo="${BASH_REMATCH[1]}"; pnum="${BASH_REMATCH[2]}"
  # 別のリポジトリの PR は読まない（子の記録の repo の PR だけ）
  [ "$prepo" = "$(jq -r .repo <<< "$snap")" ] || return 1
  pr="$(gh api "repos/$prepo/pulls/$pnum" 2>>"$errf")" || return 3
  jq -e --arg r "$prepo" --arg b "$(jq -r .branch <<< "$snap")" \
    '.merged == true and .base.repo.full_name == $r and .head.ref == $b' <<< "$pr" >/dev/null 2>&1 || return 1
  es_modify "$f" "$WAIT_TURN_DEFS"'
    if valid_input and .status != "done" and (.split_wait | type) == "object" and .split_wait.turn == turn_key
      and turn_key == $snap.turn and .split_wait.url == $snap.url
    then (if .stop == "stopped-seen" and .stop_turn == turn_key then . else .stop_uuid = "" | .stop_at = $now end)
      | .stop = "stopped-seen" | .stop_turn = turn_key | .split_merged = turn_key | del(.split_wait)
    else empty end' --argjson snap "$snap" >/dev/null 2>>"$errf" || rc=$?
  case "$rc" in
    0) echo "split-merged $n $url" >&2; return 0 ;;
    4) return 1 ;;
    *) return 3 ;;
  esac
}

# wait の短い確認（#2010）。記録（epic-state の JSON）だけを読み、gh・会話ログ・LLM・orca を呼ばず、何も書かない。
# 通常の確認が拾う候補（位置引数の子の新しい止まり・owner-away の条件・--watch-done の子の done の印）の子を空白区切りで出す。
# 通常の確認のあと何も出ずに待ちに入る子（新しいセッションで再開した子など）も出るので、呼び側は待ちの初めの組と比べる
NAP_KIDS=""; NAP_WATCH=""; NAP_STOP=0
light_hits() {
  local n out="" now sec="${EPIC_DISPATCH_OWNER_AWAY_SEC-1800}"
  now="$(date +%s)"
  for n in $NAP_KIDS; do
    child_record "$PARENT_TOP" "$n" 2>/dev/null || continue
    if es_read "$ES_HIT" 2>/dev/null | jq -e --argjson now "$now" --argjson sec "$sec" "$WAIT_TURN_DEFS"'
        (target and turn_key != .stop_turn) or owner_away($now; $sec)' >/dev/null 2>&1; then
      out="$out $n"
    fi
  done
  for n in $NAP_WATCH; do
    child_record "$PARENT_TOP" "$n" 2>/dev/null || continue
    if es_read "$ES_HIT" 2>/dev/null | jq -e '.status == "done"' >/dev/null 2>&1; then out="$out $n"; fi
  done
  printf '%s' "$out"
}

# 通常の間隔を待つ（<秒>）。--watch-stopped のときは EPIC_DISPATCH_FAST_INTERVAL（既定 15 秒）に刻み、
# 刻みの間に短い確認をして、待ちの初めに無かった子が当たったら残りを打ち切って通常の確認へ戻す。
# 刻みは経過時間でなく回数で数える（sleep を差し替えるテストでも止まるように）
nap() {
  local total="$1" fast="${EPIC_DISPATCH_FAST_INTERVAL-15}" left step base hits n
  if [ "$NAP_STOP" -ne 1 ] || [ "$fast" -le 0 ] || [ "$total" -le "$fast" ]; then sleep "$total"; return 0; fi
  base="$(light_hits)"
  left="$total"
  while [ "$left" -gt 0 ]; do
    step="$fast"; [ "$left" -ge "$step" ] || step="$left"
    sleep "$step"
    left=$((left - step))
    [ "$left" -gt 0 ] || break
    hits="$(light_hits)"
    for n in $hits; do
      case " $base " in *" $n "*) ;; *) return 0 ;; esac
    done
  done
}

cmd_wait() {
  # 上限は --timeout か空でない EPIC_DISPATCH_TIMEOUT があればその値。どちらも無ければ（timeout が空のまま）、
  # 待つ前に親の会話キャッシュの有効期限で決める（下の SECONDS=0 の前）
  local interval="${EPIC_DISPATCH_INTERVAL:-300}" timeout="${EPIC_DISPATCH_TIMEOUT:-}" autolimit=0
  local parent_cli=claude parent_home parent_cwd parent_thread
  [ -n "$timeout" ] || autolimit=1
  # --watch-done の子（空白区切り。bash 3.2 の set -u で空の配列を展開できないので文字列で持つ）
  local watch="" watchstop=0 resolve=""
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --interval) [ "$#" -ge 2 ] || usage; interval="$2"; shift 2 ;;
      --timeout) [ "$#" -ge 2 ] || usage; timeout="$2"; autolimit=0; shift 2 ;;
      --codex)
        [ "$#" -ge 4 ] && [ "$parent_cli" = claude ] || usage
        parent_cli=codex; parent_home="$2"; parent_cwd="$3"; parent_thread="$4"; shift 4 ;;
      --watch-done)
        [ "$#" -ge 2 ] || usage
        es_valid_arg "$2" || { echo "--watch-done needs an issue number or <owner>/<repo>#<number>: $2" >&2; usage; }
        case " $watch " in *" $2 "*) ;; *) watch="$watch $2" ;; esac
        shift 2 ;;
      --watch-stopped) watchstop=1; shift ;;
      --resolve)
        [ "$#" -ge 2 ] || usage
        is_num "$2" || { echo "--resolve needs an epic issue number: $2" >&2; usage; }
        resolve="$2"; shift 2 ;;
      --*) usage ;;
      *) break ;;
    esac
  done
  is_num "$interval" || { echo "--interval must be a non-negative integer: $interval" >&2; usage; }
  [ "$autolimit" -eq 1 ] || is_num "$timeout" || { echo "--timeout must be a non-negative integer: $timeout" >&2; usage; }
  [ "$#" -ge 1 ] || [ -n "$watch" ] || usage
  check_children "$@"
  # 完了の推定の閾値は --watch-done があるときだけ使うので、そのときだけ待つ前に確かめる
  if [ -n "$watch" ]; then
    is_num "${EPIC_DISPATCH_DONE_IDLE_SEC-1800}" \
      || { echo "EPIC_DISPATCH_DONE_IDLE_SEC must be a non-negative integer: ${EPIC_DISPATCH_DONE_IDLE_SEC-}" >&2; usage; }
  fi
  # --watch-stopped は位置引数の子だけを見る（子が 0 件なら何も見ない）
  [ "$#" -ge 1 ] || watchstop=0
  # 長い待ち（位置引数の子が全員主に伝え済みの止まり）の上限。--watch-stopped のときだけ使うので、そのときだけ待つ前に確かめる
  local ownerwait="${EPIC_DISPATCH_OWNER_WAIT_SEC-43200}"
  if [ "$watchstop" -eq 1 ]; then
    is_num "$ownerwait" \
      || { echo "EPIC_DISPATCH_OWNER_WAIT_SEC must be a non-negative integer: $ownerwait" >&2; usage; }
  fi
  if [ "$watchstop" -eq 1 ]; then
    is_num "${EPIC_DISPATCH_FAST_INTERVAL-15}" \
      || { echo "EPIC_DISPATCH_FAST_INTERVAL must be a non-negative integer: ${EPIC_DISPATCH_FAST_INTERVAL-}" >&2; usage; }
    is_num "${EPIC_DISPATCH_OWNER_AWAY_SEC-1800}" \
      || { echo "EPIC_DISPATCH_OWNER_AWAY_SEC must be a non-negative integer: ${EPIC_DISPATCH_OWNER_AWAY_SEC-}" >&2; usage; }
  fi
  # --resolve は --watch-stopped（子 1 件以上）のときだけ働く。返事の送り方の設定は待つ前に確かめる
  [ "$watchstop" -eq 1 ] || resolve=""
  if [ -n "$resolve" ]; then
    agent_timeouts || usage
    is_num "${EPIC_DISPATCH_RELAUNCH_FORCE_TOKENS-150000}" || { echo "EPIC_DISPATCH_RELAUNCH_FORCE_TOKENS must be a non-negative integer" >&2; usage; }
    is_num "${EPIC_DISPATCH_RELAUNCH_IDLE_SEC-3600}" || { echo "EPIC_DISPATCH_RELAUNCH_IDLE_SEC must be a non-negative integer" >&2; usage; }
  fi

  # 子の記録は親のワークツリー（今のワークツリー）で探す。印を見るときは jq と今のワークツリーが要る。
  # 印を見ないときも、jq と今のワークツリーが読めれば記録で gh の呼び先（別リポジトリの子）を決める
  if [ -n "$watch" ] || [ "$watchstop" -eq 1 ]; then
    need_parent
    # 有効な --resolve は記録に従う操作なので、対象の子の部品が 1 本も使えなければ待つ前に止める
    [ -z "$resolve" ] || launchers_gate "$@"
  elif command -v jq >/dev/null 2>&1; then
    PARENT_TOP="$(toplevel)" || PARENT_TOP=""
  fi

  local fails=0 n state closed failed marked stopped wsfail unrecorded still rec f seen away split
  # 長い待ちに入った時刻（SECONDS）。空は入っていない
  local lwstart="" pollfail
  # 止まりの JSON の置き場（子の引数を var_key にした名前で 1 ファイル。ポーリングごとに空にする）
  STOP_DIR="$(mktemp -d)" || { echo "could not create a temporary directory" >&2; exit 1; }
  local errf; errf="$(mktemp)"
  trap 'rm -f "$errf"; rm -rf "$STOP_DIR" ${RJ_DIR:+"$RJ_DIR"}' EXIT
  # 上限の既定: 親の会話キャッシュが 5 分で書かれていれば 21600（起きるたびに書き直すので、起きる回数を減らす）、
  # 1 時間か判定できなければ 3000（キャッシュの 1 時間とアイドル時のコンパクトの約 54 分より前に起き、掛け直して延ばす）。
  # 起動の時点で 1 回だけ決める（待つ間は親がリクエストを出さないので変わらない）。references/reply-after-idle.md
  if [ "$parent_cli" = codex ]; then
    local request now remaining=0 ttl=codex-unknown
    if [ "$parent_cwd" = "$(toplevel)" ] &&
      request="$(python3 "$LAUNCHER_DIR/codex-session-read.py" --last-request \
        "$parent_home" "$parent_cwd" "$parent_thread" 2>/dev/null)" &&
      now="$(date +%s)" && is_num "$request" && is_num "$now" && [ "$request" -le "$now" ]; then
      ttl=codex
      remaining=$((request + 1500 - now))
      [ "$remaining" -ge 0 ] || remaining=0
    fi
    if [ "$autolimit" -eq 1 ] || [ "$timeout" -gt "$remaining" ]; then timeout="$remaining"; fi
    echo "wait limit $timeout (parent cache $ttl)" >&2
  elif [ "$autolimit" -eq 1 ]; then
    local ttl
    ttl="$(cache_ttl_of "$(toplevel)")" || ttl=""
    case "${ttl%% *}" in
      5m) timeout=21600; ttl=5m ;;
      1h) timeout=3000; ttl=1h ;;
      *) timeout=3000; ttl=unknown ;;
    esac
    is_num "$timeout" || { echo "--timeout must be a non-negative integer: $timeout" >&2; usage; }
    echo "wait limit $timeout (parent cache $ttl)" >&2
  fi
  NAP_KIDS="$*"; NAP_WATCH="$watch"; NAP_STOP="$watchstop"
  SECONDS=0
  while :; do
    closed=""; failed=""; marked=""; stopped=""; unrecorded=""; away=""; split=""; wsfail=0; : > "$errf"
    for n in "$@"; do
      rec=""
      if [ -n "$PARENT_TOP" ] && child_record "$PARENT_TOP" "$n" 2>/dev/null; then rec="$ES_HIT"; fi
      if state="$(gh api "$(issue_api "$n" "$rec")" --jq .state 2>>"$errf")"; then
        case "$state" in
          closed) closed="$closed $n" ;;
          open) ;;
          *) failed="$failed $n" ;;
        esac
      else
        failed="$failed $n"
      fi
    done
    # 再開の確かめは検知より先に行う（同じポーリングで新しい発言を止まりとして見られるように）。
    # 完了の推定より先に行う（再開に戻った子を推定の対象に戻すため）
    if [ -n "$watch" ] || [ "$watchstop" -eq 1 ]; then
      seen=""
      for n in "$@" $watch; do
        case " $seen " in *" $n "*) continue ;; esac
        seen="$seen $n"
        resume_moved "$n" || wsfail=1
      done
    fi
    # 完了の印（status が done）と止まった印（stop が stopped）は、ポーリングごとに子の記録を読んで見る。
    # 読めない記録は失敗したポーリングに数え、同じ子の記録が 2 件以上なら印を見ない。
    # 印の無い子は完了を推定し（infer_done）、推定できた子も印が付いた子に入れる
    for n in $watch; do
      child_record "$PARENT_TOP" "$n"
      case $? in
        0)
          f="$ES_HIT"
          if [ "$(es_get "$f" status)" = "done" ]; then
            marked="$marked $n"
          else
            infer_done "$n" "$f"
            case $? in
              0) marked="$marked $n" ;;
              3) wsfail=1 ;;
            esac
          fi ;;
        3) wsfail=1 ;;
      esac
    done
    # 止まった子は、閉じていない位置引数の有効な終了状態だけを、排他つきで受領してから数える
    if [ "$watchstop" -eq 1 ]; then
      rm -f "$STOP_DIR"/*
      for n in "$@"; do
        case " $closed $stopped " in *" $n "*) continue ;; esac
        child_record "$PARENT_TOP" "$n"
        case $? in
          0) ;;
          3) wsfail=1; continue ;;
          *) continue ;;
        esac
        # 区切りの PR のマージ待ちが解けた子は split-merged だけを出す（stopped・owner-away には出さない。#2011）
        detect_split_merged "$n" "$ES_HIT"
        case $? in
          0) split="$split $n"; continue ;;
          3) wsfail=1 ;;
        esac
        detect_stopped "$n" "$ES_HIT"
        case $? in
          0) stopped="$stopped $n" ;;
          3) wsfail=1 ;;
        esac
        # 主が子のタブに打ち込んだ返事待ちが長く続いたら、主に知らせる（子には何もしない）
        detect_owner_away "$n" "$ES_HIT"
        case $? in
          0) away="$away $n" ;;
          3) wsfail=1 ;;
        esac
      done
    fi
    # --resolve: 止まった子ごとに判断し、通して記録できた子は出力から外す
    if [ -n "$resolve" ] && [ -n "$stopped" ]; then
      still=""
      for n in $stopped; do
        resolve_stopped "$resolve" "$n"
        case $? in
          0) ;;
          2) unrecorded="$unrecorded $n" ;;
          *) still="$still $n" ;;
        esac
      done
      stopped="$still"
    fi
    if [ -n "$closed" ] || [ -n "$marked" ] || [ -n "$stopped" ] || [ -n "$unrecorded" ] || [ -n "$away" ] || [ -n "$split" ]; then
      [ -n "$closed" ] && echo "closed${closed}"
      [ -n "$marked" ] && echo "done${marked}"
      [ -n "$stopped" ] && echo "stopped${stopped}"
      [ -n "$unrecorded" ] && echo "unrecorded${unrecorded}"
      [ -n "$away" ] && echo "owner-away${away}"
      [ -n "$split" ] && echo "split-merged${split}"
      exit 0
    fi
    pollfail=0
    if [ -n "$failed" ] || [ "$wsfail" -eq 1 ]; then
      pollfail=1
      fails=$((fails + 1))
      if [ "$fails" -ge 3 ]; then
        cat "$errf" >&2
        if [ -n "$failed" ]; then
          echo "error gh${failed}"
        else
          echo "error workspaces"
        fi
        exit 1
      fi
    else
      fails=0
    fi
    # 長い待ち: 位置引数の子が全員主に伝え済みの止まりのあいだは、普通の上限で起こさず、入ってから
    # ownerwait 秒で expired を返す。入ったあとの失敗したポーリングでは入った時刻を保ち、どの判定もしない
    # （一時の失敗で普通の上限に戻って timeout で起こさないため。続く失敗は上の連続失敗の error で返る）
    if [ -n "$lwstart" ] && [ "$pollfail" -eq 1 ] &&
      { [ "$parent_cli" = claude ] || [ $((SECONDS + interval)) -lt "$timeout" ]; }; then
      nap "$interval"
      continue
    fi
    if [ "$watchstop" -eq 1 ] && [ "$interval" -gt 0 ] && [ "$timeout" -gt 0 ] && [ "$pollfail" -eq 0 ] \
      && { [ "$parent_cli" = claude ] || [ $((SECONDS + interval)) -lt "$timeout" ]; } \
      && all_told "$@"; then
      if [ -z "$lwstart" ]; then
        lwstart="$SECONDS"
        [ -z "$resolve" ] || rejudge_init "$resolve" "$@"
      elif [ -n "$resolve" ]; then
        unrecorded="$(rejudge_changed "$resolve" "$@")"
        if [ -n "$unrecorded" ]; then echo "unrecorded${unrecorded}"; exit 0; fi
      fi
      if [ $((SECONDS - lwstart)) -ge "$ownerwait" ] || [ $((SECONDS - lwstart + interval)) -gt "$ownerwait" ]; then
        echo "expired $*"
        exit 0
      fi
      for n in "$@"; do keepalive_child "$n"; done
      nap "$interval"
      continue
    fi
    lwstart=""
    # 閉じた子がいないので、開いている子とこのポーリングで失敗した子は引数の全部。
    # 経過が上限に達していれば間隔 0 でも終わる（--timeout 0 を 1 回の確認で終わらせるため）
    if [ "$SECONDS" -ge "$timeout" ] || [ $((SECONDS + interval)) -gt "$timeout" ]; then
      # 最後のポーリングに失敗があれば、溜めた理由を出す（--timeout 0 の 1 回の確認で、失敗を止まった子なしと読ませないため）
      if [ -n "$failed" ] || [ "$wsfail" -eq 1 ]; then cat "$errf" >&2; fi
      if [ "$#" -gt 0 ]; then echo "timeout $*"; else echo "timeout"; fi
      exit 2
    fi
    if [ "$watchstop" -eq 1 ] && [ "$interval" -gt 0 ] && [ "$timeout" -gt 0 ] && [ "$fails" -eq 0 ]; then
      for n in "$@"; do keepalive_child "$n"; done
    fi
    nap "$interval"
  done
}

# pending-owner: 記録の stop が受けた印（stopped-seen）のままの子を出す。読み取り専用。読めない記録の子は飛ばす
cmd_pending_owner() {
  [ "$#" -ge 1 ] || usage
  check_children "$@"
  need_parent
  local n su json
  for n in "$@"; do
    child_record "$PARENT_TOP" "$n" || continue
    sync_child "$ES_HIT" || continue
    [ "$(es_get "$ES_HIT" stop)" = stopped-seen ] || continue
    [ "$(es_get "$ES_HIT" status)" != "done" ] || continue
    su="$(es_get "$ES_HIT" stop_uuid)"
    if [ -z "$su" ]; then
      echo "pending $n"
      continue
    fi
    # 受領した組が今も有効な依存待ちの停止なら、会話ログの進みによらず出す
    if received_dependency_stop "$ES_HIT"; then
      echo "pending $n $su"
      continue
    fi
    # 会話ログを読めなければ今どおり出す
    json="$(record_log_json "$ES_HIT")" || json=""
    if [ -n "$json" ] && log_moved "$json" "$su"; then continue; fi
    echo "pending $n $su"
  done
  exit 0
}

cmd_dismiss() {
  [ "$#" -ge 1 ] || usage
  check_children "$@"
  need_parent
  local n rrc rc fail=0 errf=/dev/stderr
  for n in "$@"; do
    child_record "$PARENT_TOP" "$n"; rrc=$?
    case "$rrc" in
      0) ;;
      2) echo "failed $n ambiguous-worktree"; fail=1; continue ;;
      3) echo "failed $n state-unreadable"; fail=1; continue ;;
      *) echo "skipped $n not-stopped"; continue ;;
    esac
    rc=0
    stop_to_resumed "$ES_HIT" || rc=$?
    case "$rc" in
      0) echo "dismissed $n" ;;
      2) echo "failed $n state-unreadable"; fail=1 ;;
      4) echo "skipped $n not-stopped" ;;
      *) echo "failed $n"; fail=1 ;;
    esac
  done
  exit "$fail"
}

# told: 親が主に上げた止まりを伝え済みとして記録に書く（<子> <止まりの uuid>）
cmd_told() {
  [ "$#" -eq 2 ] && [ -n "$2" ] || usage
  check_children "$1"
  need_parent
  local n="$1" u="$2" rc
  child_record "$PARENT_TOP" "$n"
  case $? in
    0) ;;
    2) echo "failed $n ambiguous-worktree"; exit 1 ;;
    3) echo "failed $n state-unreadable"; exit 1 ;;
    *) echo "skipped $n not-stopped"; exit 0 ;;
  esac
  rc=0
  es_modify "$ES_HIT" 'if .stop == "stopped-seen" and .status != "done" and (.stop_uuid // "") == $u and $u != ""
    then .told_uuid = $u | .told_at = $now else empty end' --arg u "$u" >/dev/null || rc=$?
  case "$rc" in
    0) echo "told $n" ;;
    2) echo "failed $n state-unreadable"; exit 1 ;;
    4)
      # 書かなかった理由を読み直して分ける（止まりのままなら uuid が違う）
      if [ "$(es_get "$ES_HIT" stop)" = stopped-seen ] && [ "$(es_get "$ES_HIT" status)" != "done" ]; then
        echo "skipped $n uuid-mismatch"
      else
        echo "skipped $n not-stopped"
      fi ;;
    *) echo "failed $n"; exit 1 ;;
  esac
  exit 0
}

# 固定の声かけ文を共有定義から生成する。wait の送信と child-log の完全一致に同じ生成を使う。
# 返事の欄の意味や真偽は検証しない（#1374）。受信手順も停止前にこの定義を読む。
keepalive_text() {
  python3 "$LAUNCHER_DIR/child-log-read.py" --keepalive-text "$@"
}

# 子の会話ログの置き場（<dir>）を child-log-read.py で読み、JSON を 1 行出す。読めなければ何も出さずに 1。
# wait・pending-owner・child-log はこの 1 本だけで会話ログを読む
child_log_json() {
  python3 "$LAUNCHER_DIR/child-log-read.py" "$1" 2>/dev/null
}

# 数字の環境変数の値を読む（<値> <既定>）。数字でなければ既定を出す
num_or_default() {
  if is_num "$1"; then printf '%s' "$((10#$1))"; else printf '%s' "$2"; fi
}

# 止まりの発言の全文の上限（文字数）
stop_text_max() { num_or_default "${EPIC_DISPATCH_STOP_TEXT_MAX-}" 8000; }

# 部品の JSON の text を末尾を残して切る jq の式。--argjson max で上限を渡す
STOP_TEXT_CUT='.text |= .[((length - $max) | if . < 0 then 0 else . end):]'

# child-log: 読み取り専用。子ごとに、記録の worktree から会話ログの置き場を引き、最新の会話ログ（child-log-read.py が選ぶ 1 本）の最後の主の発言と最後の子の発言の時刻（JST）と冒頭 80 文字を
#   `<child>\t<主の時刻>\t<冒頭>\t<子の時刻>\t<冒頭>` で出す（無い列は -）。読めない子（記録が無い・読めない・2 件以上、
#   置き場が無い・読めない、python3 が無い）は `unreadable <child>`（記録が原因なら stderr にそのパス）を出して続ける。
#   jq が無い・今のワークツリーを読めないときは stdout 空で exit 1。それ以外は exit 0。
#   --last を付けると、子ごとに JSON を 1 行出す（child・uuid・at・stop_uuid（記録の値）・last_input_at（最後の入力の時刻。無ければ空）・questions・text）。text は最後の発言の全文で、
#   末尾を残し、上限は EPIC_DISPATCH_STOP_TEXT_MAX 文字。子の発言は信用できない入力なので、改行やラベルを書かれても行の区切りを
#   崩せないように JSON で出し、親は text を読むときに jq で取り出す。uuid と stop_uuid は [0-9a-f-] だけを残す
child_log_line() {
  local json
  json="$(record_log_json "$1")" || return 1
  printf '%s' "$json" | python3 -c '
import datetime, json, sys

JST = datetime.timezone(datetime.timedelta(hours=9))
log = json.load(sys.stdin)

def col(at, text):
    if not at:
        return ("-", "-")
    t = datetime.datetime.fromisoformat(at.replace("Z", "+00:00"))
    if t.tzinfo is None:
        t = t.replace(tzinfo=datetime.timezone.utc)
    return (t.astimezone(JST).strftime("%Y-%m-%d %H:%M"), " ".join(text.split())[:80] or "-")

owner = log["owner"] or {"at": "", "text": ""}
print("\t".join(col(owner["at"], owner["text"]) + col(log["text_at"], log["text"])))
' 2>/dev/null
}

# child-log --last の 1 人分の JSON を 1 行出す。読めなければ 1（<子> <dir> <記録の stop_uuid>）
child_log_last() {
  local json max cli
  json="$(record_log_json "$2")" || return 1
  cli="$(es_child_cli "$2")" || return 1
  max="$(stop_text_max)"
  printf '%s' "$json" | jq -c --argjson max "$max" --arg child "$1" --arg stop_uuid "$3" --arg cli "$cli" "$STOP_TEXT_CUT"' |
    def id: if $cli == "codex" then select(test("^[A-Za-z0-9_-]*$")) else gsub("[^0-9a-f-]"; "") end;
    {child: $child, uuid: (.uuid | id), at, stop_uuid: ($stop_uuid | id), last_input_at, questions, text}' 2>/dev/null
}

cmd_child_log() {
  local last=0
  if [ "${1-}" = "--last" ]; then last=1; shift; fi
  [ "$#" -ge 1 ] || usage
  check_children "$@"
  need_parent
  local n rc line
  for n in "$@"; do
    rc=0
    child_record "$PARENT_TOP" "$n" || rc=$?
    if [ "$rc" -eq 3 ]; then
      echo "unreadable $n"
      continue
    fi
    if [ "$rc" -ne 0 ]; then echo "unreadable $n"; continue; fi
    if [ "$last" -eq 1 ]; then
      if line="$(child_log_last "$n" "$ES_HIT" "$(es_get "$ES_HIT" stop_uuid)")" && [ -n "$line" ]; then
        printf '%s\n' "$line"
      else
        echo "unreadable $n"
      fi
    elif line="$(child_log_line "$ES_HIT")" && [ -n "$line" ]; then
      printf '%s\t%s\n' "$n" "$line"
    else
      echo "unreadable $n"
    fi
  done
  exit 0
}

# 完了の印が付き、安全確認を全部通った子だけ、端末を閉じてワークツリーとローカルブランチを消す。
# 子ごとに stdout へ 1 行（reaped / reaped branch-kept / gone / kept <理由>）
# git を -C <dir> 付き（dir が空でなければ）か今のディレクトリで呼ぶ（<dir> <git の引数...>）
gitx() {
  local d="$1"
  shift
  if [ -n "$d" ]; then git -C "$d" "$@"; else git "$@"; fi
}

# gh pr list を -R <repo> 付き（repo が空でなければ）か今のリポジトリで呼ぶ（<repo> <gh pr list の引数...>）
ghpr() {
  local r="$1"
  shift
  if [ -n "$r" ]; then gh pr list -R "$r" "$@"; else gh pr list "$@"; fi
}

cmd_reap() {
  local child_cli
  [ "$#" -ge 1 ] || usage
  check_children "$@"
  need_parent
  launchers_gate "$@"

  local n f w path branch st head heads sheads rmres tip seen=" "
  local legacy allprs istate lsout btip="" base="${EPIC_DISPATCH_BASE:-main}"
  local rr wd gd cbase bkey bvar fvar erec
  for n in "$@"; do
    case "$seen" in *" $n "*) continue ;; esac
    seen="$seen$n "
    # 子の記録は、親のワークツリー（今のワークツリー）の記録だけを見る。記録の無い子は片付け済み
    child_record "$PARENT_TOP" "$n"
    case $? in
      0) ;;
      2) echo "kept $n ambiguous"; continue ;;
      3) echo "kept $n state-unreadable"; continue ;;
      *) echo "gone $n"; continue ;;
    esac
    f="$ES_HIT"
    child_cli="$(es_child_cli "$f")" || { echo "kept $n state-unreadable"; continue; }
    path="$(es_get "$f" worktree)"
    # 子のワークツリーがもう無ければ記録を消して gone
    if [ -z "$path" ] || [ ! -d "$path" ]; then
      rm -f "$f"; echo "gone $n"; continue
    fi
    # 片付けは記録の launcher の部品で行う。その部品が使えない子だけ残す
    LAUNCHER_NAME="$(es_get "$f" launcher)"
    launcher_usable "$LAUNCHER_NAME" || { echo "kept $n launcher-unavailable"; continue; }
    [ "$(es_get "$f" status)" = "done" ] || { echo "kept $n not-done"; continue; }
    # 記録の repo がエピックのリポジトリと違う子は、PR の照会を子のリポジトリ（-R）に、base の照会を子のワークツリーの
    # origin に、base の名前を記録の base に向ける。同じリポジトリの子は今のまま
    rr=""; wd=""; gd=""; cbase="$base"
    erec="$(es_get "$f" epic)"
    if [ -n "$erec" ] && [ "$(es_get "$f" repo)" != "${erec%%#*}" ]; then
      rr="$(es_get "$f" repo)"; wd="$path"
      cbase="$(es_get "$f" base)"; [ -n "$cbase" ] || cbase="main"
    fi
    st="$(git -C "$path" status --porcelain)" || { echo "kept $n git-failed"; continue; }
    [ -z "$st" ] || { echo "kept $n dirty"; continue; }
    [ ! -e "$path/LLM" ] || { echo "kept $n llm-logs"; continue; }
    branch="$(es_get "$f" branch)"
    branch="${branch#refs/heads/}"
    [ -n "$branch" ] || { echo "kept $n no-branch"; continue; }
    head="$(git -C "$path" rev-parse HEAD)" || head=""
    heads="$(ghpr "$rr" --head "$branch" --state merged --json headRefOid --jq '.[].headRefOid')" \
      || { echo "kept $n pr-lookup-failed"; continue; }
    if [ -z "$head" ] || ! printf '%s\n' "$heads" | grep -qxF -- "$head"; then
      # squash マージでは別名のブランチの PR で入ることがある。HEAD を先端に持つマージ済み PR を
      # ブランチ名を問わず探す（最終判定は headRefOid と HEAD の完全一致のまま）
      sheads=""
      if [ -n "$head" ]; then
        sheads="$(ghpr "$rr" --state merged --search "$head" --json headRefOid --jq '.[].headRefOid')" \
          || { echo "kept $n pr-lookup-failed"; continue; }
      fi
      if [ -z "$head" ] || ! printf '%s\n' "$sheads" | grep -qxF -- "$head"; then
        legacy="head-mismatch"
        if [ -z "$heads" ] && [ -z "$sheads" ]; then legacy="no-merged-pr"; fi
        # PR が 1 件も無く issue が閉じた子（PR を伴わない記録先）は、HEAD がリモートの今の base に
        # 含まれるときだけ片付ける。判定の相手は手元の追跡参照ではなく ls-remote で取った今の先端
        [ -n "$head" ] || { echo "kept $n $legacy"; continue; }
        allprs="$(ghpr "$rr" --head "$branch" --state all --json number --jq '.[].number')" \
          || { echo "kept $n pr-lookup-failed"; continue; }
        [ -z "$allprs" ] || { echo "kept $n $legacy"; continue; }
        istate="$(gh api "$(issue_api "$n" "$f")" --jq .state)" \
          || { echo "kept $n issue-lookup-failed"; continue; }
        [ "$istate" = closed ] || { echo "kept $n $legacy"; continue; }
        # base の先端は、リポジトリと base の組ごとに 1 回だけ読む（別のリポジトリの子の先端を使い回さない）
        bkey="$(var_key "${rr:-same}")_$(var_key "$cbase")"
        bvar="REAPT_$bkey"; fvar="REAPF_$bkey"
        if [ -z "${!bvar-}" ]; then
          btip=""
          if lsout="$(gitx "$wd" ls-remote origin "refs/heads/$cbase")"; then
            btip="$(printf '%s\n' "$lsout" | awk 'NR==1{print $1}')"
            case "$btip" in
              *[!0-9a-f]*) btip="" ;;
              *) [ "${#btip}" -eq 40 ] || btip="" ;;
            esac
          fi
          printf -v "$bvar" '%s' "L$btip"
        fi
        btip="${!bvar}"; btip="${btip#L}"
        [ -n "$btip" ] || { echo "kept $n base-lookup-failed"; continue; }
        if ! gitx "$wd" cat-file -e "$btip^{commit}" >&2; then
          if [ -z "${!fvar-}" ]; then
            printf -v "$fvar" '%s' 1
            gitx "$wd" fetch origin "$cbase" >&2 || true
          fi
          gitx "$wd" cat-file -e "$btip^{commit}" >&2 || { echo "kept $n base-lookup-failed"; continue; }
        fi
        git -C "$path" merge-base --is-ancestor "$head" "$btip" >&2
        case "$?" in
          0) ;;
          1) echo "kept $n unmerged-commits"; continue ;;
          *) echo "kept $n git-failed"; continue ;;
        esac
      fi
    fi
    # 別のリポジトリの子のブランチの片付けは子の clone に向ける。ワークツリーが消える前（orca worktree rm の前）に
    # 共通の git ディレクトリを控える
    if [ -n "$wd" ]; then
      gd="$(git -C "$path" rev-parse --path-format=absolute --git-common-dir)" && [ -n "$gd" ] \
        || { echo "kept $n git-failed"; continue; }
    fi
    # 端末を閉じる。閉じが失敗したら（子のターンが終わっておらず terminal_close_incomplete になることがある）、
    # 部品が端末の一覧を stderr に出し、待ってから 1 回だけ閉じ直す。それでも駄目なら主の操作に回す
    close_wait="${EPIC_DISPATCH_REAP_CLOSE_RETRY_WAIT:-10}"
    case "$close_wait" in ''|*[!0-9]*) close_wait=10 ;; esac
    if ! launcher close "$path" "$n"; then
      if [ "$LAUNCHER_NAME" = tmux ]; then
        echo "owner action for #$n: close the tmux window of $path by hand (wait for the child's running turn to end), then run: epic-dispatch.sh reap $n" >&2
      else
        echo "owner action for #$n: open the workspace $path in Orca, wait for the child's running turn to end or close its terminals by hand, then run: epic-dispatch.sh reap $n" >&2
      fi
      echo "kept $n close-failed"; continue
    fi
    # 端末を閉じている間に子が gitignore 対象の LLM/ を作ることがあり、--force なしの rm でも ignored のログは
    # 守られない。rm の直前に LLM/ の有無を読み直す（端末は閉じ済みで、ワークツリーは残す）
    [ ! -e "$path/LLM" ] || { echo "kept $n llm-logs"; continue; }
    # ワークツリーを消す（部品は --force を付けない。確認のあとに増えた未コミットの変更があれば rm が止まる）。
    # 消せなければ部品が出した理由の語（rm-failed / rm-failed-terminal-sweep）を付けて残す。再試行もしない
    # rm の通常の stdout は切り出す前と同じく reap の stdout に出す（部品の stdout は理由の語だけ）。
    # コマンド置換の外側の stdout を FD 3 に保持して渡し、部品が中継する
    if ! { rmres="$(EPIC_LAUNCH_STDOUT_FD=3 launcher remove "$path")"; } 3>&1; then
      echo "kept $n ${rmres:-rm-failed}"; continue
    fi
    if tip="$(gitx "$gd" rev-parse --verify --quiet "refs/heads/$branch")"; then
      # Orca は rm の exit 0 のあともワークツリーを非同期で消すことがあり、git の一覧から外れるまで
      # そのブランチは消せない。先端が HEAD と同じときだけ、外れるのを上限つきで待つ
      # （git worktree list が失敗したら残っているものとして待つ。上限を超えたら branch-kept）
      attached=0
      if [ "$tip" = "$head" ]; then
        dt="${EPIC_DISPATCH_REAP_DETACH_TIMEOUT:-30}"; di="${EPIC_DISPATCH_REAP_DETACH_INTERVAL:-1}"
        case "$dt" in ''|*[!0-9]*) dt=30 ;; esac
        case "$di" in ''|*[!0-9]*|0) di=1 ;; esac
        tries=$(( dt / di + 1 ))
        started=$SECONDS
        while :; do
          if wtl="$(gitx "$gd" worktree list --porcelain)" && ! printf '%s\n' "$wtl" | grep -qxF -- "worktree $path"; then
            attached=0
            # 別のワークツリーが同じブランチを checkout していたら消さない（update-ref -d は
            # branch -D と違い、使用中のブランチでも消せてしまうので、ここで同じ保護を入れる）
            if printf '%s\n' "$wtl" | grep -qxF -- "branch refs/heads/$branch"; then
              attached=1
              echo "branch $branch is checked out by another worktree; not deleting it" >&2
            fi
            break
          fi
          attached=1
          tries=$(( tries - 1 ))
          [ "$tries" -gt 0 ] || break
          [ $(( SECONDS - started )) -lt "$dt" ] || break
          echo "waiting for the worktree to leave git: $path" >&2
          sleep "$di"
        done
      fi
      # 待っている間に先端が進んだかもしれないので、消す直前に読み直して HEAD と比べる。
      # 削除は期待 OID つきの update-ref -d にして、読み直しから削除までの間に別プロセスが
      # ref を進めたときも Git 側で不一致として失敗させる（非 0 は branch-kept）
      if [ "$tip" = "$head" ] && [ "$attached" -eq 0 ] \
        && tip2="$(gitx "$gd" rev-parse --verify --quiet "refs/heads/$branch")" && [ "$tip2" = "$head" ] \
        && gitx "$gd" update-ref -d "refs/heads/$branch" "$head" >&2; then
        rm -f "$f"; echo "reaped $n"
      else
        rm -f "$f"; echo "reaped $n branch-kept"
      fi
    else
      rm -f "$f"; echo "reaped $n"
    fi
  done
  exit 0
}

# 記録の無い Orca の子（この変更の前に起動した子）を記録に取り込む。親を起動し直したときに使う
cmd_adopt() {
  [ "$#" -ge 2 ] || usage
  local epic="$1"; shift
  is_num "$epic" || { echo "not an issue number: $epic" >&2; usage; }
  check_children "$@"
  launcher_env_check || usage
  pick_launcher
  launcher available || exit 1
  command -v jq >/dev/null 2>&1 || { echo "jq is not on PATH" >&2; exit 1; }
  local base="${EPIC_DISPATCH_BASE:-main}" current repo cid parent erepo list lname="$LAUNCHER_NAME"
  if [ -n "$PICKED_HERE" ]; then current="$PICKED_HERE"; else current="$(launcher here)" || exit 1; fi
  repo="$(printf '%s' "$current" | jq -r '.repo_id // empty' 2>/dev/null)"
  cid="$(printf '%s' "$current" | jq -r '.worktree_id // empty' 2>/dev/null)"
  if [ "$lname" = orca ]; then
    [ -n "$repo" ] || { echo "orca worktree current --json has no repoId" >&2; exit 1; }
  fi
  parent="$(toplevel)" && [ -n "$parent" ] || { echo "git rev-parse failed" >&2; exit 1; }
  erepo="$(es_epic_repo)" || exit 1
  list="$(launcher list)" || exit 1
  # tmux の部品は子を知らない（list は空）ので、記録の無い既存の子は拾えず adopt は全員 none になる
  if [ "$lname" = orca ] && [ -z "$cid" ]; then echo "orca worktree current --json has no id; no child is found" >&2; fi

  local n num crepo f hits cnt w b st sp failed=0
  for n in "$@"; do
    es_parse_arg "$n"; num="$ES_ARG_NUM"; crepo="${ES_ARG_REPO:-$erepo}"
    f="$(es_path "$erepo" "$epic" "$crepo" "$num")"
    if [ -e "$f" ]; then
      if es_read "$f" >/dev/null; then echo "skipped $n"
      else echo "unreadable state record: $f" >&2; echo "failed $n state-unreadable"; failed=1; fi
      continue
    fi
    # 部品の一覧（list）は今のワークツリーと同じリポジトリのワークツリーだけを持つ
    if [ "$crepo" != "$erepo" ] || [ -z "$cid" ]; then echo "none $n"; continue; fi
    hits="$(printf '%s' "$list" | jq -c -s --arg r "$repo" --arg n "$num" --arg p "$cid" \
      '[.[] | select(.repo_id == $r and .issue == $n and .parent_id == $p)]')"
    cnt="$(printf '%s' "$hits" | jq 'length')"
    if [ "$cnt" -eq 0 ]; then echo "none $n"; continue; fi
    if [ "$cnt" -gt 1 ]; then
      echo "two or more Orca worktrees for $n under this parent" >&2
      echo "failed $n ambiguous"; failed=1; continue
    fi
    # status と stop は部品が記録の語に読み替えた値
    w="$(printf '%s' "$hits" | jq -r '.[0].path')"
    b="$(printf '%s' "$hits" | jq -r '.[0].branch')"
    st="$(printf '%s' "$hits" | jq -r '.[0].status')"
    sp="$(printf '%s' "$hits" | jq -r '.[0].stop')"
    if ! es_write "$f" "$(es_new_record "$erepo" "$epic" "$crepo" "$num" "$lname" "$parent" "$w" "$b" "$base" "$st" "$sp")"; then
      echo "could not write the state record: $f" >&2
      echo "failed $n"; failed=1; continue
    fi
    echo "adopted $n"
  done
  exit "$failed"
}

# エピックの状態ディレクトリ（EPIC_STATE_ROOT 直下の 1 つ）を消す。エピックの完了時に使う
cmd_clear() {
  [ "$#" -eq 1 ] || usage
  local epic="$1" home="${HOME%/}" erepo name d rf c
  [[ "$epic" =~ ^[0-9]+$ ]] || { echo "not an issue number: $epic" >&2; usage; }
  if [ "$ES_ROOT" = "/" ] || [ -z "$ES_ROOT" ] || { [ -n "$home" ] && [ "$ES_ROOT" = "$home" ]; }; then
    echo "refusing to clear under EPIC_STATE_ROOT=$ES_ROOT (the root or the home directory itself)" >&2; exit 1
  fi
  erepo="$(es_epic_repo)" || exit 1
  name="$(es_name "$erepo" "$epic")"
  case "$name" in
    */*|*..*) echo "refusing to clear an unexpected directory name: $name" >&2; exit 1 ;;
  esac
  d="$ES_ROOT/$name"
  if [ -L "$d" ]; then echo "refusing to clear a symbolic link: $d" >&2; exit 1; fi
  if [ ! -e "$d" ]; then echo "none $epic"; exit 0; fi
  [ -d "$d" ] || { echo "not a directory: $d" >&2; exit 1; }
  for rf in "$d"/*.json; do
    [ -f "$rf" ] || continue
    c="$(es_get "$rf" child)"
    echo "remaining state record: ${c:-unreadable} ($rf)" >&2
  done
  rm -rf -- "$d" || { echo "could not remove $d" >&2; exit 1; }
  echo "cleared $epic"
}

[ "$#" -ge 1 ] || usage
case "$1" in -h|--help) help_text; exit 0 ;; esac
sub="$1"; shift
es_check_env || usage
es_root_init || { case "$sub" in route|mark|max-parallel) ;; *) exit 1 ;; esac; }
case "$sub" in
  route) cmd_route "$@" ;;
  launch) cmd_launch "$@" ;;
  retry-start) cmd_retry_start "$@"; exit $? ;;
  reply) cmd_reply "$@" ;;
  notify-closed) cmd_notify_closed "$@" ;;
  wait) cmd_wait "$@" ;;
  mark) cmd_mark "$@" ;;
  reap) cmd_reap "$@" ;;
  pending-owner) cmd_pending_owner "$@" ;;
  dismiss) cmd_dismiss "$@" ;;
  told) cmd_told "$@" ;;
  child-log) cmd_child_log "$@" ;;
  adopt) cmd_adopt "$@" ;;
  clear) cmd_clear "$@" ;;
  max-parallel) cmd_max_parallel "$@" ;;
  in-use) cmd_in_use "$@" ;;
  *) usage ;;
esac

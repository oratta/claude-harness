# dev-workflow-subagent-waiting Specification

## Purpose
dev-workflow のサブエージェント（W / R1 / G）が長時間処理の完了をどう待つかの契約 — 待つためにターンを終えない・完了シグナルを経路ごとに定める・前景の有限ループを上限回数まで呼び直す・待ち値は Bash ツールの timeout パラメータにミリ秒で指定する。

## Requirements

### Requirement: サブエージェントは完了を待つためにターンを終えない
dev-workflow のサブエージェント（W / R1 / G）は、長時間処理（Codex レビュー・フルテスト・ビルド）の完了通知を待つ目的でターンを終えてはならない（MUST NOT）。名前付き background サブエージェントは idle になっても自分の背景タスクの完了では再起動されず、完了通知はキューに積まれるだけで新しいターンを起こさないためである。待ちは同一ターン内の前景ポーリングで行わなければならない（MUST）。Monitor ツールや `run_in_background` の「完了したら続きが動く」挙動に依存してはならない（MUST NOT）。ただし禁止されるのは待ち方であって起動方法ではなく、10 分を超えうる処理を `run_in_background` で起動すること自体は許可される（SHALL）。この禁止はサブエージェントに限られ、背景タスクの完了で再起動されるメインセッションには適用されない（SHALL）。この禁止は手順書の記述だけでなく、要件「未完了の背景タスクを残したサブエージェントの停止を実行時に拒否する」の hook で実行時に守らせる（SHALL）。

#### Scenario: Codex レビューの完了を待つ
- **WHEN** サブエージェントが `run_in_background` で Codex レビューを起動した
- **THEN** そのターンを終えずに、同一ターン内で前景の待ちループを呼んで完了を確認する

#### Scenario: 通知待ちでターンを終えようとする
- **WHEN** サブエージェントが「完了通知を待つ」旨のテキストだけを出してターンを終えようとする
- **THEN** 手順書がそれを禁止しており、自分の背景タスクが未完了なら SubagentStop hook が停止を拒否して前景の待ちループで待つよう理由を返す

### Requirement: 完了シグナルを経路ごとに定める
待ちループの終了条件は、起動経路ごとに正本が一意に定めなければならない（MUST）。実装者が検知方法を自分で発明してはならない（MUST NOT）。`codex exec` も `codex-companion.mjs` も出力に完了マーカーを書かないため、検知の仕掛けは起動側で用意する。

起動と待ちは別々の Bash 呼び出しになりシェル変数が引き継がれないため、正本の雛形は出力ファイルのパスと完了マーカーを起動前に決めて待ち側に literal で書く形で示さなければならない（MUST）。雛形どおりに実行して未定義の変数が残ってはならない（MUST NOT。出力ファイルを作る手順を雛形に含める）。

- **`codex exec` 直叩き経路**: 起動コマンドに完了マーカーを書き足し、そのマーカーの出現をポーリングの終了条件とする（MUST）。**マーカーは実行ごとに一意でなければならない（MUST）** — 固定文字列にすると、レビュー対象の文書がその文字列を含むだけでポーリングが誤って成立し、まだ動いているジョブを完了と誤認する（2026-09-09 に実際に発生）。**一意性は排他生成で与えなければならない（MUST）** — 正本の雛形は、生成に成功した時点で名前の非重複が確定する手段（`mktemp -d` = `mkdtemp(3)` の `O_EXCL`）で nonce を作る形で示す。乱数や秒精度の値（`uuidgen` / `$RANDOM` / `date +%s`）を一意性の根拠にしてはならない（MUST NOT） — これらは「たぶん被らない値」を作るだけで、被っていないことを誰も確認していない。実際に 2026-09-09 には、同一プロセスの複数のコマンド置換サブシェルが同じ乱数状態を継承して 5 回とも同じ nonce になった。秒精度の値は並行して走る G / W / R1 が同じ秒に衝突し、一方の完了マーカーが他方の未完了ジョブを完了扱いにする。生成した値は、`codex exec` を起動する前に**非空・英数字（`[A-Za-z0-9]`）のみ・十分な長さ（既定は 16 文字以上）を検証し、満たさなければ起動せず非 0 で終了しなければならない（MUST）**。検証を通らない値をサニタイズして続行してはならない（MUST NOT。壊れた値のまま起動して落ちずに間違うため）。文字集合を英数字に限るのは、nonce をそのまま拡張正規表現に埋めるためで、正規表現メタ文字を含む nonce は意図しない文字列に誤マッチする（`a.b` が `axb` に一致する）。**プロンプトファイルとログファイルは生成した専用ディレクトリの配下に置き、固定パスを使ってはならない（MUST NOT）** — 固定パスは並行ジョブ間で互いに上書きする。照合は行頭と行末をアンカーした完全な形（`^__CODEX_DONE_<nonce>__ rc=[0-9]+$`）で行い、部分一致で照合してはならない（MUST NOT）。`rc=` の値で成否を判定する（SHALL）
- **レビュー指示は標準入力から渡す（MUST）**: 起動の雛形は指示文をコマンドライン引数に埋め込んではならない（MUST NOT。`"` / `` ` `` / `$(...)` を含む指示文で引数が壊れるか、意図しないコマンドが実行される）。指示文はクォート付きヒアドキュメントでファイルに保存し、`codex exec … - < <プロンプトファイル>` の形で渡す（SHALL。`codex exec` は引数を省くか `-` を渡すと標準入力から指示を読む）
- **`codex-companion.mjs` 経路**: `status <job-id> --wait --timeout-ms 540000 --json` の出力でタイムアウトと完了を区別しなければならない（MUST）。**exit code で区別してはならない（MUST NOT）** — companion の `handleStatus` は結果を出力して return するだけで `process.exitCode` を設定せず、タイムアウトでも完了でも 0 を返す（2026-09-09 に実測）。判定は `--json` 出力の `waitTimedOut`（`true` = 未決着）と `.job.status` で行う（SHALL）。出力ファイルの内容を推測してはならない（MUST NOT）

#### Scenario: codex exec を直叩きする
- **WHEN** サブエージェントが `codex exec` を `run_in_background` で起動する
- **THEN** 起動ごとに一意な nonce を埋めた完了マーカーを書き足す雛形が正本に示され、ポーリングは両端をアンカーした照合でそのマーカーの出現を待つ

#### Scenario: レビュー対象の文書が完了マーカーの文字列を含む
- **WHEN** Codex が出力の中で完了マーカーに言及する
- **THEN** nonce と両端のアンカーによって照合が成立せず、ポーリングは実プロセスの完了まで続く

#### Scenario: 複数のサブエージェントが同じ秒に起動する
- **WHEN** G と W が並行して `codex exec` を起動する
- **THEN** 雛形が示す nonce の生成方法では両者の nonce が衝突せず、一方の完了マーカーが他方の待ちループを終わらせない

#### Scenario: nonce の生成に失敗する
- **WHEN** 一時ディレクトリの生成そのものが失敗する、または生成された値が空・英数字以外を含む・既定の長さに満たない
- **THEN** `codex exec` を起動せず非 0 で終了し、値を直して続行したり固定パスへ縮退したりしない

#### Scenario: レビュー指示にシェルのメタ文字が含まれる
- **WHEN** レビュー指示文が `"` / `` ` `` / `$(...)` を含む
- **THEN** 雛形は指示文をファイルに保存して標準入力から渡すため、指示文は展開も実行もされずそのまま Codex に届く

#### Scenario: companion 経由で起動する
- **WHEN** サブエージェントが `codex-companion.mjs task` でジョブを投げる
- **THEN** 待ちは `status <job-id> --wait --timeout-ms 540000 --json` の `waitTimedOut` で判定し、exit code を完了の根拠にしない

### Requirement: 待ちは前景の有限ループを上限回数まで呼び直す
待ちループは Bash ツール呼び出しの `timeout` パラメータを明示した前景実行の中で、終了条件を持つ有限ループ（例: `until <完了シグナル>; do sleep <間隔>; done`）として書かなければならない（MUST）。1 回の呼び出しで完了しなければ、同じ呼び出しをもう一度発行して待ちを継続する（SHALL。1 回の Bash 呼び出しはターンの終わりではない）。行頭の裸の長時間 `sleep` は使わない（MUST NOT）が、ループ内の `sleep` は許可対象である。

**総待ちには上限を設けなければならない（MUST）。** 既定は前景ループ 3 回（540000 ms × 3 = 27 分）とする。上限に達しても完了しない場合は待ちをやめ、経路ごとの分岐に入らなければならない（MUST）。G は `needs-reviewer` を return し、根拠に「Codex タイムアウト（27 分）」と書く。この上限が `skills/pr-review-gate/stages/review-run.md` 手順 2-1 のタイムアウト条件の定義であり、フォールバックの発火点になる（SHALL。不可判定の条件名はそちらが正本で、ここには再掲しない）。W / R1 は待ちをやめて本体に return する。上限なしに待ち続けてはならない（MUST NOT。ジョブが死んで出力が来ない場合と、単に時間がかかっている場合を区別できなくなるため）。

**待ちをやめて return するとき（上限到達のほか、背景タスクの結果を使わないと決めて放棄するときも含む）は、return する前にその背景タスクを TaskStop ツール（旧名 KillShell）で停止しなければならない（MUST）。** 停止するとそのタスクは SubagentStop の payload `background_tasks` から消えるので、要件「未完了の背景タスクを残したサブエージェントの停止を実行時に拒否する」の hook がその停止を通す。これが上限到達後の正当な出口であり、停止せずに return しようとすると hook に拒否される。return には停止したタスクと、どこまで待ったかを書く（SHALL）。

#### Scenario: 1 回の待ちで完了しない
- **WHEN** 前景の待ちループがタイムアウトしても対象の処理が終わっていない
- **THEN** 同じ待ちループをもう一度呼び出し、ターンは継続したままである

#### Scenario: 上限回数まで待っても完了しない
- **WHEN** 前景ループを 3 回（合計 27 分）呼んでも完了シグナルが現れない
- **THEN** 待ちをやめ、背景タスクを TaskStop で停止してから、G は `needs-reviewer`（根拠に「Codex タイムアウト（27 分）」）を return し、W / R1 は本体に return する。停止の hook はこの return を 1 回目で通す

#### Scenario: 待ちに入る前の告知
- **WHEN** サブエージェントが長い待ちループに入る
- **THEN** これから最大何分待つか（1 回あたり 9 分・上限 27 分）を出力してからループに入る

### Requirement: 待ち値は Bash ツールの timeout パラメータにミリ秒で指定する
待ち値は Bash ツール呼び出しの `timeout` パラメータ（ミリ秒）に指定しなければならない（MUST）。シェルの `timeout(1)` コマンドを使ってはならない（MUST NOT。macOS の既定には GNU `timeout` が無く `gtimeout` になるため、環境依存になる）。Bash ツールの前景上限は 600000 ms であり、手順書が示す待ち値（Bash ツールの `timeout`、`codex-companion.mjs status --wait --timeout-ms`）はすべて 600000 未満でなければならない（MUST）。dev-workflow の既定値は 540000 ms（9 分）とし、上限ちょうどを指定して後処理ごと打ち切られることを避ける（SHALL）。

#### Scenario: 待ちループの示し方
- **WHEN** 手順書が待ちループを例示する
- **THEN** Bash ツールの入力の形（`command` に `until … do sleep … done`、`timeout` に 540000）で示され、シェルの `timeout` コマンドは現れない

#### Scenario: companion の待ち値
- **WHEN** 手順書が `codex-companion.mjs status <job-id> --wait --timeout-ms <値>` を示す
- **THEN** `<値>` は 600000 未満であり、既定として 540000 が示されている

### Requirement: 待ち方の契約は共有 references に 1 本置く
待ち方の正本は `plugins/dev-workflow/references/subagent-waiting.md` に置かなければならない（MUST）。`skills/develop/references/roles/worker/implement.md`・`spec-reviewer.md`・`gate-runner.md` と `skills/pr-review-gate/SKILL.md` は、禁止そのものを 1 行で書いたうえでこの正本を参照する（SHALL）。同じ待ち方の手順を複数のファイルに複製してはならない（MUST NOT）。

複製の禁止は具体的に、**完了マーカーの雛形・具体の待ち値（`--timeout-ms <数値>` / `timeout: <数値>`）・総待ちの上限（回数と分数）を正本以外の文書に書かないこと**を指す（MUST NOT）。指示書に残してよいのは、禁止の 1 行・正本への参照・その役割固有の分岐（G なら上限到達時の `needs-reviewer`）・起動コマンドそのものの事実（どのバイナリをどのフラグで呼ぶか）である（SHALL）。この境界は退行検出で機械的に守る（MUST）。指示書に再掲した手順が正本と食い違ったまま残る事故が実際に起きたため（2026-09-09 のレビューで、gate-runner に再掲した companion の判定方法が事実と食い違っていた）。

#### Scenario: 正本の所在
- **WHEN** サブエージェントが待ち方の詳細を知りたい
- **THEN** 自分の指示書にある 1 行から `references/subagent-waiting.md` に到達できる

#### Scenario: 指示書に手順を再掲する
- **WHEN** 指示書に完了マーカーの雛形や具体の待ち値を書き戻す
- **THEN** 退行検出が失敗し、正本へ参照を寄せるよう促す

#### Scenario: 待ちの規約の所在

- **WHEN** `worker/implement.md` の全経路共通の大原則を読む
- **THEN** 長時間処理の完了を待つ目的でターンを終えないことと、正本が `plugins/dev-workflow/references/subagent-waiting.md` であることが書かれている

### Requirement: 待ち方の退行を機械検出する
`plugins/dev-workflow/tests/subagent-waiting.bats` が、dev-workflow の手順書と正本に対して次の各点を検査しなければならない（MUST）。

1. 待ちを背景タスクの完了通知や Monitor に委ねる指示が残っていないこと
2. 文書中に現れる `--timeout-ms <数値>` と `timeout: <数値>` の 2 パターンの数値がすべて前景上限未満であること。上限値はスイート内の 1 変数（`FOREGROUND_LIMIT_MS=600000`）にまとめ、出典（Claude Code の Bash ツールの前景上限）をコメントで書く（SHALL）。この 2 パターン以外の `timeout` の出現は検査対象にしない（無関係な出現が大半のため）
3. `skills/develop/references/roles/worker/implement.md`・`spec-reviewer.md`・`gate-runner.md` に、待ちでターンを終えない旨の記述と `references/subagent-waiting.md` への参照があること
4. 完了マーカーの雛形・具体の待ち値・総待ちの上限が、サブエージェントが読む指示書（W / R1 / G と `skills/pr-review-gate/SKILL.md`）に再掲されていないこと
5. 正本の `codex exec` 雛形を、文言検査と実行時検査の 2 本立てで検査すること（MUST）
   - **文言検査**: nonce が排他生成（`mktemp -d`）で作られる形であること、`date +%s` と `$RANDOM` を nonce の作り方として例示していないこと（「使わない」と禁じる文の中の出現は許す）、プロンプトとログが固定パス（`/tmp/codex-prompt-` / `/tmp/codex-review-`）ではなく生成したディレクトリの配下に置かれること、レビュー指示を標準入力から渡す形であること
   - **実行時検査**: 正本から nonce を作る手順の雛形を抽出して実際に実行し、(a) **同一プロセス内での複数回の呼び出しで nonce が重複しないこと**、(b) 生成された値が英数字のみで既定の長さ以上であること、(c) 一時ディレクトリの生成に失敗したときは非 0 で終了し nonce を印字しないこと、(d) プロンプトが生成したディレクトリの配下に書かれることを検査する

雛形は「読まれる文書」であると同時に「実行されるコード」なので、文言検査だけでは弱体化（テンプレートの `X` を減らす等）が素通りする。実行時検査で (a) を見るときは、抽出したブロックを連結した 1 本のスクリプトを 1 回実行しなければならない（MUST）— 乱数状態の継承は同一プロセス内でしか現れず、別プロセスで繰り返すと原理的に検出できないため。**(a) は、サブエージェントが実際に雛形を走らせるシェルを対象に含めなければならない（MUST）** — 乱数状態がサブシェルに継承されるかどうかはシェルごとに違うため。2026-09-09 の実測では、16 文字に整えた `$RANDOM` 版を 10 個連結して 1 プロセスで走らせると、`sh` と `bash`（3.2.57）はコマンド置換のサブシェルごとに再シードするので 10 個とも別の値になり (a) を素通りしたが、`zsh`（5.9）は 10 個とも同じ値になり (a) が落とした。Claude Code の Bash ツールのシェルは `zsh` なので（`ps -p $$ -o comm=` が `/bin/zsh`）、`zsh` を対象から外してはならない（MUST NOT）。対象シェルのいずれかが環境に無い場合はそのシェルだけを飛ばし、検査全体を skip してはならない（MUST NOT）。文言検査・(a)・(b) の 3 つを併せて 1 つの網とする（SHALL）。

禁止語のブラックリストは既知の言い換えしか止められず、意味を保った別の言い回しは素通りする（grep で意味は見られない）。網羅性を担うのは構造検査（background 起動を書く文書は前景ポーリング・禁止 1 行・正本参照を必ず併記していること、および上記 4 の再掲禁止）であり、ブラックリストはその補助と位置づける（SHALL）。この限界はスイート内のコメントに明記する（SHALL）。

正本ファイル自身とテスト自身は禁止語を説明のために含むため、禁止語スキャンの対象から除外する（SHALL）。

#### Scenario: 古い書き方に戻したとき
- **WHEN** 手順書の待ち値を 900000 に戻す、または待ちでターンを終える指示を書き戻す
- **THEN** `scripts/test.sh` が失敗し、どのファイルの何を直すかを示す

#### Scenario: 雛形の nonce 生成を弱めたとき
- **WHEN** 正本の雛形を乱数ベースに戻す、または nonce の長さの下限を減らす
- **THEN** 抽出して実行する検査が nonce の重複または長さ不足を検出して失敗する

#### Scenario: 上限値の直し先
- **WHEN** ハーネス側の前景上限が変わる
- **THEN** スイート内の `FOREGROUND_LIMIT_MS` 1 か所を直せば検査全体が追随する

#### Scenario: 指示書に待ちの手順を再掲したとき
- **WHEN** 指示書に `--timeout-ms 540000` や完了マーカーの雛形を書き戻す
- **THEN** `scripts/test.sh` が失敗し、正本に寄せるよう示す

### Requirement: 未完了の背景タスクを残したサブエージェントの停止を実行時に拒否する
dev-workflow プラグインは `scripts/subagent-stop-guard.sh` を `hooks/hooks.json` の `SubagentStop` と `Stop` に登録しなければならない（MUST）。有効な `agent_id`（空でない文字列）がない Stop は、環境変数 `DEVELOP_ROLE` が空でないときだけ対象に加える（MUST。以下マーカー付き役）。有効な `agent_id` がある場合は印の有無によらず既存のサブエージェント経路を優先する（MUST）。hook は、停止しようとしているサブエージェント自身のトランスクリプトから自分が `run_in_background` で起動した背景タスクの ID を集め（所有の判定）、停止イベントの payload `background_tasks` にその ID が `status:"running"` で残っているものを未完了として数えなければならない（MUST）。起動の ID は Bash ツールの tool_result 本文 `Command running in background with ID: <id>.` から取る（SHALL。サブエージェント側のトランスクリプトでは `toolUseResult` が null で使えない、2026-09-27 の実測）。自分のトランスクリプトに起動の記録が無い ID は、`background_tasks` に `running` で残っていても数えない（MUST NOT。配列は親セッション全体の台帳で、本体や他のサブエージェントの背景タスクも入る）。`status` が `running` 以外の値、および配列に無い ID は終了したものとして通す（SHALL）。出力ファイルの更新時刻やプロセスの有無で完了を推定してはならない（MUST NOT）。

**守備範囲。** この検査は次の範囲だけを受け持つ（SHALL）。
- 入力の出どころ: hook の起動環境の `DEVELOP_ROLE` / `DEV_WORKFLOW_STOP_GUARD` / `TMPDIR`、Claude Code の停止イベント payload の識別・ログ欄（`agent_id` / `session_id` / `transcript_path` / `agent_transcript_path`）と `background_tasks` の `id` / `status`、対象自身のトランスクリプト（Claude Code が書く JSONL）、既存カウンタファイルとその読み書き可否。マーカー付き役は自身の `transcript_path` だけを使う
- 拾う誤り: Bash ツールの `run_in_background` で起動した背景タスクが `background_tasks` に `running` で残ったまま停止すること、の 1 つだけ。本体や兄弟のサブエージェントの背景タスクは所有の判定で外れるので、この誤りに含まれない
- 通す入力の例: 背景起動が無い停止／起動したすべてのタスクが `background_tasks` から消えている、または `status` が `running` でない停止（上限到達後に TaskStop で停止してから return する停止を含む）／印のないメインセッション（有効な `agent_id` がなく `DEVELOP_ROLE` が未設定か空）／python3 が無い・payload が壊れている・payload に `background_tasks` が無い・トランスクリプトが見つからない／安全な session_id が無い・カウンタを作成または読み書きできない／`DEV_WORKFLOW_STOP_GUARD=off`。主の環境へ空でない `DEVELOP_ROLE` が誤継承された場合は役として対象にすることを許容し、その主も未完了の所有タスクがあれば上限まで拒否する
- 守らないもの: `run_in_background` を使わず Bash の中で `nohup … &` や `setsid` で起こしたプロセス（tool_result に `Command running in background with ID:` が記録されない）／`codex-companion.mjs` の job／正本と食い違う待ち値・完了シグナル（文言検査が受け持つ）／拒否の上限回数まで理由を無視して停止を繰り返したサブエージェント／payload に `background_tasks` を持たない版の Claude Code（この版では判定を見送る）

新しい抜け道が見つかっても、この要件の完了条件は「拾う誤り」に挙げた 1 つを止めることであり、抜け道を塞ぎ切ることではない（SHALL）。守らないものに当たる指摘は、この要件の範囲外として扱う。

未完了が 1 件以上あれば、hook は stdout に `{"decision":"block","reason":"…"}` を出して停止を拒否しなければならない（MUST）。理由文には、未完了のタスク ID（取れれば出力ファイルのパスも）、完了を待つ目的でターンを終えてはならず前景の待ちループで完了を確認すること、**上限まで待ち終えた・結果を使わないと決めたなら TaskStop でそのタスクを停止してから終えること**、正本 `plugins/dev-workflow/references/subagent-waiting.md` の場所、今回が拒否の上限回数の何回目か（例 `1/3`）を含めなければならない（MUST）。待ち値・完了マーカーの雛形を理由文に再掲してはならない（MUST NOT）。拒否の回数表記は、hook の定数を正本とテストで突き合わせているので、指示書への再掲には当たらない（SHALL）。

マーカー付き役の対象トランスクリプトは payload の `transcript_path` 自身だけであり、`agent_transcript_path` や subagents 以下へ代替してはならない（MUST NOT）。役の `agent_id` は捏造しない（MUST NOT）。既存のサブエージェントの対象トランスクリプトは、payload に `agent_transcript_path` があればそれを使う（SHALL）。無いときは `transcript_path` の親ディレクトリ・`session_id`・`agent_id` から `<親>/<session_id>/subagents/agent-<agent_id>.jsonl` を導出し、そこに無ければ worktree 隔離のための探索を行う。この導出と探索の上限（深さ・件数・時間）は `scripts/context-tripwire.sh` と同じにする（SHALL）。

#### Scenario: 背景でテストを起動したままターンを終えようとする
- **WHEN** サブエージェントが `run_in_background` で test.sh を起動し、そのタスクが `background_tasks` に `running` で残ったままターンを終えようとする
- **THEN** hook が停止を拒否し、未完了のタスク ID・前景の待ちループで待つこと・上限まで待ったなら TaskStop で停止してから終えること・正本の場所・拒否の回数を理由として返す

#### Scenario: 背景タスクがすべて終わっている
- **WHEN** サブエージェントが起動した背景タスクがすべて `background_tasks` に無い、または `status` が `running` でない
- **THEN** hook は何も出力せず停止を通す

#### Scenario: 上限まで待ってから停止して return する
- **WHEN** 前景ループを上限回数まで回しても完了せず、サブエージェントが背景タスクを TaskStop で停止してから return する
- **THEN** TaskStop で停止したタスクは `background_tasks` から消えているので、hook は 1 回目の停止で通す

#### Scenario: 背景タスクを起動していない
- **WHEN** トランスクリプトに `Command running in background with ID:` を含む tool_result が 1 件も無い
- **THEN** hook は何も出力せず停止を通す

#### Scenario: 本体の背景タスクが動いている
- **WHEN** 本体が `ci-watch.sh wait` を `run_in_background` で起動しており、背景起動をしていないサブエージェントが停止する（`background_tasks` に本体の shell が `running` で入っている）
- **THEN** 自分の起動記録が無いので hook は何も出力せず停止を通す

#### Scenario: 範囲外の抜け道を指摘された
- **WHEN** Bash の中で `nohup … &` で起こしたプロセスを残したまま停止すると hook を通る、と指摘される
- **THEN** 守備範囲の「守らないもの」に当たるので、この要件の範囲外として扱い、塞ぐことを完了条件にしない

#### Scenario: マーカー付き役の Stop が未完了の背景タスクを拒否する
- **WHEN** `DEVELOP_ROLE=worker` で有効な `agent_id` のない Stop payload を渡し、自身の `transcript_path` に起動記録がある ID が `background_tasks` に running で残っている
- **THEN** `decision: block` と未完了 ID・前景待ち・TaskStop・正本パス・拒否回数を含む reason を exit 0 の JSON で返す
- **AND** `stop_hook_active=true` でも拒否上限以内は block する

#### Scenario: 自身が起動していないタスクと完了済みタスクを通す
- **WHEN** マーカー付き役の Stop に、自身の起動記録がない running ID、または自身の起動記録があるが running でないか台帳から消えた ID だけがある
- **THEN** stdout 空・exit 0 で停止を通す。別ログの起動記録や出力ファイルの更新時刻で所有・完了を推測しない

#### Scenario: マーカーがある既存サブエージェントの停止を変えない
- **WHEN** 有効な `agent_id` がある同じ SubagentStop payload を、`DEVELOP_ROLE` ありとなしで渡す
- **THEN** 既存の対象ログ・所有判定・回数・出力・終了コードが一致する

### Requirement: 停止の拒否は上限回数までの後詰めにする

**守備範囲**: 入力元と背景タスク判定の範囲は要件「未完了の背景タスクを残したサブエージェントの停止を実行時に拒否する」の「守備範囲」に従わなければならない（MUST）。この回数検査で拾う誤りは、理由を無視する停止を無限に拒否することと、役・別 session・既存 subagent のカウンタの混同である。通してよい例は、未完了タスクが残っていても上限到達後に再度停止すること、削除できないカウンタを残して停止を通すこと、見送り後に残った回数から拒否を再開することである。上限を繰り返して停止する経路やカウンタ操作を含む穴の完全封鎖を完了条件にしない。

正当な出口は「前景で完了まで待つ」か「TaskStop で停止してから終える」であり、hook の拒否回数の上限は、理由文を無視して停止を繰り返すサブエージェントを無限に止め続けないための後詰めである（SHALL）。hook は同じサブエージェント（`session_id` と `agent_id` の組）への拒否回数を `${TMPDIR:-/tmp}/dev-workflow-stop-guard/<session_id>-<agent_id>.count` に数え、正本 `subagent-waiting.md` の総待ちの上限回数（前景ループの回数）に達した後の停止は通さなければならない（MUST）。**停止を通す時点（上限到達で通す場合と、未完了の背景タスクが無く通す場合のいずれでも）でそのカウンタファイルを削除する（SHALL。削除できなくても停止は通す）。判定を見送って通す場合（対象トランスクリプトが見つからない・読めない場合、`DEV_WORKFLOW_STOP_GUARD=off` の場合など）はこの削除の対象外で、カウンタファイルは残る。残った値は、次に停止を通す時点で削除されるまで引き継がれ、その間の拒否は 1 回目からではなく残った回数の続きから数える（`2/3` から始まりうる）。拒否回数のファイルが読めない場合は、削除されるまで判定の見送りが続く。** マーカー付き役にも同じ上限回数・削除・見送り時の規則を適用する（MUST）。役のカウンタは `${TMPDIR:-/tmp}/dev-workflow-stop-guard/role-sessions/<session_id>.count` に置き、session_id は既存のパス部品検査を通す（SHALL）。役名や捏造した agent_id をキーにせず、既存 subagent の回数と混ざらないようにする（MUST）。拒否の判定に `stop_hook_active` を使ってはならない（MUST NOT）— 1 回拒否した後の継続中は常に真になり、2 回目以降の停止を無条件に通してしまうため。hook が持つ上限回数は 1 か所の定数にし、テストで正本の記述と一致することを検査しなければならない（MUST）。上限を超えて通すときは、その旨を stderr に 1 行出す（SHALL）。

#### Scenario: 上限回数まで拒否した後にもう一度止まる
- **WHEN** 同じサブエージェントをすでに上限回数まで拒否しており、未完了の背景タスクを残したままもう一度ターンを終えようとする
- **THEN** hook は停止を通し、上限を超えて通したことを stderr に 1 行出し、カウンタファイルを削除する

#### Scenario: 正本の上限回数を変えた
- **WHEN** 正本の総待ちの上限回数を変えたが、hook の定数を直していない
- **THEN** `scripts/test.sh` が失敗し、hook の定数を正本に合わせるよう示す

#### Scenario: 判定を見送って通した後はカウンタが残る
- **WHEN** サブエージェントが一度拒否されたあと、対象トランスクリプトが見つからないか読めない、または `DEV_WORKFLOW_STOP_GUARD=off` のために hook が判定を見送って停止を通す
- **THEN** hook はカウンタファイルを削除せず、そのあと停止を通してカウンタが削除される前に同じサブエージェントが再び拒否されるときの回数は、1 回目からではなく残った回数の続き（`2/3` など）から数える

#### Scenario: 正しく待ってから停止したのにカウンタが残っている
- **WHEN** サブエージェントが一度拒否されたあと、理由文どおりに前景で待つ、または TaskStop で背景タスクを停止してから停止し、未完了の背景タスクが無い状態で hook が停止を通す
- **THEN** hook はその時点でカウンタファイルを削除し、次のターンで同じサブエージェントが再び未完了の背景タスクを残して停止しようとしても拒否回数は 0 から数え直す

#### Scenario: 役の拒否上限とカウンタを session 単位で分離する
- **WHEN** 同じマーカー付き役の Stop を上限回数まで拒否し、さらにもう一度渡す
- **THEN** 既存と同じ上限到達の stderr を出して停止を通し、役のカウンタを削除する
- **AND** 別 session の役、同じ session の実在する subagent のカウンタは増減しない。未完了がなくなって通る場合も役のカウンタを消し、再度未完了となれば 1 回目から数える

### Requirement: 停止の拒否はサブエージェントに限り、判定できなければ通す

**守備範囲**: 入力元・対象選択と許容する入力は要件「未完了の背景タスクを残したサブエージェントの停止を実行時に拒否する」の「守備範囲」に従わなければならない（MUST）。この見送り判定で拾う誤りは、対象外の主を拒否すること、欠測や読めないカウンタで停止を妨げること、役の欠損ログを別ログで補うことである。通してよい例は、未完了タスクが実在していても台帳欠落・自身ログ欠落・安全でない session_id・読めないカウンタ・明示 off により無出力で停止することである。主の環境へ実際に印が誤継承されれば役扱いを許容し、印の認証・欠測や抜け道の完全封鎖を完了条件にしない。

hook は有効な `agent_id` がなく `DEVELOP_ROLE` も未設定か空の停止（印のないメインセッション）に対して何も出力してはならない（MUST NOT）。python3 が無い・payload が壊れている・payload に `background_tasks` が無い・対象トランスクリプトが見つからないか読めない・拒否回数のファイルが作れないか読めないときは、stdout に何も出力せず exit 0 で停止を通さなければならない（MUST）。payload に `background_tasks` が無い・対象トランスクリプトが見つからないか読めない・拒否回数のファイルが作れないか読めないときは、stderr に判定を見送った旨を 1 行出す（SHALL）。印のないメインセッションの停止と `DEV_WORKFLOW_STOP_GUARD=off` では stderr にも何も出さない（MUST NOT）。python3 が無い・payload が壊れているときも、サブエージェントの停止かどうかを判定できないので stderr に出さない（SHALL）。環境変数 `DEV_WORKFLOW_STOP_GUARD=off` のときは判定をせずに停止を通す（SHALL）。この hook は install 先の全サブエージェントの停止で走るため、5MB のトランスクリプトで 200ms 未満で終えなければならない（MUST）。測り方は `tests/context-tripwire.bats` の性能テストと同じく複数回（3 回）測って最良値を見る（SHALL）。

#### Scenario: メインセッションが通知待ちで止まる
- **WHEN** `DEVELOP_ROLE` が未設定か空で `agent_id` の無い payload で hook が呼ばれる
- **THEN** hook は何も出力せず exit 0 で終わる

#### Scenario: トランスクリプトが見つからない
- **WHEN** 導出したパスにも探索範囲にも対象トランスクリプトが無い
- **THEN** hook は何も出力せず exit 0 で停止を通す

#### Scenario: payload に background_tasks が無い
- **WHEN** 旧い・異なる版の Claude Code で payload に `background_tasks` キーが無い
- **THEN** hook は判定を見送り、stdout に何も出さず exit 0 で通す。stderr に見送った旨を 1 行出す

#### Scenario: 全解除
- **WHEN** `DEV_WORKFLOW_STOP_GUARD=off` が設定されている
- **THEN** 未完了の背景タスクがあっても hook は停止を通す

#### Scenario: マーカー付き役も既存の見送り条件に従う
- **WHEN** マーカー付き役の Stop で自身ログ・background_tasks・安全な session_id・カウンタを読めないか、`DEV_WORKFLOW_STOP_GUARD=off` を設定する
- **THEN** stdout 空・exit 0 で通し、既存と同じ条件で判定見送りの stderr を出す。ログを別のセッションから補わない

#### Scenario: payload の印の文字列は主を役に変えない
- **WHEN** 環境の `DEVELOP_ROLE` は未設定か空で、payload や transcript の本文にだけ役の印を書く
- **THEN** 有効な `agent_id` のない Stop は stdout / stderr 空・exit 0 で通る

### Requirement: 実行時の検査が文言検査の素通りする違反を止めることを再現ケースで示す
`tests/subagent-stop-guard.bats` は、規約違反の待ち方（背景起動の後に終了通知を待たずにターンを終える）を表す合成トランスクリプトで hook が停止を拒否することを検査しなければならない（MUST）。あわせて、同じ違反を言い換えて指示書に書いた形を `subagent-waiting.bats` の文言検査が検出しないことを、同じスイートで対にして示さなければならない（MUST）。後者は、プラグインのディレクトリを `BATS_TEST_TMPDIR` に複製し、複製の `skills/develop/references/roles/worker/implement.md` に言い換えた違反を差し込み、その複製に対して既存の `subagent-waiting.bats` を実際に実行して exit 0 になることで示す（SHALL）。禁止語のリストを新しいスイートに写してはならない（MUST NOT。2 か所になると片方だけ古くなる）。実セッションでの再現（`claude -p --plugin-dir` で背景 `sleep` を起動してターンを終えるサブエージェントに拒否理由が届くこと）は、実行コマンドと出力を記録先に添付する（SHALL）。

#### Scenario: 文言検査は素通りし、実行時の検査は止める
- **WHEN** 待ちでターンを終える指示を禁止語を使わずに言い換えて複製の worker/implement.md に差し込み、その指示どおりに動いたトランスクリプトを用意する
- **THEN** 複製に対して走らせた `subagent-waiting.bats` は exit 0 で、`subagent-stop-guard.sh` はそのトランスクリプトでの停止を拒否する

#### Scenario: hooks.json の登録
- **WHEN** `hooks/hooks.json` を読む
- **THEN** `SubagentStop` に `${CLAUDE_PLUGIN_ROOT}/scripts/subagent-stop-guard.sh` が登録されており、既存の SessionStart / UserPromptSubmit / PreToolUse / PostToolUse のエントリは変わっていない

#### Scenario: 対の検査の差し込み先

- **WHEN** `tests/subagent-stop-guard.bats` の対の検査を読む
- **THEN** 複製の `skills/develop/references/roles/worker/implement.md` に言い換えた違反を差し込んでいる

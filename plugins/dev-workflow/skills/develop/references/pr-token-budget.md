# PR トークン上限（spawn・再開の前は hook が、Codex 委譲の前は本体が測る）

記録先ごとの累計に上限を掛ける（#288）。

**消費の記録の印**（工程・試行・アカウントごとに消費を数えるため。読み取り側は flatmate の `scripts/burn_consumption.py` で、契約は同 repo の `burn-consumption-ledger`「工程・試行・アカウントを記録の印から読む」）: 消費の記録には 1 行の印 `[消費記録 工程=<工程> 試行=<n> アカウント=<provider>:<登録名> 引継ぎ=<k>]` を書く。キー順は任意。自由文で工程や試行を書いても読み取り側は読まない。
- 工程は `spec`・`spec-review`・`implement`・`impl-review`・`finish`・`gate-prepare`・`gate-triage`・`gate-pass`・`gate-hold`・`decide`・`screen-check` のどれか（この一覧が正本。以下の 3 か所の規約はここを指す）
- 試行は、記録先ごと・工程ごとに 1 から数え、差戻しの修正で同じ工程をやり直すたびに 1 増やす。数えるのは本体。`引継ぎ=<k>` は、同じ工程と試行で手渡しにより起こし直した k 番目の担当にだけ書く（最初の担当には書かない）
- アカウントは `claude:<登録名>` か `codex:<CODEX_HOME 対応表の登録名>`。登録名が取れないときは推測で埋めず、`アカウント=` のキーごと省き、読み取り側に欠測として読ませる
- 時刻の `開始=` `終了=` は `Codex 消費:` コメントの印にだけ書き、description と `develop 開始` コメントの印には書かない
- 置き場は 3 か所: ① `Codex 消費:` コメントの 2 行目以降 ② サブエージェントの `description`（`#N` と同じ文字列の中） ③ `develop 開始` コメント（本体の起動アカウント。`工程=` と `試行=` は省いてよい）
- **同じサブエージェントを [op:role-resume](../../../references/develop-operations.md#op-role-resume) で別の工程・試行へ再開しうる W**（既定の W）は、description の印に `アカウント=`（と該当すれば `引継ぎ=`）だけを書き、`工程=` と `試行=` を書かない。読み取り側は 1 体を 1 行にして description の印から 1 つだけ読むので、書くと再開後の消費が起動時の工程・試行へ誤帰属する（書かなければ欠測になる）。再開のたびに、再開の指示文の先頭にその再開が担う工程・試行の印を 1 行置く（今の読み取り側は読まないが、境目として残る）。工程と試行を description に書くのは、1 つの工程・試行にしか使わない 1 体（G・V・決める役・R1 の周ごとの spawn、再開しない手渡しの担当）だけ
- G 自身の工程は、本体が起こした段（G の名前 `G-<PR>-<prepare|triage|pass|hold>-<n>` の段）から `gate-<段>` と決める。Gate Result の `段:` は使わない（日本語名か `一括（従来経路）` を返すため）。G が要求した Codex・Claude のレビュアーは `impl-review`。G の名前の `<n>` は起動回数で試行ではない（`工程中断:` の手渡しでも増える）。G の試行は、その段をやり直した回数（差戻しのあとの同じ段は 1 増える）。手渡しで起こし直したときは試行を変えず `引継ぎ=` を増やす

**紐付けの規約**: その記録先のためにサブエージェントを spawn するときは、役割を問わない（W / R1 / G / G のレビュアー / 決める役はその例）で [op:role-start](../../../references/develop-operations.md#op-role-start)の `description` に記録先番号を `#N` の形で入れる（例: `W: impl for #288`。PR 番号も分かっていれば `G: gate for PR #400 (#288)` のように併記してよい）。番号の無い description のサブエージェントは計測から漏れる。印は同じ文字列の中に入れる（例: `W: impl for #288 [消費記録 アカウント=claude:a]`。再開される W の書き方は上の「消費の記録の印」）。

**Codex の消費の記録**: その記録先のために Codex を呼んだら、そのたびに記録先へ 1 行目が `Codex 消費: <thread_id> <tokens>` のコメントを投稿する。executor が `codex` の役割へ委譲したときは codex-worker の結果 JSON の `thread_id` と `usage.total.totalTokens` を書く（`usage` が null か `usage.total.totalTokens` が読めないときは `<tokens>` を `-` と書く）。G が full レビューで Bash から Codex を呼んだときは、G が return に書いた Codex thread の thread_id を使い、`<tokens>` を `-` と書く。結果 JSON を受け取れなかった委譲と、G が thread_id を取れなかった呼び出しは記録できず、上限の外になる。コメントの 2 行目以降に印を書く（1 行目の形は変えない。executor が `codex` の W は、その委譲の工程・試行と `codex:<登録名>`。G の full レビュー分は工程 `impl-review`）。executor が `codex` の委譲は、結果 JSON の `started_at` を `開始=`、`ended_at` を `終了=` に写す（例: `開始=2026-10-19T23:50:00Z 終了=2026-10-20T00:10:00Z`）。キーが無いか `null` なら、そのキーを印から省き、推測で埋めない。G の full レビュー分は時刻が取れないので `開始=` `終了=` を書かない。

**計測**: その記録先のためにサブエージェントを [op:role-start](../../../references/develop-operations.md#op-role-start) で起こす直前と、[op:role-resume](../../../references/develop-operations.md#op-role-resume) で再開する直前は、hook（`scripts/pr-token-guard.sh`。hooks.json の PreToolUse）が役割を問わず測る。本体は手順書を読み直さない。hook は description（再開は会話記録の、同じ名前で最後に起こしたときの description）の `#N` で下の入力ファイルを探して `pr-token-measure.sh` を呼び、exit 2 なら起動・再開を止めて理由を本体に返す（下の「exit 2（上限超）」に従う）。測れない（exit 1）ときは止めずに通し、理由を文脈に差し込むので、本体は下の「exit 1」どおり記録先にコメントする。Codex executor へ委譲する直前は hook が働かないので、本体が次を 1 行で走らせる。

```bash
scripts/pr-token-measure.sh --repo <owner>/<repo> <記録先番号> [PR 番号] \
  --codex-home <account 対応表の各 CODEX_HOME>... [--session-records <外部 JSONL>] [--cap <新上限>]
```

**hook の入力ファイル**: 本体は、記録先を決めたとき（`develop 開始` の投稿の時点）・PR 番号が分かったとき・account と CODEX_HOME の対応表を受け取ったとき・外部の session-records（claude-role-launch の登録先 JSONL）を使い始めたときに、次で `<git common dir>/dev-workflow/pr-token-inputs/<記録先番号>.json` を書き直す（毎回全部の値を渡す。同じリポジトリのどの worktree からも同じファイルを読む）。

```bash
scripts/pr-token-inputs.sh --repo <owner>/<repo> --record <記録先番号> [--number <PR 番号>] \
  [--codex-home <account 対応表の各 CODEX_HOME>]... [--session-records <外部 JSONL>]
```

hook は入力ファイルを 2 段で探す。まず description の番号 N ごとに `<N>.json` を見て中の `record` が N と一致するものを、無ければ同じディレクトリの `<数字>.json` のうちファイル名と `record` が一致し `numbers` に description のどれかの番号があるものを集め、記録先がちょうど 1 つならそれを使う（2 つ以上なら測れない扱い）。使う入力ファイルがあれば、その `numbers` の全部を集計に、`record` の最新の `PR トークン上限:`（投稿者が OWNER・MEMBER・COLLABORATOR のもの。番号から読むときも同じ）を `--cap` に（無ければ `--cap` を省き、下の解決順に任せる）、`repo`・`codex_homes`・`session_records` をそのまま使う（`repo` が `gh repo view` の値と違えば測れない扱い）。無ければ repo を `gh repo view` で解決し（できなければ測れない扱い）、description の全番号を集計に、上限は `(#N)` の番号、番号が 1 つならその番号、括弧なしで 2 つ以上なら上限のコメントのある番号の最新値の最小から読み、`codex_homes` は既定だけで session-records は渡さない。例: `G: gate for PR #400 (#288)` は #400 と #288 を合計し、上限は #288 から読む。

**hook の守備範囲**: 守らないものは、入力ファイルを書く前・書き忘れたあとの、既定以外の CODEX_HOME の Codex 消費と外部 session-records の消費（その間は上限を超えても通しうる）と、description に番号を書かずに起こしたサブエージェントと、サブエージェントが入力ファイルを意図して書き換えること（協力的なエージェントの書き間違いは拾う）。未知の入力をすべて塞ぐことを完了条件にしない。

`pr-token-measure.sh` は各番号の `Codex 消費:` コメントを全ページ取得し、`pr-token-budget.sh` を `--codex-records` 付きで呼んで、その stdout（1 行 JSON）と exit code（0 / 2 / 1）をそのまま返す。取得に失敗したら `pr-token-budget.sh` を呼ばず、stderr に理由を出して exit 1 で終わる。

`--codex-home` には codex-develop の account と CODEX_HOME の対応表（`--account-home` / `--account-home-file`）の全パスを渡す（`${CODEX_HOME:-$HOME/.codex}` はラッパーが足す）。上限（Claude 分と Codex 分の合計）は `--cap`（記録先の最新の `PR トークン上限:` コメントの値）> 環境変数 `DEV_WORKFLOW_PR_TOKEN_CAP` > 既定の順で、既定は数えたリクエストのモデルで [token-thresholds.md](token-thresholds.md) の表から引く（今はどれも 30,000,000）。表・上書きの不正や共通処理を読めないときも exit 1（計測できない）。stderr の `pr-token-budget:` の `unknown_model` / `revalidation_required` の行では spawn・再開・委譲を止めず、自分で再検証せず、記録先の作業の最後の主への報告に再検証が要る旨とその行を書く。計測は adapter（`references/codex-develop.md`）と `scripts/codex-worker.py` に置かない。

**exit 2（上限超）**: 主に問う前（エピックの子で親の権限に照らす前も）に、worktree で `bash scripts/pr-split-check.sh`（dev-workflow の scripts） を走らせ、切れる区切り（`head_is_boundary` が true・`impl_lines` が 0 より大きい・残りの項目がある）があるかを見る。あれば主に問わず `needs-approval` も付けず、`references/epic-granularity.md`「動いている時の PR の区切り」で区切りの PR を出し、下の「区切りで基準を移す」のコメントを投稿して続ける。無いときだけ次のとおり問う。spawn / [op:role-resume](../../../references/develop-operations.md#op-role-resume) / Codex への委譲をしない。PR があれば PR、無ければ記録先に `needs-approval` を付け（引き継ぎの「ラベルの付け先」と同じ）、`references/handover.md` どおり引き継ぎを残し、主に「続けるか、範囲外として閉じるか」を問う。問いには合計（Claude 分と Codex 分の内訳）・体数・上限・残工程（次に起こそうとした役割と、そのあと残る工程）・推奨（どちらを選ぶかとその理由）を添える。容量を理由に分割する選択肢・推奨を置かない。unmanned も止まり、問いを記録先にコメントしてサイクルを終える。

- 「続ける」: 記録先に 1 行目が `PR トークン上限: <新上限>` のコメントを投稿し、以後この記録先の計測に `--cap <新上限>` を渡す。新上限は「その時点の合計 ＋ 直前の計測で上限に使った値（出力の `cap`）」
- 「範囲外として閉じる」: この記録先について以後サブエージェントを起こさず、Codex にも委譲しない。残作業を記録先にコメントしてサイクルを終える

**区切りで基準を移す**: 区切りの PR を出すたびに、記録先に次の 5 行のコメントを投稿し、以後この記録先の計測に `--cap <基準＋幅>` を渡す。基準はその時点の出力の `total_tokens`。幅は直前の上限から直前の基準を引いた値で、広げない。直前の上限は直前の計測で上限に使った値（出力の `cap`）。直前の基準は `基準:` の行を持つ `PR トークン上限:` のコメントのうち最新の 1 件の `基準:` の値で、無ければ 0（主の「続ける」や親の権限で書いたコメントには `基準:` の行が無い）。例: `cap` 30000000・直前の基準 0・合計 31000000 なら、`PR トークン上限: 61000000`・`基準: 31000000`・`幅: 30000000`。基準を移すことは上限を上げることに数えない。

```
PR トークン上限: <基準＋幅>
決めた人: 区切りの PR を出した本体（幅は変えない）
基準: <区切りの時点の合計>
幅: <幅>
区切り: <PR の区切りのコメントの URL>
```

**記録先がエピックの子のとき**: 主に聞く前に、エピックの親が持つ子 1 件あたりの PR トークンの権限（エピックの 1 行目 `子の PR トークン権限: <値>` のコメント。既定 60000000）の内かを照らす。照らし方の正本は `references/epic-stop.md` の **PR トークン上限の子** の段落。

- 別セッション方式の子: 今までどおり止まり、最後の発言の末尾の `止まった理由:` の行に続けて見込みを書く（`references/epic-child-stop.md`）。起こされた親が照らす
- サブエージェント方式（unmanned・channel を含む）: 親を兼ねる本体が、見込みを子の記録先にコメントしてから（終わるまでにあと何トークンで、合計がいくつになるか）、正本の (a)(b) で照らす。照らす前にエピックに権限のコメントが無ければ既定値で投稿し、主に伝える（unmanned はコメントだけ）。満たさなければ上の手順どおり主に問う
- 親の権限で続けるとき: 新上限は「合計 ＋ 直前の上限」ではなく権限の値（主に聞かずに上げてよい天井。超えたら主に聞く。主が前もって広げるなら親が `主の発言:` の行つきで権限コメントを投稿し直す）にする。記録先に次の 4 行のコメントを投稿し、以後 `--cap <権限>` を渡す（`scripts/epic-cap-raise.sh` で再計測まで 1 回）。親の返事 `続ける。新しい上限 <権限>（親の権限。<URL>）` を受けた子の本体もこの書式で書き、主に聞き直さない
- 既定の上限（30,000,000）は変えない。権限は止まったあとの続け方だけを変える
- 区切りで基準を移しても、権限は今までどおり記録先の累計（`total_tokens`）に掛ける。基準を移したあとの上限が権限の値以上の子で、切れる区切りの無い exit 2 が来たら、親の権限で上限を上げず主に問う（権限の内に上げる先が無いため）

```
PR トークン上限: <権限>
決めた人: <親エピック #<E> の判断（親の権限の内。主の承認ではない）か、エピック #<E> の本体（親の権限の内）>
権限: <権限のコメントの URL>
停止の記録: <停止の記録の URL か なし>
```

**委任中の子**: 別セッション方式のエピックで、子の禁止の一覧で `token-cap` が許されている（`scripts/epic-denylist.sh check token-cap --epic <E> --child <N>` が exit 0）あいだ、区切りの PR が出せない上限超過で止まった子は、親が上の権限の照らし（(a)(b)）を使わず `references/pr-token-delegated.md`（`epic-cap-raise.sh --delegated`）で決める。

**委任中の引き上げの守備範囲**（`epic-cap-raise.sh --delegated` の検査）: ①入力は親が渡す `--delegated`・`--estimate`・`--decision`・`--remaining`・`--reason`、子の禁止の一覧（`epic-denylist.sh check token-cap` の終了コードと `show` が出す最新の `禁止の一覧` のコメントの URL）、エピックと子 issue のコメント、共有枠モード（環境変数と `usage_view.py`）。親は協力的だが、`token-cap` が許されていないのに呼ぶ・`deny` で戻したあとに呼ぶ・2 回目以降を 1 回目として呼ぶ前提で扱う ②拾うのは、子の一覧で `token-cap` が許されていないのに広げる、`depleted` か導出できないのに広げる、2 回目以降に見積もり直しの記録なしで広げる、今の上限か合計以下の値を書く誤り ③通すのは、親が一覧のファイルをスクリプトを通さずに書き換えたもの、エピックが開いているか（親が確かめる）と、親の見込みと理由の中身の妥当性 ④塞ぎ切ることを完了条件にしない

**exit 1（計測できない。引数エラー・python3 が無い・リポジトリ外・Codex 消費コメントを取得できなかった）**: 止まらずに進み、計測できなかったことと理由を記録先にコメントする。コメントは同じ記録先・同じ理由について 1 サイクルに 1 回までにする（interactive では本体の 1 セッション、unmanned では loop-dev-agent の 1 サイクル）。

独立 Claude 役と Codex 本体は[専用手順](../../../references/claude-role-launch.md)で外部登録・計測し、毎回同じ `--session-records` を渡す。

計測に入らないもの: 明示登録を使わない従来経路での本体自身の消費、Workflow 経由のサブエージェント。出力の `unresolved`（作業ディレクトリが消えたサブエージェント）と `codex_unresolved`（rollout が見つからない thread）は合計に入らないので、0 でなければ問いに件数を添える。

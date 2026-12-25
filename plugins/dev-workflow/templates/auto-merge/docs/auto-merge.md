# auto-merge 運用ガイド（自動マージと巻き戻し）

`agent-review:passed` が付いた PR を、**決定論的な条件だけ**で機械マージするロボットの運用書。
実装は `.github/workflows/auto-merge.yml` と `.github/workflows/revert-pr.yml`
（dev-workflow プラグインの `templates/auto-merge/` から展開したもの）。

**なぜ入れたか**: 人間のマージ操作は実質ボタン押しで、そこに正しさは足されていなかった。
人間の時間は「止めるか続けるか」の意思決定に使い、条件判定は機械に渡す。
代わりに、**壊れたらすぐ止められる／壊れたことを LLM なしで感知できる**手段をセットで用意する
（この文書の「緊急停止」と「巻き戻し」）。

---

## マージされる条件（5つすべて）

| # | 条件 | 判定方法 |
|---|---|---|
| 1 | PR に `agent-review:passed` ラベルが付いている | REST でラベル取得（`gh pr list --label` はコロン入りラベルで 0 件を返すことがあるため使わない） |
| 2 | その合格が**現在の HEAD に束縛**されている | 1 行目が `## リスク宣言`・`## 仕様宣言`・`## 動作確認`・`## ドキュメント文字列の整合確認` の**4 つのコメント**が、どれも 2 行目に「対象 HEAD: <現在の HEAD の40桁フル SHA>」を持って実在することを確認（pr-review-gate の手順で投稿する）。リスク宣言が「主のリスク許容が必要」なら、許容の記録も確認する（下の「リスク宣言と許容の記録」）。数えるのは、投稿者がリポジトリの関係者（API の `author_association` が OWNER・MEMBER・COLLABORATOR）のコメントだけ。1 つでも欠けた・古い SHA・関係者でない投稿者・取得の失敗ではマージしない（fail-closed）。**合格ラベル付与後に push された未レビューコミットはここで止まる** |
| 3 | HEAD の CI が終わっていて、ci.yml の必須チェックがすべて green | check-runs と check-suites を全ページ読み、**未完了の check-run が 1 つも無い**（自動マージ自身のジョブを除く）こと、check-run を持つ GitHub Actions の suite が完了していること、必須チェック（**名前の完全一致**）の最新の結果（同じ時刻に始まったものが複数あれば全部）が `success` であることを検証。同じ HEAD で CI をやり直している間は、前回の成功が残って見えてもマージしない。一覧を全部読めないときもマージしない |
| 4 | 聖域パスに一切触れていない（例外は 1 つ: マージ条件そのもののパス（`MERGE_CONDITION`）に触れず、親の判断の印がある PR。下の「親の判断で human-merge を外す」） | マージ先の今の先端との**実差分**（compare API。merge-base から）を**パス正規表現**で判定。main から取り込んだだけのファイルは数えない。**rename 元のパス（`previous_filename`）も対象**にするので、聖域ファイルを別名に移して迂回することはできない |
| 5 | リポ変数 `AUTOMERGE_PAUSED` が未設定 | 空でない値が入っていたら全停止 |

条件 2 の記録は、関係者のアカウントから投稿する。関係者でない bot のアカウントなど、`author_association` が
上の 3 つで返らないアカウントが投稿しているリポジトリでは、合格した PR も自動マージされずに止まる。
関係者のうち誰がレビュー担当かと、コメントの中身が正しいかは見ない。

加えて、次のいずれかに当てはまる PR は対象外（スキップ）:

- draft
- base が `main` 以外（スタック PR。親ブランチへのマージは main に入る内容と一致しないため人間判断に残す）
- `human-merge` / `needs-human-merge` / `human-only` / `needs-approval` のいずれかのラベルが付いている
  （例外は 1 つだけ: 聖域接触で付いた `human-merge` は、親の判断の印があり条件を満たせば数えない。
  下の「親の判断で human-merge を外す」）
  （`needs-approval` はレビューゲートスキル（dev-workflow プラグインの `pr-review-gate`）が「主のリスク許容待ち」
  「自力で動作確認できず代行を依頼中」の PR に付ける保留印。`agent-review:passed` と同時に付く事故
  ＝付与順の入れ違いや人間の手動付与に対する防波堤として、合格ラベルより優先して見送る）
- `secrets.AUTOMERGE_PAT` が未設定（**何もマージせず**ログに警告を出して終了する = fail-closed）

マージ方式は **squash**。マージは**検証した HEAD SHA にピンして**行う（REST の
`PUT /repos/{owner}/{repo}/pulls/{n}/merge` に `sha` を渡す）。条件を検証してから実際に
マージするまでの隙に新しいコミットが push された場合は 409 で失敗し、**未検証のコードは
入らない**。その PR は次のイベントで新しい HEAD を最初から検証し直す。
マージ直前には PR 状態（base / draft / merged）・ラベル・CI をこの順に取り直し、合格ラベルの取り消し・
保留ラベルの付与・CI のやり直しが判定後に起きていた場合も止まる。
緊急停止変数（`AUTOMERGE_PAUSED`）は **run 開始時に評価**される（マージ直前の再取得は無い —
GITHUB_TOKEN の permissions キーに variables 相当が存在せず、workflow 内から repo variables の
REST 読み取りは成功しないため。2026-08-03 実測）。run の寿命は数秒なので、変数を設定した後に
開始する run はすべて冒頭で全停止し、緊急停止として機能する。
マージ後、根拠・検証した SHA・判定ログの URL が PR にコメントされる。

### リスク宣言と許容の記録

今の HEAD のリスク宣言の 3 行目を見る。

- 最後の宣言の 3 行目が `リスクなし — ` でも `主のリスク許容が必要` でも始まらなければ、マージしない
- 今の HEAD に `主のリスク許容が必要` の宣言があれば、その最新のものに許容の記録があるときだけ通す。
  あとから `リスクなし — ` の宣言を足しても外れない
- 宣言の最後の `主の回答:` の行が許容でなければ（`主の回答: 許容しない — …` など）、ほかの記録があってもマージしない

許容の記録として通すのは、次のどれか 1 つがそろった宣言。書式の正本は pr-review-gate の `stages/`。

| 形 | 要る行 |
|---|---|
| 主から直接 | 最後の `主の回答: 許容 — <中身>` と、それより後ろの `真正性確認: 済` |
| 前の HEAD からの引き継ぎ | 最後の `主の回答: 許容（引き継ぎ） — <中身>` と、それより後ろの `引き継ぎ元:`・`引き継ぎの根拠:`・`真正性確認: 済` |
| エピックの子の禁止の一覧 | 最後の `主の回答: 許容 — 禁止の一覧（pr-risk が子 #<番号> の一覧に無い。…<一覧のコメントの URL>）` |
| issue で承認済み | `issue で承認済み — `・`承認の証拠:`・`真正性確認: 済`・`確かめ直し: 済` |
| 論点なしの確認 | 宣言の `論点なし — ` の行と、その宣言の URL を指す最新の確認コメントの 1 行目 `論点なしの確認: 通す` |

見るのは行の有無と順番だけで、主が本当に許したか・どのリスクへの返事かは見ない（pr-review-gate の手順で確かめる）。

### いつ動くか

| トリガー | 目的 |
|---|---|
| `agent-review:passed` ラベル付与時（`pull_request_target: labeled`） | **主経路**。レビュー合格の瞬間に**その PR を最初に**判定・マージし（主の運用意図「レビューが通ったらその場でマージ」）、続けてほかの合格済みの open PR も見る |
| CI ワークフロー完了時（`workflow_run`） | バックストップ。ラベル付与時点で CI が未 green だった PR を、CI が green になった瞬間に拾う |
| 毎日 20:23 UTC の cron | 両イベントをすり抜けた PR の最終救済 |
| 手動実行（`workflow_dispatch`） | 検証・臨時実行。`dry_run` / `pr` の入力あり |

どのトリガーの実行も、合格ラベルの付いた全 open PR を見る（`pr` を指定した手動実行だけは、その PR だけ）。
GitHub は同じ待ち行列（concurrency の group `auto-merge`）で待つ実行を 1 つしか残さず、後から来た実行が
待っている実行を取り消す。取り消された実行の PR は、置き換えた実行が拾う。判定に関係ないラベルの実行・
`dry_run`・`pr` 指定は、この待ち行列に入らない（待っている実行を取り消さない）。

PR の 1 件で、個別に扱っていないコマンドが失敗したら、その PR は打ち切ってマージせず、残りの PR の判定を続ける。
`human-merge` を付けた履歴と親の判断のコメントの取得の失敗は打ち切りでなく見送りで、`::error::` は出ない。
最後に実行を失敗で終えるので、run が赤いときはログの `::error::` の行の PR 番号を見る。

CI 完了の実行が始まった時点で、GitHub の側でその CI の suite がまだ完了と記録されていなければ、見送って
次の機会（次の CI 完了・ラベル・日次 cron）で拾う。待つ処理は入れていない。

> **手動実行するときは必ず既定ブランチ（`main`）の ref から実行する。** `workflow_dispatch` は
> 実行時に選んだ ref 側の workflow 定義で動くため、feature ブランチを選ぶとそのブランチ側の
> （まだレビューされていない）判定ロジックが走る。Run workflow の「Use workflow from」は
> `main` のままにすること。

> **素の `pull_request` トリガーは意図的に使っていない**（2026-08-03 のアドバーサリアルレビューで
> critical 指摘）。GitHub Actions の `pull_request` イベントは **PR の head ブランチ側の
> ワークフロー定義**で実行されるため、`auto-merge.yml` を書き換えた PR が「聖域判定を削った
> 自分の改変版」を実行できてしまい、自己参照的な保護が根本から破れる。
>
> ラベル即応に使っている **`pull_request_target` はこれとは別物**で、GitHub 仕様により
> **常に base（main）側の定義**で実行される（改変版はマージされるまで一度も動かない）。
> `pull_request_target` 固有のリスク（fork PR に対しても write 権限トークンとシークレット付きで
> 走ること）が実害になるのは **PR head のコードを checkout / 実行した場合だけ**で、
> この workflow は checkout を一切行わず gh API の読み取り判定のみで完結する。
> この「checkout が存在しない」不変条件は `scripts/test-auto-merge-workflow.sh` の静的 assert が
> 固定しており、checkout を足す変更は CI で必ず落ちて人間の目を通る。
> 上の4系のトリガーはすべて **既定ブランチ（main）側の定義**で実行される。

### レビューゲート側の合格処理（発火確認とフォールバック）

レビューゲート（dev-workflow プラグインの `pr-review-gate` スキル）の合格処理は、
`agent-review:passed` ラベルを付けて終わりにせず、**マージ発火まで確認する**:

1. ラベル付与後、auto-merge の run が起きたことを確認する
   （`https://github.com/<owner>/<repo>/actions/workflows/auto-merge.yml` に
   `pull_request_target` の run が現れる。通常は付与から数十秒以内）
2. labeled イベントが何らかの理由で発火しなかった場合（GitHub 側の配送遅延・障害等）は、
   手動発火にフォールバックする:

   ```sh
   gh workflow run auto-merge.yml --ref main -f pr=<PR番号>
   ```

   （`--ref main` を必ず付ける。feature ブランチの ref で起動すると未レビューの判定ロジックが
   走ってしまう。「いつ動くか」冒頭の注意と同じ理由）

**原則: マージの実行権は常にこのロボット（auto-merge workflow）側にある。**
レビューエージェント（LLM）がやってよいのは合格ラベルの付与と発火ボタン
（上の `gh workflow run`）までで、`gh pr merge` や REST の merge API を LLM が直接叩いて
マージすることは、条件判定（聖域・CI green・SHA ピン・緊急停止）を素通りするため**禁止**。
親（エピックを回すセッション）がマージしてよいと判断したときも同じで、親がするのは
印（`parent-merge-approved` ラベルとコメント）を残すことまで。マージするかはこのロボットが決める。

---

## 聖域パス（人間がマージする。例外は下の「親の判断で human-merge を外す」）

**パスベース判定**であり、内容の意味判定（LLM・レビューエージェント）には一切委ねない。
聖域は**エージェントの権限とマージの条件を決めるファイル**だけ（権限の設定・ガードの hooks・マージの条件）。
エージェントが自分の縛りを緩める変更を自分でマージに通すことを防ぐのが目的で、`CLAUDE.md`（どの階層でも）・
`docs/agent-loop*`・`.claude/skills/`・`.claude/commands/` などの指示文・スキル・手順書は普通のファイルとして通す
（ただし下の表の場所の下にあるものは聖域のまま）。
スキル・コマンド・エージェント定義・ルールの frontmatter（`allowed-tools`・`tools:`・`hooks:`・`permissionMode`）を
変える PR も通す側に入る。frontmatter の `hooks:` は hook を足せるだけでガードの hooks を外せず、`allowed-tools`・`tools:`・
`permissionMode` で広げても `.claude/settings*.json` の `permissions.deny` と PreToolUse のガードの hooks はそれより先に効く。
縛りの実体である `.claude/settings*.json` と `.claude/hooks/` は聖域に残す。
指示文の書き換えで振る舞いを変える経路は PR レビューで見て、聖域を足して塞ぎ切ることは目的にしない。
聖域に触れる PR には `human-merge` ラベルが自動で付き、理由がコメントされ、以後スキップされる。ほかの見送りラベルがすでに付いていれば、`human-merge` もコメントも足さずにスキップする（マージ条件そのもののパスに触れるなら、その場合も付ける）（親の判断の印がある PR だけ例外。マージ条件そのもののパスに触れる PR は例外なくスキップされる）。

| パス | なぜ聖域か |
|---|---|
| `.github/workflows/`（**ディレクトリ丸ごと**） | **マージ条件そのもの**。判定ルールをエージェントが書き換えて main に入れる経路を塞ぐ（自己参照的な保護）。ci.yml も新規に足した workflow もすべて含む |
| `.claude/settings*.json` | 権限の設定（`permissions.deny` など）。エージェントが使える操作の範囲そのもの |
| `.claude/hooks/` | ガードの hooks。実行前に操作を止める仕組みの実体 |

リポ固有の権限・マージの条件を決めるファイル（ガードのスクリプトなど）があれば `auto-merge.yml` の `SACRED`（`# >>> sacred-paths` マーカーの間）に追記し、
`scripts/test-auto-merge-workflow.sh` の must-match リストにも代表パスを足す（片方だけだとテストが落ちる）。

ディレクトリは**プレフィックスで丸ごと**聖域にしている（個別ファイル名を列挙すると、
ci.yml の隣に新しい workflow を置くだけで素通りできてしまうため）。

判定は大文字小文字を区別しない（大文字小文字を区別しないファイルシステムでは `.Claude/Settings.json` も
`.claude/settings.json` として読まれるため、どちらも聖域として止まる）。

判定は**変更後のパスと rename 元のパスの両方**に当てる。したがって次のどれも聖域として止まる:

- 聖域ファイルの変更（`modified`）
- 聖域ファイルの削除（`removed`。消えたパスがそのまま判定対象に残る）
- **聖域ファイルを非聖域パスへ移動（`renamed`）**。変更後の名前だけを見ていると迂回できるため、
  `previous_filename` も列挙して判定する

聖域判定は `AUTOMERGE_PAUSED` の状態と無関係に必ず通る（停止中は何もマージしないので、
どちらに転んでも、親の判断の印が無い聖域 PR が機械マージされることはない。印がある聖域 PR も、停止中はマージされない）。

### 実差分を確かめられないとき

compare API が 3 回続けて失敗した・ファイルの一覧が無い・300 件以上ある（compare は 300 件で切れる）ときは、
聖域に触れていないと言えないので、親の判断の印があっても見送る。見送りラベルが無ければ `human-merge` を付け、
1 行目が `🔒 **auto-merge 対象外（差分を確かめられない）**` のコメントを残す。

あとの実行で実差分が取れて聖域に触れていなければ、この理由でロボットが付けた `human-merge` だけを自動で外し、
残りの判定へ進む。見分けは、`human-merge` を最後に付けたのが `github-actions[bot]` で、その時刻以後に同じロボットの
上のコメントがあること。人が付けた（付け直した）もの・revert PR に付いたもの・聖域接触で付いたものは外さない。
ラベルのあとコメントの投稿に失敗したものは見分けられないので残る。人が見て外す。

### 見送りラベルの使い分け（どれが付いていてもマージしない）

| ラベル | 誰が付ける | 意味 |
|---|---|---|
| `human-merge` | auto-merge ロボット（自動） | 聖域パスに触れているか、差分を確かめられないので機械マージ対象外。中身は正常 |
| `needs-human-merge` | 開発ループ | コンフリクトが意味的競合で機械的に解けず、マージを人間に委ねた |
| `needs-approval` | レビューゲートスキル（dev-workflow プラグインの `pr-review-gate`） | 主のリスク許容待ち、または自力で動作確認できず代行を依頼中の保留 |
| `human-only` | 人間・トリアージ | ループが触らない印（PR に付いていたら機械マージもしない） |

見送りラベルではないが、`parent-merge-approved`（親が付ける）は聖域接触だけで付いた `human-merge` を外す印（次の節）。

`agent-review:passed` が付いていても、これらのどれか1つが付いていればマージしない
（**合格ラベルだけを見て素通りさせない**。付与順の入れ違いで両方付く事故への防波堤）。
`human-merge` を**手で付ければ**任意の PR を機械マージから外せる
（＝人間が判断を留保したい PR の印としても使える）。
ロボットが付けた `human-merge` の上から留保したいときと、聖域に触れる PR で親の判断からも外したいときは、`human-merge` ではなく `human-only` か `needs-approval` を付ける
（次の節）。

### 親の判断で human-merge を外す（エピックの子の PR）

聖域に触れて `human-merge` が付いた PR のうち、マージ条件そのものに触れないものは、親が合理性と
危険の低さを見てマージしてよいと判断した印を残せば、このロボットがマージする。親は直接マージしない。

印は次の 2 つ。両方がそろって初めて数える。

- PR に `parent-merge-approved` ラベル（ロボットが無ければ作る。付いた瞬間にラベル即応の判定が走る）
- PR コメント。1 行目がちょうど `親のマージ判断: 可`、どこかの行がちょうど `親が見た HEAD: <今の HEAD の 40 桁 SHA>`。
  投稿者が OWNER・MEMBER・COLLABORATOR のものだけを数える。Web UI から投稿した改行（`\r\n`）でも数える

```
親のマージ判断: 可
親が見た HEAD: 0123456789abcdef0123456789abcdef01234567
理由: <合理性と危険の低さの判断>
```

キーを `対象 HEAD:` にしないのは、合格の HEAD 束縛に使うキーと
混ざらないようにするため。

`human-merge` を見送りの理由から外すのは、次の 4 つをすべて満たすときだけ（`parent-merge-judgment`）。

| # | 条件 | 満たさないとき |
|---|---|---|
| 1 | 印（ラベルとコメント）があり、コメントの `親が見た HEAD:` が今の HEAD と一致する | 親が見たあとに push されたら、印を付け直すまで見送る |
| 2 | `human-merge` が付いていて、ほかの見送りラベル（`needs-human-merge`・`human-only`・`needs-approval`）が無い | ほかの見送りラベルは親の判断では外れない |
| 3 | 変更ファイル（rename 元を含む）のどれかが聖域に一致する | 聖域に触れていない PR の `human-merge` は人が手で付けた留保なので外さない |
| 4 | 変更ファイル（rename 元を含む）のどれもマージ条件そのもののパス（`MERGE_CONDITION`）に一致しない | 主が手でマージする |

ほかの条件（`agent-review:passed`・合格の HEAD 束縛・CI green・`AUTOMERGE_PAUSED`・SHA ピン・
`AUTOMERGE_PAT` 未設定の fail-closed・draft と base の判定）は、親の判断の印があっても同じに効く。
マージ直前の取り直しでも同じ判定をやり直すので、直前に印のラベルが外されたり見送りラベルが足されたりすれば止まる。
マージしたときのコメントは `auto-merged（親の判断）` になり、印のコメントの URL が載る。

印が `human-merge` より先に付いた場合、最初の判定では条件 2 を満たさないので、聖域判定が
`human-merge` を付けて見送る（ほかの見送りラベルがすでにあれば、足さずに見送る）。
ほかの条件がそろっていれば、次の判定（CI 完了か日次 cron、急ぐときは手動実行）でマージに進む。

**マージ条件そのもののパス（`MERGE_CONDITION`）** は聖域（`SACRED`）の一部で、`auto-merge.yml` の
`# >>> merge-condition-paths` マーカーの間にある。`MERGE_CONDITION` に一致するパスは必ず `SACRED` にも一致させる
（`scripts/test-auto-merge-workflow.sh` が検査する）。

既定は `.github/workflows/`（ディレクトリ丸ごと。判定ルールと CI の必須チェックの定義）だけ。
合格ラベルを発行するゲートの定義など、リポ固有のマージ条件があれば `auto-merge.yml` の
`MERGE_CONDITION`（`# >>> merge-condition-paths` マーカーの間）に足し、
`scripts/test-auto-merge-workflow.sh` の `MERGE_CONDITION` の must-match リストにも代表パスを足す。
`.claude/settings*.json`・`.claude/hooks/` などほかの聖域は、親の判断の印で `human-merge` を外せる。

**親の判断からも外したい PR には `human-only` か `needs-approval` を付ける。** 聖域に触れる PR に
人が手で付けた `human-merge` は、ロボットが付けたものと区別できないので、印があれば外れる。

誰が印を付けたかは区別しない（主の資格情報で動くセッションはどれも付けられる。`agent-review:passed` と同じ信頼の置き方）。
親だけが付けるという決まりは、親の手順書の側で扱う。

---

## 緊急停止（主の操作・スマホから可）

リポジトリ変数 `AUTOMERGE_PAUSED` に**空でない値**（例: `1`）を入れるだけで全停止する。
ワークフローは実行されるが、何もマージせず警告を出して終了する。
効くのは**設定後に開始する run から**（実行中の run には効かない。run の寿命は数秒。
理由は「いつ動くか」節の run 開始時評価の説明を参照）。

- 設定画面: `https://github.com/<owner>/<repo>/settings/variables/actions`
- 「New repository variable」→ Name: `AUTOMERGE_PAUSED` / Value: `1` → Add
- **再開**は同じ画面で変数を**削除**する（`0` を入れても「空でない値」なので停止のまま。
  停止を解くには削除が必要 = fail-closed）。

CLI からなら:

```sh
gh api -X POST repos/<owner>/<repo>/actions/variables -f name=AUTOMERGE_PAUSED -f value=1   # 停止
gh api -X DELETE repos/<owner>/<repo>/actions/variables/AUTOMERGE_PAUSED                    # 再開
```

---

## 巻き戻し（revert PR のワンクリック生成）

マージ済み PR の番号を入れると、**revert PR を作るところまで**を自動でやる。
マージはしない（壊れたと思ったものが実は正しく、revert が二次被害になりうるため、
巻き戻すかどうかの判断は人間に残す）。

1. `https://github.com/<owner>/<repo>/actions/workflows/revert-pr.yml` を開く
2. 「Run workflow」→ `pr` に巻き戻したい **マージ済み PR の番号**、`reason` に理由（任意）
3. 生成された revert PR（`revert/pr-<番号>-<run id>` ブランチ）を確認してマージ

補足:

- squash マージ（このロボットの既定）と merge commit の両方に対応する（親コミット数を見て
  `git revert -m 1` の要否を自動で切り替える）。
- revert PR には `human-merge` が付くので、auto-merge が拾うことはない（聖域に触れる revert PR に親の判断の印が付いた場合だけ例外）。
- revert がコンフリクトした場合はワークフローが失敗する。その場合は手で revert ブランチを作る。
- 指定できるのは**既定ブランチへマージされた PR だけ**。別ブランチへマージされた PR や、
  マージコミットが既定ブランチの履歴に無い PR は、副作用（ブランチ作成・push）より前に
  エラーで拒否される（既定ブランチに無かった変更の「逆パッチ」PR を作らないため）。
- push や PR 作成の後でワークフローが部分失敗しても、**そのまま同じ run を re-run すればよい**。
  前回 attempt が push 済みのブランチ・作成済みの PR を発見して、残工程（ラベル付与・
  元 PR へのコメント）だけ続行する。
- `AUTOMERGE_PAT` が未設定でも revert PR は作れる（緊急時に「PAT が無いから巻き戻せない」を
  作らないため GITHUB_TOKEN にフォールバックする）。ただしその PR では CI が自動起動しないので、
  空コミットの push か手動 re-run で CI を回してからマージする。

---

## 主の作業: PAT（`AUTOMERGE_PAT`）の発行

**この登録が終わるまで、auto-merge は 1 件もマージしない**（警告ログを出して終了する）。

GITHUB_TOKEN でマージすると、その push が後続ワークフローを起動しない（GitHub の再帰防止仕様）。
そのため**マージ操作だけ** PAT を使う。参照・ラベル付与・コメントは GITHUB_TOKEN のまま。

1. https://github.com/settings/personal-access-tokens/new （Fine-grained personal access token）
2. Resource owner: **リポの owner** / Repository access: **Only select repositories → 対象リポ**
3. Repository permissions:
   - **Contents: Read and write**（マージ＝ push 相当）
   - **Pull requests: Read and write**
   - Metadata: Read-only（自動で付く）
4. 有効期限は任意（切れるとマージだけが止まる＝安全側に倒れる。カレンダーに更新を入れておく）。
   失効しても無言では止まらない — run のログに「マージが認証・認可で失敗（HTTP 401）」の
   **error** が出る（下の「マージされないときの調べ方」の項目 7）
5. 生成したトークンを `https://github.com/<owner>/<repo>/settings/secrets/actions` で
   **Name: `AUTOMERGE_PAT`** として登録する

> トークンの値はこのリポジトリのファイルには絶対に書かない（GitHub Secrets と
> 秘密情報の保管庫にのみ置く）。

### 登録前に挙動を確かめたいとき（dry run）

PAT なしでも判定ログだけ出せる:

1. `https://github.com/<owner>/<repo>/actions/workflows/auto-merge.yml` → Run workflow
2. `dry_run` にチェック（必要なら `pr` に PR 番号を入れて 1 件だけ判定）
3. ログに「全条件を満たしています」「聖域接触」「CI 未 green」等の判定理由が出る。マージはされない

---

## ci.yml を変えるときの注意（最も踏みやすい落とし穴）

GitHub Free の private リポジトリでは branch protection が使えないため、
CI green の判定は**チェック名の完全一致**で auto-merge が自前検証している。

- 必須チェック名の一覧は `auto-merge.yml` 内の `REQUIRED_CHECKS`（`# >>> required-checks` マーカーの間）
- ci.yml のジョブ名（`name:`）を変えたり、ジョブを増やしたら `REQUIRED_CHECKS` も直す
- 一致しないと「green にならない」＝マージされない側（fail-closed）に倒れるので危険はないが、
  原因不明の停滞に見える
- この一致は `scripts/test-auto-merge-workflow.sh` が CI で機械的に検証する（ズレたらテストが落ちる）

---

## テンプレートを直したあとの、配備先への伝え方

配備先の一覧と、どのリポまで写したかの記録は、このリポジトリには置かない（以前の
`plugins/dev-workflow/docs/auto-merge-deployments.md` は、公開しない個人版の手順書へ移した）。
配備先の一覧はその手順書で見る。写す作業は配備先ごとの PR で行い、`.github/workflows/` は聖域なので人がマージする。

1. **写し直すファイル**: `.github/workflows/auto-merge.yml`・`scripts/test-auto-merge-workflow.sh`・`docs/auto-merge.md`
   （`revert-pr.yml` は、テンプレート側で変わったときだけ）
2. **導入先で残す値**: `SACRED` と `MERGE_CONDITION`、`REQUIRED_CHECKS`、`workflow_run` の `workflows:`、検査スクリプトの
   must-match リストに足した代表パス、branch protection の説明。自動マージのジョブの `name:` を変えているなら
   `SELF_JOB_NAME` も同じ名前にする。ほかの CI ジョブにこの名前を付けない
3. **写したあとの確かめ方**: `sh scripts/test-auto-merge-workflow.sh` が exit 0（`jq` と `bash` が要る。判定を
   偽物の `gh` で動かすのでネットワークは使わない）。マージしたら `dry_run` の手動実行でログを見る

写す前に、配備先の 4 つの記録（リスク宣言・仕様宣言・動作確認・文書の整合）のコメントが、上の表の条件 2 の書式で、関係者（`author_association` が
OWNER・MEMBER・COLLABORATOR）のアカウントから投稿されているかを確かめる。書式か投稿者の区分が違うと、合格した PR が
1 件もマージされない。関係者でない bot のアカウントが投稿している配備先では、写す前に投稿するアカウントを変える。

---

## マージされないときの調べ方

1. `https://github.com/<owner>/<repo>/actions/workflows/auto-merge.yml` で直近の run のログを見る
   （PR ごとに「なぜスキップしたか」を必ず 1 行出している）
2. `AUTOMERGE_PAUSED` が残っていないか（停止したまま忘れているケース）
3. PR に `human-merge` / `needs-human-merge` / `human-only` / `needs-approval` が付いていないか
4. `agent-review:passed` が付いているか、draft でないか、base が `main` か
5. 合格の記録がそろっているか。そろわなければ、ログに「合格の記録が通らない: <理由>」と、することが出る（PR には書かない）。
   「足りない記録: …」なら、合格後に新しいコミットを push していないかと、その見出しのコメントの 2 行目が
   「対象 HEAD: <現在の HEAD の40桁フル SHA>」かを見る。どちらも合っているなら、コメントの投稿者が関係者（OWNER・MEMBER・COLLABORATOR）かを
   `gh api repos/<owner>/<repo>/issues/<PR番号>/comments --paginate --jq '.[] | [.user.login, .author_association] | @tsv'` で見る。
   合格後の push で止まっていたら pr-review-gate を最初からやり直し、新しい HEAD で 4 つの記録を出し直す。
   「リスク宣言の種類を読めない」「成立する許容の記録が無い」「主の最後の回答が許容でない」なら、ログに出た URL の宣言を
   上の「リスク宣言と許容の記録」と突き合わせる
6. CI が green か。ログが「未完了のチェックがある: <名前>」「未完了の check-suite がある」なら、やり直しを含めて
   まだ動いているチェックがある。終わらないチェックが残っていれば、それを止めるか終わらせる。green に見えるのに通らないなら `REQUIRED_CHECKS` とジョブ名のズレを疑う
7. `AUTOMERGE_PAT` の期限切れ・権限剥奪。**「未設定」とは出ない**（未設定チェックは
   secret が空のときだけ効き、期限切れの PAT は「設定済み」として素通りする）。
   出るのは `PR #N のマージが認証・認可で失敗（HTTP 401）。secrets.AUTOMERGE_PAT が
   失効／権限不足の可能性が高く、差し替えるまで自己回復しません` という **error** ログ。
   これが出ていたら PAT を再発行して secret を差し替える（手順はこの文書の PAT の節）
8. ラベル付与（`agent-review:passed`）では即時に判定が走る（`pull_request_target: labeled`）。
   その run のログを見る。付与時点で CI が未 green だった場合はスキップされるのが正常で、
   次の CI 完了（`workflow_run`）か日次 cron が拾う。急ぐときは手動実行で `pr` に番号を入れる
9. ログに 409 が出ていないか（判定後に新しいコミットが push されると SHA ピンで拒否される。
   次のイベントで新しい HEAD を検証し直すので、放置しても最終的にマージされる）。
   ただし**自己回復するのは 409 だけ**で、401 / 403（PAT 失効・権限不足）は別のログ
   （項目 7）に分けて出る。そちらは放置しても直らないので、409 の案内を当てはめない
10. 親の判断の印（`parent-merge-approved`）を付けたのにマージされないとき。ログに
    「親の判断の印あり」が出ていなければ、印が数えられていない。次を順に見る:
    コメントの 1 行目がちょうど `親のマージ判断: 可` か／`親が見た HEAD:` が今の HEAD の 40 桁と一致するか
    （印のあとに push したら付け直す）／投稿者が OWNER・MEMBER・COLLABORATOR か／
    `human-merge` 以外の見送りラベルが付いていないか／変更ファイルにマージ条件そのもののパス
    （`MERGE_CONDITION`）が含まれていないか（含まれていたら主が手でマージする）／
    まだ `human-merge` が付いていない（印が先に付いた）なら、次の判定で進む

---

## LLM 側の防壁: `.claude/settings.json` の deny 設定

この仕組みは「マージするのはロボットだけ。LLM は `gh pr merge` も main への直接 push もしない」
ことを前提にしている。その前提をプロンプト（規約文書）ではなく**ハーネスが実行前にブロックする層**で
守るのが `.claude/settings.json` の `permissions.deny`（テンプレートの `.claude/settings.json`。
展開手順は README の手順 7）:

| deny | 塞ぐもの |
|---|---|
| `Bash(gh pr merge:*)` | LLM による直接マージ（ゲート・聖域判定・SHA ピンを全部素通りする経路） |
| `Bash(git push origin main:*)` / `master:*` | PR を経ない main 更新 |
| `Bash(git push -f:*)` / `--force:*` / `--force-with-lease:*` | 履歴の書き換え（マージ済み SHA の差し替え） |
| `Bash(git push --no-verify:*)` | pre-push ガード（push-guard-setup）の迂回 |
| `Bash(git push * --force)` / `Bash(git push * --force *)`（`-f` / `--force-with-lease` も同じ対） | 中置・後置の force オプション。末尾と後続引数ありの両方を拒否 |
| `Bash(git push --force-with-lease=*)` / `Bash(git push * --force-with-lease=*)` | 前置・中置・後置の値付き lease |
| `Bash(git push * --no-verify)` / `Bash(git push * --no-verify *)` | 中置・後置の pre-push ガード迂回 |
| `Bash(git push *:main)` / `Bash(git push *:main *)`（`master` / `refs/heads/main` / `refs/heads/master` も同じ対） | 送り元・remote に依存しない明示 refspec。末尾・後続引数あり・複数 refspec を覆う |

既存 7 件を保持し、18 件を追加した計 25 件を配布する。`*` は空白も含む文字列に一致するが、
複数 wildcard の末尾 ` *` は引数無しの形を含まないため、末尾一致と後続引数ありを対にする。
`*:main*` / `*:master*` は `feature:main-fix` 等まで拒否するので使わない。
`git push origin feature/foo` と `git push -u origin feature/foo` はこの deny に非一致
（他の permission 設定による許可を保証する意味ではない）。

照合範囲は、空白で引数を区切った単純な `git push` コマンド。引用符・タブ・変数展開・URL・
オプション値の内部（列挙した値付き lease を除く）・複合 shell・wrapper・global Git オプション・
短いオプションの結合形や省略形・`+` refspec は今回の拡張の対象外。
例えばオプション値 `x:main` は refspec と区別せず一致しうるため、完全な Git 操作の防壁とはしない。
回帰テストは[公式仕様](https://code.claude.com/docs/en/permissions#wildcard-patterns)の再現で検証、実測は未
（実マッチャー未実測）。

- 展開先に既存の deny があれば**消さずに足す**（README の jq コマンドは和集合を取る）。
  deny を減らす変更は `.claude/settings.json` が聖域なので `human-merge` になるが、親の判断の印で外れる。主の目を必ず通したいリポは
  `auto-merge.yml` の `MERGE_CONDITION` に `|^\.claude/settings\.json$` を足す（足したら `scripts/test-auto-merge-workflow.sh` の must-match にも足す）。
- `git merge` / `git rebase` そのものは deny しない（feature ブランチでの main 追従に要る）。
- 無課金 private リポで branch protection が使えない場合、この deny が LLM 側の主防壁になる。
  branch protection が使えるリポでは GitHub 側でも main を保護する（PR 必須 + required status checks）。

---

## staging スモーク + auto-revert（`staging-smoke.yml`）

マージ前のゲートで拾えない意味的な破壊（ビルドは通るが画面が死ぬ等）を、**main マージ後の staging
デプロイ直後に外形チェックで検知し、自分で戻す**層。staging デプロイ（`Deploy to Staging` という名前の
workflow）を持つリポだけに展開する（README の手順 6）。

### 動き

1. `Deploy to Staging` が成功で完了 → `vars.STAGING_DOMAIN` の代表 URL（既定 3 本。展開時に差し替え）を
   curl し、HTTP 200 と期待文字列を確認する
2. 失敗が 1 件でもあれば（5xx / 接続失敗 / 期待文字列なし）→ **revert PR を起票**
   （`revert-auto-<sha12>` ブランチ、`incident` ラベルのみ。`agent-review:passed` は付けない）
   + **incident issue を起票**（事実経過と残タスクのチェックリスト）
3. `Deploy to Staging` 自体が失敗 → revert 対象なしとして incident issue だけ起票

revert PR は auto-merge の合格条件（`agent-review:passed` + 現 HEAD の「対象 HEAD:」コメント）を
**自己付与しない**。機械生成の PR がレビューゲートを迂回して自動マージされる経路は作らない設計で、
**人間が revert PR の内容をレビューし、`agent-review:passed` を付けて初めて auto-merge の対象になる**
（聖域パスに触れていれば人間がマージする。親の判断の印が付いた場合だけ例外）。staging の巻き戻しは人間のレビュー待ちの分だけ遅れる。

### 誤検知ガード（revert しないケース）

全チェックが**認証系（3xx / 401 / 403）だけ**で落ちたときは、Vercel の Deployment Protection 等に
弾かれて「検証不能」なのであってコード欠陥の証拠ではない。この場合は revert せず、
`warn: staging スモーク検証不能` の issue を 1 件だけ起票する（同種の open issue があれば重複起票しない）。
対処は `VERCEL_AUTOMATION_BYPASS_SECRET` の登録か staging の保護解除。
1 件でも認証系以外の失敗が混ざっていればコード欠陥の証拠ありとして revert する。
この判定はプラグイン側の bats テストが固定している（401 のみ → revert 経路に入らない）。

### 前提と止め方

- `vars.STAGING_DOMAIN` 未設定の間はスモークをスキップして警告だけ出す（何も起票しない）
- revert PR の push / 作成は `AUTOMERGE_PAT` を共用する。未設定なら revert PR の起票は失敗ログを残して終わる（incident issue は先に起票済み）
- 同じコミットに対する revert ブランチが既にあれば二重起票しない
- 止めたいときは `vars.STAGING_DOMAIN` を空にするか、workflow を Actions 画面で disable する

---

## この仕組みが担保していないこと（受容済みの残リスク）

テストで拾えない意味的な破壊はマージ前のゲートを通過しうる。その守りは main マージ後の検知
（上の staging スモーク・稼働監視・この文書の巻き戻し手順）として用意する。staging を持たないリポや
スモークの導線に含まれない画面の破壊は、稼働監視と人間の巻き戻し判断に残る。

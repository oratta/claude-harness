# 合格処理 — pr-review-gate

以下 `$R` = `<owner>/<repo>`、`$N` = PR 番号。段の一覧と手順番号の対応表は索引 `SKILL.md`（pr-review-gate の直下）にある。

このファイルが番号で指す他の段の手順は次のファイルにある（パスは pr-review-gate の直下から）: `stages/prepare.md`（手順 1・2・2-0）、`stages/triage.md`（2-1 の止める判定と仕分け）、`stages/triage-escalation.md`（2-2）、`declarations.md`（手順 3・3-b）、`stages/carryover.md`（手順 3-c）、`stages/hold.md`（手順 6）。

## 入口

`declarations.md` の手順 3（リスク宣言）と 3-b（仕様宣言）を投稿したあとに読む。手順 3 で「主のリスク許容が必要」と宣言したときは `stages/hold.md` が先で、許容を得てからこの段に戻る。ただし手順 3 の issue で承認済みを当てた宣言と、エピックの子で下の「禁止の一覧の許容（エピックの子）」が通る宣言は保留を通らず、そのままこの段に来る。

## 前提と理由（この段で使うもの）

- **auto-merge の配備状況**: auto-merge workflow（dev-workflow プラグインの `templates/auto-merge/` を展開したもの）が配備済みのリポでは、passed 付与でロボットが機械判定してマージする。**未配備のリポでは passed 付与後のマージは人間の操作**になる（ゲートの手順自体は変わらない）。どちらの場合も、LLM が `gh pr merge` や REST の merge API を直接叩いてマージすることは**禁止**（聖域・CI green・SHA ピン・緊急停止の判定を素通りするため）。

## 手順

### 4. 動作確認

振る舞いの確認（4-1）とドキュメント文字列の整合確認（4-2）の両方を行う。4-1 で主に依頼して手順6へ進むときも、先に 4-2 を済ませる。

#### 4-1. 振る舞いの確認

**自力で検証し、証拠（手順＋結果）を PR コメントに添付する。** ブラウザ実機・CLI 実行・スクリプト実行いずれでもよい。受け入れ条件と 1:1 で対応させる。

```
## 動作確認
対象 HEAD: <$HEAD_SHA 40桁フル>

| 受け入れ条件 | 実行した手順 | 結果 |
|---|---|---|
| <条件> | <再現可能な手順> | ✅ <観測した実際の出力/画面> |
```

**軽い通し方の PR**（最新の仕様化判断に `通し方: 軽い` がある）では、手順 1 の 6 と同じ投稿者の絞り込み（`author_association` が `OWNER` / `MEMBER` / `COLLABORATOR`）で読んだ判断の `確かめ方:` のコマンドだけを G が PR の HEAD の作業ツリーで走らせ、表の 1 行にする（手順＝そのコマンド、結果＝終了コードと出力の要点）。新しいテストの代わりとなる既存チェックの実行証拠を残す。終了コードが 0 でなければ passed を付けず failed（`次の段: 前提確認と重さ判定`）で返す。develop では W を `段: spec` で同じ worktree に起こして通常の通し方に戻す。ただし全体のテストなら、下の規則どおり CI の結果で扱う。

「テストが通った」だけは証拠にならない（テスト自体が変更対象のことがある）。実際に動かした痕跡を書く。

**全体のテストは CI の結果で扱う。** ゲートの担当はテストの全体実行を手元で行わない（テストランナーをファイルで絞らずに起動するもの。claude-harness では `scripts/test.sh`）。受け入れ条件が全体のテストの合格を求めるとき（例: 「`bash scripts/test.sh` が通る」）は、対象 HEAD の CI の結果（`gh pr checks $N --repo $R` と run の URL）を証拠にし、結果の欄を次のとおり書く。

| 対象 HEAD の CI | 結果の欄 |
|---|---|
| 成功 | ✅ と run の URL |
| 結論がまだ無い（実行中、または Draft のため未実行） | 状態（と run があればその URL）と、合格後の CI の見張り（[ci-watch.md](../../../references/ci-watch.md)）で結論を確かめること。このまま手順 5 へ進んでよい |
| 既に失敗 | 成功の印を付けず、失敗した run の URL と、合格後の CI の見張りで直しに回すこと。合格処理は止めない |

結論の無い CI や失敗した CI を成功として書かない。関係するテストと lint の結果は、作業者が PR に載せた証拠（コマンドと exit code）を使ってよい（その場合、結果の欄にはその証拠があるコメントの URL とコマンド・exit code を写し、自分で動かした形に書かない）。

**本体を流せない受け入れ条件を代替手段で確かめるとき。** 条件が指す操作そのもの（例: `epic-dispatch.sh launch` の本体）を流すと副作用が大きい（親ワークツリーの状態を書き換える・外部リソースを作る・戻せない）ときに限り、同じ呼び出しの列を副作用の無い形で手で実行して代えてよい。「面倒」「時間」は理由にならない。副作用が無い、または隔離した環境で流せるなら本体を流す。代替したときは、動作確認の表の該当行を次の 3 項目で書く。

- 流せない理由: 本体が起こす副作用を具体的に（何を書き換える・何を作る）
- 代替の呼び出し列: 実際に流した命令を、本体が呼ぶ順に再現できる形で（本体のどの呼び出しに対応するかも書く）
- 観測した証拠: 条件が求める観測（例: transcript の `message.model`）の実際の出力

ゲートの担当は次の 3 点がすべて満たされたときだけ、その条件を充足と判定する。(1) 理由が副作用の大きさで、書かれた副作用が本体の実装から確かめられる、(2) 代替の列が、条件が確かめたい性質（モデル・引数・出力の形など）を本体と同じ経路で通している、(3) 証拠が条件の求める観測そのもの。1 つでも欠けたら結果の欄を ✅ にせず、不合格として作業者に戻す。代替で通せない部分（本体の副作用そのもの）が残るなら、動作確認の表にその旨を書き、3 点セット（自力検証が不能なとき）に進む。

**自力検証が不能なときのみ**、3点セットを揃えて主に依頼し、手順6へ（マージ保留）:

```
## 動作確認: 主に依頼
1. 自力検証できなかった理由: <何が足りなかったか。「面倒」「時間」は理由にならない>
2. 主にやってほしい具体的手順: <URL・クリック順・期待される結果まで書く>
3. 次回から自力検証できるようにする改善提案: <テスト整備・認証情報の登録・seed データ等。issue 化するならリンク>
```

この 3 点は PR に残す記録の項目である。主に出す依頼の文面は `~/.claude/output-styles/readable.md` の節 3 の型で書く。主に聞く理由は禁止事項 `owner-only` で、2 の手順は型の「アクション」に入れる。

3点目は必須。これが無い依頼は主の負担を減らす方向に働かないので出さない。

#### 4-2. ドキュメント文字列の整合確認

**`agent-review:passed` の必須条件**で、③動作確認の証拠に含まれる。通し方（通常・文言合わせ・軽い）とレビュー重量（light / full）によらず、すべての PR に当てる。確かめるのは、この PR が変えた振る舞いを説明している文字列が新しい振る舞いと一致していること。対象は次の 4 種:

1. API のドキュメント文字列（JSDoc・docstring・型定義のコメント）
2. CLI の使い方（`--help` の usage・引数やサブコマンドの説明）
3. 利用者向けの文書（README・docs・spec・スキルやコマンド定義の説明文）
4. 実行時に人が読む文字列（エラーメッセージ・警告・ログ・画面の文言）

過去の記録（archive 済みの change・変更記録・CHANGELOG）は対象にしない。

PR の差分（`gh pr diff $N --repo $R`）から、振る舞いが変わった関数名・フラグ・既定値を列挙し、その名前や値を説明する語で対象リポを PR の HEAD の作業ツリーで検索する:

```bash
git grep -n -- 'resolveEndDate'      # 関数名
git grep -n -e '--date'              # フラグ
git grep -n -e '今日' -e 'JST'       # 既定値を説明する語
```

仕分けコメントで「説明の食い違い」とされた未解決の指摘も読み、検索に当たるかによらず指摘された場所を現在の HEAD で開いて確かめる。整合確認のコメントに指摘 ID ごとの行で場所・確認結果を残し、食い違いが残れば下の failed にする。振る舞いを変えないと判断した場合も、この確認は省かない。

一致が多すぎて読めない語は `-- <パス>` で絞ってよく、絞ったときは指定したパスを記録する。結果は 1 つの PR コメントに残す。1 行目を見出し、2 行目を対象 HEAD にする:

```
## ドキュメント文字列の整合確認
対象 HEAD: <$HEAD_SHA 40桁フル>

| 検索した語 | 実行したコマンド | 一致した場所 | 新しい振る舞いと一致するか |
|---|---|---|---|
| <語> | <git grep のコマンド> | <file:line。無ければ「0 件（説明文なし）」> | <一致する / 食い違う: どう違うか / 前からある食い違い（この PR は変えていない）: 内容> |

- 指摘 <ID>: <file:line> — <一致する / 食い違う: 内容 / 前からある食い違い（この PR は変えていない）: 内容>
```

確認していない項目を空欄で残さない。一致が 0 件の語は「0 件（説明文なし）」と書く。振る舞いを変えない PR でもコメントは省けず、表の代わりに、変えていないと判断した理由を書く。この PR が変えた振る舞いの食い違いが残っていないコメントだけが合格の証拠になる。前からある食い違いは書いても不合格にしない。

**食い違いが残っていたら不合格にする。** この PR が振る舞いを変えたのに説明が古いまま残るものは、follow-up issue や別の PR に回さない（auto-merge を配備したリポでは passed を付けるとすぐマージされるので、同じ PR で直す）。G はコードを直さない。`agent-review:passed` を付けず、`agent-review:pending` を外して `agent-review:failed` を付け、食い違いの一覧（場所と、新しい振る舞いとどう違うか）を PR コメントに残し、Status `failed`・`次の段: 前提確認と重さ判定`・原因分類 `段 A だけ（昇格なし）` と、行 `取り直し: 説明の整合（周に数えない）` を付けて返す。develop 以外の本体は、直して push したあと手順 1 から取り直し、周には数えない。develop 以外では、同じ PR の過去の 4-2 の失敗一覧も確認する。同じ食い違いで 2 回目の failed になったら、本体は自動修正・取り直しを止め、両方の一覧コメントの URL と未解消の内容を主に報告して終了する。passed は付けず、主の明示指示なしに自動再開しない。同じ食い違いは、同じファイル・対象シンボル（無ければ節）について同じ新旧の振る舞いの不一致が残ることを指し、行番号移動・指摘 ID の変更・担当交代では回数をリセットしない。

守備範囲: 入力は PR の差分と対象リポの検索結果と、仕分けコメントの未解決の説明の食い違いの指摘で、拾いたい誤りは、振る舞いを変えたのに説明が古いまま残ることである。変えた名前や値を含まない言い換えの説明のうち指摘されていないものと、対象リポの外の文書は拾えないことを許す。この PR が変えていない振る舞いの説明の食い違い（前からある食い違い）は不合格にせず、レビューの指摘になれば他の指摘と同じに扱う。ここに無い拾えない食い違いが見つかっても、穴を塞ぎ切ることを完了条件にしない。

### 5. 合格処理

前提として、**最後のレビュー結果に、全周共通の判定で止まる指摘（`blocking` かつ `confirmed`、G が引用を照合済みまたは例外 3 種に当たるもの）のうち、主が切り出すと答えて follow-up issue に切ったものと、G が順 3 の集合一致で閉じたもの（閉じた PR コメント URL を仕分け欄に残す）と、G が周の終わりの止める指摘の条件で閉じたもの（閉じた PR コメント URL を仕分け欄に残す）以外が 0 件であること**（判定は手順2-1「マージを止めるかの判定（全周共通）」。切り出す経路は手順6の表の「切り出しの確認」行で、切った issue の置き場所は手順2-1の「主が切り出すと答えた止める指摘の置き場所」の段落、集合一致で閉じる経路は手順2-1の仕分け表の順 3、条件で閉じる経路は手順2-1の段落「周の終わりの止める指摘の条件」）。そのうえで、**手順4の動作確認証拠（4-2 の整合確認のコメントを含む）を投稿済み、かつ手順3のリスク宣言が次のどちらかの状態のときだけ**実行する。

| リスク宣言の状態 | 合格処理 |
|---|---|
| 「**リスクなし**」を投稿済み | 可 |
| 「**主のリスク許容が必要**」を投稿済み ＋ **主の許容回答リンクを同コメントに追記済み**（手順6経由）＋ **`stages/authenticity.md` の真正性確認済み** | 可 |
| 「**主のリスク許容が必要**」を投稿済み ＋ **会話で受領の記録を同コメントに追記済み**（`主の回答: 許容 — 会話で受領（…）原文: …`。手順6経由）＋ **`stages/authenticity-conversation.md` の会話の回答の真正性確認済み** | 可 |
| 「**主のリスク許容が必要**」を投稿済み ＋ **禁止の一覧の許容を同コメントに追記済み**（`主の回答: 許容 — 禁止の一覧（pr-risk が子 #<N> の一覧に無い。<URL>）`）＋ **下の「禁止の一覧の許容（エピックの子）」を今の HEAD の宣言で確かめ直して通る** | 可 |
| 「**主のリスク許容が必要**」を投稿済み ＋ **引き継ぎで許容済み**（手順 3-c の 4 行 `主の回答: 許容（引き継ぎ）`・`引き継ぎ元:`・`引き継ぎの根拠:`・`真正性確認: 済` が同コメントに揃っている） | 可 |
| 「**主のリスク許容が必要**」を投稿済み ＋ 宣言が `論点なし — ` の行を持つ ＋ **同じ HEAD・同じ宣言の URL の `論点なしの確認: 通す` の記録**（`stages/no-point-check.md` の手順 6-0 の記録。投稿者の `author_association` が `OWNER`・`MEMBER`・`COLLABORATOR` のどれかで、`対象 HEAD:` が今の HEAD、`宣言:` がその宣言コメントの URL と一致するもの。HEAD が動いたら新しい HEAD の宣言で取り直す） | 可 |
| 「**主のリスク許容が必要**」を投稿済み ＋ **issue で承認済み**（`declarations.md` 手順 3 の 3 行 `issue で承認済み — …`・`承認の証拠:`・`真正性確認: 済` が同コメントに揃っている）＋ **`stages/issue-approved.md` の「issue で承認済みの確かめ直し」済み** | 可 |
| 宣言が未投稿 / 許容が必要なのに上記いずれの許容済み条件も満たさない | **不可**（手順6へ） |

**リスク宣言の文言を後から書き換えることを禁じる。** 主が許容しても「リスクなし」に書き換えず、
「主のリスク許容が必要」のまま残して追記だけする（形式: `主の回答: 許容 — <回答リンク>（<日時>）`、または `stages/authenticity-conversation.md` の「会話で受領」の形。どちらの形でも、次の行に `記録者: エージェント（<エージェント名>）` を足す。正本は `plugins/dev-workflow/references/approval-provenance.md`）。
「リスクなし宣言は本当にリスクが無い場合にしか出ない」という前提が崩れると、
形骸化監査（リスクなし宣言のサンプリング再判定）が本来の抽出対象を取り逃がすため。

許容の形は、主から直接（許容回答リンク、または同じセッションの会話で受領）・禁止の一覧・issue で承認済みの 3 つで、ほかに前の HEAD からの引き継ぎ（手順 3-c）と `論点なしの確認: 通す` がある。

許容リンクまたは会話の許容済み記録を検査・再確認するときは（リスクなしでは読まない） `stages/authenticity.md` を読む。

**禁止の一覧の許容（エピックの子）**: 環境変数 `EPIC_DISPATCH_PARENT_EPIC` が設定されている（エピックの子の PR）とき、「主のリスク許容が必要」の宣言では、論点なしの確認と保留（手順 6）より先に `bash <plugin>/scripts/epic-denylist.sh check pr-risk` を呼ぶ（`--epic` は付けず、起動時に付いた環境変数 `EPIC_DENYLIST_FILE` の子の一覧を読ませる。`<plugin>` は [op:plugin-root](../../../references/develop-operations.md#op-plugin-root) で解決した実読込root）。exit 0 で、宣言したリスクと PR の変更ファイルが子の一覧のほかの項目（`epic-denylist.sh show` で読む。項目の読み方の正本は develop の `skills/develop/references/epic-delegation.md`）に当たらないとき（受け入れ条件の外の聖域のファイルは、`show` の出力に `+sanctuary<TAB><パス>` の行があるファイルだけ当たらないと数え、`check sanctuary` の終了コードは見ない。当たるか判断できなければ当たる側）だけ、主の許容を待たず、宣言コメントに次の 1 行を追記して手順 4 へ進む（`<N>` は記録先の子 issue の番号、URL は `show` の最後の `comment:` の行の値）。親の会話ログも停止の記録も読まない。

`主の回答: 許容 — 禁止の一覧（pr-risk が子 #<N> の一覧に無い。<show が出すコメントの URL>）`

exit 1・exit 2 か、ほかの項目に当たるときは今までどおり保留（手順 6）にして主の許容を待つ（子は `PR のリスク許容: ` で始まる止まりで親に返し、主が許せば親が子の一覧を書き換えて「保留の解除の G を起こして」と返す）。合格処理の前と、HEAD が動いて新しい HEAD の宣言を出したときは、その宣言について同じ確かめをやり直す（手順 3-c の引き継ぎは使わない。3-c は主から直接の許容にだけ使う）。`EPIC_DISPATCH_PARENT_EPIC` が未設定（エピックの外）なら、この形は使わない。

issue で承認済みの状態の宣言を検査・確かめ直しするときは `stages/issue-approved.md` を読む。

**「投稿したつもり」を信用しない。** 合格処理の前に、**現在の PR HEAD と一致する SHA を含む宣言コメントと
証拠コメントが実在すること**を API で実測確認する（投稿失敗・旧 HEAD 向けコメントの流用を両方とも塞ぐ。
`gh api -X POST .../comments` は静かに失敗しうるので、投稿直後のレスポンスだけを根拠にしない）:

```bash
HEAD_SHA=$(gh api repos/$R/pulls/$N --jq '.head.sha')
gh api repos/$R/issues/$N/comments --jq \
  "[.[] | select(.body | contains(\"$HEAD_SHA\")) | .body | split(\"\n\")[0]]"
```

出力に**リスク宣言・仕様宣言・動作確認・ドキュメント文字列の整合確認の 4 見出しがすべて**現れることを確認する。
1 つでも欠けていれば**合格処理をしない**（コメントを出し直してから再確認する）。

**仕様宣言は記録先の記録と突き合わせる。** 記録先は PR 本文で最初に現れる `Closes #N` / `Fixes #N` / `Refs #N`（大文字小文字不問）が指す元 issue で、**issue 参照が無い PR では PR 自身**（`$REC` を PR 番号に切り替える。PR のコメントも `issues/<番号>/comments` で読める）。そこから最新の `仕様化判断:` コメント（1 行目が `^仕様化判断: (する|しない)$`）を取る。PR コメントへの記録が許されるのは **PR 本文に issue 参照が無い場合に限る**（issue 参照があれば issue 側が正。issue 側に記録が無ければ issue に投稿する）。`$ISSUE` が空のまま `issues/$ISSUE/comments` を叩くと `issues//comments` で 404 になるので、`$REC` を経由する:

```bash
ISSUE=$(gh api repos/$R/pulls/$N --jq '.body' | grep -oiE '(closes|fixes|refs) #[0-9]+' | head -1 | grep -oE '[0-9]+')
REC=${ISSUE:-$N}   # 記録先の番号: issue 参照があればその issue、無ければ PR 自身
# jq の ^ $ は行頭・行末に掛からない（文字列全体の先頭・末尾）ので、1 行目を split で切り出してから照合する。
# コメントは 30 件でページが切れるので --paginate --slurp で全ページを取り（--slurp は --jq と併用不可なので jq へパイプ）、add で 1 配列にしてから「最新 1 件」を選ぶ
gh api --paginate --slurp repos/$R/issues/$REC/comments | jq -r 'add | [.[] | select(.body | split("\n")[0] | test("^仕様化判断: (する|しない)$"))] | last | .body | split("\n")[0]'
# 仕様レビューは APPROVE・REQUEST_CHANGES・省略の 3 種の中の最新 1 件の本文を取る（コメントが無ければ空文字列で exit 0）
SR=$(set -o pipefail; gh api --paginate --slurp repos/$R/issues/$REC/comments | jq -r 'add | [.[] | select(.body | split("\n")[0] | test("^仕様レビュー: (APPROVE|REQUEST_CHANGES|省略)$"))] | (last // {body: ""}) | .body') || SR=""
# 合否: SR の 1 行目が「仕様レビュー: APPROVE」なら可。「仕様レビュー: 省略」で 2 行目が理由つき、かつ差分のファイルが MERGE_CONDITION に 1 件も当たらなければ可。それ以外（REQUEST_CHANGES・空・取得失敗・理由なし）は不可
FILES=$(gh api --paginate repos/$R/pulls/$N/files --jq '.[] | .filename, (.previous_filename // empty)') || FILES=""
BASE=$(gh api repos/$R/pulls/$N --jq .base.ref) || BASE=""
# MC: base の auto-merge.yml の MERGE_CONDITION。404 か定義が無ければ既定、ほかの失敗・空の中身・base 不明は空（不可に倒す）
MC=""; if [ -z "$BASE" ]; then :
elif WF=$(gh api "repos/$R/contents/.github/workflows/auto-merge.yml?ref=$BASE" --jq .content 2>&1); then
  WF=$(printf '%s' "$WF" | base64 -d 2>/dev/null) && [ -n "$WF" ] && { MC=$(printf '%s\n' "$WF" | grep -oE "MERGE_CONDITION='[^']+'" | head -1 | cut -d"'" -f2); MC=${MC:-'^\.github/workflows/'}; }
elif printf '%s' "$WF" | grep -q 'HTTP 404'; then MC='^\.github/workflows/'; fi
SR1=$(printf '%s\n' "$SR" | sed -n 1p); SR2=$(printf '%s\n' "$SR" | sed -n 2p)
if [ "$SR1" = "仕様レビュー: APPROVE" ]; then echo SR_OK
elif [ "$SR1" = "仕様レビュー: 省略" ] && printf '%s\n' "$SR2" | grep -qE '^理由: *[^ ]' && [ -n "$FILES" ] && [ -n "$MC" ]; then
  printf '%s\n' "$FILES" | grep -qiE "$MC"; [ $? -eq 1 ] && echo SR_OK || echo SR_NG   # 当たらない（1）ときだけ可。壊れた正規表現（2）は不可
else echo SR_NG; fi
bash <plugin>/scripts/spec-touch-check.sh $R $N   # SPEC_TOUCH / OPENSPEC_DIFF / SHEET_DIFF / 触れた規範パス。終了コード 2 = 規範パスに触れて openspec 差分なし（「しない」の照合に使う）
DEC=$(gh api --paginate --slurp repos/$R/issues/$REC/comments | jq -r 'add | [.[] | select(.body | split("\n")[0] | test("^仕様化判断: (する|しない)$"))] | last | .body')
```

| 記録先（issue、無ければ PR 自身）の記録 | 合格に必要な状態 |
|---|---|
| `仕様化判断: する` | シナリオの流れ。`openspec/` の差分の有無は見ない（変更フォルダを作らない）。記録先の最新の `仕様レビュー:` が `APPROVE` か理由つきの `省略`（下の段落。後に REQUEST_CHANGES があれば不可）、仕様宣言がシナリオの形（`declarations.md` 3-b）、今の HEAD（40 桁）を `対象 HEAD:` に持つ最新の `変えるテストの確認: 一致` の PR コメントがあること。下のコマンドで確かめる |
| `仕様化判断: しない` | 仕様宣言は「変更なし＋理由」形。PR に `openspec/` 差分が**無い**こと（差分があれば「しない」と矛盾＝合格しない。判断を「する」に取り直すか差分を外す）。`spec-touch-check.sh` が終了コード 2 なら、理由に規範パス接触への言及があること |
| 記録なし | **合格しない**。今から判断して記録先に `仕様化判断:` を投稿する（「する」なら仕様化・仕様レビューからやり直す）。issue が無い PR に限り PR 自身のコメントに同書式で記録してよい（`gh api -X POST repos/$R/issues/$REC/comments`） |

仕様レビューの条件は上の `SR_OK` / `SR_NG` で決める。`SR` は `APPROVE`・`REQUEST_CHANGES`・`省略` の 3 種の中の最新 1 件で、最新が `仕様レビュー: 省略` なら 2 行目の `理由:` の行があり、差分のファイル（改名前の名前を含む）が base ブランチの auto-merge.yml の MERGE_CONDITION（無ければ `^\.github/workflows/`）に 1 件も当たらないときだけ可（SACRED だけなら拒まない）。REQUEST_CHANGES・空・理由なしと、コメント・差分のファイル一覧・base の名前の取得失敗、auto-merge.yml の 404 以外の失敗と空の中身、照合の異常終了は合格させない。

シナリオの流れの判定と確認は、上の照合のコマンドとは別に次で行う（`SCN` が 1 以上なら `仕様化判断: する` の行で照合する）:

    SCN=$(printf '%s\n' "$DEC" | head -1 | grep -cx '仕様化判断: する')
    HEAD_NOW=$(gh api repos/$R/pulls/$N --jq '.head.sha')
    gh api --paginate --slurp repos/$R/issues/$N/comments | jq -r 'add | [.[] | select(.body | split("\n")[0] | test("^変えるテストの確認: (一致|漏れあり)$"))] | last | .body' | head -2
    echo "SCN=$SCN HEAD_NOW=$HEAD_NOW"

最後のコメントの 1 行目が `変えるテストの確認: 一致`、2 行目が `対象 HEAD: $HEAD_NOW` と一致しなければ合格しない（確認は `stages/prepare-scenario.md` が投稿する。HEAD が動いたら前提確認からやり直す）。`SHEET_DIFF=no` は、仕様宣言が `足す決まりなし — 理由:` の形のときだけ通す。

**シナリオの流れの合格判定の守備範囲**: 想定する入力は記録先と PR のコメント（`仕様レビュー: 省略` は本体、APPROVE は R1 か本体の代理投稿）と差分のファイル一覧。拾いたい誤りは、APPROVE か理由つきの省略か今の HEAD の `変えるテストの確認: 一致` が無いまま通すこと、`理由:` の無い省略、省略のあとの REQUEST_CHANGES、MERGE_CONDITION に触れる PR の省略。通ることを許す入力は、層の間の契約や課金・法務に触れる省略（ファイル名で決まらない）、単引用符で囲まない MERGE_CONDITION の定義（既定に落ちる）、理由の妥当性、宣言の紙の一覧と差分の一致で、これらはレビュアーが読む。穴を塞ぎ切ることを完了条件にしない。

**`needs-approval` が付いていないことを、Ready 化より前に確認する。** auto-merge は `needs-approval` を
BLOCKING_LABELS に含むため無審査マージにはならないが、**passed と併存すると
「合格済みなのに永久にマージされないスタック」**になり、Ready 化だけ済ませると保留中の PR が Draft でなくなる。
保留理由が解消しているなら `gh api -X DELETE repos/$R/issues/$N/labels/needs-approval` で外してから進む。
解消していないなら**そもそも合格処理をしない**（手順6に戻る）。

**PR が Draft なら Ready にしてから `agent-review:passed` を付ける**（この順序を入れ替えない）。
passed を先に付けると、その labeled イベントは PR が draft なので auto-merge workflow にスキップされる。
Ready 化で CI が走るリポでは CI 完了で拾い直されるが、CI を Draft 中に済ませて Ready 化では走らせないリポでは
次の判定が日次の schedule まで来ず、合格からマージまで最大 24 時間待つ。
Draft でない PR（人間が作った PR など）には Ready 化を行わない。
**Ready 化に失敗したら passed を付けずに止まる**（下の断片は非 0 で終わる）。draft のまま passed を付けると
その labeled イベントはスキップされて消費され、あとで Ready 化をやり直しても新しい labeled は起きないため、
Ready 化で CI が走らないリポでは日次の schedule まで拾われない。`draft` が取れなかったときも同じく止まる。

```bash
gh api repos/$R/issues/$N --jq '.labels[].name'   # needs-approval が無いことを確認（あれば上のとおり）
DRAFT=$(gh api repos/$R/pulls/$N --jq .draft)
case "$DRAFT" in true|false) ;; *) echo "draft を取得できない（$DRAFT）。passed を付けずに中断する" >&2; exit 1 ;; esac
if [ "$DRAFT" = true ]; then   # Draft なら Ready にする。失敗したら passed を付けずに中断する
  gh pr ready $N --repo $R || { echo "gh pr ready に失敗。passed を付けずに中断する" >&2; exit 1; }
fi
gh api -X POST repos/$R/issues/$N/labels -f 'labels[]=agent-review:passed'
gh api -X DELETE repos/$R/issues/$N/labels/agent-review:pending
gh api repos/$R/issues/$N --jq '.labels[].name'   # 実測確認（ラベル）
gh api repos/$R/pulls/$N --jq .draft              # 実測確認（Draft）
```

最後の実測確認は次の**4点すべて**を満たすこと（`gh` は静かに失敗することがある）:

| 確認項目 | 期待 |
|---|---|
| `agent-review:passed` | **ある** |
| `agent-review:pending` | **ない** |
| `needs-approval` | **ない** |
| PR の `draft` | **`false`** |

`needs-approval` が残っていたら合格処理は未完了（上の Ready 化前の確認に戻る）。
途中で止まったときは、passed が付いているかで復旧を分ける:

| 止まった状態 | 復旧 |
|---|---|
| Ready 化に失敗して止まった（`draft` が `true`、passed なし） | 失敗の原因（権限・ネットワーク等）を記録先に報告し、解消してから手順5の断片を再実行する |
| Ready 化は済んだが passed を付ける前に止まった（`draft` が `false`、passed なし） | 手順5の断片をそのまま再実行する（Draft でないので Ready 化は飛ばされ、passed の labeled で判定される） |
| passed は付いたが auto-merge が判定を取り逃がした（`draft` が `false`、passed あり、マージされない） | `docs/auto-merge.md` の手動実行（`workflow_dispatch` の `pr` 入力）で再判定する |
| `draft` が `true` のまま passed が付いている（旧手順や手動操作の残骸） | passed を外し、`gh pr ready` で Ready にしてから passed を付け直す（付け直しで新しい labeled が起きる） |

聖域パス（auto-merge workflow の SACRED 定義。例: `.github/workflows/` `CLAUDE.md` `.claude/` 憲法 doc）に
触れる PR は passed でも auto-merge されず人間マージになる — 判定の正本は auto-merge workflow 側。
触れている自覚があればコメントに1行書き添える。auto-merge 未配備のリポでは、合格処理の後に
「マージは人間の操作待ち」であることを PR コメントに1行残す。対象 HEAD の CI が失敗か未決着のときは、
その1行に CI の状態と、合格後の CI の見張りが結論を出すまでマージしない旨を添える
（例: 「マージは人間の操作待ち。CI は実行中 <run の URL>。見張りが結論を出すまでマージしない」）。

**合格後の CI の見張り**（上の実測確認が済んでから。手順 6 で合格しなかった PR には始めない）:

- ゲートをメインセッションで回している場合: [ci-watch.md](../../../references/ci-watch.md) の手順で、`scripts/ci-watch.sh wait` を Bash ツールの [op:role-wait](../../../references/develop-operations.md#op-role-wait) の背景起動 で起動して見張りを始める
- ゲートをサブエージェント（develop の G など）が回している場合: 見張りを始めずに `passed` を return し、呼び出し側の本体に見張りを任せる（サブエージェントは背景タスクの完了で起こされない）

待ち方・`--unrelated` の基準・一手ごとの動き・直し方は [ci-watch.md](../../../references/ci-watch.md) が正本で、ここには再掲しない。直しで commit が積まれたら、`agent-review:passed` を外したまま見張りを続けて CI のやり直し・再度の直しを済ませ、`ready` になってから、この PR のゲートを手順 1 から取り直す。取り直したゲートに合格するまでマージ待ち・マージ依頼に進まない。

## G として動くとき（develop）

この節は develop の G（`skills/develop/references/roles/gate-runner.md` の指示で動くゲート実行者）だけに関係する。develop 以外の読み手は読み飛ばしてよい。

### return の書式（passed）

`gate-runner.md`「return の書式」の共通欄（`## Gate Result` から `周回:` まで）のうしろに続ける。

```markdown
### passed のとき
G は CI の見張りを始めずに `passed` を return する（背景タスクの完了で起こされないため。見張りは本体が [ci-watch.md](../../../references/ci-watch.md) で行う）。
- 付与ラベル: agent-review:passed（手順 5 の API 実測の結果）
- Ready 化: 実施した | 対象外（元から非 Draft）（手順 5 で `draft` が `false` になったことを実測した結果）
- コメント URL: リスク宣言 / 仕様宣言 / 動作確認証拠 / ドキュメント文字列の整合確認
- issue で承認済み: <宣言コメントの URL> / <当たった分類> / 「<引用した issue の文>」（issue で承認済みで合格したときだけ書く。無ければ行ごと省く）
```


### return の書式（手順 4-2 の食い違いで failed）

同じ共通欄のうしろに続ける。取り直しの行は Status ごとの欄に置かず、共通欄の `周回:` 行の直後に行頭から次の文字列のまま書く（本体と次の G が周を数えないために読む。引き継ぎと外し方は `gate-runner.md` の共通欄の規則）。

```markdown
- 周回: <前の段の値のまま>
取り直し: 説明の整合（周に数えない）

### failed のとき
- 原因分類（pr-review-gate 手順 2-2）: 段 A だけ（昇格なし）
- 食い違いの一覧の PR コメント URL
```

### この段で起こされたときの入力

合格処理の G は、起動指示の前の段の `## Gate Result` ブロックを受け取り、前の段の会話は持たない前提で PR コメントから固定 HEAD と仕分けを読む。

- **照合と振り分けのあと**（前の Gate Result が `段: 照合と振り分け`）: `declarations.md` の手順 3 から入る。宣言の前に前の HEAD の許容があれば、`stages/carryover.md` を読んで手順 3-c の引き継ぎを試す
- **保留の解除のあと**（前の Gate Result が `段: 保留の解除`）: 今の HEAD の `対象 HEAD:` を持つ `## リスク宣言` コメントがあれば、宣言を出し直さず手順 5 の真正性確認から入る。無ければ（切り出しの確認を解除した場合）`declarations.md` の手順 3 から入る。HEAD が動いていて前の HEAD の許容があるときは、宣言の前に `stages/carryover.md` の 3-c を試す
- **引き継ぎの判定のあと**（前の Gate Result が `段: 合格処理`・Status `needs-carryover-judge`）: `declarations.md` の手順 3 から入り直し、`stages/carryover.md` の手順 3-c で PR の判定の記録（1 行目 `引き継ぎ判定:`）を読んで、引き継ぐか手順 6 で主に聞くかを決める。一致する記録が無ければ `needs-carryover-judge` を返し直さず、`stages/carryover-judge.md` の「記録の選び方」どおり主に聞く
- **論点なしの確認のあと**（前の Gate Result が `段: 合格処理`・Status `needs-no-point-check`）: 今の HEAD の宣言を出し直さず、`stages/no-point-check.md` の手順 6-0 の記録の選び方で PR の記録（1 行目 `論点なしの確認:`）を読む。`通す` なら手順 4・5、`論点あり` なら宣言を `論点あり — ` の形で投稿し直して手順 6、`判断できない` か一致する記録が無いときは手順 6 で論点ありの形（論点の行に論点の有無を確かめられなかった理由）で主に聞く（`needs-no-point-check` を返し直さない）。HEAD が動いていたら `declarations.md` の手順 3 から入り直す
- 保留を返すときは `stages/hold.md` の「G として動くとき（develop）」節の書式で返す（`次の段: 保留の解除`）。`needs-carryover-judge` と `needs-no-point-check` を返すときも同じ節の書式で返す（`次の段: 合格処理`）
## 出口

- 手順 4-2 で食い違いが残ったときは failed で終わる。直したあとは `stages/prepare.md`（手順 1）から取り直す。
- 手順 4 で主に動作確認を依頼したとき、手順 5 の照合で主の許容待ちが残ったときは `stages/hold.md`（手順 6）へ進む。
- 手順 5 で `agent-review:passed` を付けたら、ゲートは終わる（CI の見張りは手順 5 のとおり）。

`<plugin>` は [op:plugin-root](../../../references/develop-operations.md#op-plugin-root) で解決した同じ実読込root。

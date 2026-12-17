# owner-question-style Specification

## Purpose
TBD - created by archiving change owner-question-canonical-style. Update Purpose after archive.

## Requirements

### Requirement: 主に問いを返す文章の書き方の正本は readable.md に置き、目的と理由から始める

`output-styles/readable.md` は、主に判断・確認・操作を求める文章と主への報告の書き方の正本でなければならない（MUST）。冒頭に目的（読み手がこの 1 通だけで何の話で何をすればよいかを分かる）と理由（読み手は多くのタブを並行で動かし、開いたタブの作業もエピックの中身もすぐには思い出せない）を置き、決まりは目的のための書き方で場面に合わなければ目的を優先すると書く（MUST）。冒頭は次を持つ（MUST）。

- 外部の事例から取り込んだ 4 つ: 作業を見ていない読み手に向けて書く（作業の中で生まれた言葉を持ち込まない。言い換えの一覧は置かない）／その 1 通だけで読める（上・前を指さない）／本題の前に何の作業でどの段階か・前回から何が変わったかを短く思い出させる／欄は中身があるときだけ出す
- 結論のすぐあとに 1〜3 行で、エピックがあればその目指すもの・この issue がなぜ要るか・この報告がどの段階の話かを書き、答える 1 点だけに絞った返事にしない
- 起こし直したときも「前回と同じ」「前回の続き」と書かず、質問の中身を毎回書き直す。URL は出典として末尾に置くだけで中身の代わりにしない

節「3. 判断を求めるときは」は、聞く前に照らす順（禁止事項 → 主の観点での論点 → どちらでもなければ自分で決める）と報告の型 3 つ（禁止事項の承認依頼・論点ありの依頼・結果の報告）を持つ（MUST）。順と論点の定義は casting プラグインの `catalog/ronten.md`、禁止事項は `catalog/prohibitions.md` を指すだけにし、書き直してはならない（MUST NOT）。論点ありの依頼は論点・決めてほしいこと・判断に使う主の側の情報・推奨と根拠を必ず書く。主に聞く依頼は `論点:` か `禁止事項:` の行を必ず持ち、自分が答えを持っている問いを論点に書くのは判定の誤りとする。ほかの欄（目的・詳細・リスク・緊急度・ブロックなど）は例として示し、必須にしてはならない（MUST NOT）。使う場所ごとの長さの表は置かない。1 通で聞くのは 1 件、本文では番号で物を指さず末尾の URL にだけ置き、子の一覧の表には issue 番号の列を置くと書く（MUST）。例は論点ありと禁止事項の承認依頼を 1 つずつ置く。

`output-styles/readable.md` は配る候補の 6 ファイルの 1 つ（`harness-public-private-split`）なので、固有名とオーナーの環境のパスを書いてはならない（MUST NOT）。旧い型（目的 → いま取り組んでいる場所 → …）・「これを飲めるならAで進める」・6 段の順（質問 → 主に聞く理由 → …）・「OK すると何が起きるか」・「決まりで主の承認が要る」の言い方は残してはならない（MUST NOT）。

守備範囲: 正本の文面が上の決まりを持つこと。個々の発言が型を守っているか、推奨が正しいかはこの要件では止めない。

#### Scenario: 正本が目的と理由・照らす順と型 3 つを持つ
- **WHEN** `output-styles/readable.md` を頭から読む
- **THEN** 冒頭に目的・理由・取り込んだ 4 つ・前提の 1〜3 行・起こし直しの決まりがあり、節 3 に照らす順と型 3 つ、`論点:` か `禁止事項:` の行が必須であることがあり、4 つのまとまりの表と使う場所の表は無い

#### Scenario: 旧い型が残っていない
- **WHEN** `output-styles/readable.md` を `目的 → いま取り組んでいる場所`・`これを飲めるならAで進める`・`OK すると何が起きるか`・`いま困っていること` で検索する
- **THEN** どれも見つからない

### Requirement: 主への発言の 1 行目の書き分けを正本で 1 か所に決める

`output-styles/readable.md` の節 3 は、主への発言の 1 行目を次のとおり書き分けると決めなければならない（MUST）。

- 判断・確認・操作を求める発言は、1 行目を題名（依頼の形。質問にしない）にし、2 行目を `アクション:` で始まるアクションの行（どこで何を打つ・押すか）にする
- 主の操作も判断も要らない報告は、1 行目を `主がすること: なし` にする

ほかの文書は、1 行目の決まりを自前で定めてはならない（MUST NOT）。この決まりを参照し、その場所に固有の事柄（アクションの行に書く返事の場所・条件）だけを書く。`主がすること: <どこで> <何を>` の形は、どの文書にも残してはならない（MUST NOT。変更の記録 `changes/` と `openspec/changes/archive/` は除く）。子の完了報告の 1 行目（`主がこのセッションで次にすること:`）は、この要件の対象外とする。主の質問に答える発言も対象外で、節 3 はそのことを 1 文で書き、節 4（結論から書く）のとおり 1 行目に答えを書くと示さなければならない（MUST）。

#### Scenario: 書き分けが正本にある
- **WHEN** `output-styles/readable.md` の節 3 を読む
- **THEN** 判断・確認・操作を求める発言は 1 行目が題名で 2 行目が `アクション:` の行、操作も判断も要らない報告は 1 行目が `主がすること: なし`、と書かれ、`1 行目を質問にし` は無い

#### Scenario: 他の文書に自前の 1 行目の形が残っていない
- **WHEN** `plugins/` と `rules/` を `主がすること: このチャンネルで`・`主がすること: PR #`・`主がすること: 親のタブで`・`主がすること: 子のタブで`・`主がすること: <どの画面` で検索する（`changes/` と `openspec/changes/archive/` は除く）
- **THEN** どれも見つからない

### Requirement: 短い版は正本の要点を持ち、正本と矛盾しない

`rules/communication-style.md` は正本の要点を持たなければならない（MUST）。要点は、冒頭の目的と理由・前提の書き直し・起こし直しの決まり、3 番目の照らす順と型 3 つ（`catalog/ronten.md` と `catalog/prohibitions.md` を指す）・`論点:` か `禁止事項:` の行が必須・1 行目の書き分け（題名・`アクション:` の行・`主がすること: なし`）・1 通 1 件。項目名の列挙と行数の指定は置かず、表・例と詳細は正本にあると案内する（MUST）。短い版は正本と矛盾してはならない（MUST NOT）。配る候補の 6 ファイルの 1 つなので、同じ制約に従う（MUST）。

#### Scenario: 短い版に順と型が残る
- **WHEN** `rules/communication-style.md` を読む
- **THEN** 目的と理由、照らす順と型 3 つ、`アクション:` と `主がすること: なし` が書かれ、旧い 6 段の順（`質問 → 主に聞く理由`）と「これを飲めるならAで進める」と `OK すると何が起きるか` は無い

### Requirement: 主に問いを返す各所は正本を参照し、固有の事柄だけを残す

次のファイルは、問いの書く順やリスクの書き方を自前で決めた文を持ってはならない（MUST NOT）。正本（`output-styles/readable.md` の節 3。サブエージェント向けには `rules/communication-style.md` の 3 番目）を参照し、その場所に固有の事柄（記録の書式・投稿先・URL の添え方・返事の場所）だけを残す（MUST）。正本を指すパスは、リポジトリの外からも辿れる形 `~/.claude/output-styles/readable.md`（Output Style `readable`）で書かなければならない（MUST）。リポジトリ相対パス（`output-styles/readable.md` だけ）で指してはならない（MUST NOT。プラグインは他のリポジトリから読まれるので、リポジトリ相対パスは辿れない）。

- `plugins/dev-workflow/skills/develop/SKILL.md`（節「主に聞かずに決めること」の主に聞く理由）
- `plugins/dev-workflow/skills/develop/references/handover.md`（保留の依頼の出し直し・主への案内）
- `plugins/dev-workflow/skills/develop/references/channel.md`（channel の聞き方と主への発言）
- `plugins/dev-workflow/skills/develop/references/epic-loop.md`（親の報告の共通宣言）と `plugins/dev-workflow/skills/develop/references/epic-stop.md`（手順 8 の報告）・`plugins/dev-workflow/skills/develop/references/epic-merge-wait.md`・`plugins/dev-workflow/skills/develop/references/epic-subagent.md`（共通宣言を読む指示と場面固有の事項）
- `plugins/dev-workflow/skills/develop/references/epic-child-stop.md`（子の停止の記録と主への問いの型）
- `plugins/dev-workflow/skills/pr-review-gate/stages/hold.md`（手順 6 の主への確認依頼・切り出しの確認・主に承認を求めてよい 4 分類）
- `plugins/dev-workflow/skills/pr-review-gate/stages/pass.md`（動作確認の依頼）
- `plugins/dev-workflow/references/ci-watch.md`（オーナーへのマージの依頼）
- `rules/one-off-no-script.md`・`plugins/dev-workflow/references/one-off-operations.md`（レビューの残りを主に聞く記述）
- `plugins/casting/skills/casting/SKILL.md`・`rules/perspective-casting.md`（主に上げるかの判定）

`stages/hold.md` の 4 分類と、casting の返信前チェックの判定は残してよい（MAY）。ただし、正本の主に聞く理由の 3 つのどれに当たるかを示し、3 つと食い違ってはならない（MUST NOT）。pr-review-gate の記録の書式（リスク宣言・動作確認の 3 点セット・切り出しの確認の 4 点）は記録の項目として残してよい（MAY）。主に出す文面は正本の型に従う（MUST）。

この要件の守備範囲は、上のファイルの文面である。上に無いファイルで見つかった自前の書き方は、見つかったときに足す。この要件の完了条件にはしない。

エピックの親の共通の書き分けは epic-loop.md の「主への報告」に一度宣言し、停止・マージ待ち・サブエージェント方式の手順はこの宣言を読むよう指示する（MUST）。各手順末に同じ宣言を複写することは要求しない。

#### Scenario: 参照先に旧い型の写しが残っていない
- **WHEN** 上のファイルを `目的 → いま取り組んでいる場所`・`決めてほしいこと・推奨・受け入れるリスク`・`「飲めるか」を 1 問だけ` で検索する
- **THEN** どれも見つからず、各ファイルに `readable.md` か `communication-style` への参照、またはその参照を持つ epic-loop.md の「主への報告」を読む指示があり、`readable.md` を指す箇所はどれも `~/.claude/output-styles/readable.md` の形である

#### Scenario: 4 分類と返信前チェックが 3 つの理由と対応する
- **WHEN** `stages/hold.md` の「主に承認を求めてよい」節と、casting の `SKILL.md` の返信前チェックを読む
- **THEN** どちらも、自分の判定が正本の主に聞く理由の 3 つのどれに当たるかを示している

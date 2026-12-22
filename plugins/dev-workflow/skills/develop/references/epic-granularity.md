# 子の粒度計算と PR の区切り（作成・再計画・途中の合流と、動いている時の PR の区切りの時だけ読む）

本体が issue の作業項目・体験・量を洗い出し、CLI が入力検査・group 作り・容量の見込みの計算を行う。会話ログや repo ファイルを CLI が読むことはない。#1799 の確定結論を使用し、再測定しない。既存の上限、モデル別しきい値、実行中の停止判定は変えない。

## 分割と合流の基準

issue・PR を作るときの分割も、途中で見つかった問題の合流（`skills/pr-review-gate/stages/triage-epic.md`）も、この表だけを使う。

<!-- unit-criteria -->
| | 基準 |
|---|---|
| 単位 | issue・PR は、単独で取り消せて残りが壊れないユーザー体験の変更 1 つ。別リポジトリ・承認待ちは別にする |
| 例外 | 小さく、単独で取り消す見込みが薄いものは、関連する変更にまとめる |
| 段 | 前の段が実機で動いて初めて次の段を試せ、段のあいだに実機の確認待ち（主の操作や在席が要る確認）がある関係は、同じファイルを触っても別の子にする。エージェントが自分で実機で確かめられる関係は当たらない |
| まとめ | 作った後、同じファイルを触る子どうしを、実装の見積もりの合計が上限以下のあいだまとめる。上限は係数の設定ファイル（`references/epic-granularity-coefficients.json` の `merge_line_limit`）。途中の合流も同じ上限を使う |
| 文脈 | 1 つの PR の中で文脈が作業の邪魔になったら実装役を交代し、PR は増やさない |
| 理由にしないもの | 作業者の文脈の量、PR トークンの上限、ファイルや受け入れ条件の数、聖域に触るかどうかは issue を分ける理由にしない。まとめの上限はまとめるのを止めるときだけ効き、分ける理由にはならない（1 つの体験だけで上限を超える子は分けない）。同じ issue の中の PR の区切りは「計画の記録と増分」に従う |

- 片方だけでは体験が成立しないもの（画面とその API など）は、大きくても 1 つの issue にする
- どちらも成立し、別々に取り消したいものは、小さくても別の issue にする。例外でまとめるのは、小さく単独で取り消す見込みが薄いものだけ
- 同じ体験の変更に聖域のファイルが含まれても分けない。PR 全体が、人のマージか親の判断の経路になる

途中の合流では、子の体験は子の本文の `体験:` の行に並べた体験すべてで、問題の体験がそのどれかと同じなら同じ体験とみなす。同じ体験で、子の `実装の見積もり:` の値と問題の実装の見積もり行数の合計が上限以下なら足し、`実装の見積もり:` の値を合計に直す。上限を超えるなら新しい子にする。`体験:` の行が無い子（この行を書く前に作った子）は今までどおり子の本文から体験を読み、`実装の見積もり:` の行が無い子は今までどおり体験だけで決める。違う体験でファイルが重なる子へは途中では足さない。問題の実装の見積もり行数は、合流を決める役（ゲート役。本体が起票するときは本体）が指摘を直す差分の追加＋削除を見積もって出し、`合流:` の行の理由に書く。

合流の固定の例（destination が `merge` なら child に受け入れ条件を足し、`new_child` なら新しい子にする。上限は 500 行）:

<!-- merge-fixtures -->
```json
[
  {"case": "same_experience_unlaunched", "problem_experience": "X", "problem_lines": 50, "child": {"experiences": ["X"], "estimated_lines": 200, "in_progress": false, "added_midway": false}, "destination": "merge"},
  {"case": "same_experience_unlaunched_added_midway", "problem_experience": "X", "problem_lines": 50, "child": {"experiences": ["X"], "estimated_lines": 200, "in_progress": false, "added_midway": true}, "destination": "merge"},
  {"case": "same_experience_in_progress", "problem_experience": "X", "problem_lines": 50, "child": {"experiences": ["X"], "estimated_lines": 200, "in_progress": true, "added_midway": false}, "destination": "new_child"},
  {"case": "different_experience", "problem_experience": "Y", "problem_lines": 50, "child": {"experiences": ["X"], "estimated_lines": 200, "in_progress": false, "added_midway": false}, "destination": "new_child"},
  {"case": "same_experience_unlaunched_over_limit", "problem_experience": "X", "problem_lines": 150, "child": {"experiences": ["X"], "estimated_lines": 400, "in_progress": false, "added_midway": false}, "destination": "new_child"},
  {"case": "merged_child_second_experience", "problem_experience": "Y", "problem_lines": 100, "child": {"experiences": ["X", "Y"], "estimated_lines": 300, "in_progress": false, "added_midway": false}, "destination": "merge"}
]
```

## 入力を作って実行する

作業を item に展開する。既存 issue 1 本を item 1 個に固定しない。すべての量と出典を埋め、入力を `$TMPDIR` 等のリポジトリ外に保存する。記録には後で再現できる JSON 全文を残す。

```json
{
  "schema_version": 2,
  "limits": {
    "context_cap": 150000,
    "context_cap_source": "subagent-context.sh: cap 解決箇所（DEV_WORKFLOW_CONTEXT_CAP 未設定）",
    "record_cap": 30000000,
    "record_cap_source": "pr-token-budget.sh: cap 解決箇所（権限・環境変数の変更なし）"
  },
  "context": {
    "startup_tokens": 40000,
    "startup_tokens_source": "今回の起動指示の見積もり",
    "reserve_tokens": 10000,
    "reserve_tokens_source": "未列挙の出力・推論・反復の政策上の余裕"
  },
  "worker_slots": {"max_parallel": 2, "occupied": 1, "source": "epic-worker-slots.md に従って集計した計画時点の snapshot"},
  "items": [{
    "id": "A", "repo": "oratta/claude-harness", "experience": "計画を作る人が固定費の差を読める",
    "capabilities": ["example"], "depends_on": [],
    "sanctuary": false, "approval_wait": false,
    "files": [{"path": "example.py", "access": "edit", "read_id": "example-excerpt", "read_scope": "fixed-rev:example.py:1-20", "tokens": 1000, "source": "fixed-rev の1-20行の予定Bash出力1538文字 × 0.65、切上げ1000 tokens"}],
    "estimated_changed_lines": 100, "context_extra_tokens": 0,
    "estimate_source": "追加＋削除100行、保持出力はreserveで計上",
    "source_issues": ["https://github.com/oratta/claude-harness/issues/1802"]
  }]
}
```

```bash
python3 plugins/dev-workflow/scripts/epic-granularity.py --input "$TMPDIR/epic-input.json"
# --config <json> で出典付き設定の差替えも可能
```

experience は、その項目が属するユーザー体験の変更の名前。同じ変更の項目には同じ文字列を書く。id や source_issues から補わない。例外でまとめる項目は、自分の experience に加えて、合流先の experience を `minor_of`、小さく単独で取り消す見込みが薄い理由を `minor_reason` に書く（両方そろえる。合流先には、同じ repo で minor_of も承認待ちも付かない項目が要る。承認待ちの項目には付けない）。小ささの閾値は無く、体験の分け方も小ささも書き手の申告で、CLI は形式と参照だけを見る。

approval_wait を true にしてよいのは、その子に着手する前に主へ聞く理由が次の 3 つのどれかに当たるときだけ。主の側にしか答えが無い（論点）、決まりで主の承認が要る（禁止事項）、主の手でしかできない操作がある（禁止事項の owner-only）。定義と判定の順の正本は casting の `~/.claude/plugins/marketplaces/oratta-claude-harness/plugins/casting/catalog/ronten.md` と同じ場所の `prohibitions.md` で、ここには書き直さない。当たらない例は false にする: 戻せる変更で主が決めることの無いもの、ほかの利用者に届くのがマージのときの変更（ほかの利用者に届くものが変わるだけでは当たらない。マージの承認は pr-review-gate と親の判断が扱う）。

段のあいだに実機の確認待ちがある項目（基準の表の「段」）は、後の段の項目に任意の欄 `device_check_after`（前の段の項目の id の配列）を書く。前の段とは別の experience にする（同じ repo で同じ実効の体験の項目は指せない）。`device_check_after` は依存の辺にも数える。無ければ空の配列と同じ。

`limits` の値は例のコピーで決めない。context_cap は `scripts/subagent-context.sh` の実効 `cap`（`--cap`、`DEV_WORKFLOW_CONTEXT_CAP`、既定値の解決箇所）、record_cap は `scripts/pr-token-budget.sh` の実効 `cap`（`--cap`、`DEV_WORKFLOW_PR_TOKEN_CAP`、既定値の順）から本体が取得する。計測できない起動前は各スクリプトの設定解決箇所と現在の環境を確認する。CLI に上限の既定値はない。

files は repo 相対の正規化済み path、read/edit、必須の read_id・read_scope、予定出力の非負整数 tokens、source を持つ。read_scope は固定 revision の行範囲、diff の revision と hunk、検索条件など出力を特定する文字列。全文を読むときだけ全文量を渡す。Read の結果なら `ceil(文字数 × 0.77)`、Bash なら `ceil(文字数 × 0.65)`。例えば Read 1,299 文字は 1,001 tokens、Bash 1,538 文字は 1,000 tokens。source に revision/URL・範囲・出力文字数・換算方法を記す。

同じ (repo, path, read_id) は一つの共有出力として子内で一度数える。入力全体で同じキーの read_scope または tokens が矛盾すれば exit 1。同じ path の別出力1,000＋2,000 tokensは F=3,000。部分的に重なる別出力も加算し、同じ出力を再取得する予定なら別 read_id を付けて計上する。範囲の意味や実物は CLI が照合しない。CLI は編集競合を判定しない。起動時の重なりは `launch` が子 issue の「触るファイル」で見る。変更行数（追加＋削除）は項目間でも加算する。追加保持量 context_extra_tokens と起動・reserve は必須。生成本文などの保持出力を F と追加保持量に二重計上しない。空の files は許すが、不明な量を 0 に置き換えない。読取量・共有は計画上の仮定で、過去の実測や #1799 と同じ検証済み予測精度とは呼ばない。

入力検査は旧形式（schema_version=1）、欠落、bool を整数として使う量、負数・非有限値、不正 repo/path、空 capability、重複 id、未知・自己・循環依存、不正な minor_of／minor_reason、不正な枠数、不正な `device_check_after`（配列でない・存在しない id・自分自身・同じ repo で同じ実効の体験の項目。同じ体験なら段ごとに experience を付け直す）、係数の設定の `merge_line_limit`（正の整数）・`merge_line_limit_source`（https の URL）・`merge_line_limit_basis`（空でない文）の欠けと不正を拒否する。source_issues は任意の GitHub issue URL 配列。出典の内容・権限と申告量の真偽は本体が確認する。形式が正しく申告 tokens が実物と違う入力は通す。列挙漏れや申告差をすべて防ぐことはこの検査の完了条件ではない。

`device_check_after` と上限の設定の検査の守備範囲: 入力の出どころは、`device_check_after` は本体が計画のときに申告する入力、上限は版管理された係数の設定ファイル（`--config` で差し替えたもの）。拾いたい誤りは、存在しない id・自分自身・同じ repo で同じ実効の体験の相手を指す `device_check_after`、配列でない `device_check_after`、上限の設定の欠け・正の整数でない値・https でない出典・空の根拠。相手が形式として正しければ、その 2 項目が実際に実機の確認待ちの関係にあるか、実際に同じファイルを触るかは確かめず申告のまま通す。段の関係を付け忘れた入力も通り、同じファイルを触ればまとまる。上限の値が実測と合っているか、出典の URL の中身が正しいかも見ない。申告の誤りをすべて塞ぐことはこの検査の完了条件ではない。

## 結果を読む

- exit 0: 計画を出せた（全項目を配置）。exit 1: 不正入力／設定、または group 間の依存の循環（stderr と JSON の診断）。循環は含まれる項目の id を示すので experience を付け直す。循環を避けるために違う体験をまとめることはしない（まとめは循環しない組に限る）。終了コードはこの 2 つで、容量は終了コードを変えない。申告量の切詰めは禁止。
- repo と実効 experience（minor_of があればその値）で group を作る。承認待ちは一項目ずつの子。次に、同じ repo で編集パスを共有し、どちらも承認待ちでなく、互いの項目のあいだに `device_check_after` の関係が無く、まとめても group 間の依存が循環せず、L の合計が上限（出力の `merge_line_limit.value`）以下の 2 つをまとめる。まとめられる組が複数あれば L の合計が最も小さい組を、同じなら 2 つの group の item id を合わせて昇順に並べた列が辞書順で先の組を選び、無くなるまで繰り返す。読むだけの共有ではまとめない。6 ファイルや多 capability、依存（段の確認待ちと、まとめると循環する組を除く）、sanctuary、W の空き枠では分けもまとめもしない。まとめた group の `merged_from` は元の体験ごとの `{experience, item_ids}`（experience の辞書順）、`shared_files` は 2 つ以上の部分が編集するパス、`experience` は先頭の項目の実効の体験。`device_check_after` は段の確認待ちの相手の group の id（`depends_on` にも入る）。3 つとも当たらない group では空の配列。`boundaries` の `device_check_wait` は段の確認待ちで分かれた境界。sanctuary は、edit するパスが対象リポの聖域定義（claude-harness では `.github/workflows/auto-merge.yml` の `SACRED`）に 1 つでも当たれば true で、group では 1 項目でも true なら true（人のマージになるかを読むため）。groups.depends_on は子間 DAG（子内辺は除去）。minor_items は例外で入った項目と理由。
- approval_wait=true の項目の子には、起票するとき（既存 issue を代表にするときは子に足すとき）に `needs-approval` を付け、親（本体）が、主の承認を受けたときに外す。途中の合流の候補から外すため。
- F は子内の (repo, path, read_id) ごとの予定読取出力 tokens の和、L は変更行数の和。T=`ceil(9,900,000+49.9F)` は本体＋Claude サブエージェントの総消費。E=`ceil(8,200,000+18,650L)` は本体を除く Claude サブエージェント＋Codex の累計、S=`ceil(1.6E)` は計画用累計。T を記録先上限と比較しない。
- C=`startup+reserve+F+追加保持量の和`。計画用上限は実効上限の `floor(0.8×cap)`、margin はそれとの差で負もありうる。超えても分けず、次の見込みとして記録する。
  - expected_handoffs（W を手渡す見込み回数）= `max(0, ceil((F＋追加保持量の和)/枠) − 1)`。枠は計画用文脈上限 −（startup＋reserve）。枠が 0 以下なら null と warnings
  - expected_cap_checks（PR トークン上限の確認が入る見込み回数）= `max(0, ceil(S/計画用累計上限) − 1)`。計画用累計上限が 0 なら null と warnings
- split_comparison は、全項目を 1 本にした場合の single_E、group ごとの E の合計 groups_E_total、差 difference。子が 1 本増えるごとの固定費を見るためのもので、分割・併合の判定に使わない。
- 係数は `references/epic-granularity-coefficients.json` の版・出典を出力する。1.6 は停止例の中央値由来、0.8 は政策値。外挿には不確かさがあり、実消費・時間・精度の保証ではない。
- worker_slots は計画時 snapshot であり起動許可ではない。空き 0 なら起動しない。実行直前に `epic-worker-slots.md` の空き枠と再開優先順を再確認する。

上の例は F=1,000、L=100、T=9,949,900、E=10,065,000、S=16,104,000、C=51,000、見込み回数はどちらも 0。出力は正規化し入力順で変わらない。係数設定の出典欠落・不正値も拒否するが、申告上限や source の権限を CLI が取得・照合することはない。見積もりを実消費と照合してすり抜けをすべて塞ぐことは見込みの完了条件ではない。

## 計画の記録と増分

CLI 実行→記録先へ入力・出力を保存→代表子の作成の順。異なる所属にするなら、入力・出力・逸脱した所属と、上の基準の言葉での理由を記録し、別リポジトリ・承認待ちの境界と DAG を再検査する。容量や個数を理由に組み方を変えない。量が分からない項目は見積もって出典に仮定と書き、分割は体験と境界だけで決める（まとめは上の「結果を読む」の上限で CLI が行う）。

実行中に作業が増えたら、別のユーザー体験（例外に当たるものを除く）・別リポジトリ・承認待ちに当たるかだけを見る。当たれば W は独断で分割せず、増えた作業・当たる条件・成果を本体へ return し、本体が上の基準で再計画する。当たらなければ同じ issue で続け、PR の区切りは本体が決める（下の「動いている時の PR の区切り」）。文脈が邪魔になったら手渡す。ファイルが 6 個、項目増加が 2 回、容量の超過、量の不明では止めない。見込みの再計算は任意。上限を上げるのは切れる区切りが無いときだけで、区切りが無いときのほかは上限を広げない。既存の実測停止判定を維持する。体験の読み違えや増分の申告漏れをすべて拾うことは停止判定の完了条件ではない。

子 issue を作るとき（既存 issue を代表にするときは足すとき）、本文に次の行を書く。

- `体験: <体験>`。まとめた子は `merged_from` の体験をすべて読点で並べる（まとめていない子は group の experience 1 つ）
- `実装の見積もり: <group の L> 行`
- group に `device_check_after` があるときだけ `実機の確認待ち: <前の段の子の URL>（<前の段で実機で確かめること>）`。前の段が複数なら読点で並べる。括弧の中は入力の項目に持たせず、子を作る本体（親）が前の段の体験から書く

### 動いている時の PR の区切り

膨らんだ作業を、同じ issue のまま終えた項目までの PR（区切りの PR）にして先に出す。区切りの PR を出すかは本体が決め、W は項目の区切りで測って返すだけ（W の手順は `roles/worker/implement.md`）。

**4 つのきっかけ**: 次のどれかに当たり、切れる区切りがあれば、終えた項目までを区切りの PR にする。

1. 待ち: W の return が `区切りのきっかけ: 待ち`（主の返事・承認・実機の確認を待って止まることになった）。主に問う前に区切りの PR を出す。`画面確認: 要る` だけでは区切らない（`区切りのきっかけ:` の行が無ければ今までどおり画面確認へ）
2. 実装の差分: `pr-split-check.sh` の `triggers` に `impl_lines` がある
3. main の変更: `triggers` に `main_touched` がある
4. PR トークン上限: `pr-token-measure.sh` が上限超（終了コード 2）を返した（上限を上げる前に見る。`references/pr-token-budget.md`）

W の return の `区切りのきっかけ:` に `段の切れ目` があれば、ほかのきっかけが無くても必ず出す。上限の数値は `plugins/dev-workflow/references/pr-split-thresholds.json` にだけ置き、ここには書かない。

**確かめ方**: W の return に `区切り:` の行があったら、本体は worktree で `bash scripts/pr-split-check.sh`（dev-workflow の scripts） を走らせ直す（終了コードは 0 = きっかけなし／2 = きっかけあり／1 = 測れない）。切れる区切りは、出力の `head_is_boundary` が true・`impl_lines` が 0 より大きい・残りの項目がある、の 3 つがそろうこと。そろわなければ区切りの PR は出さない。待ちなら今までどおり主に問う。実装の差分が上限（`impl_lines_limit`）を超えているなら W を進めず、親（エピックの外は主）の `続ける` か `範囲外として閉じる` の返事を待って止まる（`references/pr-token-budget.md`「上限超」の手順）。それ以外は W を残りの項目へ進める。

**区切らない記録先**: 軽い通し方・記録先が Draft PR のときは、段の切れ目の印や `区切りのきっかけ:` の行があっても区切らない。きっかけが `待ち` なら今までどおり主に問い、それ以外なら W を残りの項目へ進める（Draft PR の記録先には `Refs #<issue>` を書く issue が無く、同じブランチから 2 本目の PR も作れないため）。

**出し方**:

1. `段: finish` の W を、再開指示に `区切りの PR: <k> 本目` の行を書いて再開し、作業ブランチの今の HEAD から区切りの PR を作らせる（本文と仕様宣言の書き分けは `roles/worker/finish.md`）。そのあとは今までどおり G に通す
2. 記録先に 1 行目 `PR の区切り: <k> 本目` のコメントを投稿する。2 行目以降に `PR: <URL>`・`きっかけ: <待ち|実装の差分|main の変更|PR トークン上限|段の切れ目>`（複数なら読点）・`区切りの commit: <40 桁>`・`実装の差分: <行数>（上限 <値>。設定 <version>）`。最後の PR には書かない
3. PR トークン上限の基準を移す（`references/pr-token-budget.md`「区切りで基準を移す」）
4. 区切りの PR がマージされるか閉じられるまで、W を残りの項目へ再開しない。passed のあとも CI の見張り・マージ待ち・親のマージ判断の今の流れをそのまま通し、そのあいだ作業ブランチに積むのはその区切りの PR の直し（ゲートの不合格の直し・CI の見張りの直し・ゲートの取り直しのための `origin/main` のマージ）だけ。不合格ならその PR の上で直す
5. 最初の参照が `Refs` の PR のマージを見届けたら、ループを終えず `epic-dispatch.sh mark` も呼ばず、`git fetch origin` → `git merge origin/main` のあと W を `段: implement` で残りの項目へ再開する。次の PR は同じブランチから作る。rebase・reset・force-push で付け直さない。閉じられたら、残りの PR がその分を含み、記録先に経緯をコメントしてから W を残りの項目へ再開する
6. マージを待って止まるとき（ラベルで人が押すマージ・自動マージの仕組みが無い・見張りの打ち切り・エピックの子が親のマージ判断を待つとき）は、止まる前に `references/handover.md` の引き継ぎ（待ち理由 `区切りの PR のマージ`・ラベルの付け先 `なし`・「次に起こす役割」は「区切りの PR #<P> のマージ後、`git fetch origin` と `git merge origin/main` のあと W を `段: implement` で残りの項目へ進める」）を書き、主に頼む文のアクションの行に、エピックの子でないセッションは「マージしたら、このタブで『続けて』と打つ」と書く。エピックの子（`route` が `nested`）は、止まる前に `scripts/epic-dispatch.sh mark split-wait <記録先の番号> <区切りの PR の URL>` を呼び、アクションの行に「マージしたら子のタブは放っておいてよい。親がマージを見て子に続きを送る」と書く（親の `wait --watch-stopped` が `split-merged <N>` で起き、`reply --as parent` で続きを送る。`references/epic-loop.md`）。同じセッションで「続けて」と打たれたときも、handover.md の区切りの PR のマージの分岐（PR の state で分ける）を通す
7. きっかけが `待ち` なら、区切りの PR をゲートに通したあと、W の return の問いを今までどおり主に問う。引き継ぎはその問いの場面で 1 件だけ書き、区切りの PR の URL を添える。残りの項目への再開は、マージと主の答えの両方がそろってから行う

### 2 つの数字を決め直す

まとめる上限（`references/epic-granularity-coefficients.json` の `merge_line_limit`）と区切る上限（`references/pr-split-thresholds.json` の `impl_lines_limit`）は実績から決め直す仮の値で、集計は数字を自動では変えない。主か親が決め直すときは次の順に進む。

1. 集計を出す: `python3 scripts/develop-record-summary.py --repo <owner/repo> [--repo …] [--since YYYY-MM-DD] [--until YYYY-MM-DD]`（dev-workflow の scripts）。入力は記録先の `develop 実績: ` の 1 行だけで、`scripts/develop-record.py write` が最後の PR のマージのあとに書く（SKILL.md「ループの終わり」と `epic-loop.md` 手順 4）
2. 見る表: `merge_line_limit` は表 2（まとめた子の実際と見込みの差。合計の差が負ならまとめた方が安い）と表 4、`impl_lines_limit` は表 1（帯ごとの総トークン・止まっていた時間・停止の回数の中央値）と表 4。表 4 は見積もりの上限を実際の実装の行数の帯に当てはめるので、表 3 の倍率と合わせて読む。`少ない` と出た帯だけを根拠に数字を動かさない
3. 根拠を残す: 集計の出力を記録先（エピックか決め直しの issue）のコメントに貼る
4. 設定ファイルを直す: `merge_line_limit` なら `merge_line_limit_source`（3 のコメントの URL）と `merge_line_limit_basis`（どの表のどの数字で決めたか）を、`impl_lines_limit` なら `source`（3 のコメントの URL）・`basis`・`revisit`（次に見直す条件）・`version` を合わせて直し、PR にする

## 既存 issue を代表子へ集約する

1. 着手済み（W・worktree・未マージ PR・状態記録がある）issue は自動集約しない。完了を待つか、除外理由を親へ記録する。既存セッションを移し替えない。
2. `group id → item ids → 元 issue URL → 代表子` の多対多の対応表と受け入れ条件の和集合を親へ先に保存する。再利用は元 issue 1 本だけに対応し、元 issue の全項目が単一 group に収まり、他 group が参照しない場合だけ。それ以外は group ごとに代表子を新設する。元 A 1 本が二つの体験に当たる場合も C/D を別々に新設する。
3. 代表本文にも表と受け入れ条件を書く。元 issue へ代表への参照コメントを残す。元を代表の sub-issue にしない（nested にしない）。親の直接の子を代表だけへ付替える。元 issue にある未充足の外部依存を関係する全代表へ移設し、内部依存を取り除く。外部の後続から元への依存は元を閉じるまで維持する。
4. 付替え・対応表・依存移設を確認するまで起動しない。失敗時は停止して更新済み箇所と不足を親に記録。route/launch/wait/adopt に渡すのは代表だけ。既存の repo/issue 単位の状態 schema と closed/done の読み方は維持する。
5. PR の Closes は各代表だけ。マージ後、本体は元 issue の全 group が完了し全受け入れ条件の証拠が揃ったことを照合し、PR URL と条件ごとの証拠をコメントして元を completed で閉じる。not_planned の重複扱いにしない。C/D 分割なら C 完了時は A を開いたままにし、D 完了後に証拠を確認して A を閉じる。
6. 精算失敗は親の表に「未精算」として残し、再開時に idempotent に再試行する。代表ごとに closed/done を一度だけ進捗へ計上し、元の閉鎖を進捗に加算しない。未精算・未マージ PR・親の実機確認が一つでも残れば親は完了しない。

以下は手順の検証 fixture。起動・Closes・進捗の期待値であり GitHub 自動更新機能ではない。events の eligible_to_settle は全 group 完了時の精算資格を示す（実際の閉鎖には証拠確認も必要）。同じ done を再受信し、元の閉鎖を再試行しても増分は変わらない。

<!-- procedure-fixtures -->
```json
[
  {
    "mapping": {"C": ["A", "B"]}, "direct_children": ["C"], "nested_originals": [],
    "launch": ["C"], "launch_if_active": [], "launch_if_reattach_failed": [], "closes": {"C": ["C"]},
    "events": [
      {"done": ["C"], "eligible_to_settle": ["A", "B"], "progress": 1},
      {"done": ["C"], "eligible_to_settle": ["A", "B"], "progress": 1}
    ]
  },
  {
    "mapping": {"C": ["A"], "D": ["A"]}, "direct_children": ["C", "D"], "nested_originals": [],
    "launch": ["C", "D"], "launch_if_active": [], "launch_if_reattach_failed": [], "closes": {"C": ["C"], "D": ["D"]},
    "events": [
      {"done": ["C"], "eligible_to_settle": [], "progress": 1},
      {"done": ["D"], "eligible_to_settle": ["A"], "progress": 2},
      {"done": ["D"], "eligible_to_settle": ["A"], "progress": 2}
    ]
  }
]
```

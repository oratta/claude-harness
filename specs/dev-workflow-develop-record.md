# dev-workflow の実績の記録と集計

## 目的

develop で回した作業の最後の PR がマージされるたびに、その記録先に実績の 1 行を残し、溜まった行だけから 1 コマンドで集計して、子をまとめる上限（`merge_line_limit`）と途中で PR を切る上限（`impl_lines_limit`）を主か親が決め直せるようにするための決まり。

## 壊してはいけない決まり

- 記録は記録先へのコメント 1 件で、1 行目が `develop 実績: ` ＋ 1 行の JSON（改行を含まない）。鍵は `v`（今は 1）・`repo`・`record`・`epic`・`merged_at`・`prs`・`estimate_lines`・`experiences`・`impl_lines`・`total_lines`・`pr_count`・`tokens_main`・`tokens_sub`・`tokens_codex`・`active_sec`・`idle_sec`・`idle_count`・`spec_reviews`・`pr_reviews`・`splits` で固定する。テスト: plugins/dev-workflow/tests/develop-record.bats「write: posts one comment whose single line is the prefix and the JSON with the fixed keys」
- 取れなかった値は 0 にせず文字列 `"欠測"` を書く（0 は測れて 0 のときだけ）。`pr-token-measure.sh` が 1 で終わったら `tokens_sub`・`tokens_codex` を、`unresolved`・`codex_unresolved` が 1 以上ならそれぞれを欠測にする。テスト: plugins/dev-workflow/tests/develop-record.bats「write: measurement failure or unresolved parts become missing, not zero」 テスト: plugins/dev-workflow/tests/develop-record.bats「write: no matching transcript makes the main tokens and the times missing」
- 書くのは、記録先を閉じる PR（最初の参照が `Closes`・`Fixes`）のマージを見届けた本体（`mark` より前。記録先が Draft PR ならその PR の番号と URL）と、completed で閉じた子を受けた親（epic-loop.md 手順 4）と、子を閉じた PR のマージを受けたサブエージェント方式の親（epic-subagent.md）。区切りの PR（`Refs`）のマージでは書かない。失敗しても止まらない。テスト: plugins/dev-workflow/tests/develop-record.bats「procedure: the loop end calls develop-record.py write before mark and goes on when it fails」 テスト: plugins/dev-workflow/tests/develop-record.bats「procedure: the epic parent records a completed child in step 4」 テスト: plugins/dev-workflow/tests/develop-record.bats「procedure: the subagent epic parent records a merged child」 テスト: plugins/dev-workflow/tests/develop-record.bats「write: a Draft PR record writes to that PR with its own number」
- 書き直さない（既にあれば `skipped` で 0）。マージされていない PR では何も投稿せず 1。テスト: plugins/dev-workflow/tests/develop-record.bats「write: an existing record line prints skipped, exits 0 and posts nothing」 テスト: plugins/dev-workflow/tests/develop-record.bats「write: an unmerged last PR exits 1 with the reason and posts nothing」
- `prs` はマージ済みの区切りの PR と最後の PR だけ。行数は `prs` の和で、`impl_lines` は `pr-split-thresholds.json` の `exclude` に当たるファイルを除く。`splits` は閉じた区切りの PR の分も含めたきっかけの語の回数。テスト: plugins/dev-workflow/tests/develop-record.bats「write: prs are the merged split PRs and the last PR, and lines skip the excluded paths」 テスト: plugins/dev-workflow/tests/develop-record.bats「write: splits count every trigger word including the closed split PR」
- `estimate_lines`・`experiences` は記録先の本文の `実装の見積もり:`・`体験:` の行から読む。行が無ければ、親のある記録先は欠測、親の無い記録先は体験 1。周回数は `仕様レビュー:` と `レビュー重量:` のコメントの数。テスト: plugins/dev-workflow/tests/develop-record.bats「write: estimate, experiences and review counts come from the record and the PRs」 テスト: plugins/dev-workflow/tests/develop-record.bats「write: without the experience line a child of an epic gets missing and a lone record gets one」
- `tokens_main` はサイドチェーンでない応答、時間はサイドチェーンも含めた応答で、どちらも `prs` のヘッドブランチと作業ディレクトリの git common dir が合うもの。間隔 600 秒以下が動いていた時間、超えたら止まっていた時間と回数。テスト: plugins/dev-workflow/tests/develop-record.bats「write: tokens come from pr-token-measure and the main transcript, time from all matching responses」
- 作業ディレクトリの origin が `--repo` と違えば、会話ログと `pr-token-measure.sh` 由来の 6 つを欠測にし、GitHub の値は書く。テスト: plugins/dev-workflow/tests/develop-record.bats「write: run outside a clone of the repo marks the log-based values missing and keeps the GitHub ones」
- write の守備範囲: 記録先のコメント（`PR の区切り:`・`仕様レビュー:`・既存の `develop 実績:`）は書き手が OWNER・MEMBER・COLLABORATOR のものだけを読み、区切りの PR は `--repo` と同じリポジトリのものだけを受け（違えば捨てて stderr に 1 行）、PR の URL と `--repo` の owner/repo は `[A-Za-z0-9_.-]+` で `.`・`..` を拒む。テスト: plugins/dev-workflow/tests/develop-record.bats「write: comments by others than owner, member or collaborator are not read」 テスト: plugins/dev-workflow/tests/develop-record.bats「write: a split PR in another repository is dropped with a line on stderr」 テスト: plugins/dev-workflow/tests/develop-record.bats「write: PR URLs and repo names outside the GitHub name characters or with dot segments are rejected」
- 集計は記録の 1 行だけを読み、4 表（帯ごと・まとめた子の見込みとの差・倍率・今の 2 つの数字の近くの帯）をこの順に出す。中央値などは位置 `floor(件数 × p)`。固定の 3 件で期待値が一致する。テスト: plugins/dev-workflow/tests/develop-record-summary.bats「summary: the fixed three records give the expected four tables」 テスト: plugins/dev-workflow/tests/develop-record-summary.bats「summary: reads the record lines from repository comments through gh and never writes」
- 見込みはその帯に体験 1 つで総トークンのある記録が無いか、子の総トークンが欠測なら欠測にし、合計から外す。テスト: plugins/dev-workflow/tests/develop-record-summary.bats「summary: a merged child whose total is missing gets no estimate in the sum」 テスト: plugins/dev-workflow/tests/develop-record-summary.bats「summary: no single-experience baseline in the band leaves the estimate missing」
- 期間は `merged_at` の UTC の日付（時差の付いた時刻は UTC に直し、時差の無い時刻は UTC とみなす）で `--since`・`--until` の両端を含む。同じ (repo, record) は早い 1 件だけ。`--repo` を 2 つ以上渡すとリポジトリごとと全部の表を出す。テスト: plugins/dev-workflow/tests/develop-record-summary.bats「summary: since and until filter by the UTC date of merged_at, both ends included」 テスト: plugins/dev-workflow/tests/develop-record-summary.bats「summary: merged_at with a time zone offset is compared by its UTC date」 テスト: plugins/dev-workflow/tests/develop-record-summary.bats「summary: the same repo and record twice keeps only the first line」 テスト: plugins/dev-workflow/tests/develop-record-summary.bats「summary: several repos print per-repo tables and a combined set」
- 集計は JSON として読めない・`v` が 1 でない・鍵が欠けた・数でも欠測でもない値の行を読み飛ばして理由ごとの件数を stderr に出し、知らない鍵は読み飛ばす。設定ファイルは書き換えない。テスト: plugins/dev-workflow/tests/develop-record-summary.bats「summary: bad lines are skipped and counted by reason on stderr」 テスト: plugins/dev-workflow/tests/develop-record-summary.bats「summary: unknown keys are ignored」 テスト: plugins/dev-workflow/tests/develop-record-summary.bats「summary: the config files are left unchanged」
- 2 つの数字を決め直す手順（見る表・直す鍵・根拠を書く場所）が epic-granularity.md から辿れる。テスト: plugins/dev-workflow/tests/develop-record.bats「procedure: epic-granularity.md says how to revisit the two numbers」

## 守らないもの

- 体験の文に読点が含まれると、体験の数を多く数える
- Codex 本体で回した develop は `tokens_main` が欠測になる
- 人の手でマージし主がタブに戻らなかった単発の develop は記録が残らず（`develop-record.py write` を手で打てば残る）、集計に偏りが出る
- `pr_reviews` は周回数と 1 対 1 ではない（`レビュー重量:` のコメントの数）
- 表 4 は見積もりの上限を実際の行数の帯に当てはめるので、表 3 の倍率と合わせて読む
- 集計は行の書き手と値の真偽を確かめない（手書きの行も形が正しければ数える）
- 親と子がほぼ同時に書いたときの 2 件目（集計が早い 1 件だけを使う）

## 入口

- plugins/dev-workflow/scripts/develop-record.py
- plugins/dev-workflow/scripts/develop-record-summary.py
- plugins/dev-workflow/skills/develop/SKILL.md
- plugins/dev-workflow/skills/develop/references/epic-loop.md
- plugins/dev-workflow/skills/develop/references/epic-subagent.md
- plugins/dev-workflow/skills/develop/references/epic-granularity.md

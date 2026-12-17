## ADDED Requirements

### Requirement: Codex 本体は CI の見張りの wait を同じターンで回収する
`references/develop-providers/codex.md` は、Codex 本体が `references/ci-watch.md` の見張りで `ci-watch.sh wait`（`--until-merged` を含む）を起動するときの待ち方を、`op:epic-watch` にそろえて書かなければならない（MUST）。シェル実行が継続を返したら実行 handle を保存し、同じターンのうちに同じ handle で stdout の決着の 1 行・stderr・終了コードまで回収してから ci-watch.md の 4 の判定に進む（MUST）。回収の途中経過を会話に出さず、同じ PR に 2 つ目の `wait` を起動しない（MUST NOT）。

#### Scenario: codex.md が CI の見張りの待ち方を持つ
- **WHEN** `references/develop-providers/codex.md` を読む
- **THEN** `ci-watch.sh wait` を実行 handle で同じターンに終端まで回収する書き方と、`ci-watch.md` へのリンクが書かれている

#### Scenario: 前景の wait が決着を返す
- **WHEN** Codex 本体が起動した `ci-watch.sh wait` の実行 handle から決着の 1 行と終了コードを回収する
- **THEN** その 1 行を ci-watch.md の 4 の判定に渡し、`settled` なら `next` に進み、`ready` を受けてからマージ待ちに進む

### Requirement: Codex 本体は回収できない CI の見張りを工程中断にする
Codex 本体が CI の見張りの `wait` を同じターンで回収できないときは、PR の URL・未回収の handle・回収できない理由を記録先に残し、`CI 見張り終了:` を投稿せずに工程中断としなければならない（MUST）。見張り中の記録を残し、再開で ci-watch.md の切れた見張りの再開の節に入れるため。守備範囲は、背景待ちの手段が無いことを理由に見張りを飛ばさないことで、ホストの将来の通知の形式や、回収できなかった `wait` のプロセスを自動で止めることは含めない。

#### Scenario: ターンの中で回収できない
- **WHEN** Codex 本体が `ci-watch.sh wait` の終端を同じターンで回収できない
- **THEN** 記録先に PR の URL・未回収の handle・理由を残し、`CI 見張り終了:` を投稿せず、工程中断を明示する。マージ待ちには進まない

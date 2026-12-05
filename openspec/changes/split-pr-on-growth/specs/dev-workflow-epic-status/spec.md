## MODIFIED Requirements

### Requirement: 待っている相手は決まった順で最初に当たったものにする

待っている相手は上から最初に当たったものとする（MUST）。まず次の 5 つ。1 子の issue が閉じている、または選んだ PR がマージ済みで本文で最初に現れる issue 参照が `Closes` か `Fixes` なら「なし（完了）」。選んだ PR がマージ済みで最初の参照が `Refs`（区切りの PR）なら完了とせず、子の issue が open である限り下の条件へ進む（MUST NOT 完了にする）。2 `needs-approval` が PR か issue にあれば「主」。3 記録の stop が `stopped-seen` で `told_uuid` が空でなく `stop_uuid` と同じなら「主」。4 記録の stop が `stopped` か `stopped-seen`（伝え済みでない）で `blocked_by` に open の issue があれば「子」（依存先の番号を理由に書く）。5 記録の stop が `stopped` か `stopped-seen`（それ以外）なら「親」。

#### Scenario: 先に当たった条件が勝つ
- **WHEN** 子の PR がマージ済みで、記録の stop が `stopped` のままである
- **THEN** 待ちは「なし（完了）」である

#### Scenario: 区切りの PR だけがマージ済みの子は完了にしない
- **WHEN** 子 #7 の issue が open で、本文が `Refs #7` のマージ済みの PR だけがあり、open の PR も記録の止まりも依存も無い
- **THEN** 待ちは「子」で理由は「作業中」であり、「なし（完了）」ではない

#### Scenario: 最後の PR がマージされたら完了
- **WHEN** 子 #7 に本文が `Refs #7` のマージ済みの PR と、本文が `Closes #7` のより新しいマージ済みの PR がある
- **THEN** 待ちは「なし（完了）」である

## ADDED Requirements

### Requirement: 本体は着手前に読む量を 4 つの規則で絞る

`plugins/dev-workflow/skills/develop/SKILL.md` は、`<!-- startup-core-end -->` より前に次の 4 つの規則を持たなければならない（MUST）。(1) 起動時に必ず読むのは `tests/develop-startup-budget.txt` に挙がる 3 ファイル（`skills/develop/SKILL.md`・`commands/develop.md`・`references/codex-develop.md`）だけとし、ほかの参照文書は、それを読むと定めた節の条件が成立した時点で必要な節だけを読む。条件が成立する前にまとめて読まない（MUST NOT）。(2) 本体は W を起こす前に対象リポジトリのコード・差分を読まず、要る調査は W かサブエージェントに任せる。軽い通し方（`references/light-path.md`）は除く。(3) issue・PR は必要な項目だけを取り、コメントは 1 行目の一覧から必要なものだけを選んで読む。(4) 大きくて保存ファイルに回った出力は、必要な行だけを読み、全部を読み直さない。

これらの規則は、各節が定める読み直し（工程ごとの直前の Read、コンパクト後の読み直し、`親エピックからの注意書き:` の投稿者の確認、主の返事の引き継ぎの確認）を弱めない（MUST NOT）。規則が読むと定めたコメントは、一覧から選んで従来どおり読む（MUST）。`plugins/dev-workflow/skills/develop/references/epic-loop.md` は、親エピックの本体にも同じ 4 つの規則を当てると書かなければならない（MUST）。

#### Scenario: 骨格に 4 つの規則がある

- **WHEN** SKILL.md の `<!-- startup-core-end -->` までを読む
- **THEN** 起動時に読む 3 ファイルの限定、W を起こす前のコード・差分の読み禁止（軽い通し方の除外つき）、issue・PR の項目とコメント一覧の取り方、保存ファイルに回った出力の読み方の 4 つが書かれており、その範囲は 5000 バイト以内に収まる

#### Scenario: 既存の必ず Read を弱めない

- **WHEN** 工程の直前、コンパクト後、注意書きコメントの投稿者確認、主の返事の引き継ぎ確認の場面に当たる
- **THEN** 規則 1〜4 を理由にそれらの Read・確認を省かず、その場面の条件が成立した時点で従来どおり読む

#### Scenario: 親エピックにも当たる

- **WHEN** `references/epic-loop.md` を読む
- **THEN** 親エピックの本体にも同じ 4 つの規則を当てることが冒頭に書かれている

#### Scenario: 起動時に読む 3 ファイルが予算ファイルと一致する

- **WHEN** `tests/develop-startup-budget.txt` の行と SKILL.md の規則 1 が挙げるファイルを比べる
- **THEN** 3 ファイルが一致する

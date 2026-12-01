## ADDED Requirements

### Requirement: 起動時に必ず読むのは 3 ファイルだけ

SKILL.md の `<!-- startup-core-end -->` より前に、起動時に必ず読むのは `skills/develop/SKILL.md`・`commands/develop.md`・`references/codex-develop.md` の 3 ファイルだけと書かなければならない（MUST。plugin ルートからのパスで書き、予算ファイルは指さない）。ほかは条件が成立した時点で必要な節だけ読む（節が範囲を定めていればそれに従い、ファイル全体と定めていれば全体を読む）。

#### Scenario: 3 つのパスが予算ファイルと一致する

- **WHEN** SKILL.md の規則のパスと `tests/develop-startup-budget.txt` の 3 行を比べる
- **THEN** 3 つが一致し、SKILL.md は予算ファイルのパスを書かない

#### Scenario: 骨格が上限に収まる

- **WHEN** SKILL.md の先頭から `<!-- startup-core-end -->` までを測る
- **THEN** 4 つの規則がすべて入り、5000 バイト以内である

### Requirement: 本体は W を起こす前にソース・テスト・差分の中身を読んで調べない

SKILL.md の `<!-- startup-core-end -->` より前に、本体は、親エピックの本体も含め、W を起こす前に対象リポジトリのソース・テスト・差分の中身を読んで調べず、要る調査は W かサブエージェントに任せると書かなければならない（MUST）。軽い通し方と、既存の節が定める作業ツリー・HEAD の状態の確認（有無と一致の確かめ）は除く。

#### Scenario: 作業ツリー・HEAD の状態確認は規則の外

- **WHEN** CI fix の引き継ぎの照合で、新しい W を起こす前に本体が `git status` / `git diff` で有無と一致を確かめる
- **THEN** この規則に反しない

### Requirement: issue・PR は必要な項目だけ取りコメントは一覧から選んで読む

SKILL.md の `<!-- startup-core-end -->` より前に、issue・PR は必要な項目だけ取り、コメントは 1 行目と投稿者の `author_association` の一覧から選んで読むと書かなければならない（MUST）。1 行目が決まった書式でない人間のコメントも、一覧で中身が分からなければ読む。

#### Scenario: 一覧に投稿者の種別がある

- **WHEN** SKILL.md の規則を読む
- **THEN** 一覧に `author_association` を含める旨がある

### Requirement: 保存ファイルに回った大きな出力は全部読み直さない

SKILL.md の `<!-- startup-core-end -->` より前に、大きくて保存ファイルに回った出力は、必要な行だけ読み、全部を読み直さないと書かなければならない（MUST）。

#### Scenario: 規則がある

- **WHEN** SKILL.md の規則を読む
- **THEN** 保存ファイルに回った出力を全部読み直さない旨がある

### Requirement: 4 つの規則は各節の Read・確認を省く理由にならない

SKILL.md の `<!-- startup-core-end -->` より前に、各節が定める Read・確認（工程直前の読み直し、コンパクト後の読み直し、`親エピックからの注意書き:` の投稿者の確認、主の返事の引き継ぎの確認）は条件が成立した時点で従来どおり行い、4 つの規則はそれらを省く理由にならない旨の文を書かなければならない（MUST）。

#### Scenario: 省かない旨の文がある

- **WHEN** SKILL.md の `<!-- startup-core-end -->` までを読む
- **THEN** 各節の Read・確認を条件が成立した時点で従来どおり行う旨の文がある

### Requirement: 親エピックの本体は子の差分を自分で読んで調べない

`references/epic-loop.md` は冒頭に、親エピックの本体にも 4 つの規則を当て、別セッション方式の親は W を起こさないので、子の PR の差分・コードを自分で読んで調べず、要る調査は子の W かサブエージェントに任せると書かなければならない（MUST）。マージ判断の入力を `parent-merge-inputs.sh` の出力で決める役に貼る既存の手順は、読んで調べることに入らない旨も添える（MUST）。この文を足した分は、同じファイルの既存文を意味を変えずに削って差し引き 0 バイト以下にし、`tests/develop-epic-scene-budget.txt` の予算は上げない（MUST）。

#### Scenario: 親の規則と予算

- **WHEN** `references/epic-loop.md` を読み、`bats tests/develop-epic-scene-budget.bats` を走らせる
- **THEN** 冒頭に親エピックへの適用（子の差分を自分で読んで調べない・調査の任せ先・`parent-merge-inputs.sh` の手順の除外）があり、テストが exit 0 になる

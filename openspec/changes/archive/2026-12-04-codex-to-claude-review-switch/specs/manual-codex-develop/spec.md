## ADDED Requirements

### Requirement: Codex から Claude のレビュー役への切り替えの条件を表で書く
`references/review-switch-claude.md` は、Codex のレビュー役から Claude のレビュー役へ切り替える条件の表を持ち、`skills/pr-review-gate/stages/review-run.md` はそのファイルへの 1 行の案内を持たなければならない（MUST）。表は、(a) 関連テストが Codex のレビュー役で自己再実行できず理由つきの未完了で返り、主が切り替えを承認した場合は切り替える、(b) 一時パスが長いだけで落ちた場合は切り替えず短い一時パスで同じ Codex に再実行させる、(c) Codex が使えない場合と Codex オフの場合はこの手順でなく既存の `needs-reviewer` と `claude-default` に従う、を区別する。(a) は主の承認による `profile 変更:` であり、`request` による Claude への強制切替（要件「一時書き込みレビューと例外 3 種も共通 resolver を通す」の MUST NOT）とは別で、`codex-develop-exceptions.md` の未完了の返却のあとに限る（MUST）。

#### Scenario: 条件表が文書にある
- **WHEN** `skills/pr-review-gate/stages/review-run.md` の案内から `references/review-switch-claude.md` を読む
- **THEN** (a) (b) (c) を区別した表、(a) と `codex-develop-exceptions.md` の関係の 1 文、変更後の指定の作り方、スクリプトの呼び方が書かれている

### Requirement: 切り替え後の指定は review と impl-review だけを Claude にした profile-file にする
(a) の変更後の指定は、変更前の構成のうち `review` と `impl-review` の entry だけを `executor: claude`（account=current。effort と `tier_cap` は変更前のまま）にした形式版 2 の profile 1 つを含む `--profile-file` と、その名前 `<変更前の名前>-claude-review` でなければならない（MUST）。他の role は変えてはならず（MUST NOT）、以後の `request` にはこの `--profile` と `--profile-file` を渡す。profile-file を作るのはスクリプトで、本体は作らない。

#### Scenario: 他の role を変えない
- **WHEN** 変更前が `codex-standard` で切り替える
- **THEN** 作る profile `codex-standard-claude-review` は `review` と `impl-review` だけが `executor: claude` で、実装役など他の role は変更前と同じである

### Requirement: 無指定で始めた develop も切り替えの対象にする
develop を profile 無指定（自動選択）で始めた場合も、(a) の切り替えの対象にしなければならない（MUST）。変更前の名前は、未完了を返した Codex レビューの `request` 結果の `execution_config.profile` とし、`--auto` を付けて記録の変更前を `無指定（直前の構成 <名前>）` と書く。Codex の役の account は `--codex-account`（既定 `current`）の値にした profile を作る。以後の `request` には `--profile` と `--profile-file` に加え、`--account-home <account>=<その request 結果の codex_home>` を渡す（開始時に対応表を明示していたときはその表を渡し続ける）。表と主への承認依頼に「以後は明示指定になり、phase ごとの構成の選び直しが止まる」と書く（MUST）。

#### Scenario: 無指定で始めて切り替える
- **WHEN** 無指定で始め、直前の Codex レビューが未完了を返し、主が承認する
- **THEN** `--auto --from <execution_config.profile>` で呼び、記録の変更前は `無指定（直前の構成 <名前>）` になる。`--codex-account` の値が Codex の役の account になり、以後の `request` に `--account-home` の対応も渡す

### Requirement: 旧形式で始めた develop はスクリプトの対象にしない
旧形式（`--account` / `--model`）で始めた場合は `execution_config` が無いので、スクリプトを呼ばず、表の「主に聞く」行に従わなければならない（MUST）。

#### Scenario: 旧形式で始めた
- **WHEN** 旧形式で始め、(a) に当たる
- **THEN** スクリプトを呼ばず、主に聞く

### Requirement: 切り替えの記録と準備は 1 コマンドで行う
`scripts/review-switch-claude.sh` は、一時ディレクトリの作成、その中への profile-file の作成、記録先への `profile 変更: <変更前の指定> → <変更後の指定>` と主の承認の引用を持つコメントの投稿を、この順に 1 回の呼び出しで行わなければならない（MUST）。投稿が失敗したら一時ディレクトリを消し、標準出力に何も返さず非ゼロで終了する（MUST）。承認の引用が空の切り替えは何も作らず投稿せず非ゼロで終了する（MUST）。`--prepare-only` は一時ディレクトリだけを作り、投稿も profile-file の作成もしない（MUST）。`--kind issue|pr` で `gh issue comment` と `gh pr comment` を呼び分ける。前提は `gh`（記録先へのコメント権限）・`mktemp`・`jq`。

**守備範囲**: ①入力元は、記録先・変更前の指定（組み込み名、または `--base-file` と名前）・主の承認の引用・一時ディレクトリの置き場。②拾う誤りは、承認の引用が空の切り替え、投稿されないまま残る profile-file。③通してしまう入力の例: 空でない任意の文字列の承認の引用は主の発言でなくても通る。表の条件（自己再実行不能の実測があったか）は検査せず申告を信じる。④承認の真偽・条件の実測の検証と、`request` による機械的な拒否（#615 の範囲）は完了条件にしない。

#### Scenario: 承認つきで切り替える
- **WHEN** 変更前の指定と主の承認の引用を付けて呼ぶ
- **THEN** 記録先に `profile 変更:` の行と承認の引用を持つコメントが 1 件投稿され、標準出力に `TMPDIR=` `PROFILE=` `PROFILE_FILE=` が出る。本体は以後の `request` にこの指定を渡す

#### Scenario: 承認が無い
- **WHEN** 承認の引用を付けずに切り替えを指定する
- **THEN** コメントを投稿せず、一時ディレクトリも profile-file も作らず、非ゼロで終了する

#### Scenario: 投稿に失敗する
- **WHEN** 承認つきで呼んだが記録先への投稿が失敗する
- **THEN** 作った一時ディレクトリを消し、標準出力に何も返さず、非ゼロで終了する

#### Scenario: 記録先が PR
- **WHEN** `--kind pr` で呼ぶ
- **THEN** `gh pr comment` で投稿する。`--kind issue` では `gh issue comment` で投稿する

#### Scenario: 一時パスが長いだけで落ちた
- **WHEN** `--prepare-only` で呼ぶ
- **THEN** コメントを投稿せず、短い一時ディレクトリの絶対パスだけを返す。条件表はこの場合に切り替えないと書いている

### Requirement: 一時ディレクトリは解決後の短い絶対パスを展開済みで返す
スクリプトは、symlink を解決したあとの絶対パス（macOS では `/private/tmp/rv-XXXXXX`）を展開済みの文字列で `TMPDIR=<パス>` として標準出力に返さなければならない（MUST）。呼び出し側は起動文に `$VAR` の形でなくこの値を埋める（MUST）。置き場の既定は `/tmp` で `--tmp-base` と `REVIEW_SWITCH_TMP_BASE` で変えられる。40 文字の判定は解決後のパスで行い、超える場合は何も作らず非ゼロで終了する（MUST）。

#### Scenario: 長いパスを拒否する
- **WHEN** `--tmp-base` を解決した後のディレクトリ名を含むパスが 40 文字を超える
- **THEN** 何も作らず非ゼロで終了する

#### Scenario: 解決後のパスを返す
- **WHEN** `--tmp-base` が symlink である
- **THEN** 返す `TMPDIR=` の値は symlink 解決後の絶対パスである

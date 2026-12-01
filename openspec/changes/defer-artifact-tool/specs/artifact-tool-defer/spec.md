# Spec Delta

## Purpose

`Artifact` ツールの説明文を使うときだけ読み込ませて起動直後の文脈を空け、そのための mod の登録が Codex で他の hook を失わせないようにする。

## ADDED Requirements

### Requirement: tool-defer プラグインは Artifact の説明文だけを遅延読み込みにする
`plugins/tool-defer/hooks/hooks.json` は `modules` で `./register.ts` だけを登録しなければならない（MUST）。`register.ts` は `tool.describe` イベントで `Artifact` だけを対象にし、`next()` が返した値に `isDeferred: true` を上書きして返さなければならない（MUST）。`next()` が返した他の値を変えてはならず（MUST NOT）、他のツールを対象にしてはならない（MUST NOT）。

#### Scenario: 登録される mod は 1 つだけ
- **WHEN** `plugins/tool-defer/hooks/hooks.json` を読む
- **THEN** 中身は `modules` が `["./register.ts"]` であることだけで、command hook の登録は無い

#### Scenario: Artifact の説明に遅延の印が付き、他の値は残る
- **WHEN** `register` が登録した hook を、`next()` が `{ description: 'd', isDeferred: false, extra: 1 }` を返す形で呼ぶ
- **THEN** 戻り値は `{ description: 'd', isDeferred: true, extra: 1 }` になる

#### Scenario: 対象は Artifact だけ
- **WHEN** `register` が行う登録を列挙する
- **THEN** `tool.describe` と `{ tool: 'Artifact' }` の組が 1 件だけある

#### Scenario: 使うときは今までどおり呼べる
- **WHEN** `tool-defer` を有効にした対話セッションで `ToolSearch` により `Artifact` を読み込み、`action=list` を呼ぶ
- **THEN** 呼び出しは成功する

### Requirement: hooks.json は mod と command hook を同居させない
git 管理下の `plugins/*/hooks/hooks.json` は `modules` と `hooks` を同時に持ってはならない（MUST NOT）。最上位キーは、`modules` が無いファイルでは `description`・`hooks` だけ、`modules` があるファイルでは `description`・`modules` だけでなければならない（MUST）。リポジトリ直下の bats がこれを検査しなければならない（MUST）。

守備範囲: 入力は git 管理下の `plugins/*/hooks/hooks.json`。拾うのは最上位キーの違反だけで、`.hooks` の内側と `hooks/codex/hooks.json` は見ない。

#### Scenario: 現状のファイルが通る
- **WHEN** 検査が git 管理下の `plugins/*/hooks/hooks.json` を列挙する
- **THEN** 6 件以上が見つかり、すべてが規則を満たす

#### Scenario: 同居したファイルが落ちる
- **WHEN** `modules` と `hooks` の両方を最上位に持つファイルを検査する
- **THEN** 検査は失敗する

#### Scenario: command hook を持つプラグインが Codex で読まれ続ける
- **WHEN** dev-workflow を Codex のプラグインとして有効にし、`hooks/list` を取る
- **THEN** 登録は `modules` を足す前と同じ件数で、hooks.json の解析の警告は出ない

#### Scenario: 内側の形は検査しない
- **WHEN** 最上位キーは規則どおりで、`.hooks` の内側に誤りがあるファイルを検査する
- **THEN** この検査は通り、内側の誤りは他の検査とレビューに任される

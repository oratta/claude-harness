# artifact-tool-defer Specification

## Purpose
`Artifact` ツールの説明文を使うときだけ読み込ませて起動直後の文脈を空け、そのための mod の登録が Codex で他の hook を失わせないようにする。

## Requirements

### Requirement: tool-defer プラグインは Artifact の説明文だけを遅延読み込みにする
`plugins/tool-defer/hooks/hooks.json` は `modules` で `./register.ts` だけを登録しなければならない（MUST）。`register.ts` は `tool.describe` イベントで `Artifact` だけを対象にし、`next()` が返した値に `isDeferred: true` を上書きして返さなければならない（MUST）。`next()` が返した他の値を変えてはならず（MUST NOT）、他のツールを対象にしてはならない（MUST NOT）。

Claude Code 専用で、確かめた版は 2.1.333。mod を読み込まない環境（Codex・`--bare`・mod に対応しない版）では、説明文が従来どおり起動時に入る。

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
git 管理下の `plugins/*/hooks/hooks.json` は `modules` と `hooks` を同時に持ってはならない（MUST NOT）。最上位キーは、`modules` が無いファイルでは `description`・`hooks` だけ、`modules` があるファイルでは `description`・`modules` だけでなければならない（MUST）。リポジトリ直下の bats がこれを検査しなければならない（MUST）。codex-cli 0.163.0 は hooks.json の最上位の未知キーを拒否してファイル全体を捨てるため。

守備範囲: 入力は、このリポジトリの開発者（人とエージェント）が書く git 管理下の `plugins/*/hooks/hooks.json`。拾いたい誤りは、`modules` と `hooks` の同居と、許可した以外の最上位キーの追加の 2 つ。通すものは Scenario「守備範囲の外は検査しない」に置く。穴が見つかるたびに塞ぎ切ることを完了条件にしない。

#### Scenario: 現状のファイルが通る
- **WHEN** 検査が git 管理下の `plugins/*/hooks/hooks.json` を列挙する
- **THEN** 6 件以上が見つかり、すべてが規則を満たす

#### Scenario: 同居したファイルが落ちる
- **WHEN** `modules` と `hooks` の両方を最上位に持つファイルを検査する
- **THEN** 検査は失敗する

#### Scenario: 許可していない最上位キーが落ちる
- **WHEN** `modules` が無く、`hooks` と `x` を最上位に持つファイルを検査する
- **THEN** 検査は失敗する

#### Scenario: command hook を持つプラグインが Codex で読まれ続ける
- **WHEN** dev-workflow を Codex のプラグインとして有効にし、`hooks/list` を取る
- **THEN** `hooks/list` の件数は `plugins/dev-workflow/hooks/hooks.json` の `.hooks` に登録した command のうち Codex が対応するイベントのもの（codex-cli 0.163.0 では `PreModelSwitch` を除く全部）の件数と一致し、解析の警告は出ない

#### Scenario: 守備範囲の外は検査しない
- **WHEN** 最上位キーは規則どおりで `.hooks` の内側に誤りがあるファイル、`plugins/dev-workflow/hooks/codex/hooks.json`、plugin.json の `hooks` が指す別のファイル、git 管理外のファイルのどれかに誤りがある
- **THEN** この検査は通り、その誤りは他の検査とレビューに任される

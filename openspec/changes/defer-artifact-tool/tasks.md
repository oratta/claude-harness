# Tasks

`git checkout -- <path>` と `git restore` は使わない。先に `origin/main` を fetch し、進んで競合したら止めて本体に返す。

## 1. 検査と配置

- [x] 1.1 `tests/hooks-json-top-level-keys.bats` を先に書く。`git ls-files -- 'plugins/*/hooks/hooks.json'` を列挙し（`plugins/dev-workflow/hooks/codex/hooks.json` は明示的に除く）、6 件以上あることを確かめ、`jq -e 'if has("modules") then (keys - ["description","modules"]) == [] else (keys - ["description","hooks"]) == [] end'` で判定する。`modules` と `hooks` が同居した fixture が落ちること、`{"hooks":{},"x":1}` が落ちること、最上位キーは規則どおりで `.hooks` の内側が誤った fixture が通ることも 1 件ずつで確かめる。テスト名は ASCII、`[[ ]]` には `|| return 1` を付ける。確認: dev-workflow の違反で落ちる（Red）。 触る範囲: tests/hooks-json-top-level-keys.bats（新規）
- [x] 1.2 dev-workflow の hooks.json から `"modules": ["./register.ts"],` の行だけを Edit で消す。確認: `git diff --exit-code origin/main -- plugins/dev-workflow/hooks/hooks.json` が exit 0。 触る範囲: plugins/dev-workflow/hooks/hooks.json:2-2
- [x] 1.3 `register.ts`・`artifact-defer.bats`・`changes/1903.md` を `git mv` で `plugins/tool-defer/` の `hooks/`・`tests/`・`changes/` へ移す。`register.ts` の中身は変えない。確認: `git diff --exit-code origin/main -- plugins/dev-workflow` が exit 0。 触る範囲: plugins/dev-workflow/hooks/register.ts:1-9、plugins/dev-workflow/tests/artifact-defer.bats:1-54、plugins/dev-workflow/changes/1903.md:1-10
- [x] 1.4 `plugins/tool-defer/tests/artifact-defer.bats` の 2 本目（`the command hooks remain next to modules`）を `jq -e '. == {"modules": ["./register.ts"]}'` の検査に置き換える。残り 3 本は変えない。確認: hooks.json が無い間は落ちる（Red）。 触る範囲: plugins/dev-workflow/tests/artifact-defer.bats:18-22（移動後は plugins/tool-defer/tests/artifact-defer.bats:18-22）
- [x] 1.5 `plugins/tool-defer/hooks/hooks.json`（`{ "modules": ["./register.ts"] }`）と `plugins/tool-defer/.claude-plugin/plugin.json`（`name`・`description`・`author.name` だけ。description は「Artifact ツールの説明文を起動時に読み込まず、使うときだけ読み込む Claude Code の mod。」）を作る。確認: 1.1 と 1.4 のテストが通り（1.1 の 6 件以上は `git add` のあとに満たす）、`claude plugin validate plugins/tool-defer` が exit 0（落ちたら名前を変えず本体に返す）。 触る範囲: plugins/tool-defer/hooks/hooks.json（新規）、plugins/tool-defer/.claude-plugin/plugin.json（新規）

## 2. 登録と文書

- [x] 2.1 `marketplace.json` の `plugins[]` の末尾に `tool-defer`（description は plugin.json と完全一致、`source` は `./plugins/tool-defer`、`category` は `productivity`）、`bundles` の `all` の末尾に `"tool-defer"` を足す。確認: `./scripts/test.sh marketplace-sync` が exit 0。 触る範囲: .claude-plugin/marketplace.json:132-164
- [x] 2.2 仕分けの表の `product-handover` の行の後に「| `tool-defer` | 公開版 | 起動時に読み込むツールの説明文を減らす mod で、誰の環境でも意味がある |」を足す。確認: `./scripts/test.sh public-private-split` が exit 0。 触る範囲: docs/public-private-split.md:98-98
- [x] 2.3 README の「その他のプラグイン」の表に `tool-defer` の行を足す（Claude Code 専用・dev-workflow とは別に導入が要る）。確認: 表に 1 行ある。 触る範囲: README.md:97-106
- [x] 2.4 `plugins/tool-defer/README.md` を書く（何をするか／導入コマンド `/plugin install tool-defer@oratta-claude-harness`／Claude Code 専用で、Codex で有効にすると起動ごとに警告が出るだけで効果が無い／使うときは ToolSearch のあと呼ぶ／mod が読み込まれないときは従来どおり）。`CHANGELOG.md` は作らない。確認: 5 項目がある。 触る範囲: plugins/tool-defer/README.md（新規）

## 3. 計測と実機の確認

- [x] 3.1 scratchpad の空ディレクトリに `git archive HEAD plugins/tool-defer` を展開し、`--plugin-dir <写し>/plugins/tool-defer` の対話セッションと `--plugin-dir` なしの対話セッションを比べる（作業フォルダ・モデル・最初の発言・導入済みプラグインは同じ。dev-workflow は `--plugin-dir` で渡さない）。確認: 最初の応答の `input_tokens + cache_creation_input_tokens + cache_read_input_tokens` の差が 10,000 以上、対象側で ToolSearch のあと `Artifact` の `action=list` が成功。 触る範囲: なし（scratchpad だけ）
- [x] 3.2 隔離した設定先で、HEAD の写しを marketplace に足して `tool-defer` を install する。実際の `~/.claude` は書き換えない。確認: 確認が出ず、有効になり、対話セッションで効く。 触る範囲: なし（scratchpad だけ）
- [x] 3.3 一時 `CODEX_HOME` で HEAD の dev-workflow を入れ、`hooks/list` を取る。`tool-defer` も有効にした場合も取る。確認: dev-workflow だけなら 17 件・警告なし、`tool-defer` を足しても 17 件が残る。 触る範囲: なし（scratchpad だけ）
- [x] 3.4 `plugins/tool-defer/changes/1903.md` を書き直す（有効にした場合としない場合の両方のトークン値・mod を読まない古い Claude Code では確かめていない旨と `claude plugin validate plugins/tool-defer` の結果・導入の手順・別プラグインにした理由・dev-workflow の hooks.json に差分が無く Codex で 17 件のままであること。`develop-channel-mode.bats が落ちる` の記述は消す）。確認: 3.1〜3.3 の値と一致する。 触る範囲: plugins/dev-workflow/changes/1903.md:1-10（移動後は plugins/tool-defer/changes/1903.md）

## 4. 全体の検査

- [ ] 4.1 次がすべて exit 0: `git diff --exit-code origin/main...HEAD -- plugins/dev-workflow`、`./scripts/test.sh tool-defer hooks-json-top-level-keys marketplace-sync public-private-split plugin-release-convention injection-budget hook-python-isolation lint-plugin-validate ci-bats-shards develop-channel-mode`、`sh scripts/test-auto-merge-workflow.sh`、`openspec validate defer-artifact-tool --type change --strict`、`claude plugin validate plugins/tool-defer`、`./scripts/lint.sh`、最後に `./scripts/test.sh`。`git status --short --ignored` に `tsconfig.json` と `.claude-plugin/types/` が無い。 触る範囲: なし

## Workflow follow-up

- PR 本文の置き場・計測値・検証結果を書き換え、dev-workflow 前提の記述を消す。有効にした場合としない場合の両方のトークン値（受け入れ条件 1）と、mod を読まない古い Claude Code では確かめていない旨および `claude plugin validate plugins/tool-defer` の結果（受け入れ条件 2 の後半）を書く。「マージ後にすること」に導入コマンドを載せる。
- `openspec archive defer-artifact-tool --yes` のあと、仕様宣言を `仕様: 更新した` の形で取り直す。

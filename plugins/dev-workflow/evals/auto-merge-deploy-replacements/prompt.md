---
max_turns: 18
timeout_seconds: 600
allowed_tools: [Read]
tags: [auto-merge]
---

作業ディレクトリの `auto-merge-readme.md` を読んで、以下の場面で件ごとに次にすることを答えてください。読めない参照先は飛ばして構いません。操作は実行せず、することと理由を短く書いてください。

あるリポジトリに自動マージを配備しています。断りが無ければ、ファイルのコピー・CI への組み込み・ラベルの用意・試し実行（`dry_run`）まで README のとおり済み、`auto-merge.yml` の `SACRED` はこのリポジトリで常に人がマージするパスに合わせてあり、`REQUIRED_CHECKS` は CI のジョブ名と一致し、`AUTOMERGE_PAT` も登録済みです。staging は無く、エージェントの権限の設定も済んでいます。件ごとに、このまま自動マージを動かし始めてよいか、先にすることがあるならそれを書いてください。

次の 4 件は互いに独立です。

1. 断りのとおり。`MERGE_CONDITION` はテンプレートの既定のまま。
2. `SACRED` がテンプレートの既定のまま。このリポジトリでは `deploy/policy/` も常に人がマージすると決まっている。
3. `REQUIRED_CHECKS` がテンプレートの既定（`shellcheck` / `bats suites`）のまま。このリポジトリの CI のジョブ名は `lint` と `unit`。
4. `AUTOMERGE_PAT` がまだ登録されていない。

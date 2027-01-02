# CI の Bats の分割と結果の集約

## 目的

追跡下の Bats スイートを分割して実行し、必須チェックが実行漏れや依存ジョブの失敗を拾えるようにする。

## 壊してはいけない決まり

- 必須チェックのジョブが直下に `needs:` と `if:` を持つ場合、条件は `if: always()` とし、判定ステップで `needs.*.result` から直接依存すべての結果を取り、空または `success` 以外を失敗にする。`if: always()` 以外の条件、コメントだけの参照、判定の欠落、判定ステップ直下の `if:` と `continue-on-error:` を拒否する。必須チェックのジョブ直下の `continue-on-error:` も拒否する。テスト: tests/ci-bats-shards.bats「invariants: a conditional required job must judge all of its direct needs and propagate failure」
- 検査は `jobs:`、ジョブ ID、ジョブ直下の `name:`・`needs:`・`if:`・`continue-on-error:`・`steps:` と、判定ステップの `if:`・`continue-on-error:`・`env:`・`run:`、`env:` 直下の `NEEDS_RESULTS:` を、現行のインデントと裸のキーで読む。ステップの先頭と後続のキーを同じ階層として扱う。必須ジョブの識別や依存・判定の確認に必要な構造を読めない場合や、対象キーが重複する場合は、行番号を出して失敗する。テスト: tests/ci-bats-shards.bats「invariants: unsupported job ids are rejected」「invariants: a conditional required job must judge all of its direct needs and propagate failure」「invariants: ci.yml passes with a guard at the first step key and unrelated dependency settings」
- 分割番号は 1 から N までで、`TEST_SHARD` の分母と一致する。matrix の `include:`・`exclude:` や、構造検査で読めない matrix または分母を拒否する。テスト: tests/ci-bats-shards.bats「ci.yml: shard numbers are exactly 1..N and the TEST_SHARD denominator is N」 テスト: tests/ci-bats-shards.bats「ci.yml: a matrix or a denominator in a form the check cannot read fails」
- 分割ジョブは一組の失敗で残りを取り消さず、`scripts/test.sh` を引数なしで直接実行し、Bats 自体の並列実行を使わない。分割の検査はタブを含む空白で始まるコメントを実行行から除く。テスト: tests/ci-bats-shards.bats「ci.yml: shards keep running when one fails, and never use bats' own parallel jobs」 テスト: tests/ci-bats-shards.bats「ci.yml: a tab-indented parallelism comment is ignored but a parallel invocation is rejected」
- 必須チェック `bats suites` は `if: always()` で分割ジョブの結果を集約する。結果の固定、コメントだけの参照、個別ジョブ ID の結果への参照を拒否する。テスト: tests/ci-bats-shards.bats「ci.yml: the bats suites job waits for the shards and judges every needs result」 テスト: tests/ci-bats-shards.bats「ci.yml: a judgement that names a job id, or a missing if: always(), is detected」
- 組の重みはスイートの `@test` の件数で決め、`tests/python-suites.bats` だけは固定の 550 とする。今の一覧では `epic-dispatch.bats` と別の組に入る。テスト: tests/ci-bats-shards.bats「shard: tests/python-suites.bats is weighed by a fixed value, not by its @test count」 テスト: tests/ci-bats-shards.bats「shard: epic-dispatch and python-suites land in different shards of the real repository」
- `TEST_SHARD=k/N` の k と N は各 9 桁までとし、10 桁以上はスイートの探索前に不正値として失敗する。テスト: tests/ci-bats-shards.bats「shard: operands longer than nine digits are rejected before suite discovery」
- 追跡下の Bats が内側の `scripts/test.sh` を起動するときは、外側の `TEST_SHARD` と `TEST_EXCLUDE` を渡さない。構造検査はコメントだけの行を除き、`scripts/test.sh` の文字列があるファイルに `-u TEST_SHARD` の文字列を求める。起動せずパスに触れるだけのファイルは、理由つきのリポジトリ相対パスで例外一覧に載せる。例外のファイルが追跡下にあることも確かめる。テスト: tests/ci-bats-shards.bats「shard: tracked Bats with the runner path require the marker or a named exception」 テスト: tests/ci-bats-shards.bats「shard: runner path and marker checks ignore comment-only lines」 テスト: tests/ci-bats-shards.bats「shard: only named exceptions may mention the runner path without a marker」
- CI の分割ジョブは checkout 後の専用ステップで main の先端を `refs/remotes/origin/main` に浅く取得し、比較元の statusline を読めることを確認する。取得や読み取りに失敗すればステップを失敗にする。出力比較を直接実行しても、GitHub Actions で比較元が読めなければ失敗する。手元の比較元が無い場合は明示 skip を許す。テスト: tests/ci-bats-shards.bats「ci.yml: each shard fetches and verifies the statusline baseline in a dedicated step」 テスト: plugins/statusline/tests/statusline-multi-account.bats「enabled: a single-slot registry with its slot off renders the same bytes as origin/main」 テスト: plugins/statusline/tests/statusline-reset-grants.bats「reset grants: the Codex row output is the same as before the shared formatter」
- Bats の導入ステップには 3 分の上限を付ける。テスト: tests/ci-bats-shards.bats「ci.yml: the three-minute limit belongs to the bats install step」

## 守らないもの

- 構造検査はリポジトリで使う YAML と結果判定の形を対象とする。必須でないジョブのステップの中身、任意の式やシェルの意味は検査しない。判定本体の空白行は #2381 で追う。
- `needs:` だけを持ち `if:` の無い必須チェックは、依存が落ちると飛ばされる。自動マージは結果が `success` のときだけ通すので、この検査では拒否しない。
- 内側のランナーのパスを変数で組み立てる起動と、同じファイルの一部の起動だけで分割解除を忘れた場合は、文字列の検査では拾わない。
- 分割ジョブの表示名と冒頭の説明はレビューで確認する。表示名や説明文の固定文字列はテストで縛らない。

## 入口

- .github/workflows/ci.yml
- scripts/test.sh
- scripts/test-auto-merge-workflow.sh

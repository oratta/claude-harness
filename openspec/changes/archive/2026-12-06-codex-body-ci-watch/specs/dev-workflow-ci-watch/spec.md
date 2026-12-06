## MODIFIED Requirements

### Requirement: CI の見張りの手順は共有 reference に 1 本置く
`plugins/dev-workflow/references/ci-watch.md` は、合格後（と #523 の入口から呼ばれたとき）の CI の見張りの手順の正本として、次を書かなければならない（MUST）。pr-review-gate と develop の SKILL.md はこの手順を言い換えて再掲せず、この reference を参照する（MUST）。reference の中でゲートを前提にする手順（直し方の ③ と ⑥）は、③ を「`agent-review:passed` が付いていた PR のとき」、⑥ を「`agent-review:passed` を外した PR（`agent-review:pending` が付いている PR）」に限って行うと書き、`ready` を受けたあとの扱いは呼び出し側が決める差し込み口として書く（MUST。#523 の入口がゲートを通していない PR についてそのまま呼べるようにするため）。

1. **待つのは本体（メインセッション）だけ**: サブエージェントは見張りを始めない。理由として `references/subagent-waiting.md` の「背景タスクの完了では起こされない」を参照する
2. **1 つの PR を見張るのは 1 セッションだけ**: 見張りを始めるとき、PR に 1 行目が `CI 見張り開始:` のコメント（何を待っているか＝PR の CI の決着を本体が待っていること、を添える）を投稿し、見張りを終えるときに 1 行目が `CI 見張り終了:` のコメントを投稿する。始める前に PR のコメントを見て、`CI 見張り開始:` のあとに `CI 見張り終了:` が無ければ、ほかのセッションが見張り中として始めず、PR の URL を添えてオーナーに伝える。オーナーの指示で見張りを再開するとき（前のセッションが閉じた・オーナーに上げたあと続けるよう言われた）は、状態ファイルの `raised` を消すだけで済ませず、状態ファイル（`state`・`head`・`fixes`・`reran_head`）と PR の記録（直しの依頼・push・`gh run rerun`・ラベル）から中断した一手が済んでいるかを確かめる。状態ファイルの `head` が PR の今の HEAD と同じで、`fix` の判定のあと直しの push が無いときは、`next` を呼ばずに（`decide` が同じ状態・同じ HEAD の決着を `none` にするため）直し方の実装者への修正依頼から再開する。`rerun` の判定のあとその HEAD で `gh run rerun` が実行されていなければ、`gh run rerun` から再開する。`escalate` のあとに続けるよう言われたときは、オーナーの具体的な指示（直す・やり直す・関係ない失敗として扱うなど）を先に実行してから、`raised` を消して `wait` から見張りに戻る。同じセッションが `fix` の直しのあとに `wait` から始め直すときは、開始の判定も開始のコメントもしない。直しの担い手に渡すときも、終了のコメントは投稿しない
3. **待ち方**: 本体の種類ごとに書き分ける。どちらも `ci-watch.sh wait` を 1 回起動して決着の 1 行を 1 回読み、前景のループで `wait` を繰り返し起動しない・途中で出力を覗かない・同じ PR に 2 つ目の `wait` を起動しない。Claude 本体は Bash ツールの `run_in_background` で起動し、完了通知で起こされてから出力を 1 回読む。Codex 本体（背景タスクの完了通知で同じ手順に戻れないホスト）は、`wait` をシェル実行で起動し、継続を返されたらその実行 handle を保存して、同じターンのうちに同じ handle で終端（stdout の 1 行・stderr・終了コード）まで回収してから 4 に進む。回収の仕方の詳細は `references/develop-providers/codex.md` に置き、この reference に写さない
4. **`wait` の結果ごとの動き**: `settled` → 下の 5 で `--unrelated` を決めてから `next` を実行する（`--until-merged` の `wait` が `ci-fail`・`conflict` で返した `settled` も同じ）／`merged` → 見張りを終えてマージを報告する／`closed` → 見張りを終える／`timeout` → `--until-merged` を付けずに起動した `wait` なら、PR の URL を添えて CI が上限時間内に決着しなかったことをオーナーに 1 アクションで伝える。`--until-merged` を付けて起動した `wait` なら、マージされなかったとして PR の URL を添えてオーナーにマージを頼む／`error` → `gh` の認証・ネットワークを確かめて 1 回だけ起動し直し、もう一度 `error` ならオーナーに伝える
5. **`--unrelated` を渡す基準**: `wait` の `obs.state` が `ci-fail` で `obs.retry` が `false` のとき、`cause` が `real` のチェックごとに、`gh run view <run> --log-failed` の末尾（範囲を切って読む）と `gh pr diff --name-only` を見て、「落ちたテスト・手順が PR の変えたファイルとそれを直接読み込むテストに当たらない」と「失敗の内容が PR の差分と因果を持たない（タイムアウト・ネットワーク・外部サービス・実行マシンの資源不足など）」の両方を満たすものだけを渡す。どちらかが判断できなければ渡さない
6. **`next` の一手ごとの動き**: `rerun` → `obs.runs` の各 run に `gh run rerun <run> --failed` を実行してから `wait` を起動し直す（やり直しに失敗したら、`wait` を起動し直さず、その旨を PR にコメントして `needs-approval` を付け、オーナーに上げて見張りを終える。エピックの子の止まり方も `escalate` と同じ）／`fix` → 下の 7 の直し方で直す。push したら、`agent-review:passed` を外したまま同じ状態ファイルで `wait` から始め直し（同じ見張りの続きなので、上の 2 の開始の判定・開始と終了のコメントはしない）、そのあとの `rerun`・`fix` もこの一手どおりに処理する。ゲートの取り直しは `ready` になってから行う／`escalate` → `needs-approval` を付け、落ちたチェック名と PR の URL を添えてオーナーに 1 アクションで頼み、見張りを終える。エピックの子のセッション（`scripts/epic-dispatch.sh route`（子の番号なし）が `nested` を返す）は、止まる前に `skills/develop/references/epic-child-stop.md` の手順どおり最後の発言の末尾に `止まった理由:` の行を書いて止まる（CI の見張りで止まったときの行の書き方もそこが正本で、HEAD の短い SHA の桁数や取り方をこの reference に写さない）／`ready` → 扱いは呼び出し側が決める。ゲートの合格後に呼んだとき（pr-review-gate・develop）の扱いは次のとおり: 直しで `agent-review:passed` を外した PR（`agent-review:pending` が付いている）は、先にゲートを取り直し、取り直したゲートに合格するまでマージ待ち・マージ依頼に進まない（failed なら指摘を直して push し、`wait` から続けて `ready` になってから再び取り直す。保留になるか 2 周で合格が確定しなければオーナーに上げる。合格したら同じ見張りの続きとして次のラベルの確認に進む）。そのうえで PR のラベルを見て、`human-merge` / `needs-human-merge` / `human-only` / `needs-approval`（`.github/workflows/auto-merge.yml` がマージを止めるラベル）のどれかが付いていれば、待たずに PR の URL を添えてオーナーにマージを頼み、見張りを終える。どれも付いておらず、自動マージの workflow（`.github/workflows/auto-merge.yml`）が対象リポにあれば `wait --until-merged` を 3 の待ち方で起動して見届け、無ければ PR の URL を添えてオーナーにマージを頼む。どの呼び出し側でも、LLM が `gh pr merge` や merge API を叩いてはならない／`none` → `obs.state` が `wait` のときは `wait` を起動し直す。`obs.state` が `ci-fail` でも `next.state`（状態ファイルの `state`）が `wait` の `none` は、やり直し直後の古い失敗なので `wait` を起動し直す。呼び出し側はこの古い失敗による起動し直しを数え、続けて 3 回この `none` で `wait` を起動し直しても決着しなければ、見張りを終えてオーナーに通知する。この回数は呼び出し側だけで管理し、別の結果になったらリセットする（状態ファイルや `pr-state.sh` の判定は増やさない）。それ以外の `none`（前回と同じ状態・同じ HEAD の決着、オーナーに上げ済み）は見張りを終え、PR の URL を添えてオーナーに状況（`obs.state` と、上げ済みならその旨）を伝える。エピックの子のセッションは、この `none` で見張りを終えるときも、止まる前に `skills/develop/references/epic-child-stop.md` の手順どおり最後の発言の末尾に `止まった理由:` の行を書いて止まる（`escalate` と同じ。親が追加のやり直しを許したあと同じ HEAD でまた落ちたときはこの `none` になる）
7. **直し方**（flatmate の `docs/project-modes.md`「止まった人間マージ待ち PR の見張り」の修正手順を移したもの）: 担い手は PR の実装者で、ゲートを回した側ではない（develop では W。develop を使わずメインセッションで pr-review-gate を回したときは、メインセッションが実装者のサブエージェント（model は sonnet）を起こして直させる）。① `git fetch origin` し、PR ブランチの worktree で作業する（残っていればそれを使い、無ければ対象リポの clone から切る。harness では開発用の clone から切り、marketplace dir では作業しない）② `conflict` は `git merge origin/main` で解く。版番号だけの競合は main の値に PR の上げ幅を積んだ値にする（main が 1.4.0・PR が 1.3.0 → 1.3.1 なら 1.4.1）。`ci-fail` は `gh run view <run> --log-failed` を読んで直す。実装者がログを読んで PR の差分と関係ない失敗だと判断したら、直さず push もせずに本体へ返し、本体は `next --unrelated <チェック名> --after-fix` を 1 回だけ実行してその一手に従う（同じ HEAD でのやり直しは 1 回までなので、失うのは CI 1 周分で止まる）③ `agent-review:passed` が付いていた PR のとき、push の前に `gh api -X DELETE repos/<owner/repo>/issues/<PR番号>/labels/agent-review:passed` で外し、`gh pr view <PR番号> --json labels` で外れたことを確かめ、PR が Draft でなければ `gh pr ready --undo` で Draft に戻し、`agent-review:pending` を付ける ④ オーナーにマージを頼んだ未解決の依頼があれば、差分が変わったので取り下げると PR にコメントする ⑤ commit して push する ⑥ `agent-review:passed` を外した PR（この直しで外したか、前の直しで外したまま `agent-review:pending` が付いている PR）は、push のあとすぐにはゲートを取り直さない。呼び出し側が `fix` の一手どおり `wait` → `next` を続けて CI のやり直し・再度の直しを済ませ、`ready` になってからゲートを取り直す。合格するまで `agent-review:passed` を付け直さない ⑦ push の前に直せないと判断したときは、push せずに `escalate` と同じ手順でオーナーに上げる
8. **状態ファイル**: 置き場所と、`fix` のあとも消さずに使い続けること（修正回数が PR ごとに累計され、3 回目の失敗で `escalate` になる）。状態ファイルは同じ PC のローカルにあり、1 つの PR を 1 セッションだけが見張る前提（上の 2）で読み書きする

#### Scenario: reference が見張りの手順を持つ
- **WHEN** `plugins/dev-workflow/references/ci-watch.md` を読む
- **THEN** `run_in_background`・`ci-watch.sh wait`・`ci-watch.sh next`・`--unrelated`・`--after-fix`・`gh run rerun`・`--log-failed`・`agent-review:passed`・`gh pr ready --undo`・`--until-merged` の各語が現れる

#### Scenario: サブエージェントに待たせない
- **WHEN** reference の待つ担い手の節を読む
- **THEN** 見張りを始めるのは本体（メインセッション）だけで、サブエージェントは始めないことと、`subagent-waiting.md` への参照が書かれている

#### Scenario: LLM はマージしない
- **WHEN** reference の `ready` の動きを読む
- **THEN** `gh pr merge` や merge API を叩かないことが書かれている

#### Scenario: マージを止めるラベルが付いた ready は待たずに頼む
- **WHEN** reference の `ready` の動きを読む
- **THEN** `human-merge`・`needs-human-merge`・`human-only`・`needs-approval` の 4 つのラベル名と、どれかが付いていれば `--until-merged` で待たずにオーナーへマージを頼むことが書かれ、`--until-merged` で起動した `wait` の `timeout` はマージを頼む扱いと書き分けられている

#### Scenario: none で wait またはやり直し直後の古い失敗を待つ
- **WHEN** reference の `none` の動きを読む
- **THEN** `obs.state` が `wait` のとき、または `obs.state` が `ci-fail` でも `next.state`（状態ファイルの `state`）が `wait` のときは `wait` を起動し直すことが書かれている。後者はやり直し直後の古い失敗であり、呼び出し側が続けて 3 回この `none` で `wait` を起動し直しても決着しなければ見張りを終えてオーナーに通知し、別の結果で回数をリセットする。状態ファイルや `pr-state.sh` の判定は増やさない。それ以外の `none` は見張りを終えて PR の URL を添えてオーナーに伝える

#### Scenario: やり直しに失敗したらオーナーに上げる
- **WHEN** `gh run rerun` がエラーで失敗する
- **THEN** `wait` を起動し直さず、失敗した旨を PR にコメントして `needs-approval` を付け、オーナーに上げて見張りを終える。エピックの子の止まり方も `escalate` と同じである

#### Scenario: 1 つの PR を見張るのは 1 セッションだけ
- **WHEN** reference の見張りの開始の節を読む
- **THEN** `CI 見張り開始:` と `CI 見張り終了:` のコメントで見張り中かを判定し、見張り中なら始めないことと、同じセッションが直したあとに始め直すときは開始の判定もコメントもしないことが書かれている

#### Scenario: 再開では中断した一手を確かめる
- **WHEN** reference のオーナーの指示で再開するときの記述を読む
- **THEN** `raised` を消すだけで済ませず中断した一手が済んでいるかを確かめること、同じ HEAD の未実行の `fix` は `next` を呼ばずに実装者への修正依頼から再開すること、`escalate` のあとはオーナーの具体的な指示を先に実行してから見張りに戻ることが書かれている

#### Scenario: 直しの push のあとは ready まで見張ってからゲートを取り直す
- **WHEN** reference の `fix` の動きと `ready` を受けたあとの動きを読む
- **THEN** push のあと `agent-review:passed` を外したまま同じ状態ファイルで `wait` から始め直すこと、ゲートの取り直しは `ready` になってから行うこと、取り直したゲートに合格するまでマージ待ち・マージ依頼に進まないことが書かれている

#### Scenario: ゲート前提の手順は passed が付いていた PR に限る
- **WHEN** reference の直し方を読む
- **THEN** passed を外して Draft に戻す手順は `agent-review:passed` が付いていた PR に、ゲートの取り直しは passed を外した PR に限ると書かれ、`ready` のあとの扱いは呼び出し側が決めると書かれている

#### Scenario: エピックの子の escalate は停止の記録の規定を指す
- **WHEN** reference の `escalate` の動きを読む
- **THEN** エピックの子のセッションは止まる前に `skills/develop/references/epic-child-stop.md` の手順どおり最後の発言の末尾に `止まった理由:` の行を書いて止まることが書かれ、HEAD の短い SHA の桁数や取り方（`先頭 7 文字`・`obs.head`・`headRefOid`）は書かれていない

#### Scenario: エピックの子の見張りを終える none も停止の記録の規定を指す
- **WHEN** reference の `none` の動きを読む
- **THEN** `none` で見張りを終えるとき（古い失敗による起動し直しの上限に達したときも含む）、エピックの子のセッションは止まる前に `skills/develop/references/epic-child-stop.md` の手順どおり最後の発言の末尾に `止まった理由:` の行を書いて止まることが書かれ、HEAD の短い SHA の桁数や取り方（`先頭 7 文字`・`obs.head`・`headRefOid`）は書かれていない


#### Scenario: 待ち方を本体の種類ごとに書く
- **WHEN** reference の「3. 待ち方」を読む
- **THEN** Claude 本体の `run_in_background` と完了通知での待ち方と、Codex 本体の実行 handle を同じターンで終端まで回収する待ち方の両方が書かれ、Codex 側の回収の詳細は `references/develop-providers/codex.md` を指している

## ADDED Requirements

### Requirement: ゲート合格のあとは見張りを済ませてからマージ待ちへ進む
ゲートの合格後に主へマージを頼む文と、マージ待ちで止まる文（`references/develop-providers/codex.md` の nested の子の通常ターン、`skills/develop/references/epic-child-stop.md` のマージ依頼の文）は、本体の種類に依らず、先に `references/ci-watch.md` の手順で見張りを始め、`ready` を受けてからマージ待ち・マージ依頼に進むと書かなければならない（MUST）。マージ依頼の直前に読む案内だけを書いて、見張りを飛ばせる書き方をしてはならない（MUST NOT）。CI の workflow が無いリポジトリでも、見張りが要るかどうかを文面で判断せず、`ci-watch.sh wait` の決着から `next` で `ready` を受けて進む（MUST）。`wait` を起動する前に PR がマージ済み・クローズ済みと分かったときは、ci-watch.md の 4 の `merged`・`closed` と同じく見張りを終える。

#### Scenario: Codex の子の合格後の文が見張りを先に置く
- **WHEN** `references/develop-providers/codex.md` の nested の子の通常ターンで、ゲート合格後にマージを頼む文を読む
- **THEN** 先に `ci-watch.md` の見張りを済ませ、`ready` のあとにマージ待ちの案内をたどる順序が書かれ、`ci-watch.md` へのリンクがその文書の場所から解決できる

#### Scenario: 子の止まり方の正本が見張りを先に置く
- **WHEN** `skills/develop/references/epic-child-stop.md` のマージ依頼の文を読む
- **THEN** マージ依頼の前に `ci-watch.md` の見張りで `ready` を受けていることが条件として書かれている

### Requirement: skills 配下からの ci-watch.md の参照はその場所から解決できる
`plugins/dev-workflow/skills/` 配下の文書が共有の CI の見張りの手順をパスで指すときは、その文書のディレクトリから解決できる相対リンク（例: `../../../references/ci-watch.md`）で書かなければならない（MUST）。この change で直す参照と新しく書く参照は相対リンクにする（MUST）。既存のリポジトリ相対の `plugins/dev-workflow/references/ci-watch.md`（`gate-result.md`・`pr-review-gate/stages/pass.md` の一部）は変えないが、この change では新しく使わない。その文書の場所から読むと存在しない `references/ci-watch.md` の書き方をしてはならない（MUST NOT）。

#### Scenario: 直した参照は相対リンクになる
- **WHEN** この change で直した `skills/` 配下の `ci-watch.md` への参照を読む
- **THEN** その文書のディレクトリからの相対リンクで、実在の `plugins/dev-workflow/references/ci-watch.md` に解決する

### Requirement: 回帰検査は skills 配下の解決しない ci-watch.md の参照で落ちる
回帰検査は `plugins/dev-workflow/skills/` 配下の全 Markdown から、`/` を含むパスで `ci-watch.md` を指す参照（Markdown リンクの行き先とバッククォートのパス）を集め、その文書の場所からかリポジトリの根から実在のファイルに解決しないものが 1 件でもあれば落ちなければならない（MUST）。リポジトリ相対の `plugins/dev-workflow/references/ci-watch.md` は根から解決するので通す。

守備範囲: 拾いたい誤りは、その文書の場所から存在しないパスで `ci-watch.md` を指すこと。パスを持たない裸の言及（「`ci-watch.md` の 2」のような節番号つきの呼び名）は `/` を含まないので集めず通す。`skills/` の外の文書、`ci-watch.md` 以外の参照、言い換えた表記の誤りは対象外で、穴を塞ぎ切ることを完了条件にしない。

#### Scenario: 存在しないパスの参照が残らない
- **WHEN** 回帰検査が `skills/` 配下の文書から `/` を含むパスで `ci-watch.md` を指す参照を集める
- **THEN** 解決できない参照が 1 件でもあれば検査が落ち、出力にその文書のパスが出る

#### Scenario: 裸の言及は通す
- **WHEN** `skills/` 配下の文書が「`ci-watch.md` の 2」のように `/` を含まない名前だけで節を指す
- **THEN** 検査はその言及を集めず、落とさない

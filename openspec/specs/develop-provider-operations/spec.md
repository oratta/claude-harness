# develop-provider-operations Specification

## Purpose
develop の共通手順を一つに保ち、操作の意味と Claude/Codex の具体的な実行方法を分離する。対象の漏れ、本文の専用語、片側の操作名欠落を検査し、既存工程と実機の証拠を維持する。

## Requirements

### Requirement: 共通手順は操作を名前で参照する
共有手順は操作の意味を一つの台帳で定め、具体的方法を Claude/Codex の対応二ファイルへ分離しなければならない（MUST）。使用箇所には操作名と局所条件/引数を残し、工程順・独立レビュー・承認・消費上限の正本を維持する（SHALL）。host と役の executor を混同してはならない（MUST NOT）。
#### Scenario: 同じ工程を異なる本体で読む
- **WHEN** Claude と Codex が同じ develop 工程を実行する
- **THEN** 同じ共通本文の操作名をそれぞれの対応で解決し、Codex 本体から Claude 役を起動/再開するときは提供済みの claude-role-launch の契約へ接続する。未実行 hook を実行済みと報告せず、実際の起動/検証不能は理由付きで停止する

### Requirement: 対象一覧と禁止表現を検査する
検査は develop 配下・役指示・gate の SKILL.md・declarations.md・stages・template・command・hook理由/注入・生成依頼と取り込み元を、既存98パスと新設対象の固定一覧に含め、未知の追加/削除と本文の Claude 専用表現を拒否しなければならない（MUST）。gate の SKILL.md・declarations.md は共通本文・聖域として扱う（SHALL）。具体的な本体別手順の例外は design の固定パスと理由に限り、script/ディレクトリ全体を本文検査から除外してはならない（MUST NOT）。epic*.md も同じ対象一覧・禁止表現・操作参照の検査に含めなければならない（MUST）。

守備範囲: 入力元は追跡された共通本文・操作台帳・両 provider 対応・固定対象一覧、および既知 hook 出力と全 phase の生成依頼/取り込み元の fixture。拾う誤りは、epic*.md を含む対象の漏れ・未知の追加/削除、登録した禁止語（Agent・Monitor・TaskStop・本体固有ログ操作など）の共通本文への混入、片側の操作名/anchor の欠落・重複・未知の参照である。実行配線のイベント名/matcher/allowed-tools と明示した本体別対応の具体名は通す。操作名とリンクが一致しても、対応本文の意味が誤っている文書はこの機械検査を通り得る。自然言語の全同義語・未観測分岐・fixture 自体の誤り・意味上の全契約違反を塞ぎ切ることを完了条件にしない（MUST NOT）。検査成功で実機や品質の成功を推定しない。この段落を manual-codex-develop の共通工程の混入検査にも適用する。

#### Scenario: 本文と生成出力を検査する
- **WHEN** frontmatterを除く本文、既知hook出力の本文フィールド、全phaseの生成済み依頼と取り込み正本を検査する
- **THEN** designの語集合（Agent、subagent_type、SendMessage、AskUserQuestion、isolation:、TaskStop、run_in_background、~/.claude/projects、/wt-setup等）の不在を確認する。実行配線のイベント名/matcher/allowed-toolsや本体別対応にある具体名は許す

#### Scenario: Agent 呼出しと対象漏れの負例
- **WHEN** 正常fixtureの共通本文に `Agent(subagent_type: dev-workflow:worker)` を一行足す、または固定一覧外の手順ファイルを追加/一覧のファイルを削除する
- **THEN** 検査は各負例で非0、正常fixtureでは0を返す

#### Scenario: 共通のエピック本文に本体固有操作が混ざる
- **WHEN** epic*.md を含む共通本文へ禁止語集合にある直接の Agent・Monitor・TaskStop または本体固有のログ読取操作を混入させる
- **THEN** 同じ検査が非0になり、対応する名前付き操作と両 provider の操作集合・anchor を揃えた本文は0になる

#### Scenario: 意味の正しさは機械検査の合格と区別する
- **WHEN** 対象・禁止表現・操作名・anchor は正常だが、provider 対応本文の操作の説明だけが意味上誤っている fixture を検査する
- **THEN** この検査は0を返し得る。その限界を記録し、意味の正しさは仕様/実装レビューと実機証拠で確認する

### Requirement: 操作の参照と両方の対応は一致する
台帳の登録操作集合と両本体対応の集合はそれぞれ完全一致し、本文の操作参照は登録済みで一意かつ解決可能でなければならない（MUST）。
#### Scenario: 片側の操作名を消す
- **WHEN** 正常fixtureの片方の対応から操作名を一つ削除する
- **THEN** 本文で使用中かにかかわらず非0となる。重複/未知の操作名や壊れた参照も非0となる
#### Scenario: 検査の守備範囲を区別する
- **WHEN** 固定一覧・本文・両対応が一致する
- **THEN** 正常を通し、実装配線の語は許す。入力元は追跡ファイルと既知の出力fixtureであり、自然言語の全同義語・未観測分岐・fixture自体の誤り・意味上の全契約違反を塞ぐことは完了条件にしない。本文検索の成功で実機や品質の成功を推定しない

### Requirement: 単一 PR の完了を証拠で示す
本変更は単一 PR で実装し、既存batsとtest_codex_develop.pyのexit0、Claude本体の実機1件のDraft PR作成とゲート通過、Codex本体の明示入口の実読込、changes/1856.mdの記録を必要とする（SHALL）。担当別断片・未移行hash凍結・段階移行を完了の条件に加えてはならない（MUST NOT）。
#### Scenario: 回帰と実機の証拠が揃う
- **WHEN** #1856 の完了を照合する
- **THEN** 正常検査0/負例非0、回帰コマンドとexit、候補HEAD/実読込plugin/Claudeの工程とDraft PR/ゲートURL、Codexの同一セッションの入力・skill読込・記録先照会、変更した文面assertionの理由を確認できる。Claudeの検証PRは候補HEAD起点の検証branchから `oratta/issue-1856` をbaseにし、1行追加だけをレビュー対象とする。既定の `--base main` はこの検証の依頼文で上書きし、既存workflowの非既定base除外を維持して自動マージを防ぐ。輸送完了だけで合格にしない

### Requirement: Codex 本体は自分が起こした役の結果を同一ターンで回収する

Codex の `op:role-wait` は、前景コマンドと、利用可能な場合に起こした Codex の名前付き役の待ち方を定める（MUST）。本体は元の session ID または役の ID で終端と正式な結果を同一ターン内に回収する（MUST）。総待ち上限と停止は既存契約に従う。回収不能時は未回収の役と理由を記録して工程中断とする（MUST）。品質は正式な return と証拠で判定する（MUST）。

守備範囲は、元作業 ID と観測した通知・結果から、別の役の終端や途中報告による早期終了を防ぐこと。個々の待ちが時間切れでも、総待ち上限内に当該役の正式な結果が届けば通す。結果の消失や終了済みターンの自動復元、将来の全通知形式を塞ぎ切ることは完了条件に含めない。

#### Scenario: 待つべきレビュアーより G が先に終わる
- **WHEN** Codex 本体がレビュアーの結果を待っており、G の完了または中断の通知を先に受け、レビュアーは実行中である
- **THEN** レビュアーの元の役 ID の結果を既存の上限まで同じターンで待ち、G の通知をレビュアーの結果として扱わず、作業報告でターンを終えない

#### Scenario: 前景コマンドが終了する
- **WHEN** 本体が起動した前景コマンドの session ID から終了コードと JSON を回収する
- **THEN** 当該役の輸送結果として受け取り、正式な return と既存の証拠を照合して次の工程を決める

#### Scenario: 必要な結果を回収できない
- **WHEN** 既存の総待ち上限に達した、または必要な役の終端と結果をツールで回収できない
- **THEN** 元作業の停止確認と未回収理由の記録を既存の契約で扱い、工程中断を明示する。結果を推測して次の G を起こさない

### Requirement: Codex 親は通知復帰が無い見張りの結果を同じターンで回収する

別セッション方式の Codex 親は、見張りを始めるときと子の途中結果・主への依頼を出す直前に `op:epic-watch` の復帰条件を適用しなければならない（MUST）。同じ手順への通知復帰が確認できないホストでは、元の wait の実行 ID を保持し、stdout 全行・stderr・終了コードを同一ターンで回収して通常の見張りの判定に渡す（MUST）。待ちの上限、結果の解釈と再待機は既存の契約に従う。

子が全員主の返事待ちかマージ待ちの場合もこの契約を適用しなければならない（MUST）。継続中の実行があるときは途中報告の直後に元の ID の回収へ戻る。終端を回収済みのときは全行を処理し、待機対象が残り、既存の停止条件に当たらなければ同じターンで次の wait を起動する。最終発言を書き直す場合も終了条件を適用する（MUST）。

主への報告後の回収・再待機・完了処理の守備範囲は、`dev-workflow-develop` の要件「親は主に上げた止まりで told を呼び、expired で見張りを終える」の共通段落に従う。

#### Scenario: 見張りの途中で主に子タブでの操作を頼む
- **WHEN** Codex 親の wait が実行 ID を返して継続中で、同じ手順への通知復帰が無く、子タブでの主の操作が必要と分かる
- **THEN** 親は途中報告で依頼を届け、同じ ID の終端まで同じターンで待つ。途中報告や継続中のポーリングを理由にターンを終えない

#### Scenario: 全員が主待ちの報告を Codex 親が出す
- **WHEN** 開いている子が全員、主の返事待ちかマージ待ちで、通知復帰を確認できない Codex 親が依頼を報告する
- **THEN** 親は途中報告を出し、継続中の wait があれば同じ ID の結果を同じターンで回収する。終端の全行を処理し、待機対象が残り、既存の停止条件に当たらない場合に同じターンで次の wait を起動する。子 issue の close を取得したら親への追加入力なしに処理する

#### Scenario: 同じターンでの回収も通知復帰も不能
- **WHEN** Codex 親がツール障害などで元の見張りの結果を回収できず、通知復帰も使えない
- **THEN** 親は対象・未回収の実行 ID・理由を記録して中断を明示し、見張りの結果や子の完了を推測しない

### Requirement: Codex 本体は CI の見張りの wait を同じターンで回収する
`references/develop-providers/codex.md` は、Codex 本体が `references/ci-watch.md` の見張りで `ci-watch.sh wait`（`--until-merged` を含む）を起動するときの待ち方を、`op:epic-watch` にそろえて書かなければならない（MUST）。シェル実行が継続を返したら実行 handle を保存し、同じターンのうちに同じ handle で stdout の決着の 1 行・stderr・終了コードまで回収してから ci-watch.md の 4 の判定に進む（MUST）。回収の途中経過を会話に出さず、同じ PR に 2 つ目の `wait` を起動しない（MUST NOT）。

#### Scenario: codex.md が CI の見張りの待ち方を持つ
- **WHEN** `references/develop-providers/codex.md` を読む
- **THEN** `ci-watch.sh wait` を実行 handle で同じターンに終端まで回収する書き方と、`ci-watch.md` へのリンクが書かれている

#### Scenario: 前景の wait が決着を返す
- **WHEN** Codex 本体が起動した `ci-watch.sh wait` の実行 handle から決着の 1 行と終了コードを回収する
- **THEN** その 1 行を ci-watch.md の 4 の判定に渡し、`settled` なら `next` に進み、`ready` を受けてからマージ待ちに進む

### Requirement: Codex 本体は回収できない CI の見張りを工程中断にする
Codex 本体が CI の見張りの `wait` を同じターンで回収できないときは、PR の URL・未回収の handle・回収できない理由を記録先に残し、`CI 見張り終了:` を投稿せずに工程中断としなければならない（MUST）。見張り中の記録を残し、再開で ci-watch.md の切れた見張りの再開の節に入れるため。守備範囲は、背景待ちの手段が無いことを理由に見張りを飛ばさないことで、ホストの将来の通知の形式や、回収できなかった `wait` のプロセスを自動で止めることは含めない。

#### Scenario: ターンの中で回収できない
- **WHEN** Codex 本体が `ci-watch.sh wait` の終端を同じターンで回収できない
- **THEN** 記録先に PR の URL・未回収の handle・理由を残し、`CI 見張り終了:` を投稿せず、工程中断を明示する。マージ待ちには進まない

## MODIFIED Requirements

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
## ADDED Requirements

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

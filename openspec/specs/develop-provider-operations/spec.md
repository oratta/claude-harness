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
検査は develop 配下・役指示・gate の SKILL.md・declarations.md・stages・template・command・hook理由/注入・生成依頼と取り込み元を、既存98パスと新設対象の固定一覧に含め、未知の追加/削除と本文の Claude 専用表現を拒否しなければならない（MUST）。gate の SKILL.md・declarations.md は共通本文・聖域として扱う（SHALL）。具体的な本体別手順の例外は design の固定パスと理由に限り、script/ディレクトリ全体を本文検査から除外してはならない（MUST NOT）。
#### Scenario: 本文と生成出力を検査する
- **WHEN** frontmatterを除く本文、既知hook出力の本文フィールド、全phaseの生成済み依頼と取り込み正本を検査する
- **THEN** designの語集合（Agent、subagent_type、SendMessage、AskUserQuestion、isolation:、TaskStop、run_in_background、~/.claude/projects、/wt-setup等）の不在を確認する。実行配線のイベント名/matcher/allowed-toolsや本体別対応にある具体名は許す
#### Scenario: Agent 呼出しと対象漏れの負例
- **WHEN** 正常fixtureの共通本文に `Agent(subagent_type: dev-workflow:worker)` を一行足す、または固定一覧外の手順ファイルを追加/一覧のファイルを削除する
- **THEN** 検査は各負例で非0、正常fixtureでは0を返す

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

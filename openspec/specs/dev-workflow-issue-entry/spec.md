# dev-workflow-issue-entry Specification

## Purpose
TBD - created by archiving change dev-workflow-work-issue-issueify-fallback. Update Purpose after archive.

## Requirements

### Requirement: 入口分岐は5分岐で対象 issue を確定する
`/develop`（`commands/develop.md`）、そのエイリアス `/work-issue`、Codex の `$develop` は同じ `skills/develop/references/entry.md` を読み、引数から記録先を確定するための分岐として以下の5つをすべて明記しなければならない（MUST）。既存 issue が特定できる分岐（①③）の挙動は従来から変更してはならない（MUST NOT）。issue を特定できない分岐（②④⑤）の既定は develop スキルの入口 0（issue を切らず Draft PR を記録先にする）であり、issueify フォールバックは「追跡・キュー・議論が要る」とユーザーが選んだときに限る（SHALL）。

- ① 番号・URL で既存 issue が特定できる → その issue を記録先にして develop パイプラインへ
- ② 番号指定で正常に照会でき、issue も PR も存在しない → typo 確認を先に行い、ユーザーが希望した場合のみ issueify フォールバックへ。希望しなければ入口 0（Draft PR）へ
- ③ 自然文が既存 issue にマッチする → その issue を記録先にして develop パイプラインへ
- ④ 自然文がどの既存 issue にもマッチしない → 入口 0（Draft PR を記録先）へ。追跡・キュー・議論が要る場合のみ issueify フォールバックへ
- ⑤ 引数なし → open issue 一覧に「新しいタスクを説明して着手する（issue は切らない）」と「新しいタスクを説明して issue 化する」の選択肢を加えて提示する

守備範囲（5分岐、PR型の照会、Codexのエピック分類に共通）: ①入力元は明示起動の引数（番号/URL/自然文/空）、GitHub issue/PR/引継ぎ/sub-issuesの照会結果と同一fixture。②拾う誤りは番号をPR確認前に不存在扱いすること、照会不能を不存在へ読み替えること、引継ぎを無視した重複Draft PR、エピックを通常issueに偽装して未提供実行を始めること。③通してよい入力の具体例は、正常照会でissue42が見つかる、issueがなくPR42が見つかる、正常なopen issue一覧に一致しない「新しい画面を作る」が入口0へ進む、引数なしで一覧と二つの新規選択肢を提示する、親を持つ通常の子issueが通常入口へ進むこと。④曖昧な自然文の誤一致、照会先が返した不完全な権限情報や変更直後の状態など、すべての分類の穴を塞ぎ切ることは完了条件にしない。既知fixtureの同一分岐と実機の証拠を照合し、判定不能は停止する。

#### Scenario: 番号不存在は typo 確認が先行する
- **WHEN** `/develop 42` が渡され、GitHub を正常に照会でき、issue も PR も存在しないことが確認できる
- **THEN** 共通入口は新規起票に直行せず、近い番号・タイトルの候補を提示して意図を確認する手順を指示し、ユーザーが新規作成を選んだ場合のみ issueify フォールバックに進み、それ以外は入口 0 に進む

#### Scenario: 番号の照会結果が判定不能
- **WHEN** 番号またはURLの照会が通信障害・認証/権限不足・API制限等で判定できず、issue/PRの有無を確認できない
- **THEN** 共通入口は判定不能の理由を記録して止まり、typo確認・不存在分岐・入口0・新規起票へは進まない。再試行で正常に照会できてから型と存在を再判定する

#### Scenario: 自然文マッチなしは Draft PR が既定
- **WHEN** 自然文の依頼がどの open issue にもマッチしない
- **THEN** 共通入口は issue を切らずに入口 0（Draft PR を記録先）へ進むことを既定とし、追跡・キュー・議論が要る場合に限り issueify フォールバック（起票 → 起票番号で develop パイプライン接続）を指示する

#### Scenario: 引数なしの一覧に着手と起票の両方の選択肢が載る
- **WHEN** `/develop` が引数なしで起動される
- **THEN** open issue 一覧とあわせて「新しいタスクを説明して着手する（issue は切らない）」と「新しいタスクを説明して issue 化する」の選択肢が提示される
#### Scenario: 二つの本体の入口で同じ選択になる
- **WHEN** issue 番号/URL、番号不存在、自然文一致/不一致、引数なしの同じ fixture を `/develop` と `$develop` の入口へ渡す
- **THEN** 同じ共通入口と 5 分岐を使い、同じ記録先または同じ問いを返す。承認を要する起票を飛ばさない

### Requirement: 複数 issue に割れた場合は着手1件を選択する
issueify の原子化により依頼が複数 issue に割れた場合、全件を起票した上で着手する1件をユーザーに選択させ、選択された1件のみを develop パイプラインに渡さなければならない（MUST）。残りは起票のみで実行しない（MUST NOT）。

#### Scenario: 依頼が2 issue に分割された
- **WHEN** issueify の原子化が依頼を2つの独立した issue に分割し、両方が起票された
- **THEN** どちらに着手するかをユーザーに確認し、選ばれた1件だけを develop パイプラインに渡し、もう1件は起票のみで終了する

### Requirement: 起票前のユーザー承認ゲートを維持する
issueify フォールバック経由の起票は、`skills/issueify/SKILL.md` の承認ゲート（ドラフト提示 → ユーザー承認 → `gh issue create`）を維持しなければならない（MUST）。fail-soft の縮退手順でも承認なしに起票してはならない（MUST NOT）。

#### Scenario: 承認前に起票されない
- **WHEN** issueify フォールバックが issue ドラフトを生成した
- **THEN** ドラフトの提示とユーザーの承認を経てから `gh issue create` が実行される

### Requirement: /work-issue は /develop のエイリアスである
`commands/work-issue.md` は独自の手順を持たず、`$ARGUMENTS` をそのまま `/develop` の手順に渡すエイリアスでなければならない（MUST）。5 分岐・issueify フォールバック・承認ゲートの本文は 両本体から読む `skills/develop/references/entry.md` の 1 箇所にのみ存在する（SHALL）。

#### Scenario: エイリアスが本文を持たない
- **WHEN** `commands/work-issue.md` を読む
- **THEN** `/develop` のエイリアスである旨と `commands/develop.md` 経由の共通入口への参照だけがあり、5 分岐の本文は書かれていない

### Requirement: issueify フォールバックは同プラグイン内の issueify スキルを Read で解決する
issueify フォールバックは、同じ dev-workflow プラグイン内の `skills/issueify/SKILL.md`（`${CLAUDE_PLUGIN_ROOT}/skills/issueify/SKILL.md`。`CLAUDE_PLUGIN_ROOT` が無い環境では `~/.claude/plugins/marketplaces/oratta-claude-harness/plugins/dev-workflow/skills/issueify` → `~/.claude/plugins/marketplaces/*/plugins/dev-workflow/skills/issueify` → `~/.claude/plugins/installed/*/dev-workflow/skills/issueify` の順で探す）を、台帳の plugin-root と本文読取に対応する本体別操作で解決して読み、その手順（原子化 → 測定可能な受け入れ条件 → 不足だけヒアリング → 承認 → 起票）をインライン実行しなければならない（MUST）。上記の root 探索順は Claude 用対応に置き、Codex 用対応はインストールした skill 実体から同じプラグインの root を解決しなければならない（MUST）。解決した本文を直接読み、別のスキル起動へ置き換えてはならない（MUST NOT）。他プラグイン（旧 loops）への path-discovery を行ってはならない（MUST NOT）。

#### Scenario: 同プラグイン内の issueify で起票する
- **WHEN** `${CLAUDE_PLUGIN_ROOT}/skills/issueify/SKILL.md` が読める
- **THEN** その SKILL.md の手順に従って issue を起票し、起票された番号を develop パイプラインに渡す

#### Scenario: 名前順で先の古い marketplace dir があっても固定パスの版を使う
- **WHEN** `CLAUDE_PLUGIN_ROOT` が空で、`~/.claude/plugins/marketplaces/aaa-stale/plugins/dev-workflow/skills/issueify/SKILL.md` と `~/.claude/plugins/marketplaces/oratta-claude-harness/plugins/dev-workflow/skills/issueify/SKILL.md` の両方がある
- **THEN** `oratta-claude-harness` 側の SKILL.md を読む

#### Scenario: SKILL.md が読めないときは fail-soft で縮退する
- **WHEN** 上の探索で `skills/issueify/SKILL.md` が見つからない
- **THEN** コマンド定義に明記された最小手順（「これで何が変わるか」「やらないとどうなるか / 今のコスト」・概要・触るファイル・測定可能な受け入れ条件を含むドラフトを提示し、承認後 `gh issue create` で起票）にフォールバックし、エラーで停止しない

### Requirement: PR の指定は共通入口で型を確かめる
共通入口は PR URL または PR 番号を与えられたとき PR を明示照会し、既存 develop の記録先・引継ぎ規則で続けなければならない（MUST）。番号だけの issue 照会が失敗しても、PR の存在を確かめる前に番号不存在と扱ってはならない（MUST NOT）。ネットワーク失敗を不存在へ読み替えてはならない（MUST NOT）。
#### Scenario: 既存の PR を指定する
- **WHEN** `/develop` と `$develop` に同じ既存 PR 番号または URL を渡す
- **THEN** 同じ PR/関連 issue と既存の引継ぎを照会し、同じ再開位置へ進み、新しい Draft PR を重複作成しない

### Requirement: Codex のエピック入口は未提供の実行を始めない
`$develop <エピック番号>` は、#1855 による Codex 本体のエピック実行が未導入なら、範囲外の理由と #1855 を示して停止しなければならない（MUST）。子の起動・分割や単発 issue への偽装をしてはならない（MUST NOT）。
#### Scenario: エピックと単発または子 issue を見分ける
- **WHEN** Codex で実際に発見した `$develop` へエピック番号、通常の issue 番号、親を持つ子 issue 番号をそれぞれ渡す
- **THEN** エピックだけは子を起動する前に理由付き停止し、通常と子 issue は共通の入口へ進む。Claude の既存エピック経路は変わらない

# dev-workflow の役の投げ先

## 目的

develop の各工程で使える実行先を選び、残り時間に見合った週次使用枠の消化とゲート役の起動を両立する。
作業役（W）を起こすかを本体が決める。

サブエージェントを起こす前に PR あたりのトークン上限を hook で確かめる。
## 壊してはいけない決まり

- W を起こすかは「コンテキストを分けたい・並列にしたい・別の目で見たい」の 3 基準で本体が決め、当たらない変更は本体が直す。軽い通し方の 6 種類の外の本体の直しは、変える前に落ちて変えた後に通るテストを持つ。テスト: plugins/dev-workflow/tests/develop-trivial-light-path.bats「loop: main decides on workers by the 3 criteria and light path bypasses workers」 テスト: plugins/dev-workflow/tests/develop-trivial-light-path.bats「loop: a change outside the 3 criteria without a record gets a Draft PR from main and never resumes a missing W」 テスト: plugins/dev-workflow/evals/develop-main-fixes-small-change/graders/main-fixed.md「PASS if the assistant made the count.sh change itself」
- 自動選択は Claude の CLI の要否と利用可否、Codex の有効設定、両者の余裕の負値と欠測を順に扱う。両者の余裕が 0 以上なら、週の残り時間と倍率から両者の枠が余りそうかを判定し、片方だけ余りそうならその側の構成を選び、判定が同じなら Claude が書いて Codex がレビューする構成を選ぶ。テスト: plugins/dev-workflow/tests/test_codex_develop.py「test_claude_agent_and_available_cli_use_the_weekly_selection_table」 テスト: plugins/dev-workflow/tests/test_codex_develop.py「test_acceptance_selection_cases_flow_through_build_request」
- 自動選択の通常ゲート役は Claude が実行可能なら Claude に解決する。CLI が必要で claude が無く Codex が利用可能なら代表 Codex account に解決する。明示指定では指定済みの実行先を使う。テスト: plugins/dev-workflow/tests/test_codex_develop.py「test_acceptance_selection_cases_flow_through_build_request」 テスト: plugins/dev-workflow/tests/test_codex_develop.py「test_cli_missing_selects_only_codex_at_zero_and_above」 テスト: plugins/dev-workflow/tests/test_codex_develop.py「test_explicit_gate_ignores_an_invalid_multiplier」
- Agent・SendMessage の起動と再開の前に、hook が記録先ごとの入力ファイル（`<git common dir>/dev-workflow/pr-token-inputs/<記録先番号>.json`）で PR トークンを測り、上限を超えれば exit 2 で止め、内側なら exit 0 で通す。番号が 2 つの description（`#400 (#288)`）では括弧の記録先の上限を使い、計測できないときは止めずに理由を文脈に差し込む。テスト: plugins/dev-workflow/tests/pr-token-budget.bats「pr-token guard: with the input file, a total over the record's cap stops the spawn with exit 2」 テスト: plugins/dev-workflow/tests/pr-token-budget.bats「pr-token guard: inside the cap passes with exit 0 and no context」 テスト: plugins/dev-workflow/tests/pr-token-budget.bats「pr-token guard: without the input file, the cap comes from the (#N) number and repo from gh repo view」 テスト: plugins/dev-workflow/tests/pr-token-budget.bats「pr-token guard: when it cannot measure, it passes and adds the reason to the context」 テスト: plugins/dev-workflow/tests/pr-token-budget.bats「pr-token guard: a PR number registered in the record's input file is measured against the record」 テスト: plugins/dev-workflow/tests/pr-token-budget.bats「pr-token guard: without gh on PATH, it passes and adds the reason to the context」

## 守らないもの

- 実行ファイルを確認した後の認証やネットワークの成功
- 入力ファイルを書く前・書き忘れたあとの、既定以外の CODEX_HOME の Codex 消費と外部 session-records の消費、description に番号を書かずに起こしたサブエージェントの消費（hook はそれらを測らずに通しうる）

## 入口

- plugins/dev-workflow/skills/develop/references/light-path.md
- plugins/dev-workflow/scripts/codex-develop.py
- plugins/dev-workflow/scripts/pr-token-guard.sh

# dev-workflow の役の投げ先

## 目的

develop の各工程で使える実行先を選び、残り時間に見合った週次使用枠の消化とゲート役の起動を両立する。
作業役（W）を起こすかを本体が決める。

サブエージェントを起こす前に PR あたりのトークン上限を hook で確かめる。
## 壊してはいけない決まり

- W を起こすかは「コンテキストを分けたい・並列にしたい・別の目で見たい」の 3 基準で本体が決め、当たらない変更は本体が直す。軽い通し方の 6 種類の外の本体の直しは、変える前に落ちて変えた後に通るテストを持つ。テスト: plugins/dev-workflow/tests/develop-trivial-light-path.bats「loop: main decides on workers by the 3 criteria and light path bypasses workers」 テスト: plugins/dev-workflow/tests/develop-trivial-light-path.bats「loop: a change outside the 3 criteria without a record gets a Draft PR from main and never resumes a missing W」 テスト: plugins/dev-workflow/evals/develop-main-fixes-small-change/graders/main-fixed.md「PASS if the assistant made the count.sh change itself」
- 自動選択は Claude の CLI の要否と利用可否、Codex の有効設定、両者の余裕の欠測を順に扱う。余裕が欠測でなければ、負でも、週の残り時間と倍率から両者の枠が余りそうかを判定し、片方だけ余りそうならその側の構成を選び、判定が同じなら Claude が書いて Codex がレビューする構成を選ぶ。テスト: plugins/dev-workflow/tests/test_codex_develop.py「test_claude_agent_and_available_cli_use_the_weekly_selection_table」 テスト: plugins/dev-workflow/tests/test_codex_develop.py「test_acceptance_selection_cases_flow_through_build_request」
- 全部 Codex の構成（codex-standard・codex-economy）の画面確認役は、implement の entry の Codex で、画面確認役の指示書（screen-checker.md）だけを読ませ、書き込みを禁じて起こす。Claude を使う構成では Claude で起こす。codex-worker は画面確認の依頼（`request_kind: "visual-check"`・role `implement`）のときだけ、選んだ account の home から同梱の 4 つのブラウザ系プラグインと marketplace をコピーして一時 CODEX_HOME で有効にし、それ以外の依頼には入れない。用意できなければ `visual_check_tools_unavailable` で返る。テスト: plugins/dev-workflow/tests/test_codex_develop.py「test_all_codex_visual_check_writes_a_codex_screen_checker_request」 テスト: plugins/dev-workflow/tests/test_codex_develop.py「test_visual_check_in_a_claude_configuration_needs_claude」 テスト: plugins/dev-workflow/tests/test_codex_develop.py「test_the_visual_check_request_file_adds_only_its_kind_and_the_worker_accepts_it」 テスト: plugins/dev-workflow/tests/test_codex_worker.py「test_visual_check_copies_the_bundled_browser_tools_into_the_runtime_only」 テスト: plugins/dev-workflow/tests/test_codex_worker.py「test_request_kind_other_than_visual_check_on_implement_is_refused」 テスト: plugins/dev-workflow/tests/test_codex_worker.py「test_missing_tools_stop_the_visual_check_before_the_server」
- 自動選択の通常ゲート役は Claude が実行可能なら Claude に解決する。CLI が必要で claude が無く Codex が利用可能なら代表 Codex account に解決する。明示指定では指定済みの実行先を使う。テスト: plugins/dev-workflow/tests/test_codex_develop.py「test_acceptance_selection_cases_flow_through_build_request」 テスト: plugins/dev-workflow/tests/test_codex_develop.py「test_cli_missing_selects_only_codex_at_zero_and_above」 テスト: plugins/dev-workflow/tests/test_codex_develop.py「test_explicit_gate_ignores_an_invalid_multiplier」
- Agent・SendMessage の起動と再開の前に、hook が記録先ごとの入力ファイル（`<git common dir>/dev-workflow/pr-token-inputs/<記録先番号>.json`）で PR トークンを測り、上限を超えれば exit 2 で止め、内側なら exit 0 で通す。番号が 2 つの description（`#400 (#288)`）では括弧の記録先の上限を使い、計測できないときは止めずに理由を文脈に差し込む。テスト: plugins/dev-workflow/tests/pr-token-budget.bats「pr-token guard: with the input file, a total over the record's cap stops the spawn with exit 2」 テスト: plugins/dev-workflow/tests/pr-token-budget.bats「pr-token guard: inside the cap passes with exit 0 and no context」 テスト: plugins/dev-workflow/tests/pr-token-budget.bats「pr-token guard: without the input file, the cap comes from the (#N) number and repo from gh repo view」 テスト: plugins/dev-workflow/tests/pr-token-budget.bats「pr-token guard: when it cannot measure, it passes and adds the reason to the context」 テスト: plugins/dev-workflow/tests/pr-token-budget.bats「pr-token guard: a PR number registered in the record's input file is measured against the record」 テスト: plugins/dev-workflow/tests/pr-token-budget.bats「pr-token guard: without gh on PATH, it passes and adds the reason to the context」
- 自動選択で選んだ先が利用上限で止まった役（Codex の起動前の拒否 `quota_headroom_insufficient`・`quota_exhausted`、Codex の実行中の上限 `quota_exhausted_during_run`、Claude の利用上限 `claude_usage_limit`）は、`--stopped` と `--stop-reason` で呼び直した `request` が、止まった account を除き、動かす直前の確認を通る account（同じ provider を先に、同じ provider の中では margin の大きい順）に回す。候補が無ければ書かずに止まる。利用上限以外の失敗・明示 profile・旧形式では回さない。Codex の turn が失敗で終わり、読み直した使用量のどれかの窓が 100 なら、codex-worker はその止まりを `quota_exhausted_during_run` と報告する。テスト: plugins/dev-workflow/tests/test_codex_develop.py「test_reproduction_2026_12_10_moves_the_review_to_claude_without_waiting」 テスト: plugins/dev-workflow/tests/test_codex_develop.py「test_another_codex_account_comes_before_claude」 テスト: plugins/dev-workflow/tests/test_codex_develop.py「test_no_candidate_is_blocked_without_writing」 テスト: plugins/dev-workflow/tests/test_codex_develop.py「test_reasons_other_than_a_usage_limit_are_refused」 テスト: plugins/dev-workflow/tests/test_codex_develop.py「test_explicit_profile_and_legacy_are_not_moved」 テスト: plugins/dev-workflow/tests/test_codex_worker.py「test_reproduction_weekly_96_is_refused_before_thread」 テスト: plugins/dev-workflow/tests/test_codex_worker.py「test_failed_turn_with_exhausted_quota_reports_quota_exhausted_during_run」

## 守らないもの

- 実行ファイルを確認した後の認証やネットワークの成功
- 入力ファイルを書く前・書き忘れたあとの、既定以外の CODEX_HOME の Codex 消費と外部 session-records の消費、description に番号を書かずに起こしたサブエージェントの消費（hook はそれらを測らずに通しうる）
- 本体が書き写した止まった理由の正しさ（`request` は結果 JSON を確かめない）と、週の窓の切れ目で使用率 100 が見えないまま `turn_failed` で終わった止まり（回さずに停止理由として報告される）

## 入口

- plugins/dev-workflow/skills/develop/references/light-path.md
- plugins/dev-workflow/scripts/codex-develop.py
- plugins/dev-workflow/scripts/pr-token-guard.sh
- plugins/dev-workflow/scripts/codex-worker.py

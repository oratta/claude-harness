# dev-workflow の役の投げ先

## 目的

develop の各工程で使える実行先を選び、残り時間に見合った週次使用枠の消化とゲート役の起動を両立する。

## 壊してはいけない決まり

- 自動選択は Claude の CLI の要否と利用可否、Codex の有効設定、両者の余裕の負値と欠測を順に扱う。両者の余裕が 0 以上なら、週の残り時間と倍率から両者の枠が余りそうかを判定し、片方だけ余りそうならその側の構成を選び、判定が同じなら Claude が書いて Codex がレビューする構成を選ぶ。テスト: plugins/dev-workflow/tests/test_codex_develop.py「test_claude_agent_and_available_cli_use_the_weekly_selection_table」 テスト: plugins/dev-workflow/tests/test_codex_develop.py「test_acceptance_selection_cases_flow_through_build_request」
- 自動選択の通常ゲート役は Claude が実行可能なら Claude に解決する。CLI が必要で claude が無く Codex が利用可能なら代表 Codex account に解決する。明示指定では指定済みの実行先を使う。テスト: plugins/dev-workflow/tests/test_codex_develop.py「test_acceptance_selection_cases_flow_through_build_request」 テスト: plugins/dev-workflow/tests/test_codex_develop.py「test_cli_missing_selects_only_codex_at_zero_and_above」 テスト: plugins/dev-workflow/tests/test_codex_develop.py「test_explicit_gate_ignores_an_invalid_multiplier」

## 守らないもの

- 実行ファイルを確認した後の認証やネットワークの成功

## 入口

- plugins/dev-workflow/scripts/codex-develop.py

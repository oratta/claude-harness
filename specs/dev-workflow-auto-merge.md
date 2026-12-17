# dev-workflow の auto-merge の聖域

## 目的

エージェントが自分の縛り（権限の設定・ガードの hooks・マージの条件）を緩める変更を自分でマージに通さないよう、その場所に触れる PR だけを人のマージに回し、指示文・スキル・手順書だけの PR は自動でマージするための決まり。

## 壊してはいけない決まり

- テンプレートの既定の SACRED は `.github/workflows/`・`.claude/settings*.json`・`.claude/hooks/` に一致し、`CLAUDE.md`・`docs/agent-loop*`・`.claude/skills/` に一致しない。テスト: plugins/dev-workflow/tests/automerge-templates.bats「self-test: bundled attack-reproduction suite passes against the template tree」
- harness の SACRED は CLAUDE.md・`rules/`・`docs/agent-loop*`・`.claude/skills/` だけの差分に一致せず、`.github/workflows/auto-merge.yml`・`plugins/dev-workflow/scripts/git-destructive-guard.sh`・`.claude/settings.json`・`tests/injection-budget.bats` に一致する。テスト: plugins/dev-workflow/tests/automerge-templates.bats「sacred: deployed workflow matches only agent-authority and merge-condition paths」
- 聖域とマージ条件の判定は大文字小文字を区別しない（`.claude/Settings.json`・`.Claude/hooks/x.sh` も聖域）。テスト: plugins/dev-workflow/tests/automerge-templates.bats「sacred: deployed workflow matches only agent-authority and merge-condition paths」 テスト: plugins/dev-workflow/tests/automerge-templates.bats「self-test: bundled attack-reproduction suite passes against the template tree」

## 守らないもの

- 指示文（CLAUDE.md・rules/・スキル・コマンド）の書き換えや、その frontmatter（`allowed-tools`・`tools:`・`hooks:`・`permissionMode`）で振る舞いや権限を変える経路（PR レビューで見る。`permissions.deny` と PreToolUse のガードの hooks が先に効く）
- `.mcp.json`（未決）

## 入口

- plugins/dev-workflow/templates/auto-merge/.github/workflows/auto-merge.yml
- .github/workflows/auto-merge.yml

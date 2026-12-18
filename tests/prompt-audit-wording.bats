#!/usr/bin/env bats
# 常時注入のルール・CLAUDE.md・OpenSpec の archive 手順が実装と食い違わないことを確かめる（#2088）。
# `openspec update` は .claude/skills と .claude/commands/opsx を上書きして model の指定を消すので、
# 上書きされたら下の 2 件目が落ちる。そのときは model: "sonnet" を書き戻す。

ROOT="${BATS_TEST_DIRNAME}/.."

@test "rules and model-tiers do not say an unset FABLE_BUDGET_MODE is treated as conserve" {
  run grep -nE '未設定(時)?は `?conserve`? 扱い' \
    "$ROOT/rules/subagent-model-selection.md" \
    "$ROOT/plugins/dev-workflow/references/model-tiers.md" \
    "$ROOT/generated/codex/AGENTS.md"
  [ "$status" -eq 1 ]
}

@test "openspec archive spawns its sync subagent with an explicit model" {
  for f in .claude/skills/openspec-archive-change/SKILL.md .claude/commands/opsx/archive.md; do
    grep -q 'subagent_type: "general-purpose", model: "sonnet"' "$ROOT/$f" || { echo "$f"; return 1; }
  done
}

@test "CLAUDE.md, AGENTS.md and plugin-editing point at the directory sync.sh links rules into" {
  grep -qF 'PUB_DST="$CLAUDE_DIR/rules/claude-harness"' "$ROOT/scripts/sync.sh"
  for f in CLAUDE.md AGENTS.md rules/plugin-editing.md; do
    grep -qF '~/.claude/rules/claude-harness/' "$ROOT/$f" || { echo "$f"; return 1; }
    run grep -nE '~/\.claude/rules/(\*|[a-z0-9-]+\.md)' "$ROOT/$f"
    [ "$status" -eq 1 ] || { echo "$f: $output"; return 1; }
  done
}

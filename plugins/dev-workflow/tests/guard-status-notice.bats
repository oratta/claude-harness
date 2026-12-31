#!/usr/bin/env bats
# 守りが設定で切れていることを、セッションの開始時に知らせる hook（issue #2347）

setup() {
  PLUGINS="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"
  HOOK="${PLUGINS}/dev-workflow/hooks/guard-status-notice.sh"
  T="$(cd "$BATS_TEST_TMPDIR" && pwd -P)"
  # 実行者の設定・git の設定・守りを切る変数を持ち込まない
  local v
  for v in $(compgen -e | grep -E '^(DEV_WORKFLOW_|GIT_|CLAUDE_|INFRA_GUARD|WORKTREE_|CAPABILITY_|PREPUSH_|DEVELOP_ROLE)'); do unset "$v"; done
  export HOME="$T/home" GIT_CONFIG_NOSYSTEM=1 CLAUDE_PROJECT_DIR="$T/repo"
  mkdir -p "$HOME/.claude/plugins" "$HOME/.githooks" "$T/repo/.claude"
  git init -q "$T/repo"
  # 全部効いている状態から始める
  push_hook "$HOME/.githooks"
  git config --global core.hooksPath '~/.githooks'
  plugin worktree@oratta-claude-harness user hooks
  plugin infra@oratta-claude-harness user hooks
  settings "$HOME/.claude/settings.json" worktree@oratta-claude-harness=true infra@oratta-claude-harness=true
}

# push_hook <ディレクトリ> — 配布する実物（push-guard-setup の SKILL.md のテンプレート）を置く
push_hook() {
  awk '/^```sh$/ {on = 1; next} on && /^```$/ {exit} on' "$PLUGINS/dev-workflow/skills/push-guard-setup/SKILL.md" >"$1/pre-push"
  chmod +x "$1/pre-push"
}

# settings <ファイル> <プラグイン=true|false>...
settings() {
  python3 -c 'import json, sys
json.dump({"enabledPlugins": {k: v == "true" for k, v in (a.split("=") for a in sys.argv[2:])}}, open(sys.argv[1], "w"))' "$@"
}

# plugin <プラグイン> <scope> <hooks|none> [projectPath] — 入れたことにする
plugin() {
  mkdir -p "$T/cache/$1"
  [ "$3" = none ] || { mkdir -p "$T/cache/$1/hooks" && echo '{}' >"$T/cache/$1/hooks/hooks.json"; }
  python3 -c 'import json, os, sys
path, key, scope, install, project = sys.argv[1:]
d = json.load(open(path)) if os.path.exists(path) else {"version": 2, "plugins": {}}
entry = {"scope": scope, "installPath": install}
if project: entry["projectPath"] = project
d["plugins"][key] = [entry]
json.dump(d, open(path, "w"))' "$HOME/.claude/plugins/installed_plugins.json" "$1" "$2" "$T/cache/$1" "${4:-}"
}

silent() {
  run "$@" "$HOOK"
  [ "$status" -eq 0 ] && [ -z "$output" ] || { echo "not silent: [$status] $output"; return 1; }
}

# told <含む語>... -- [env の引数...] — 終了コード 0 と、語を全部含む 1 行の systemMessage
told() {
  local words=()
  while [ "$1" != -- ]; do words+=("$1"); shift; done
  shift
  run env "$@" "$HOOK"
  [ "$status" -eq 0 ] || { echo "status=$status $output"; return 1; }
  printf '%s' "$output" | python3 -c 'import json, sys
d = json.load(sys.stdin)
m = d["systemMessage"]
assert list(d) == ["systemMessage"], d
assert m.startswith("[dev-workflow guard-status-notice] 効いていない: ") and "\n" not in m, m
missing = [w for w in sys.argv[1:] if w not in m]
assert not missing, (missing, m)' "${words[@]}"
}

@test "silent: every guard works, inside and outside a repository" {
  silent env
  mkdir -p "$T/plain"
  silent env CLAUDE_PROJECT_DIR="$T/plain"
}

@test "plugin: a disabled plugin with hooks is told, in user, project and local settings" {
  settings "$HOME/.claude/settings.json" worktree@oratta-claude-harness=true infra@oratta-claude-harness=false
  told "プラグイン infra の hook" "claude plugin enable infra@oratta-claude-harness" --
  settings "$HOME/.claude/settings.json" worktree@oratta-claude-harness=true infra@oratta-claude-harness=true
  settings "$T/repo/.claude/settings.json" infra@oratta-claude-harness=false
  told "プラグイン infra の hook" --
  # 優先される設定で有効に戻すと、知らせない
  settings "$T/repo/.claude/settings.local.json" infra@oratta-claude-harness=true
  silent env
  settings "$T/repo/.claude/settings.local.json" worktree@oratta-claude-harness=false
  told "プラグイン worktree の hook" --
}

@test "plugin: the local settings are read at the repository root, from a subdirectory and a worktree" {
  mkdir -p "$T/repo/sub"
  git -C "$T/repo" -c user.name=t -c user.email=t@example.com -c commit.gpgsign=false commit -q --allow-empty -m init
  git -C "$T/repo" worktree add -q "$T/wt"
  silent env CLAUDE_PROJECT_DIR="$T/repo/sub"
  settings "$T/repo/.claude/settings.local.json" infra@oratta-claude-harness=false
  told "プラグイン infra の hook" -- CLAUDE_PROJECT_DIR="$T/repo/sub"
  told "プラグイン infra の hook" -- CLAUDE_PROJECT_DIR="$T/wt"
}

@test "plugin: an install in this project (project or local scope) is matched from a subdirectory and a worktree" {
  local scope dir
  mkdir -p "$T/repo/sub"
  git -C "$T/repo" -c user.name=t -c user.email=t@example.com -c commit.gpgsign=false commit -q --allow-empty -m init
  git -C "$T/repo" worktree add -q "$T/wt"
  for scope in project local; do
    for dir in "$T/repo" "$T/repo/sub" "$T/wt"; do
      plugin statusline@oratta-claude-harness "$scope" hooks "$T/repo"
      settings "$T/repo/.claude/settings.local.json" statusline@oratta-claude-harness=false
      told "プラグイン statusline の hook" -- CLAUDE_PROJECT_DIR="$dir" || { echo "$scope $dir"; return 1; }
      settings "$T/repo/.claude/settings.local.json" statusline@oratta-claude-harness=true
      silent env CLAUDE_PROJECT_DIR="$dir" || { echo "$scope $dir"; return 1; }
      # 別のプロジェクトに入れたものは、無効でも知らせない
      plugin statusline@oratta-claude-harness "$scope" hooks "$T/elsewhere"
      settings "$T/repo/.claude/settings.local.json" statusline@oratta-claude-harness=false
      silent env CLAUDE_PROJECT_DIR="$dir" || { echo "$scope $dir"; return 1; }
    done
  done
}

@test "plugin: no hooks, another marketplace, another project and not installed stay silent" {
  plugin casting@oratta-claude-harness user none
  plugin other@somewhere user hooks
  plugin statusline@oratta-claude-harness project hooks "$T/elsewhere"
  settings "$HOME/.claude/settings.json" worktree@oratta-claude-harness=true infra@oratta-claude-harness=true \
    casting@oratta-claude-harness=false other@somewhere=false cost-ledger@oratta-claude-harness=false
  silent env
  # このプロジェクトに入れたものが無効なら知らせる
  plugin statusline@oratta-claude-harness project hooks "$T/repo"
  told "プラグイン statusline の hook" --
}

@test "plugin: CLAUDE_CONFIG_DIR is where the settings are read" {
  mkdir -p "$T/config"
  cp -R "$HOME/.claude/plugins" "$T/config/"
  settings "$T/config/settings.json" worktree@oratta-claude-harness=true infra@oratta-claude-harness=false
  told "プラグイン infra の hook" -- CLAUDE_CONFIG_DIR="$T/config"
}

@test "switch: each guard turned off by an environment variable is told; other values are not" {
  # 守りの hook が読む off のスイッチを数え上げ、足し忘れを見つける（cost-ledger のスイッチは守りではない）
  local names name
  names="$(grep -rhoE '\$\{[A-Z_]+:-(on)?\}" = "off"' "$PLUGINS"/*/hooks "$PLUGINS"/*/scripts \
    | grep -oE '[A-Z_]{4,}' | grep -v '^COST_LEDGER_' | sort -u)"
  [ "$(echo "$names" | wc -l)" -ge 9 ]
  for name in $names; do
    told "環境変数 $name=off" -- "$name=off" || { echo "$name"; return 1; }
    silent env "$name=on"
  done
  told "PREPUSH_ALLOW_MERGED=1" -- PREPUSH_ALLOW_MERGED=1
  silent env PREPUSH_ALLOW_MERGED=0
  # 印の付いた役には、git ガードの off が効かない
  silent env DEV_WORKFLOW_GIT_GUARD=off DEVELOP_ROLE=implement
}

@test "model: only the forced replacement is told" {
  told "役ごとのモデルの指定" "haiku" -- CLAUDE_CODE_SUBAGENT_MODEL=haiku CLAUDE_CODE_SUBAGENT_MODEL_FORCE=1
  told "役ごとのモデルの指定" "親の会話のモデル" -- CLAUDE_CODE_SUBAGENT_MODEL_FORCE=true
  told "役ごとのモデルの指定" "親の会話のモデル" -- CLAUDE_CODE_SUBAGENT_MODEL=inherit CLAUDE_CODE_SUBAGENT_MODEL_FORCE=1
  silent env CLAUDE_CODE_SUBAGENT_MODEL=haiku
  silent env CLAUDE_CODE_SUBAGENT_MODEL=haiku CLAUDE_CODE_SUBAGENT_MODEL_FORCE=0
}

@test "push guard: missing, not executable, or another hook is told as not installed" {
  chmod -x "$HOME/.githooks/pre-push"
  told "マージ済みのブランチへの push を止めるガード（未導入" "/dev-workflow:push-guard-setup" --
  printf '#!/bin/sh\n# PREPUSH_ALLOW_MERGED gh pr list\nexit 0\n' >"$HOME/.githooks/pre-push" && chmod +x "$HOME/.githooks/pre-push"
  told "未導入" --
  git config --global --unset core.hooksPath
  told "未導入" --
}

@test "push guard: a repository hooksPath without the guard is told; with the guard it is not" {
  mkdir -p "$T/repo/.husky/_"
  git -C "$T/repo" config core.hooksPath .husky/_
  told "core.hooksPath=.husky/_ が優先されている" --
  push_hook "$T/repo/.husky/_"
  silent env
  # グローバルに無くても、リポジトリ側にあれば効いている
  git config --global --unset core.hooksPath
  silent env
  git -C "$T/repo" config --unset core.hooksPath
  push_hook "$T/repo/.git/hooks"
  silent env
}

@test "push guard: correct installations stay silent (own hook with the guard, relative and spaced paths, an included config)" {
  # 自分の pre-push の後ろにガードを足した形
  { printf '#!/bin/sh\necho mine\n'; tail -n +2 "$HOME/.githooks/pre-push"; } >"$T/own" && cat "$T/own" >"$HOME/.githooks/pre-push"
  silent env
  mkdir -p "$T/repo/sub" "$T/repo/hooks "
  push_hook "$T/repo/hooks "
  git -C "$T/repo" config core.hooksPath 'hooks '
  silent env
  silent env CLAUDE_PROJECT_DIR="$T/repo/sub"
  # グローバルの指定が include の先にあっても、未導入と間違えない
  git config --global --unset core.hooksPath
  git config --file "$T/extra" core.hooksPath '~/.githooks'
  git config --global include.path "$T/extra"
  git -C "$T/repo" config core.hooksPath .husky/_
  told "core.hooksPath=.husky/_ が優先されている" --
  git -C "$T/repo" config --unset core.hooksPath
  silent env
}

@test "push guard: a newline in the path keeps the notice in one line" {
  git -C "$T/repo" config core.hooksPath $'a\nb'
  told 'core.hooksPath=a\nb が優先されている' --
}

@test "several guards are told in one line" {
  git config --global --unset core.hooksPath
  told "INFRA_GUARD=off" "役ごとのモデル" "未導入" -- INFRA_GUARD=off CLAUDE_CODE_SUBAGENT_MODEL_FORCE=1
}

@test "failure: broken settings are told and the other checks go on; no python3 is silent" {
  echo '{broken' >"$HOME/.claude/settings.json"
  told "プラグインの有効・無効の確かめ" "settings.json" "INFRA_GUARD=off" -- INFRA_GUARD=off
  settings "$HOME/.claude/settings.json" worktree@oratta-claude-harness=true infra@oratta-claude-harness=false
  echo '[broken' >>"$T/repo/.git/config"
  told "push のガードの確かめ（OSError: fatal: bad config" "プラグイン infra の hook" --
  [[ "$output" != *未導入* ]] || return 1
  mkdir -p "$T/bin"
  ln -s "$(command -v bash)" "$T/bin/bash"
  silent env PATH="$T/bin" INFRA_GUARD=off
}

@test "hooks.json starts it at startup, resume and clear" {
  python3 - "$PLUGINS/dev-workflow/hooks/hooks.json" <<'PY'
import json, sys
groups = json.load(open(sys.argv[1]))["hooks"]["SessionStart"]
matchers = [g["matcher"] for g in groups for h in g["hooks"] if "/hooks/guard-status-notice.sh" in h["command"]]
assert matchers == ["startup|resume|clear"], matchers
PY
}

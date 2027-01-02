#!/usr/bin/env bats
# 起動部品（tmux / Orca）が子を開く前に呼ぶプラグインの更新（epic-plugin-update.sh）を、
# claude / tmux / orca を PATH 上のスタブにして確かめる。部品はプラグインのキャッシュの中に
# 置いたコピーを走らせる（marketplace はその置き場所から決まる）。

bats_require_minimum_version 1.5.0

setup() {
  export CLAUDE_CONFIG_DIR="${BATS_TEST_TMPDIR}/config"
  export STUB_LOG="${BATS_TEST_TMPDIR}/calls.log"
  PLUGIN_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  SCRIPTS="$CLAUDE_CONFIG_DIR/plugins/cache/mine/dev-workflow/v1/scripts"
  STUB_BIN="${BATS_TEST_TMPDIR}/bin"
  WT="${BATS_TEST_TMPDIR}/wt"
  mkdir -p "$SCRIPTS" "$STUB_BIN" "$WT"
  cp "$PLUGIN_DIR"/scripts/epic-launch-*.sh "$PLUGIN_DIR"/scripts/epic-plugin-update.sh "$SCRIPTS/"
  cat > "$CLAUDE_CONFIG_DIR/plugins/installed_plugins.json" <<'EOF'
{"plugins": {
  "dev-workflow@mine": [{"scope": "user"}],
  "worktree@mine": [{"scope": "user"}],
  "local-only@mine": [{"scope": "project"}],
  "codex@other": [{"scope": "user"}]
}}
EOF
  : > "$STUB_LOG"
  stub claude 'sleep "${CLAUDE_SLEEP:-0}"; echo "claude-end" >> "$STUB_LOG"; echo "boom" ; exit "${CLAUDE_EXIT:-0}"'
  stub tmux 'exit 1'
  stub orca 'case "$*" in "terminal list"*) echo "{\"result\":{\"terminals\":[]}}" ;; *) exit 1 ;; esac'
  export PATH="$STUB_BIN:$PATH" EPIC_DISPATCH_READY_TIMEOUT_MS=1000
  unset EPIC_DISPATCH_CHILD_CLI EPIC_PLUGIN_UPDATE_TIMEOUT
}

stub() {
  printf '#!/bin/bash\necho "%s $*" >> "$STUB_LOG"\n%s\n' "$1" "$2" > "$STUB_BIN/$1"
  chmod +x "$STUB_BIN/$1"
}

updates() { grep '^claude ' "$STUB_LOG"; }

EXPECTED="claude plugin marketplace update mine
claude plugin update dev-workflow@mine --scope user
claude plugin update worktree@mine --scope user"

# 更新が 1 回だけ、起動先（tmux new-window / orca terminal create）を開く前に呼ばれた
assert_updated_before() {
  [ "$(updates)" = "$EXPECTED" ]
  local last_update first_open
  last_update="$(grep -n '^claude ' "$STUB_LOG" | tail -n 1 | cut -d: -f1)"
  first_open="$(grep -n -- "$1" "$STUB_LOG" | head -n 1 | cut -d: -f1)"
  [ "$last_update" -lt "$first_open" ]
}

@test "tmux start updates only user-scope plugins of the same marketplace before opening the child and adds nothing to stdout" { # tmux の start は子を開く前に 同じ marketplace の user スコープのプラグインだけを更新し stdout に足さない
  run --separate-stderr bash "$SCRIPTS/epic-launch-tmux.sh" start "$WT" claude prompt '#1'
  [ "$output" = "failed terminal" ]
  assert_updated_before '^tmux new-window'
}

@test "tmux deliver that relaunches the child updates too" { # tmux の起動し直す deliver も更新する
  stub tmux '[ "$1" = list-panes ] && exit 0; exit 1'
  run bash "$SCRIPTS/epic-launch-tmux.sh" deliver "$WT" 1 text claude prompt
  assert_updated_before '^tmux new-window'
}

@test "Orca start and relaunching deliver update before opening the child" { # Orca の start と起動し直す deliver は子を開く前に更新する
  run bash "$SCRIPTS/epic-launch-orca.sh" start "$WT" claude prompt '#1'
  assert_updated_before '^orca terminal create'
  : > "$STUB_LOG"
  run bash "$SCRIPTS/epic-launch-orca.sh" deliver "$WT" 1 text claude prompt
  assert_updated_before '^orca terminal create'
}

@test "a non-zero update still launches the child and leaves the failure on stderr" { # 更新が非 0 でも起動へ進み 失敗が stderr に残る
  CLAUDE_EXIT=1 run --separate-stderr bash "$SCRIPTS/epic-launch-tmux.sh" start "$WT" claude prompt '#1'
  [ "$output" = "failed terminal" ]
  [[ "$stderr" == *"plugin update failed (the child is started anyway): claude plugin marketplace update mine: exit 1 boom"* ]] || return 1
  grep -q '^tmux new-window' "$STUB_LOG"
}

@test "a timed-out update still launches the child and leaves the failure on stderr" { # 更新が時間切れでも起動へ進み 失敗が stderr に残る
  CLAUDE_SLEEP=30 EPIC_PLUGIN_UPDATE_TIMEOUT=1 run --separate-stderr bash "$SCRIPTS/epic-launch-tmux.sh" start "$WT" claude prompt '#1'
  [[ "$stderr" == *"claude plugin marketplace update mine timed out"* ]] || return 1
  grep -q '^tmux new-window' "$STUB_LOG"
}

@test "concurrent calls do not overlap updates" { # 同時に呼んでも更新は重ならない
  export CLAUDE_SLEEP=0.3
  bash "$SCRIPTS/epic-plugin-update.sh" & bash "$SCRIPTS/epic-plugin-update.sh" & wait
  # 呼び出しの開始と終了が交互に並ぶ
  [ "$(awk '{ print ($1 == "claude") ? "s" : "e" }' "$STUB_LOG" | tr -d '\n')" = "sesesesesese" ]
}

@test "does nothing when run outside the cache or when the child is Codex" { # キャッシュの外から読まれたときと子が Codex のときは何もしない
  run bash "$PLUGIN_DIR/scripts/epic-plugin-update.sh"
  [ "$status" -eq 0 ]
  EPIC_DISPATCH_CHILD_CLI=codex run bash "$SCRIPTS/epic-plugin-update.sh"
  [ "$status" -eq 0 ]
  [ ! -s "$STUB_LOG" ]
}

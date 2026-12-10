#!/usr/bin/env bash
# scratch repo が実行者のグローバル git 設定（commit の署名の強制・グローバルの hook）を継承して
# 落ちないように固定する（issue #147）。commit する scratch repo を作る bats の setup() から呼ぶ。
#
# GIT_CONFIG_COUNT / KEY / VALUE は `git -c` を環境変数で渡す形で、設定ファイルより優先される。
# clone した先や、テスト対象のスクリプトが呼ぶ git にも効く。実行者の設定ファイルは書き換えない。
# hooksPath や .git/hooks の振る舞いそのものを調べるテストからは呼ばない（hook が動かなくなる）。
git_isolate_config() {
  local hooks="${BATS_RUN_TMPDIR:?}/git-no-hooks" n="${GIT_CONFIG_COUNT:-0}"
  mkdir -p "$hooks"
  export "GIT_CONFIG_KEY_$n=commit.gpgsign" "GIT_CONFIG_VALUE_$n=false"
  n=$((n + 1))
  export "GIT_CONFIG_KEY_$n=core.hooksPath" "GIT_CONFIG_VALUE_$n=$hooks"
  export GIT_CONFIG_COUNT=$((n + 1))
}

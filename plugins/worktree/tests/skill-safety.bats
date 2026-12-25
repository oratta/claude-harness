#!/usr/bin/env bats
#
# worktree の SKILL.md の検査。無人モードの稼働シグナルのガード（#77）と、
# wt-setup の frontmatter の context / background（#707）。

load "$(dirname "$BATS_TEST_FILENAME")/helper.bash"

setup() {
  # 文面検査の正規表現（[^。]* など）は多バイトを 1 文字として数える UTF-8 ロケールが前提。
  # LANG 未設定（C ロケール）だと [^。] が日本語の文字を構成するバイトを除外して空振りする（#662）
  export LC_ALL=C.UTF-8
  wt_setup_paths
}

wt_setup_frontmatter() {
  awk 'NR==1 && $0=="---" {in_fm=1; next} in_fm && $0=="---" {exit} in_fm {print}' "$WT_SETUP_SKILL"
}

# --- issue #87: unattended mode must not enter the Pass 2 interactive branch ---

@test "skill: unattended mode still honours the active-session guard (#77)" {
  # #87 は #77 をブロッカーとして待っていた。無人モードでガードが緩むと意味がない。
  grep -q '禁則 3（稼働シグナル）のガードを\*\*無人だからといって緩めてはならない\*\*' "$WT_CLEAN_SKILL"
}

@test "skill: wt-setup frontmatter specifies background when context is fork (#707)" {
  fm="$(wt_setup_frontmatter)"
  [ -n "$fm" ]
  if printf '%s\n' "$fm" | grep -q '^context: fork$'; then
    printf '%s\n' "$fm" | grep -Eq '^background: (true|false)$'
  fi
}

@test "skill: wt-setup frontmatter sets background false because callers wait for completion (#707)" {
  wt_setup_frontmatter | grep -q '^background: false$'
}

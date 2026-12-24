#!/usr/bin/env bats
#
# wt-clean の SKILL.md から診断・対象リポジトリの解決・ロック・LLM 退避のコード片を抜き出し、
# 偽の gh と一時リポジトリで実行する。消したら戻せないものを「消してよい」と判定しないことを見る。
# どの分岐へ進むか（文で書いてある手順）は evals/wt-clean-unattended-holds が見る。

load "$(dirname "$BATS_TEST_FILENAME")/helper.bash"
load ../../../tests/lib/git-isolate

setup() {
  git_isolate_config
  wt_setup_paths
  export GH_DIR="$BATS_TEST_TMPDIR/gh" HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$GH_DIR" "$HOME" "$BATS_TEST_TMPDIR/bin"
  # 偽の gh: --state ごとの JSON に --jq を当てて返す。fail があれば失敗する。呼ばれた場所を残す
  cat >"$BATS_TEST_TMPDIR/bin/gh" <<'GH'
#!/usr/bin/env bash
pwd -P >>"$GH_DIR/cwd"
[ ! -e "$GH_DIR/fail" ] || exit 1
while [ $# -gt 0 ]; do
  case "$1" in --state) state=$2; shift ;; --jq) q=$2; shift ;; esac
  shift
done
jq -r "$q" "$GH_DIR/$state.json"
GH
  chmod +x "$BATS_TEST_TMPDIR/bin/gh"
  PATH="$BATS_TEST_TMPDIR/bin:$PATH"
  echo '[]' >"$GH_DIR/open.json"
  echo '[]' >"$GH_DIR/merged.json"

  # パスに空白を入れる（空白区切りの解析に戻ると落ちる）
  REPO="$(wt_make_repo 'main repo')"
  REPO="$(cd "$REPO" && pwd -P)"
  git -C "$REPO" branch -M main
  git -C "$REPO" remote add origin https://github.com/o/r.git
  WT="$BATS_TEST_TMPDIR/wt dir"
  git -C "$REPO" worktree add -q -b feat "$WT"
  echo note >"$WT/note.md"
  git -C "$WT" add -A
  git -C "$WT" commit -qm note
}

# 使えるシェルの名前（zsh が無い環境では bash だけ）
shells() { echo bash; command -v zsh >/dev/null 2>&1 && echo zsh; return 0; }

# SKILL.md の bash のコード片のうち、行 $1（正規表現）を含む最初のものを出す
block() {
  awk -v re="$1" '
    /^[[:space:]]*```bash$/ { on=1; buf=""; hit=0; next }
    on && /^[[:space:]]*```$/ { if (hit) { printf "%s", buf; exit } on=0; next }
    on { buf = buf $0 "\n"; if ($0 ~ re) hit=1 }
  ' "$WT_CLEAN_SKILL"
}

# 診断の全部を $1 のシェルで、対象と別の場所から実行し、分類に使う値を出す
diagnose() {
  local s="$BATS_TEST_TMPDIR/diag.sh" re
  : >"$s"
  for re in '^abs_path[(]' '^classify_dirty[(]' '^detect_active_procs_under[(]' '^MERGED=' '^SQUASHED=""'; do
    block "$re" >"$s.part"
    [ -s "$s.part" ] || { echo "コード片が無い: $re"; return 1; }
    cat "$s.part" >>"$s"
  done
  (cd / && MAIN_REPO="$REPO" MAIN_BRANCH=main BRANCH_NAME=feat WT="$WT" "$1" -c '
    lsof() { [ -z "${LSOF_PID:-}" ] || printf "COMMAND PID\nx %s\n" "$LSOF_PID"; }
    . "$1"
    echo "merged=[$SQUASHED] reason=[$NOT_MERGED_REASON] signal=[$ACTIVE_SIGNAL] dirty=[$EFFECTIVE_DIRTY] harmless=[$HARMLESS_DIRTY]"' _ "$s")
}

# どのシェルでも、診断の結果が $1（glob）に当たること
assert_diagnosis() {
  local sh out
  for sh in $(shells); do
    out="$(diagnose "$sh")" || { echo "$sh: $out"; return 1; }
    # shellcheck disable=SC2053
    [[ "$out" == $1 ]] || { echo "$sh: $out"; return 1; }
  done
}

squash_into_main() {
  git -C "$REPO" merge -q --squash feat >/dev/null
  git -C "$REPO" commit -qm squash
}

@test "diagnosis: a squash-merged branch with no open PR is merged" {
  squash_into_main
  assert_diagnosis '*merged=\[squash*signal=\[\] dirty=\[\]*'
  # gh は対象のリポジトリの中で呼ばれる（cwd のリポジトリの PR を見ない）
  [ "$(sort -u "$GH_DIR/cwd")" = "$REPO" ]
}

@test "diagnosis: an open PR keeps the branch unmerged even when the trees are equal" {
  squash_into_main
  echo '[{"number":7}]' >"$GH_DIR/open.json"
  assert_diagnosis '*merged=\[\] reason=\[PR が OPEN*'
}

@test "diagnosis: a failing gh keeps the branch unmerged even when the trees are equal" {
  squash_into_main
  touch "$GH_DIR/fail"
  assert_diagnosis '*merged=\[\] reason=\[PR 状態を確認できない*'
}

@test "diagnosis: a markdown-only difference is not merged" {
  assert_diagnosis '*merged=\[\] reason=\[自動削除の十分条件なし (tree=different*'
}

@test "diagnosis: a merged PR counts only when its headRefOid is the branch tip" {
  printf '[{"number":8,"headRefOid":"%s"}]' "$(git -C "$REPO" rev-parse main)" >"$GH_DIR/merged.json"
  assert_diagnosis '*merged=\[\] reason=\[自動削除の十分条件なし*'
  printf '[{"number":8,"headRefOid":"%s"}]' "$(git -C "$REPO" rev-parse feat)" >"$GH_DIR/merged.json"
  assert_diagnosis '*merged=\[squash*#8*'
}

@test "diagnosis: a lockfile-only change is harmless but does not hide a lock; another file stays dirty" {
  echo '{}' >"$WT/package-lock.json"
  git -C "$REPO" worktree lock --reason 'agent session' "$WT"
  assert_diagnosis '*signal=\[*agent session*\] dirty=\[\] harmless=\[dirty=lockfile*'
  echo x >"$WT/app.ts"
  assert_diagnosis '*dirty=\[*app.ts*\] harmless=\[\]*'
}

@test "diagnosis: a running process alone, or a recent session log alone, is a signal on a merged worktree" {
  local log
  squash_into_main
  sleep 60 3>&- &
  export LSOF_PID=$!
  assert_diagnosis "*merged=\[squash*signal=\[稼働中プロセス: $LSOF_PID(sleep)\] dirty=\[\]*" || { kill "$LSOF_PID"; return 1; }
  kill "$LSOF_PID"
  unset LSOF_PID
  log="$HOME/.claude/projects/$(cd "$WT" && pwd -P | sed 's/[^a-zA-Z0-9]/-/g')"
  mkdir -p "$log"
  echo '{}' >"$log/ab12.jsonl"
  assert_diagnosis '*merged=\[squash*signal=\[直近セッションログ: *ab12.jsonl*\] dirty=\[\]*'
}

@test "lock: an unreadable lock state is a signal and stops the unlock; an unlock happens only for a locked worktree" {
  local s="$BATS_TEST_TMPDIR/lock.sh" sh
  { block '^abs_path[(]'; block '^detect_worktree_lock[(]'; block '^unlock_if_locked[(]'; } >"$s"
  for sh in $(shells); do
    git -C "$REPO" worktree lock "$WT"
    MAIN_REPO="$REPO" run "$sh" -c '. "$1"; unlock_if_locked "$2"' _ "$s" "$WT"
    [ "$status" -eq 0 ]
    [ ! -e "$(git -C "$WT" rev-parse --absolute-git-dir)/locked" ]
    MAIN_REPO="$REPO" run "$sh" -c '. "$1"; detect_worktree_lock "$2"' _ "$s" "$BATS_TEST_TMPDIR/none"
    [[ "$output" == *ロック状態不明* ]] || return 1
    MAIN_REPO="$REPO" run "$sh" -c '. "$1"; unlock_if_locked "$2"' _ "$s" "$BATS_TEST_TMPDIR/none"
    [ "$status" -ne 0 ]
  done
}

@test "lock: a failed unlock never reaches git worktree remove" {
  local dir="$BATS_TEST_TMPDIR/blocks" log="$BATS_TEST_TMPDIR/git.log" b n=0
  mkdir -p "$dir"
  awk -v dir="$dir" '
    /^[[:space:]]*```bash$/ { on=1; buf=""; hit=0; next }
    on && /^[[:space:]]*```$/ { if (hit) printf "%s", buf > (dir "/" ++n ".sh"); on=0; next }
    on { buf = buf $0 "\n"; if ($0 ~ /^[[:space:]]*unlock_if_locked "/) hit=1 }
  ' "$WT_CLEAN_SKILL"
  for b in "$dir"/*.sh; do
    : >"$log"
    run bash -c 'LOG="$1"; git() { echo "$*" >>"$LOG"; }
      kill_devserver_under() { return 0; }; unlock_if_locked() { return 1; }
      WT=/x MAIN_REPO=/y BRANCH_NAME=b; . "$2"' _ "$log" "$b"
    [ "$status" -ne 0 ]
    [ ! -s "$log" ]
    n=$((n+1))
  done
  [ "$n" -ge 3 ]
}

@test "repo resolution: the extracted blocks pick the main worktree and refuse a wrong place" {
  local s="$BATS_TEST_TMPDIR/repo.sh" plain="$BATS_TEST_TMPDIR/plain" sh r w
  # この片の awk はパスの空白で切れるので、空白の無いリポジトリで見る
  r="$(cd "$(wt_make_repo plainrepo)" && pwd -P)"
  w="$BATS_TEST_TMPDIR/plainwt"
  git -C "$r" worktree add -q -b other "$w"
  mkdir -p "$plain"
  { block '^abs_path[(]'; block '^REPO_ARG='; block 'REPO_OPT_GIVEN'; echo 'echo "MAIN=$MAIN_REPO"'; } >"$s"
  for sh in $(shells); do
    # --repo に worktree を渡すとメイン側になる（cwd は無関係の場所）
    run env -C "$plain" REPO_OPT_GIVEN=1 REPO_ARG="$w" "$sh" "$s"
    [ "$status" -eq 0 ]
    [[ "$output" == *"MAIN=$r" ]] || return 1
    # git リポジトリでない場所と、--repo なしの worktree の中では止まる
    run env -C "$plain" GIT_CEILING_DIRECTORIES="$BATS_TEST_TMPDIR" "$sh" "$s"
    [ "$status" -ne 0 ]
    run env -C "$w" "$sh" "$s"
    [ "$status" -ne 0 ]
    run env -C "$r" "$sh" "$s"
    [ "$status" -eq 0 ]
  done
}

@test "LLM backup: the counts agree only when every file arrives non-empty" {
  local s="$BATS_TEST_TMPDIR/llm.sh"
  block '^SRC_COUNT=' >"$s"
  echo 'echo "$SRC_COUNT/$OK_COUNT"' >>"$s"
  mkdir "$WT/LLM"
  echo a >"$WT/LLM/a.md"
  MAIN_REPO="$REPO" WT="$WT" run bash "$s"
  [ "$output" = 1/1 ]
  [ -s "$REPO/LLM/a.md" ]
  : >"$WT/LLM/empty.md"
  MAIN_REPO="$REPO" WT="$WT" run bash "$s"
  [ "$output" = 2/1 ]
}

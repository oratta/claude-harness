#!/usr/bin/env bats
#
# Tests for change wt-clean-devserver-kill.
# spec: wt-clean-devserver-cleanup.
#
# Guards that `git worktree remove` is never called without first stopping
# any dev-server process left running under the worktree path (issue #39:
# a `next dev` process tree survived 2+ days after `wt-clean` removed its
# worktree, causing a rebuild loop that exhausted CPU/RAM).

load "$(dirname "$BATS_TEST_FILENAME")/helper.bash"

setup() {
  wt_setup_paths
}

teardown() {
  wt_kill_tracked_pids
}

# --- detection ---

@test "skill: wt-clean SKILL.md defines the kill_devserver_under helper" {
  grep -q 'kill_devserver_under' "$WT_CLEAN_SKILL"
}

@test "skill: wt-clean SKILL.md detects processes via lsof +D" {
  grep -q 'lsof +D' "$WT_CLEAN_SKILL"
}

@test "skill: wt-clean SKILL.md falls back to pgrep -f when lsof is unavailable" {
  grep -q 'pgrep -f' "$WT_CLEAN_SKILL"
  grep -q 'command -v lsof' "$WT_CLEAN_SKILL"
}

# --- signal escalation ---

@test "skill: wt-clean SKILL.md sends SIGTERM before SIGKILL" {
  grep -q 'kill -TERM' "$WT_CLEAN_SKILL"
  grep -q 'kill -KILL' "$WT_CLEAN_SKILL"
}

@test "skill: wt-clean SKILL.md re-checks liveness before escalating to SIGKILL" {
  grep -q 'kill -0' "$WT_CLEAN_SKILL"
}

# --- silent-kill prohibition ---

@test "skill: wt-clean SKILL.md logs stopped PIDs (no silent kill)" {
  grep -q '🔪' "$WT_CLEAN_SKILL"
}

@test "skill: wt-clean SKILL.md logs when no process is found" {
  grep -q 'プロセス残留チェック' "$WT_CLEAN_SKILL"
}

# --- scope guard: don't kill shells/editors or other worktrees ---

@test "skill: wt-clean SKILL.md excludes interactive shells/editors from kill" {
  grep -q 'bash|zsh|sh|fish' "$WT_CLEAN_SKILL"
  grep -q 'シェル/エディタと判定してスキップ' "$WT_CLEAN_SKILL"
}

# --- applied at every git worktree remove call site ---

@test "skill: kill_devserver_under is called at least once per git worktree remove site" {
  local removes calls
  removes=$(grep -c 'git worktree remove' "$WT_CLEAN_SKILL")
  calls=$(grep -c 'kill_devserver_under "\$WT"' "$WT_CLEAN_SKILL")
  # 1 definition site + 1 call per removal call site (5 removal call sites)
  [ "$calls" -ge 5 ]
  [ "$removes" -ge 5 ]
}

@test "skill: 🔴 forced-remove section documents the process-stop step" {
  awk '/## 🔴 Active worktree の強制破棄/,0' "$WT_CLEAN_SKILL" | grep -q 'kill_devserver_under\|プロセス'
}

# --- zsh compatibility (issue #66) ---
#
# The Bash tool runs zsh on macOS, and this skill is executed by reading SKILL.md
# and running its snippets inline. `pid="${entry%%(*}"` was a zsh parse error
# (`bad pattern: (*`) that killed the whole shell *after* SIGTERM was sent and
# *before* the SIGKILL fallback and `git worktree remove` — i.e. the #39 guard
# died in exactly the situation it exists for.

@test "skill: kill_devserver_under never uses a pattern metachar as a field separator" {
  # `(` `)` `[` `]` `#` `~` inside ${var%%...} / ${var##...} are patterns in zsh.
  # Comment lines are stripped first: the fix deliberately quotes the broken form
  # in a warning comment, and that must not satisfy (or trip) this assertion.
  local snippet="${BATS_TEST_TMPDIR}/kill-sep.sh"
  awk '/^kill_devserver_under\(\) \{/,/^}$/' "$WT_CLEAN_SKILL" \
    | grep -v '^[[:space:]]*#' >"$snippet"
  [ -s "$snippet" ]
  run grep -Eq '\$\{entry(%%|##)[^}]*[][()~]' "$snippet"
  [ "$status" -ne 0 ]
  grep -q 'killed+=("$pid|$comm")' "$snippet"
  grep -q 'pid="${entry%%|\*}"' "$snippet"
  grep -q 'comm="${entry##\*|}"' "$snippet"
}

@test "skill: kill_devserver_under declares comm once, not inside the loop" {
  # zsh prints `comm=<previous value>` on every re-declaration of an existing
  # local, injecting garbage lines into the stop report. bash stays silent.
  local snippet="${BATS_TEST_TMPDIR}/kill-local.sh"
  awk '/^kill_devserver_under\(\) \{/,/^}$/' "$WT_CLEAN_SKILL" >"$snippet"
  run grep -Eq '^[[:space:]]+local comm$' "$snippet"
  [ "$status" -ne 0 ]
  grep -q 'local killed=() skipped=() comm' "$snippet"
}

@test "skill: documents that the embedded snippets must also run under zsh" {
  grep -q 'zsh' "$WT_CLEAN_SKILL"
  grep -Eq 'bad pattern|zsh 前提|zsh も含む' "$WT_CLEAN_SKILL"
}

wt_run_kill_snippet() {
  # $1 = shell, $2 = work dir. Echoes the combined output of a run of
  # kill_devserver_under over a directory holding two live processes:
  # one ordinary (dies on SIGTERM) and one that ignores SIGTERM.
  local shell="$1" dir="$2"
  local snippet="${BATS_TEST_TMPDIR}/kill-run.sh" driver="${BATS_TEST_TMPDIR}/kill-driver.sh"
  # kill_devserver_under depends on abs_path and proc_comm (both defined in Step -1).
  awk '/^abs_path\(\) \{/,/^}$/' "$WT_CLEAN_SKILL" >"$snippet"
  awk '/^proc_comm\(\) \{/,/^}$/' "$WT_CLEAN_SKILL" >>"$snippet"
  awk '/^kill_devserver_under\(\) \{/,/^}$/' "$WT_CLEAN_SKILL" >>"$snippet"
  mkdir -p "$dir"
  cat >"$driver" <<'DRIVER'
. "$1"
DIR="$2"
( cd "$DIR" && exec sleep 300 ) &
PID_NORMAL=$!
# perl, not a shell: shells are on kill_devserver_under's exclusion list.
( cd "$DIR" && exec perl -e '$SIG{TERM}="IGNORE"; sleep 300' ) &
PID_STUBBORN=$!
sleep 1
kill_devserver_under "$DIR"
echo "REACHED_END"
sleep 1
kill -0 "$PID_NORMAL"   2>/dev/null && echo "ALIVE_NORMAL"   || echo "DEAD_NORMAL"
kill -0 "$PID_STUBBORN" 2>/dev/null && echo "ALIVE_STUBBORN" || echo "DEAD_STUBBORN"
kill -KILL "$PID_NORMAL" "$PID_STUBBORN" 2>/dev/null
exit 0
DRIVER
  # driver が立てる sleep/perl に bats の出力パイプを渡さない（helper.bash の約束事）
  ( wt_close_inherited_fds && exec "$shell" "$driver" "$snippet" "$dir" 2>&1 )
}

@test "kill_devserver_under: runs to completion under zsh when processes are killed" {
  command -v lsof >/dev/null 2>&1 || skip "lsof unavailable"
  command -v zsh  >/dev/null 2>&1 || skip "zsh unavailable"
  command -v perl >/dev/null 2>&1 || skip "perl unavailable"
  local out
  out="$(wt_run_kill_snippet zsh "${BATS_TEST_TMPDIR}/zsh-kill")"
  # 1. the function returned instead of aborting the shell (issue #66)
  [[ "$out" == *"REACHED_END"* ]] || return 1
  [[ "$out" != *"bad pattern"* ]] || return 1
  # 2. the SIGKILL fallback was reached for the SIGTERM-ignoring process
  [[ "$out" == *"SIGKILL で停止しました"* ]] || return 1
  # 3. both processes are actually gone
  [[ "$out" == *"DEAD_NORMAL"* ]] || return 1
  [[ "$out" == *"DEAD_STUBBORN"* ]] || return 1
  # 4. no stray `comm=...` line from a zsh local re-declaration
  run grep -Eq '^comm=' <<<"$out"
  [ "$status" -ne 0 ]
}

@test "kill_devserver_under: bash and zsh report the same PIDs and commands" {
  command -v lsof >/dev/null 2>&1 || skip "lsof unavailable"
  command -v zsh  >/dev/null 2>&1 || skip "zsh unavailable"
  command -v perl >/dev/null 2>&1 || skip "perl unavailable"
  local out_bash out_zsh norm_bash norm_zsh
  out_bash="$(wt_run_kill_snippet bash "${BATS_TEST_TMPDIR}/b-kill")"
  out_zsh="$(wt_run_kill_snippet zsh  "${BATS_TEST_TMPDIR}/z-kill")"
  # Keep only the 🔪 lines and blank out the PIDs (they differ per run).
  norm_bash="$(grep '🔪' <<<"$out_bash" | sed -E 's/[0-9]+//g')"
  norm_zsh="$(grep  '🔪' <<<"$out_zsh"  | sed -E 's/[0-9]+//g')"
  [ -n "$norm_bash" ]
  [ "$norm_bash" = "$norm_zsh" ]
}

# --- verification checklist ---

@test "reference: wt-clean-verification.md adds a process-residue check" {
  grep -q 'プロセス残留' "$WT_CLEAN_VERIFICATION"
}

@test "skill: self-verification section references the process-residue check" {
  awk '/## 自己検証/,0' "$WT_CLEAN_SKILL" | grep -q 'プロセス'
}

# --- login shells must survive (2026-08-27) ---
#
# macOS の `ps -o comm=` は argv[0] を返すため、ターミナルのタブは `-/bin/zsh` になる。
# 旧実装の `basename -/bin/zsh` はハイフンをオプションと解釈して失敗し、comm が空文字に
# 潰れて除外リスト（bash|zsh|sh|...）に一致せず、削除対象 worktree に cd しているだけの
# タブを SIGKILL していた。除外リストのテストは文字列 grep しか無く、実際にシェルを
# 立てて除外が効くか一度も検証されていなかったため 3 度目を防げなかった。

wt_skill_fn() {
  # $1 = 関数名。SKILL.md からその関数の定義（`name() {` 〜 行頭 `}`）を丸ごと返す。
  awk -v fn="$1() {" 'index($0, fn)==1,/^}$/' "$WT_CLEAN_SKILL"
}

wt_comm_window_of() {
  # stdin = 関数本体（コメント行を除いたもの）。comm を取り出す行（`comm=$(proc_comm "$pid")`）から
  # **除外リストの行**（`bash|zsh|sh|...`）までの非コメント行を返し、最後に終端の目印
  # `#WINDOW-END` を付ける。この窓の中で comm を書き換える行があれば、それは片側だけの正規化
  # （= 2 側が食い違う芽）である。
  # ⚠️ 「連続する comm= 代入」のような**形状**で切ってはならない（issue #190）。空行を挟んだ
  #    代入や `case ... comm=...;; esac` の形は形状マッチをすり抜ける。窓の終端を最初の
  #    `case "$comm" in` に置くと、その前に置かれた正規化用の複数行 case を素通りする。
  #    終端は除外リストの行そのものに置く。見つからなければ目印が付かず、呼び出し側が落とす。
  awk '/^[[:space:]]+comm=\$\(proc_comm "\$pid"\)$/{on=1; next}
       on && /^[[:space:]]+bash\|zsh\|sh\|fish\|/{print "#WINDOW-END"; exit}
       on && !/^[[:space:]]*(#|$)/{print}'
}

wt_comm_side_violations() {
  # stdin = 関数本体（コメント行を除いたもの）。片側だけの正規化の芽があれば理由を出して 1、なければ 0。
  local body window
  body=$(cat)
  # 取り出し行は行全体の完全一致で 1 回だけ（同じ行に別の加工を足す形も落とす）。
  if [ "$(printf '%s\n' "$body" | grep -Ec '^[[:space:]]+comm=\$\(proc_comm "\$pid"\)$')" != "1" ]; then
    echo "extraction line is not exactly one bare comm=\$(proc_comm \"\$pid\")"; return 1
  fi
  window=$(printf '%s\n' "$body" | wt_comm_window_of)
  if ! grep -qx '#WINDOW-END' <<<"$window"; then
    echo "exclusion list line not found after the extraction line"; return 1
  fi
  # 窓に置けるのは「空なら次へ」と加工なしの `case "$comm" in` だけ。書き込みの形を列挙すると、
  # printf -v の間接指定や除外式の加工を取りこぼすので、許す行の側を固定する。
  if [ "$(printf '%s\n' "$window" | grep -v '^#WINDOW-END$' | sed 's/^[[:space:]]*//' \
        | grep -vFx '[ -n "$comm" ] || continue')" != 'case "$comm" in' ]; then
    echo "only a bare case \"\$comm\" may sit between extraction and the exclusion list"; return 1
  fi
  # proc_comm の呼び出しは関数全体で 1 回（定義確認の行と、展開を含まない echo は数えない）
  if [ "$(printf '%s\n' "$body" \
        | grep -vE '^[[:space:]]*(if ! command -v proc_comm >/dev/null 2>&1; then|echo "[^$`"]*")$' \
        | grep -o 'proc_comm' | grep -c .)" != "1" ]; then
    echo "proc_comm must be called exactly once in the function"; return 1
  fi
  # 引数順や出力列を変えた直接取得も落とすため、両関数では ps を一切呼ばない
  if grep -Eq '(^|[^[:alnum:]_.-])ps([[:space:]]|\)|$)' <<<"$body"; then
    echo "ps must not be called directly in the function"; return 1
  fi
  return 0
}

@test "skill: comm extraction does not shell out to basename" {
  # basename は (a) 先頭ハイフンをオプション扱いし (b) 最小 PATH で command not found になる。
  run grep -q 'xargs -I{} basename' "$WT_CLEAN_SKILL"
  [ "$status" -ne 0 ]
}

@test "skill: comm extraction strips a leading dash before taking the basename" {
  local lines
  lines=$(wt_skill_fn proc_comm)
  [[ "$lines" == *'comm=${comm#-}'* ]] || return 1
  [[ "$lines" == *'comm=${comm##*/}'* ]] || return 1
}

@test "skill: ps -o comm= is called only inside proc_comm" {
  # 正規化の定義を 1 箇所（Step -1 の proc_comm）に閉じる。他所で ps -o comm= を撃つ行が
  # 増えた時点で「独自の取り出し」が始まっているので、コメント行を除いた実コードで数える。
  local total inside
  total=$(grep -v '^[[:space:]]*#' "$WT_CLEAN_SKILL" | grep -c 'ps -o comm=')
  inside=$(wt_skill_fn proc_comm | grep -v '^[[:space:]]*#' | grep -c 'ps -o comm=')
  [ "$inside" = "1" ]
  [ "$total" = "1" ]
}

@test "skill: kill and detect sides extract comm identically" {
  # SKILL.md は「検出範囲と除外リストは kill_devserver_under と完全に同一に保つこと」と
  # 定めている。取り出しが片側だけ直ると、また片側だけがシェルを殺す。
  # 両側が同じ関数 proc_comm を 1 回だけ呼び、その結果を除外 case まで**一切加工しない**ことを
  # 固定する。加工の形（空行を挟む・case 文で書く・comm+= 等）に依存しない（issue #190）。
  local side body
  for side in detect_active_procs_under kill_devserver_under; do
    body=$(wt_skill_fn "$side" | grep -v '^[[:space:]]*#')
    [ -n "$body" ]
    run wt_comm_side_violations <<<"$body"
    [ "$status" -eq 0 ]
  done
}

wt_assert_mutation_caught() {
  # $1 = 元の本体、$2 = 変異後。変異が実際に入ったことと、検査が落とすことを確かめる。
  [ "$1" != "$2" ] || return 1
  run wt_comm_side_violations <<<"$2"
  [ "$status" -ne 0 ]
}

@test "skill: the identity check catches one-sided rewrites in any shape (mutations)" {
  # 検査そのものの見逃しを固定する（issue #190）。SKILL.md の本物の本体に変異を注入し、
  # 検査が落とすことを確かめる。変異なしは通ること（対照）も確かめる。
  local side body mutated
  for side in detect_active_procs_under kill_devserver_under; do
    body=$(wt_skill_fn "$side" | grep -v '^[[:space:]]*#')
    run wt_comm_side_violations <<<"$body"
    [ "$status" -eq 0 ]
    # 空行を挟んだ代入
    mutated=$(printf '%s\n' "$body" | sed '/^[[:space:]]*comm=\$(proc_comm "\$pid")$/a\
\
    comm=${comm%%.exe}')
    run wt_comm_side_violations <<<"$mutated"
    [ "$status" -ne 0 ]
    # 1 行の case
    mutated=$(printf '%s\n' "$body" | sed '/^[[:space:]]*comm=\$(proc_comm "\$pid")$/a\
    case "$comm" in *.exe) comm=${comm%%.exe};; esac')
    run wt_comm_side_violations <<<"$mutated"
    [ "$status" -ne 0 ]
    # 複数行の case（最初の case を除外リストと取り違えると素通りする形）
    mutated=$(printf '%s\n' "$body" | sed '/^[[:space:]]*comm=\$(proc_comm "\$pid")$/a\
    case "$comm" in\
      *.exe) comm=${comm%%.exe} ;;\
    esac')
    run wt_comm_side_violations <<<"$mutated"
    [ "$status" -ne 0 ]
    # 取り出しと同じ行での加工
    mutated=$(printf '%s\n' "$body" | sed 's/^\([[:space:]]*comm=\$(proc_comm "\$pid")\)$/\1; comm=${comm%%.exe}/')
    run wt_comm_side_violations <<<"$mutated"
    [ "$status" -ne 0 ]
    # 窓の中で ps を撃つ独自の取り出し
    mutated=$(printf '%s\n' "$body" | sed '/^[[:space:]]*comm=\$(proc_comm "\$pid")$/a\
    [ -n "$comm" ] || comm=$(ps -o comm= -p "$pid")')
    run wt_comm_side_violations <<<"$mutated"
    [ "$status" -ne 0 ]
    # 除外式そのものの加工
    mutated=$(printf '%s\n' "$body" | sed 's/case "$comm" in/case "${comm%%.exe}" in/')
    wt_assert_mutation_caught "$body" "$mutated"
    # printf -v での間接的な書き換え
    mutated=$(printf '%s\n' "$body" | sed '/^[[:space:]]*comm=\$(proc_comm "\$pid")$/a\
    local result_var=comm; printf -v "$result_var" %s "${comm%%.exe}"')
    wt_assert_mutation_caught "$body" "$mutated"
    # proc_comm の追加呼び出し
    mutated=$(printf '%s\n' "$body" | sed '/^[[:space:]]*comm=\$(proc_comm "\$pid")$/i\
    proc_comm "$pid" >/dev/null')
    wt_assert_mutation_caught "$body" "$mutated"
    # 引数順・出力列を変えた ps の直接取得（除外式の中）
    mutated=$(printf '%s\n' "$body" | sed 's/case "$comm" in/case "$(ps -p "$pid" -o command=)" in/')
    wt_assert_mutation_caught "$body" "$mutated"
    # 取り出し行より前の ps の直接呼び出し
    mutated=$(printf '%s\n' "$body" | sed '/^[[:space:]]*comm=\$(proc_comm "\$pid")$/i\
    ps -p "$pid" -o comm= >/dev/null')
    wt_assert_mutation_caught "$body" "$mutated"
  done
}

@test "kill and detect sides refuse to run without proc_comm (fail-closed)" {
  # proc_comm 未定義で comm が常に空になると、detect 側は全プロセスを「既に死んでいる」と
  # 見なして削除許可側に倒れ、kill 側は除外リストに何も一致せずシェルまで停止する。
  # 両関数を proc_comm 無しで実行し、lsof / pgrep / kill に一度も到達しないことを確かめる。
  local snippet="${BATS_TEST_TMPDIR}/no-proc-comm.sh" calls="${BATS_TEST_TMPDIR}/calls"
  { wt_skill_fn abs_path; wt_skill_fn detect_active_procs_under; wt_skill_fn kill_devserver_under; } >"$snippet"
  cat >>"$snippet" <<STUBS
lsof()  { echo lsof >>"$calls"; echo "h"; echo "x 999999"; }
pgrep() { echo pgrep >>"$calls"; echo 999999; }
kill()  { echo kill >>"$calls"; }
STUBS
  local shell
  for shell in bash zsh; do
    command -v "$shell" >/dev/null 2>&1 || continue
    : >"$calls"
    # 呼び出し側は標準出力だけを ACTIVE_PROCS に取る。`run` は標準エラーも混ぜるので使わない
    run "$shell" -c ". '$snippet'; active=\$(detect_active_procs_under '$BATS_TEST_TMPDIR' 2>/dev/null) || exit 1; printf '%s' \"\$active\""
    [ "$status" -eq 0 ]
    [[ "$output" == *"proc_comm 未定義"* ]] || return 1
    run "$shell" -c ". '$snippet'; kill_devserver_under '$BATS_TEST_TMPDIR'"
    [ "$status" -ne 0 ]
    [[ "$output" == *"proc_comm 未定義"* ]] || return 1
    [ ! -s "$calls" ]
  done
}

@test "kill_devserver_under: returns non-zero when the path cannot be resolved" {
  local snippet="${BATS_TEST_TMPDIR}/no-abs.sh" calls="${BATS_TEST_TMPDIR}/calls"
  wt_skill_fn kill_devserver_under >"$snippet"
  cat >>"$snippet" <<STUBS
abs_path()  { return 1; }
proc_comm() { echo node; }
lsof()      { echo lsof >>"$calls"; }
STUBS
  : >"$calls"
  run bash -c ". '$snippet'; kill_devserver_under /x"
  [ "$status" -ne 0 ]
  [ ! -s "$calls" ]
}

@test "skill: a failed process stop never reaches git worktree remove" {
  # SKILL.md の削除ブロックを、停止が失敗するスタブの下で 1 つずつ実際に走らせる。
  local dir="${BATS_TEST_TMPDIR}/blocks" log="${BATS_TEST_TMPDIR}/git.log"
  mkdir -p "$dir"
  awk -v dir="$dir" '
    /^[[:space:]]*```bash$/ { on=1; buf=""; hit=0; next }
    on && /^[[:space:]]*```$/ { if (hit) printf "%s", buf > (dir "/" ++n ".sh"); on=0; next }
    on { buf = buf $0 "\n"; if ($0 ~ /^[[:space:]]*git .*worktree remove/) hit=1 }
  ' "$WT_CLEAN_SKILL"
  local block count=0
  for block in "$dir"/*.sh; do
    : >"$log"
    run bash -c '
      git() { echo "git $*" >>"$LOG"; }
      kill_devserver_under() { echo "stop" >>"$LOG"; return 1; }
      unlock_if_locked() { return 0; }
      LOG="$1"; WT=/x MAIN_REPO=/y BRANCH_NAME=b
      . "$2"
    ' _ "$log" "$block"
    [ "$status" -ne 0 ]
    grep -qx 'stop' "$log"
    run grep -q 'worktree remove' "$log"
    [ "$status" -ne 0 ]
    count=$((count+1))
  done
  [ "$count" -ge 6 ]
}

wt_build_comm_normaliser() {
  # SKILL.md 自身の proc_comm から関数を組み立てる（`ps` 呼び出しだけをテスト入力に
  # 差し替える）。ロジックを書き写さないので、SKILL.md が変われば必ずこのテストが追随する。
  local out="${BATS_TEST_TMPDIR}/comm-norm.sh"
  wt_skill_fn proc_comm \
    | sed 's|\$(ps -o comm= -p "\$pid" 2>/dev/null)|"$pid"|' >"$out"
  grep -q '^proc_comm() {' "$out"
  # 置換が効いたことを確認する。空振りすると proc_comm が本物の `ps -p '-/bin/zsh'` を呼び、
  # bash も zsh も空文字を返して「一致」になり、テストが常に通ってしまう。
  grep -q 'comm="$pid"' "$out"
  run grep -q 'ps -o comm=' "$out"
  [ "$status" -ne 0 ]
  echo "$out"
}

@test "comm extraction: login-shell argv[0] normalises onto the exclusion list" {
  local snippet
  snippet="$(wt_build_comm_normaliser)"
  # bats は `x="$(f)"` の f 失敗を代入経由では捕まえないため、本体側でも実測する。
  # これが無いと旧実装で snippet="" になり、空文字同士の比較でテストが常に通る。
  [ -s "$snippet" ]
  grep -q 'comm="$pid"' "$snippet"
  [ "$(bash -c ". '$snippet'; proc_comm '-/bin/zsh'")" = "zsh" ]
  [ "$(bash -c ". '$snippet'; proc_comm '-zsh'")"      = "zsh" ]
  [ "$(bash -c ". '$snippet'; proc_comm '/bin/zsh'")"  = "zsh" ]
  [ "$(bash -c ". '$snippet'; proc_comm '-/bin/bash'")" = "bash" ]
  # 非シェルは名前が変わらない（停止対象のまま）
  [ "$(bash -c ". '$snippet'; proc_comm '/usr/bin/perl'")" = "perl" ]
  [ "$(bash -c ". '$snippet'; proc_comm '/opt/homebrew/bin/node'")" = "node" ]
  # 取得できなかったケースは空のまま（診断側の「既に死んでいる」判定を壊さない）
  [ -z "$(bash -c ". '$snippet'; proc_comm ''")" ]
}

@test "comm extraction: normaliser agrees under bash and zsh" {
  command -v zsh >/dev/null 2>&1 || skip "zsh unavailable"
  local snippet v
  snippet="$(wt_build_comm_normaliser)"
  # bats は `x="$(f)"` の f 失敗を代入経由では捕まえないため、本体側でも実測する。
  # これが無いと旧実装で snippet="" になり、空文字同士の比較でテストが常に通る。
  [ -s "$snippet" ]
  grep -q 'comm="$pid"' "$snippet"
  for v in '-/bin/zsh' '-zsh' '/bin/zsh' '/usr/bin/perl' ''; do
    [ "$(bash -c ". '$snippet'; proc_comm '$v'")" = "$(zsh -c ". '$snippet'; proc_comm '$v'")" ]
  done
}

@test "kill_devserver_under: does not kill a login shell under the worktree" {
  wt_require_process_listing
  command -v lsof >/dev/null 2>&1 || skip "lsof unavailable"
  # ⚠️ CI（ubuntu-latest）では必ず skip される。Linux の ps -o comm= は argv[0] ではなく
  #    実行ファイル名を返すため、偽タブの comm が `sleep` になりテストが意味を成さない。
  #    実プロセスでの検証は macOS 上でのみ行われる。
  [ "$(uname)" = "Darwin" ] || skip "ps -o comm= returns argv[0] only on BSD/macOS"
  local snippet="${BATS_TEST_TMPDIR}/kill-login.sh"
  local dir="${BATS_TEST_TMPDIR}/login-shell"
  awk '/^abs_path\(\) \{/,/^}$/' "$WT_CLEAN_SKILL" >"$snippet"
  awk '/^proc_comm\(\) \{/,/^}$/' "$WT_CLEAN_SKILL" >>"$snippet"
  awk '/^kill_devserver_under\(\) \{/,/^}$/' "$WT_CLEAN_SKILL" >>"$snippet"
  mkdir -p "$dir"

  # argv[0] をログインシェルの形にした偽タブ。実体は sleep なので rc も読まず終了する。
  ( cd "$dir" && wt_close_inherited_fds && exec -a "-/bin/zsh" sleep 30 ) &
  local shell_pid=$!
  wt_track_pid "$shell_pid"
  # 比較用の停止対象（除外リストに無い名前）
  ( cd "$dir" && wt_close_inherited_fds && exec perl -e 'sleep 30' ) &
  local victim_pid=$!
  wt_track_pid "$victim_pid"
  sleep 1

  local out
  out=$(bash -c ". '$snippet'; kill_devserver_under '$dir'" 2>&1)
  sleep 1

  local shell_alive victim_alive
  kill -0 "$shell_pid"  2>/dev/null && shell_alive=1  || shell_alive=0
  kill -0 "$victim_pid" 2>/dev/null && victim_alive=1 || victim_alive=0
  # `|| true` 必須。両方すでに死んでいるときだけ非ゼロになり、それは「ログインシェルが
  # 殺された = 退行が再発した」ケースそのもの。ここで打ち切ると肝心の assertion が出ない。
  kill -KILL "$shell_pid" "$victim_pid" 2>/dev/null || true

  # ログインシェルは生存し、スキップとして報告される
  [ "$shell_alive" = "1" ]
  [[ "$out" == *"シェル/エディタと判定してスキップ"* ]] || return 1
  [[ "$out" == *"${shell_pid}(zsh)"* ]] || return 1
  # 非シェルは従来どおり停止される（issue #39 のガードを緩めていない）
  [ "$victim_alive" = "0" ]
  [[ "$out" == *"${victim_pid}(perl)"* ]] || return 1
}

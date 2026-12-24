#!/usr/bin/env bats
#
# サブエージェントの待ち方の契約の退行検出（issue #254）
#
# spec: dev-workflow-subagent-waiting, dev-workflow-develop, dev-workflow-pr-review-gate
#
# 手順書の契約は、正本から抽出した雛形を実行して検査する。
# テスト名は ASCII のみ。

setup() {
  PLUGIN_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  CANON="${PLUGIN_DIR}/references/subagent-waiting.md"
  # Claude Code の Bash ツールの前景 1 回あたりの上限（ミリ秒）。
  # ハーネス側の上限が変わったら、この 1 行だけを直せば検査 2 全体が追随する。
  FOREGROUND_LIMIT_MS=600000

  # 正本の「手順 1」の雛形を実際に走らせて検査するため、毎テストで抽出しておく。
  SNIP="${BATS_TEST_TMPDIR}/step1.sh"
  extract_step1 "$CANON" "$SNIP"
}

# 正本の「手順 1:」を含む ```bash ブロックを取り出す（push-guard-setup.bats と同じ手口）。
# 雛形は「読まれる文書」であると同時に「実行されるコード」なので、文言検査だけでは
# 16 文字を 1 文字に弱めるような改悪が素通りする。抽出して走らせて初めて落ちる。
extract_step1() {
  python3 - "$1" "$2" <<'PY'
import sys, re
src, dst = sys.argv[1], sys.argv[2]
text = open(src, encoding="utf-8").read()
i = text.find("手順 1:")
assert i >= 0, "step 1 heading not found"
j = text.rfind("```bash", 0, i)
assert j >= 0, "no bash block encloses step 1"
m = re.search(r"```bash\n(.*?)```", text[j:], re.S)
assert m, "bash block not closed"
open(dst, "w", encoding="utf-8").write(m.group(1))
PY
}

# --- 検査 2: 待ち値が前景上限未満であること ---

@test "every wait value in dev-workflow docs is below the foreground limit" {
  # 見るのは `--timeout-ms <数値>` と `timeout: <数値>` の 2 パターンだけ。
  # 裸の timeout は無関係な出現（timeout(1) に依存しない旨の説明など）が大半なので対象にしない。
  bad=0
  while IFS= read -r doc; do
    [ -n "$doc" ] || continue
    while IFS= read -r value; do
      [ -n "$value" ] || continue
      if [ "$value" -ge "$FOREGROUND_LIMIT_MS" ]; then
        echo "hint: ${doc} specifies ${value} ms, which is not below the foreground limit ${FOREGROUND_LIMIT_MS} ms"
        echo "hint: dev-workflow の既定は 540000（9 分）。1 回で終わらなければ同じ呼び出しを繰り返す"
        bad=1
      fi
    done <<< "$(grep -oE '(--timeout-ms|timeout:)[[:space:]]*[0-9]+' "$doc" | grep -oE '[0-9]+$')"
  done <<< "$(find "$PLUGIN_DIR" -name '*.md' -type f)"
  [ "$bad" -eq 0 ]
}

# --- 雛形を実際に走らせる検査（文言検査だけでは落ちない改悪を落とす） ---
#
# 「雛形は実行されるものなのに、実行して確かめていない」ことが、テンプレートの X を
# 16 個から 1 個に減らすような弱体化を素通りさせた原因。ここは文字列ではなく挙動を見る。
#
# 同一プロセス内で 10 回走らせるのは、乱数状態の継承（3 周目の事故: 複数のコマンド置換
# サブシェルが同じ状態を継承して 5 回とも同じ nonce になった）が同一プロセス内でしか
# 現れないから。抽出したブロックを 10 個連結した 1 本のスクリプトを 1 回実行する形にする。
#
# 重複検査が乱数版を落とすかどうかは、走らせるシェルで変わる。16 文字ちょうどに整えた
# $RANDOM 版を 10 個連結して 1 プロセスで走らせた 2026-09-09 の実測では、sh と bash
# （3.2.57）はコマンド置換のサブシェルごとに RANDOM を再シードするので 10 個とも別の値に
# なり、この検査は落ちなかった。一方 zsh（5.9）は 10 個とも完全に同じ値を返し、この検査で
# 落ちた。そしてサブエージェントが実際に走らせる Claude Code の Bash ツールのシェルは zsh
# （`ps -p $$ -o comm=` が `/bin/zsh`）。**zsh を対象から外すと、実行環境そのもので起きる
# 重複を誰も見ていないことになる。**
#
# 対象シェルは sh / bash / zsh。雛形は POSIX 構文（case / ${#var} / ${var##*/} /
# ${var#prefix}）だけなのでいずれでも完走する。入っていないシェルはそれ 1 つだけ飛ばす
# （テスト全体を skip にすると、zsh が無い環境で他の 2 つの検査まで消える）。

@test "step 1 template yields a distinct 16+ char alphanumeric nonce on every call in one process" {
  for shell_bin in sh bash zsh; do
    if ! command -v "$shell_bin" >/dev/null 2>&1; then
      echo "note: ${shell_bin} が無いのでこのシェルだけ飛ばす" >&3
      continue
    fi
    driver="${BATS_TEST_TMPDIR}/driver-${shell_bin}.sh"
    : > "$driver"
    for _ in 1 2 3 4 5 6 7 8 9 10; do cat "$SNIP" >> "$driver"; done
    TMPDIR="$BATS_TEST_TMPDIR" run "$shell_bin" "$driver"
    [ "$status" -eq 0 ]
    nonces="$(printf '%s\n' "$output" | sed -n 's/^nonce=//p')"
    [ "$(printf '%s\n' "$nonces" | wc -l | tr -d ' ')" -eq 10 ]
    while IFS= read -r n; do
      [ "${#n}" -ge 16 ] || { echo "hint: nonce shorter than 16 (${shell_bin}): ${n}"; return 1; }
      case "$n" in *[!A-Za-z0-9]*) echo "hint: non-alphanumeric nonce (${shell_bin}): ${n}"; return 1 ;; esac
    done <<< "$nonces"
    [ "$(printf '%s\n' "$nonces" | sort -u | wc -l | tr -d ' ')" -eq 10 ] || {
      echo "hint: 同一プロセス内の複数回呼び出しで nonce が重複した（${shell_bin}）"
      echo "hint: 一意性は排他生成（mktemp -d）で担保する。乱数に戻すとここで落ちる"
      return 1
    }
  done
}

@test "step 1 template uses the exclusively created directory name as its nonce" {
  TMPDIR="$BATS_TEST_TMPDIR" run sh "$SNIP"
  [ "$status" -eq 0 ]
  d="$(printf '%s\n' "$output" | sed -n 's/^dir=//p')"
  n="$(printf '%s\n' "$output" | sed -n 's/^nonce=//p')"
  [ -d "$d" ]
  base="${d##*/}"
  [ "$n" = "${base#codex-}" ] || {
    echo "hint: nonce must come from the exclusively created directory: nonce=${n} dir=${d}"
    return 1
  }
}

@test "step 1 template fails loudly instead of degrading when the temp dir cannot be created" {
  mkdir -p "${BATS_TEST_TMPDIR}/bin"
  printf '#!/bin/sh\nexit 1\n' > "${BATS_TEST_TMPDIR}/bin/mktemp"
  chmod +x "${BATS_TEST_TMPDIR}/bin/mktemp"
  PATH="${BATS_TEST_TMPDIR}/bin:${PATH}" TMPDIR="$BATS_TEST_TMPDIR" run sh "$SNIP"
  [ "$status" -ne 0 ]
  ! printf '%s\n' "$output" | grep -q '^nonce=' || return 1
}

# --- Codex への指示文に指摘の固定書式を渡す（issue #349） ---
#
# 書式の正本は pr-review-gate の stages/reviewer-brief.md にある手順 2-1 のレビュアー向け指示ブロック。
# 雛形はそのブロックを貼る指示と全件列挙の 1 文だけを持ち、書式の欄や深刻度の定義表を再掲しない。

# 手順 2 は bash ブロック、手順 3 は command: 行を実行する。
# Python 側が子プロセスの上限・同期・後始末を担当し、置き場はテストごとに分ける。
@test "step 2 and 3 emit exactly one marker after newline terminated stdout" {
  python3 "${PLUGIN_DIR}/tests/subagent-waiting-runtime.py" "$CANON" "$BATS_TEST_TMPDIR" newline 0
}

@test "step 2 and 3 put the marker at line start after unterminated stdout and preserve rc" {
  python3 "${PLUGIN_DIR}/tests/subagent-waiting-runtime.py" "$CANON" "$BATS_TEST_TMPDIR" no-newline 7
}

@test "step 3 rejects another nonce until the actual codex process finishes" {
  python3 "${PLUGIN_DIR}/tests/subagent-waiting-runtime.py" "$CANON" "$BATS_TEST_TMPDIR" other-nonce 0
}

@test "step 3 rejects body mentions and malformed markers until codex finishes" {
  for decoy in prefix missing-rc suffix fixed longer-nonce; do
    mkdir "${BATS_TEST_TMPDIR}/${decoy}"
    python3 "${PLUGIN_DIR}/tests/subagent-waiting-runtime.py" "$CANON" "${BATS_TEST_TMPDIR}/${decoy}" "$decoy" 7
  done
}

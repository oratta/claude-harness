#!/usr/bin/env bats
#
# サブエージェントの待ち方の契約の退行検出（issue #254）
#
# spec: dev-workflow-subagent-waiting, dev-workflow-develop, dev-workflow-pr-review-gate
#
# 手順書の契約は文言と、正本から抽出した雛形の実行の両方で検査する。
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

# --- 検査 1: 待ちを完了通知 / Monitor に委ねる指示が残っていないこと ---
#
# 除外規定はこの検査 1 だけに掛ける。正本（references/subagent-waiting.md）と本テスト自身は
# 「何が禁止か」を説明するために禁止語をそのまま含むため、禁止語スキャンの対象にしない。
# 検査 2（待ち値が前景上限未満）は正本にも掛ける — 正本に 900000 を書き戻したら落ちる。
#
# 禁止語のブラックリストは既知の言い換えを止めるだけで、意味を保った別の言い回しは素通りする
# （grep で意味は見られない）。網羅性を担うのは下の構造検査のほうで、ブラックリストはその補助:
#   - background 起動を書いている文書は前景ポーリングと禁止 1 行と正本参照を必ず併記していること
#   - 待ちの雛形・待ち値・上限回数は正本にしか現れないこと（再掲を許すと片方だけ古くなる）

# --- 検査 1b: 待ちの手順を正本以外に再掲していないこと ---
#
# 「正本 1 本・各指示書は禁止 1 行」の設計を機械で守る。古いほうの手順に従うと、
# 事実と違う判定方法のまま通してしまうため、再掲そのものを落とす。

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

# --- 検査 3: 各役割の指示書に禁止 1 行と正本への参照があること ---

# --- 正本の中身（禁止・許可・完了シグナル・上限・単位・置き場） ---

# --- nonce の作り方（衝突・正規表現の誤マッチ・無言の縮退をまとめて止めること） ---
#
# 2 周目のゲート指摘: `date +%s` は秒精度なので、G / W / R1 が並行して走ると同じ秒に衝突し、
# 一方の完了マーカーが他方の未完了ジョブを完了扱いにする。さらに nonce は未エスケープのまま
# 拡張正規表現に埋まるので、メタ文字（`.` 等）を含む nonce は別の文字列に誤マッチする
# （`nonce="a.b"` が `axb` に一致することを実測）。
#
# 3 周目のゲート指摘: `uuidgen` が無い環境のフォールバック `$RANDOM` は、同一プロセスの
# 複数のコマンド置換サブシェルが同じ乱数状態を継承するため 5 回とも同じ値になった。乱数は
# 「たぶん被らない値」を作るだけで、被っていないことを誰も確認していない。確定形は一意性を
# 排他生成（`mktemp -d` = `mkdtemp(3)` の `O_EXCL`）に置き、フォールバック経路を持たない。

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

# --- レビュー指示の渡し方（引数埋め込みではなく標準入力） ---
#
# 2 周目のゲート指摘: `codex exec ... "<レビュー指示>"` の形だと、指示文の `"` / ` / $(...) で
# 引数が壊れるか意図しないコマンドが実行される。`codex exec` は `-` で標準入力から指示を読む
# （`codex exec --help` の [PROMPT] の記述、および 2026-09-09 の実測）。

# --- 手順書側の書き換え ---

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

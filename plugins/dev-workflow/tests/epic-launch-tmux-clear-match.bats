#!/usr/bin/env bats
# epic-launch-tmux.sh の deliver が届かなかったときの消去の照合（#2287）。送った文と、入力欄の別の下書きが
# 先頭の空白・結合文字だけ違う場合に C-u を送らないことと、打った文がそのまま残っていれば空にすることを確かめる。
# 画面の見え方は実機 Claude Code 2.1.358 に合わせる: 先頭の空白はそのまま出て、先頭の改行は空の行になり、
# 合成できる結合文字は合成済みの 1 文字になる（NFC）。
# tmux と sleep は PATH 上のスタブ。会話ログは置かないので deliver は必ず「届かない」になる。
#
# spec: dev-workflow-epic-launch

setup() {
  PLUGIN_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  SCRIPT="${PLUGIN_DIR}/scripts/epic-launch-tmux.sh"
  STUB_BIN="${BATS_TEST_TMPDIR}/bin"
  export STUB_CFG="${BATS_TEST_TMPDIR}/cfg"
  export CLAUDE_PROJECTS_DIR="${BATS_TEST_TMPDIR}/projects"
  mkdir -p "$STUB_BIN" "$STUB_CFG" "$CLAUDE_PROJECTS_DIR"
  export TMUX=/tmp/tmux-stub,1,0
  export EPIC_DISPATCH_READY_TIMEOUT_MS=3000 EPIC_DISPATCH_SUBMIT_WAIT=2
  WT="${BATS_TEST_TMPDIR}/repo/.claude/worktrees/issue-5"
  mkdir -p "$WT"
  printf '%%8\t%s\tnode\n' "$WT" > "$STUB_CFG/panes"
  # 打つ前の画面は空の入力欄。文を打ったら screen_typed、C-u を受けたら空の入力欄に戻る
  cat > "$STUB_BIN/tmux" <<'STUB'
#!/bin/bash
empty() { printf '%s\n' '────────' $'❯\xc2\xa0' '────────' '  ⏸ manual mode on'; }
case "$1" in
  list-panes) cat "$STUB_CFG/panes" ;;
  send-keys)
    case "${*: -1}" in C-u) echo C-u >> "$STUB_CFG/cu"; touch "$STUB_CFG/cleared" ;; esac
    [ "${4-}" != -l ] || touch "$STUB_CFG/typed" ;;
  capture-pane)
    if [ -e "$STUB_CFG/typed" ] && [ ! -e "$STUB_CFG/cleared" ]; then cat "$STUB_CFG/screen_typed"; else empty; fi ;;
esac
exit 0
STUB
  printf '#!/bin/bash\nexit 0\n' > "$STUB_BIN/sleep"
  chmod +x "$STUB_BIN/tmux" "$STUB_BIN/sleep"
}

# 文を打ったあとの入力欄（<1 行目> [<2 行目以降>...]）。2 行目以降は 2 文字の字下げで出る
box() {
  {
    printf '%s\n' '────────'
    printf '❯\xc2\xa0%s\n' "$1"; shift
    [ "$#" -eq 0 ] || printf '  %s\n' "$@"
    printf '%s\n' '────────' '  ⏸ manual mode on'
  } > "$STUB_CFG/screen_typed"
}

deliver() {
  PATH="$STUB_BIN:/usr/bin:/bin" run bash -c 'bash "$@" 2>"$STUB_CFG/stderr"' _ "$SCRIPT" deliver "$WT" 0 "$1" cld '/develop #5'
  [ "$status" -eq 1 ]
  [ "$output" = 'failed send' ]
}

# 別の下書きには 1 回も C-u を送らず、消せなかったことを stderr に出す
kept() {
  deliver "$1"
  [ ! -e "$STUB_CFG/cu" ]
  grep -qF 'could not empty' "$STUB_CFG/stderr"
}

# 打った文は C-u で空にする
emptied() {
  deliver "$1"
  [ -e "$STUB_CFG/cu" ]
  ! grep -qF 'could not empty' "$STUB_CFG/stderr" || return 1
}

NFD_GA=$'\xe3\x81\x8b\xe3\x82\x99'   # 「か」+ 結合濁点 U+3099

@test "a draft that lacks only the leading spaces of the sent text is not erased" {
  box 'hello world'
  kept '  hello world'
}

@test "the sent text with leading spaces left in the input line is erased" {
  box '  hello world'
  emptied '  hello world'
}

@test "a draft with more leading spaces than the sent text is not erased" {
  box '  hello world'
  kept 'hello world'
}

@test "a draft that lacks only the leading newline of the sent text is not erased" {
  box 'hello world'
  kept $'\nhello world'
}

@test "the sent text with a leading newline left in the input line is erased" {
  box '' '  indented'
  emptied $'\n  indented'
}

@test "a draft that lacks only the combining dakuten is not erased" {
  box 'かを直して'
  kept "${NFD_GA}を直して"
}

@test "the sent text with a combining dakuten, shown composed by Claude Code, is erased" {
  box 'がを直して'
  emptied "${NFD_GA}を直して"
}

@test "a draft that lacks only a combining mark with no composed form is not erased" {
  box 'あを直して'
  kept $'\xe3\x81\x82\xe3\x82\x99を直して'
}

@test "the sent text with a combining mark with no composed form is erased" {
  box $'\xe3\x81\x82\xe3\x82\x99を直して'
  emptied $'\xe3\x81\x82\xe3\x82\x99を直して'
}

# 80 桁の入力欄。空白と最初の語が 1 行に収まらないと、1 行目が空になり語は 2 行目に出る（実機 2.1.358）
wide_box() {
  local rule; rule="$(printf '─%.0s' {1..80})"
  { printf '%s\n' "$rule"; printf '❯\xc2\xa0\n'; printf '  %s\n' "$1"; printf '%s\n' "$rule" '  ⏸ manual mode on'; } > "$STUB_CFG/screen_typed"
}

@test "the sent text whose leading spaces wrapped onto an empty first row is erased" {
  local url; url="https://example.com/$(printf 'a%.0s' {1..56})"
  wide_box "$url"
  emptied "  $url"
}

@test "a short draft after an empty first row does not match a sent text that starts with spaces" {
  wide_box 'hello'
  kept '  hello'
}

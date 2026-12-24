#!/usr/bin/env bats
#
# シナリオの流れ（issue #1977）— pr-review-gate の手順書のコマンドを抜き出して実行する。

load ../../../tests/lib/git-isolate

setup() {
  PLUGIN_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  GATE="$PLUGIN_DIR/skills/pr-review-gate"
}

@test "scenario-flow: pass.md reads the latest of APPROVE, REQUEST_CHANGES and skip with one jq" {
  line=$(grep -F 'APPROVE|REQUEST_CHANGES|省略' "$GATE/stages/pass.md" | grep -F "jq -r '")
  [ "$(printf '%s\n' "$line" | grep -c .)" -eq 1 ] || { echo "not exactly one jq line: $line"; return 1; }
  prog=$(printf '%s\n' "$line" | sed -E "s/.*jq -r '([^']*)'.*/\1/")
  [ -n "$prog" ] && [ "$prog" != "$line" ]
  # (a) 理由つきの省略だけ
  run jq -r "$prog" <<<'[[{"body":"仕様レビュー: 省略\n理由: x"}]]'
  [ "$status" -eq 0 ]
  [ "$(printf '%s\n' "$output" | sed -n 1p)" = "仕様レビュー: 省略" ]
  [ "$(printf '%s\n' "$output" | sed -n 2p)" = "理由: x" ]
  # (b) 古い APPROVE のあとの理由の無い省略は、省略が返る（古い APPROVE は返らない）
  run jq -r "$prog" <<<'[[{"body":"仕様レビュー: APPROVE"}],[{"body":"仕様レビュー: 省略"}]]'
  [ "$status" -eq 0 ]
  [ "$output" = "仕様レビュー: 省略" ]
  # (c) 省略のあとの REQUEST_CHANGES
  run jq -r "$prog" <<<'[[{"body":"仕様レビュー: 省略\n理由: x"},{"body":"仕様レビュー: REQUEST_CHANGES\n直す点"}]]'
  [ "$status" -eq 0 ]
  [ "$(printf '%s\n' "$output" | sed -n 1p)" = "仕様レビュー: REQUEST_CHANGES" ]
  # (d) コメントなし
  run jq -r "$prog" <<<'[[]]'
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

# prepare-scenario.md の手順 7 のコマンドを抜き出し、偽の gh と使い捨ての repo で実行する
@test "scenario-flow: prepare-scenario.md commands check the fixed HEAD against the latest scenario, only under a yes decision" {
  git_isolate_config
  cmds="$(awk '/^ *```bash/{f=1; next} f && /^ *```/{exit} f' "$GATE/stages/prepare-scenario.md")"
  [ -n "$cmds" ]
  cmds="${cmds//<plugin>/$PLUGIN_DIR}"
  mkdir -p "$BATS_TEST_TMPDIR/bin" "$BATS_TEST_TMPDIR/repo/tests"
  cat > "$BATS_TEST_TMPDIR/bin/gh" <<'GH'
#!/usr/bin/env bash
case "$*" in
  *issues/7/comments*) cat "$BATS_TEST_TMPDIR/pages.json" ;;
  *pulls/8*) echo main ;;
  *) echo "unexpected gh call: $*" >&2; exit 97 ;;
esac
GH
  chmod +x "$BATS_TEST_TMPDIR/bin/gh"
  cd "$BATS_TEST_TMPDIR/repo"
  git init -q -b main .
  git config user.email t@example.com
  git config user.name t
  printf 'one\ntwo\n' > tests/a.bats
  git add . && git commit -qm base
  git update-ref refs/remotes/origin/main HEAD
  printf 'one\nTWO\n' > tests/a.bats
  git commit -qam rewrite
  sha="$(git rev-parse HEAD)"
  git commit -q --allow-empty -m later
  judge() { # $1 = 記録先のコメントの本文の JSON 配列
    jq -n --argjson b "$1" '[[$b[] | {author_association: "OWNER", body: .}]]' > "$BATS_TEST_TMPDIR/pages.json"
    run env PATH="$BATS_TEST_TMPDIR/bin:$PATH" R=o/r REC=7 N=8 HEAD_SHA="$sha" bash -c "$cmds
echo \"SCN=\$SCN\""
  }
  # 書き換えたテストの行が無ければ漏れで 1
  judge '["仕様化判断: する\n理由: x", "仕様シナリオ\n変えるテスト: tests/b.bats — y"]'
  printf '%s\n' "$output" | grep -qx 'SCN=1'
  printf '%s\n' "$output" | grep -qx 'exit=1'
  printf '%s\n' "$output" | grep -qx '漏れ: tests/a.bats'
  # 最新の仕様シナリオに行があれば 0
  judge '["仕様化判断: する\n理由: x", "仕様シナリオ\n変えるテスト: tests/b.bats — y", "仕様シナリオ\n変えるテスト: tests/a.bats — y"]'
  printf '%s\n' "$output" | grep -qx 'exit=0'
  # 最新の判断が「しない」なら対象外
  judge '["仕様化判断: する\n理由: x", "仕様化判断: しない\n理由: x"]'
  printf '%s\n' "$output" | grep -qx 'SCN=0'
}

# pass.md の合格判定のコマンド（SCN= から echo まで）を抜き出して実行する。合格に要る 2 行と今の HEAD が同じ出力に並ぶ
@test "scenario-flow: pass.md commands show the latest changed-test check next to the current HEAD, not an older match" {
  cmds="$(awk '/^    SCN=/{f=1} f; f && /^    echo /{exit}' "$GATE/stages/pass.md")"
  # 文言テストではない: 抜き出したコマンドを下で実行する前に、最後の行まで取れたかを見る
  [[ "$cmds" == *'echo "SCN='* ]] || return 1
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  cat > "$BATS_TEST_TMPDIR/bin/gh" <<'GH'
#!/usr/bin/env bash
case "$*" in
  *pulls/8*) echo bbbb ;;
  *issues/8/comments*) cat "$BATS_TEST_TMPDIR/pages.json" ;;
  *) echo "unexpected gh call: $*" >&2; exit 97 ;;
esac
GH
  chmod +x "$BATS_TEST_TMPDIR/bin/gh"
  echo '[[{"body":"変えるテストの確認: 一致\n対象 HEAD: aaaa"}],[{"body":"変えるテストの確認: 漏れあり\n対象 HEAD: bbbb\n漏れ: tests/a.bats"},{"body":"雑談"}]]' > "$BATS_TEST_TMPDIR/pages.json"
  run env PATH="$BATS_TEST_TMPDIR/bin:$PATH" R=o/r N=8 DEC=$'仕様化判断: する\n理由: x' bash -c "$cmds"
  [ "$output" = $'変えるテストの確認: 漏れあり\n対象 HEAD: bbbb\nSCN=1 HEAD_NOW=bbbb' ]
  run env PATH="$BATS_TEST_TMPDIR/bin:$PATH" R=o/r N=8 DEC=$'仕様化判断: しない\n理由: x' bash -c "$cmds"
  [[ "$output" == *'SCN=0 HEAD_NOW=bbbb' ]] || return 1
}

#!/usr/bin/env bats
# #2126: エピックが誰も動いていない作業で止まらない。既存の文を書き換えて直したことを確かめる。

setup() {
  REF="$(cd "$BATS_TEST_DIRNAME/../skills/develop/references" && pwd)"
  LOOP="$REF/epic-loop.md"
  CHILD="$REF/epic-child-stop.md"
  EPIC="$REF/epic.md"
}

@test "parent: dependency wait makes the prerequisite move (watch if someone works on it, else add it as a child)" {
  [ "$(grep -cF '前提が進むようにする。' "$LOOP")" -eq 1 ]
  line="$(grep -F '前提が進むようにする。' "$LOOP")"
  grep -qF '開いた PR・担当・動いている子のセッション' <<<"$line"
  grep -qF '誰も進めていなければエピックの子に入れて起動する' <<<"$line"
  grep -qF 'Draft PR' <<<"$line"
}

@test "parent: the rule never launching an out-of-epic prerequisite is gone" {
  ! grep -qF 'エピック外の前提は子として起動せず' "$LOOP" || return 1
}

@test "child: dependency wait record says whether someone is moving the prerequisite" {
  s="$(sed -n '/^## 依存待ちで終了する/,/^## エピックの子が主の返事を待って止まるとき/p' "$CHILD")"
  grep -qE '^待つ理由: .*誰も進めていない' <<<"$s"
}

@test "epic: out-of-scope work that affects completion conditions becomes a child, dated children carry the date in the dependency column" {
  ! grep -qF '子にできる' "$EPIC" || return 1
  grep -qF '段 C で完了条件に効くものだけを、未起動の子への合流を照らして子にする' "$EPIC"
  grep -qF '子の表の依存の列に日付を書く' "$EPIC"
}

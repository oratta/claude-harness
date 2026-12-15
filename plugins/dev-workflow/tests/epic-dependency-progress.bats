#!/usr/bin/env bats
# #2126: 依存待ちの前提が誰にも進められていないとき、親は待たずにエピックの子に足して起動し、
# 子は止まる前に同じことを確かめて記録に書く。手順書の文言を確かめる。

setup() {
  REF="$(cd "$BATS_TEST_DIRNAME/../skills/develop/references" && pwd)"
  LOOP="$REF/epic-loop.md"
  CHILD="$REF/epic-child-stop.md"
}

loop_section() { sed -n '/^\*\*前提が進んでいるかの確認\*\*/,/^$/p' "$LOOP"; }
child_section() { sed -n '/^## 依存待ちで終了する/,/^## エピックの子が主の返事を待って止まるとき/p' "$CHILD"; }

@test "parent: dependency check looks at open PR, launched epic record and assignees" {
  s="$(loop_section)"
  [ -n "$s" ]
  grep -qF 'gh pr list' <<<"$s"
  grep -qF 'epic-state' <<<"$s"
  grep -qF 'assignees' <<<"$s"
}

@test "parent: idle prerequisite is added to the child table and launched without asking (other repos too)" {
  s="$(loop_section)"
  grep -qF '主に聞かずに' <<<"$s"
  grep -qF '子の表' <<<"$s"
  grep -qF '`launch`' <<<"$s"
  grep -qF 'epic-multirepo.md' <<<"$s"
  grep -qF 'epic-denylist.sh check add-child' <<<"$s"
}

@test "parent: old rule never launching an out-of-epic prerequisite is gone" {
  ! grep -qF 'エピック外の前提は子として起動せず、' "$LOOP"
}

@test "child: checks prerequisite progress before a dependency stop and records idle prerequisite" {
  s="$(child_section)"
  grep -qF 'gh pr list' <<<"$s"
  grep -qF 'epic-state' <<<"$s"
  grep -qF 'assignees' <<<"$s"
  grep -qE '^前提の進み具合: .*前提は誰も進めていない' <<<"$s"
}

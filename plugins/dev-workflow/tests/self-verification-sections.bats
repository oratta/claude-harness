#!/usr/bin/env bats
#
# 自己検証の棚卸しの表（references/self-verification.md）に全スキルが載っていることと、対象スキルの frontmatter

setup() {
  PLUGIN_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  REPO_ROOT="$(cd "${PLUGIN_DIR}/../.." && pwd)"
  REF="${PLUGIN_DIR}/references/self-verification.md"
  TARGETS=(
    "plugins/worktree/skills/wt-setup/SKILL.md"
    "plugins/worktree/skills/wt-clean/SKILL.md"
    "plugins/infra/skills/infra-setup/SKILL.md"
    "plugins/dev-workflow/skills/push-guard-setup/SKILL.md"
  )
}

# S51: 棚卸しリストの網羅性（issue #218）。実在する SKILL.md は全件が対象表か対象外表に実パスで現れる。
# 発見は ls glob で動的に行い、スキルを新設して載せ忘れたらここで落ちる。
@test "S51: every existing SKILL.md appears in the audit list by real path" {
  audit_paths="$(awk -F '|' '
    /^#/ { in_audit = ($0 ~ /^### 対象（/ || $0 ~ /^### 対象外（/); next }
    in_audit && /^\| / { print $2 }
  ' "$REF")"
  missing=""
  for f in "${REPO_ROOT}"/plugins/*/skills/*/SKILL.md; do
    rel="${f#"${REPO_ROOT}"/}"
    grep -qF "$rel" <<<"$audit_paths" || missing="${missing} ${rel}"
  done
  [ -z "$missing" ] || { echo "not in audit list:${missing}"; return 1; }
}

# S47: skill identity (name:) unchanged vs merge-base. description は意図的な改訂を許す。
@test "S47: skill name is unchanged vs merge-base with main" {
  base="$(cd "$REPO_ROOT" && git merge-base HEAD main 2>/dev/null)" || skip "no merge-base"
  [ -n "$base" ] || skip "no merge-base"
  for rel in "${TARGETS[@]}"; do
    run bash -c "cd '$REPO_ROOT' && git diff '$base' -- '$rel' | grep -E '^[+-]name:' | wc -l | tr -d ' '"
    [ "$output" = "0" ]
  done
}

@test "S47b: every target skill still has a non-empty description" {
  for rel in "${TARGETS[@]}"; do
    f="${REPO_ROOT}/${rel}"
    desc="$(awk 'NR==1 && $0=="---"{infm=1; next} infm && $0=="---"{exit} infm' "$f" \
      | sed -n 's/^description:[[:space:]]*//p')"
    [ -n "$desc" ]
    [ "${#desc}" -ge 40 ]
  done
}

#!/usr/bin/env bats
#
# develop の実行モード channel（issue #1126）
#
# skills/develop/references/channel.md の読み替えの一覧（ファイルのパスの箇条書き）が、
# 主に聞く手順を持つ実際のファイルの一覧と一致するかを見る。
#
# spec: dev-workflow-develop

setup() {
  export LC_ALL=C.UTF-8
  PLUGIN_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  CHANNEL="${PLUGIN_DIR}/skills/develop/references/channel.md"
}

# 「## <見出し>」から次の「## 」までを切り出す
section() { awk -v h="## $1" 'index($0, h)==1{f=1; print; next} /^## /{f=0} f' "$2"; }

@test "reading rule: every file mentioning AskUserQuestion is listed by its plugin-relative path" {
  local s; s="$(section 'channel の聞き方' "$CHANNEL")"
  local files f rel n=0
  files="$(cd "$PLUGIN_DIR" && grep -rlE --exclude-dir=tests --exclude-dir=changes 'AskUserQuestion|op:owner-ask' . | sed 's|^\./||' | sort)"
  [ -n "$files" ]
  while IFS= read -r rel; do
    [ "$rel" = "skills/develop/SKILL.md" ] && continue
    [ "$rel" = "skills/develop/references/channel.md" ] && continue
    # 手順として読まれない hook の登録と本体（#1153）。hooks/ ごとは除かない
    [ "$rel" = "hooks/hooks.json" ] && continue
    [ "$rel" = "scripts/unattended-ask-guard.sh" ] && continue
    # Codex の拒否出力変換であり、channel の質問手順ではない（#1862）
    [ "$rel" = "hooks/codex/pretool-guard.py" ] && continue
    # Definitions and the vocabulary checker are not question call sites.
    case "$rel" in
      references/develop-operations.md|references/develop-providers/*.md|scripts/check-develop-operations.py) continue ;;
    esac
    n=$((n + 1))
    if ! printf '%s\n' "$s" | grep -qF "\`$rel\`"; then
      echo "読み替えの列挙に無い: $rel" >&2
      return 1
    fi
  done <<< "$files"
  [ "$n" -ge 8 ]
}

@test "reading rule: the stated file count equals the number of listed files and every listed file mentions AskUserQuestion (#1543)" {
  local s n listed f
  s="$(section 'channel の聞き方' "$CHANNEL")"
  n="$(printf '%s\n' "$s" | grep -oE '次の [0-9]+ 個' | grep -oE '[0-9]+' | head -1)"
  [ -n "$n" ]
  listed="$(printf '%s\n' "$s" | grep -oE '^- `[^`]+`$' | sed -E 's/^- `(.*)`$/\1/')"
  [ "$(printf '%s\n' "$listed" | grep -c .)" -eq "$n" ]
  while IFS= read -r f; do
    grep -qE 'AskUserQuestion|op:owner-ask' "$PLUGIN_DIR/$f" || { echo "AskUserQuestion に触れない: $f" >&2; return 1; }
  done <<< "$listed"
}

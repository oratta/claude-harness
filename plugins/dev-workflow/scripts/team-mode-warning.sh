#!/usr/bin/env bash
# SessionStart hook: チーム機能（CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS）が有効なら警告する（#591）。
# 有効だと名前付き spawn が teammate になり、subagent_type の道具制限・本文が無視される（#330）。
# 無効とみなす値: 未設定・空・0・false（大文字小文字を区別しない）。それ以外は有効として警告する。
#
# このプラグインの hook のほとんどが使う python3 が無いことも、ここが代表して知らせる（references/hook-failure.md。#1641）。
# この hook には切るスイッチも設定も無く、ほかの hook は python3 が無ければ黙って通す。
# 警告と重なるときは同じ JSON の systemMessage に両方を入れ、python3 だけなら終了コード 1 と stderr の 1 行にする
# （セッション開始はどちらでも止まらない）。
set -uo pipefail

NO_PYTHON=""
command -v python3 >/dev/null 2>&1 \
  || NO_PYTHON="[dev-workflow team-mode-warning] 効いていない: dev-workflow プラグインの、Python で判定するすべての hook（コマンド「python3」が見つからない）"

VALUE="${CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS:-}"
LOWER="$(printf '%s' "$VALUE" | tr '[:upper:]' '[:lower:]')"
case "$LOWER" in
  "" | 0 | false)
    [ -n "$NO_PYTHON" ] || exit 0
    echo "$NO_PYTHON" >&2
    exit 1
    ;;
esac

# JSON は固定文なので、python3 に頼らずそのまま出す（実行環境に依存せず警告が消えないように）。
WARN="警告: CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS が有効です。チーム機能が有効だと、名前付きで起こした担当が teammate として起動し、担当種別 の定義（道具の制限・本文）が無視されます。op:role-start（references/develop-operations.md#op-role-start）で develop は W / G を名前付きで起こすため、読み取り専用の種別も Bash・Edit を持ちます。CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS を未設定か 0 にしてから develop を回してください。"
printf '{"systemMessage": "%s", "hookSpecificOutput": {"hookEventName": "SessionStart", "additionalContext": "%s"}}\n' \
  "${WARN}${NO_PYTHON:+ ${NO_PYTHON}}" "$WARN"
exit 0

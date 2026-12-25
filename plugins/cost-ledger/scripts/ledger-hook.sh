#!/bin/sh
# cost-ledger の Stop hook。会話ログの増えた分を台帳へ追記する。
#
# - 台帳の場所は userConfig の LEDGER_PATH（環境変数 CLAUDE_PLUGIN_OPTION_LEDGER_PATH）を優先し、
#   空なら従来の COST_LEDGER_PATH を使う。見つけた値は COST_LEDGER_PATH に写して python に渡す
# - どちらも空なら python3 を起動せずに抜ける（hook からは利用者に聞けない。
#   聞くのは /cost のコマンド本文の役目）
# - 失敗しても応答を止めない（exit 2 は返さない）。python3 か部品が無い・台帳に書けないときは、終了コード 1 と
#   stderr の 1 行で知らせる（決まり: plugins/dev-workflow/references/hook-failure.md）。応答ごとに
#   動くので 1 セッションに 1 回。控えを置けないときと、画面に出ないサブエージェントの呼び出しでは毎回
# - hook の JSON（stdin）は、知らせを 1 回にするための session_id と agent_id だけを見る。会話ログのルート全体を歩くので、サブエージェントの
#   会話ログも同じ回で拾う
input="$(cat 2>/dev/null)"
# 置換されなかったプレースホルダ（${user_config. で始まる値）は未設定と同じに扱う
# （cost_ledger.py の ledger_path() と同じ規則。作業ディレクトリに台帳を作らせない）
case "${CLAUDE_PLUGIN_OPTION_LEDGER_PATH:-}" in "\${user_config."*) CLAUDE_PLUGIN_OPTION_LEDGER_PATH= ;; esac
COST_LEDGER_PATH="${CLAUDE_PLUGIN_OPTION_LEDGER_PATH:-${COST_LEDGER_PATH:-}}"
[ -n "$COST_LEDGER_PATH" ] || exit 0
export COST_LEDGER_PATH

tell() {
  rest="${input#*\"session_id\"}"
  sid="${rest#*\"}"
  sid="${sid%%\"*}"
  case "${rest%%\"*}" in *[!:\ ]*) sid= ;; esac  # 名前のすぐ後ろが文字列の値でない
  case "$input" in *'"agent_id"'*) sid= ;; esac
  case "$sid" in ''|*[!A-Za-z0-9._-]*) ;;
    *)
      mark="${TMPDIR:-/tmp}/cost-ledger-ledger-hook-failed-$sid"
      # 有無を見てから作ると、同時に動いた呼び出しが 2 本とも知らせる。排他的に作り、作れた 1 本だけが知らせる
      (set -C; : >"$mark") 2>/dev/null || { [ -e "$mark" ] && exit 0; } ;;
  esac
  echo "[cost-ledger ledger-hook] 効いていない: 会話ログのコストの台帳への追記（${1:-原因は不明}）" >&2
  exit 1
}

command -v python3 >/dev/null 2>&1 || tell "python3 が無い"
sync="$(dirname "$0")/cost_ledger.py"
[ -f "$sync" ] || tell "cost_ledger.py が無い"
err="$(python3 -E -s "$sync" ledger-sync --quiet </dev/null 2>&1 >/dev/null)" && exit 0
# 台帳の失敗は 1 行目、想定外の例外（Traceback）は最後の行に原因がある
case "$err" in
  Traceback*) tell "$(printf '%s\n' "$err" | tail -n 1)" ;;
  *) tell "$(printf '%s\n' "$err" | head -n 1)" ;;
esac

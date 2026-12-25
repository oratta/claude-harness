#!/usr/bin/env bash
# PostToolUse（matcher Bash）hook: PR / issue へのコメント・状態の変更・ゲート通過の直後に、
# その PR / issue の 1 本のコメントへ「ここまでのコスト」を 1 行積む。LLM のトークンは使わない。
# 規範の正本は openspec の spec `cost-ledger-gate-report` と `cost-ledger-timeline`。
#
#   きっかけ: gh pr create / gh pr comment / gh pr ready / gh pr close / gh pr reopen /
#             gh pr merge / gh issue comment / gh issue close / gh issue reopen /
#             gh api の REST の直叩き（issues/<番号>/comments への POST・pulls/<番号> と
#             issues/<番号> への state の PATCH・pulls/<番号>/merge への PUT）/
#             agent-review:passed の付与
#   緊急停止 COST_LEDGER_GATE_REPORT=off（上のきっかけすべてを止める）
#
# 既定では GitHub に何も書かない。書くのは、利用者がリポジトリの外に置いた許可の一覧
# （COST_LEDGER_WRITE_REPOS_FILE、無ければ $HOME/.config/cost-ledger/write-repos）に載っている
# リポジトリだけ（spec `cost-ledger-write-allowlist`）。評価の順は、緊急停止 → 一覧のファイルが
# 無いか大きさ 0 か → きっかけの文字列の有無。一覧のファイルが無い・大きさ 0 なら、stdin も読まず
# python3 も起動せずに抜ける。ここで見るのは「空でないファイルがあるか」だけの近道で、中身の判定
# （書式・持ち主と権限・作業中のリポジトリの中に置かれていないか・対象が載っているか）は必ず
# write_allow.py の allowed() が行う。
#
# この hook は全 Bash 呼び出しで起動するので、stdin にきっかけの文字列がどれも無ければ
# JSON のパースも jq・python3 の起動もせずに抜ける（fast path）。判定対象が payload 全体なのは
# tool_response（コマンドの出力）も入るためで、文字列を表示しただけの呼び出しも通るが、
# その先の厳密な判定（gate_report.py）で落ちて無音で終わるだけになる。
# gh api は読み取りが頻繁に走るので、文字列 3 つ（gh api・/issues/ か /pulls/・空白に続く
# 書き込みのオプション）がそろったときだけ通す。読み取り（GET）では python3 を起動しない。
#
# ここと gate_report.py の同期部分が行うのはコマンド文字列の判定だけ。GitHub への問い合わせ・
# 集計・書き込みは、gate_report.py が自分を切り離して起こした裏のプロセスで行う（セッションを
# 待たせない）。COST_LEDGER_HOOK_FOREGROUND=1 のときは切り離さず、その場で最後まで実行する
# （テストと実測のため）。
#
# stdout には何も出さない（文脈に何も入れないため）。部品が無い・入力を読めないときは、終了コード 1 と
# stderr の 1 行で知らせる。ゲートは止まらない（決まり: plugins/dev-workflow/references/hook-failure.md）。
# 裏のプロセスの失敗は知らせない。
set -u

tell() {
  echo "[cost-ledger gate-report] 効いていない: PR・issue へのコストの記録（${1:-原因は不明}）" >&2
  exit 1
}

[ "${COST_LEDGER_GATE_REPORT:-on}" = "off" ] && exit 0
write_repos="${COST_LEDGER_WRITE_REPOS_FILE:-${HOME:+$HOME/.config/cost-ledger/write-repos}}"
[ -n "$write_repos" ] || exit 0
[ -s "$write_repos" ] || exit 0
payload="$(cat)" || exit 0
case "$payload" in
  *agent-review:passed*) ;;
  *"gh pr comment"*|*"gh pr ready"*|*"gh pr close"*|*"gh pr merge"*) ;;
  *"gh pr create"*|*"gh pr reopen"*) ;;
  *"gh issue comment"*|*"gh issue close"*|*"gh issue reopen"*) ;;
  *"gh api"*)
    case "$payload" in
      *"/issues/"*|*"/pulls/"*) ;;
      *) exit 0 ;;
    esac
    case "$payload" in
      *" -X"*|*" --method"*|*" -f"*|*" -F"*|*" --field"*|*" --raw-field"*|*" --input"*) ;;
      *) exit 0 ;;
    esac ;;
  *) exit 0 ;;
esac

command -v python3 >/dev/null 2>&1 || tell "python3 が無い"
command -v gh >/dev/null 2>&1 || tell "gh が無い"
# gate_report.py と cost_ledger.py は CLAUDE_PLUGIN_ROOT ではなくこのスクリプトの隣から引く。
# dirname は使わない（PATH に無いと cd "" が成功してカレントディレクトリを引く。#854）。
scripts_dir="${0%/*}"
[ "$scripts_dir" != "$0" ] || exit 0
scripts_dir="$(cd "$scripts_dir" 2>/dev/null && pwd)" || exit 0
for part in gate_report write_allow cost_ledger; do
  [ -f "$scripts_dir/$part.py" ] || tell "$part.py が無い"
done

# payload は stdin から読ませる。環境変数や引数に載せると長い出力で ARG_MAX を超えて hook が落ちる。
# -E -s で起動し、PYTHON* の環境変数（PYTHONPATH など）とユーザー site を検索パスに使わない。-I は付けない:
# -I はスクリプトのディレクトリも検索パスから外すので、隣の cost_ledger.py・write_allow.py を import できなくなる（#847）。
# 失敗したときの stderr は Traceback なので、原因のある最後の行だけを知らせる。
err="$(printf '%s' "$payload" 2>/dev/null | python3 -E -s "$scripts_dir/gate_report.py" 2>&1 >/dev/null)" \
  || tell "${err##*$'\n'}"
exit 0

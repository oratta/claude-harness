#!/usr/bin/env bash
# PreToolUse hook: シークレットの値が画面（transcript）に出る形の Bash と Read を実行前に止める。
# 判定の本体は隣の secret-guard.py。ここは無効化のスイッチと python3 の有無を見て起動するだけ。
#
# 無効化: hook プロセスの環境変数 CAPABILITY_REGISTRY_SECRET_GUARD=off
# （settings.json の env か起動時の環境で設定する。コマンド文字列の前置きでは効かない）。
#
# 失敗しても操作は通す。python3 が本体を開けないと exit 2 になり、hook の exit 2 はツール呼び出しを
# 止めてしまうので、exec せず、失敗はどれも終了コード 1 にする。拒否は stdout の JSON で伝わるので、終了コードに頼らない。
# python3 か本体が無い・入力を読めない・検査が落ちたときは、効いていないことを終了コード 1 と stderr の 1 行で知らせる
# （決まり: plugins/dev-workflow/references/hook-failure.md）。

[ "${CAPABILITY_REGISTRY_SECRET_GUARD:-}" = "off" ] && exit 0

# 全 Bash・Read で動くので、知らせるのは 1 セッションに 1 回。控えを置けないときは毎回。サブエージェントの
# 呼び出しは画面に出ないので、控えを作らない。PATH が空でも動くよう、シェルの組み込みだけで書く
tell() {
  local input='' sid='' mark
  IFS= read -r -d '' input
  [[ "$input" =~ \"session_id\"[[:space:]]*:[[:space:]]*\"([A-Za-z0-9._-]+)\" ]] && sid="${BASH_REMATCH[1]}"
  if [ -n "$sid" ] && ! [[ "$input" =~ \"agent_id\"[[:space:]]*:[[:space:]]*\"[^\"] ]]; then
    mark="${TMPDIR:-/tmp}/capability-registry-secret-guard-failed-${sid}"
    # 有無を見てから作ると、同時に動いた呼び出しが 2 本とも知らせる。排他的に作り、作れた 1 本だけが知らせる
    (set -C; : >"$mark") 2>/dev/null || { [ -e "$mark" ] && exit 0; }
  fi
  echo "[capability-registry secret-guard] 効いていない: シークレットを画面に出すコマンドを止める検査（${1:-原因は不明}）" >&2
  exit 1
}

command -v python3 >/dev/null 2>&1 || tell "python3 が無い"

d=${0%/*}; [ "$d" = "$0" ] && d=.
[ -r "$d/secret-guard.py" ] || tell "secret-guard.py が無い"
# 空の本体は python3 が終了コード 0・無出力で終え、検査しないまま黙って通す
[ -s "$d/secret-guard.py" ] || tell "secret-guard.py が空"
# 失敗したときの stderr は Traceback なので、原因のある最後の行だけを知らせる。拒否の JSON は fd 3 で stdout へ通す
{ err="$(python3 -I "$d/secret-guard.py" 2>&1 >&3)"; } 3>&1 || tell "${err##*$'\n'}"
exit 0

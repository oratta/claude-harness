#!/usr/bin/env bash
# session-proc-mark.sh — SessionStart hook（issue #470）と PostToolUse（Bash）hook（genetta-inc/flatmate#2385）
#
# SessionStart:
# 1. セッションの持ち主の Claude Code プロセスを親をたどって見つけ、目印
#    `export CLAUDE_SESSION_PROC_MARK=<claude_pid>.<start_token>` を CLAUDE_ENV_FILE に 1 行追記する。
#    Bash ツールから起動したプロセスはツールの種類を問わずこの目印を引き継ぐ。
# 2. 前回から既定 10 分以上たっていれば、落ちたセッションの分の掃除（reaper --sweep）を
#    切り離して起動する。スタンプファイルはログと同じディレクトリに置く。
#
# PostToolUse（Bash）:
#   裏に回った呼び出し（tool_response.backgroundTaskId があるか tool_input.run_in_background が真）の
#   ときだけ、その呼び出しのシェルの子孫のうち環境変数が読めないものを記録する（reaper の srp_record）。
#   すべての Bash 呼び出しで走るので、裏に回っていない呼び出しは文字列の判定だけで抜ける
#   （reaper の source も JSON の解析もしない）。掃除のスタンプは見ない。
#
# fail-soft 厳守: 会話に何も出力せず、何が起きても exit 0（wt-setup-guard.sh と同じ方針）。

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REAPER="$SCRIPT_DIR/session-proc-reaper.sh"

payload=$(cat 2>/dev/null) || payload=""

if [[ $payload =~ \"hook_event_name\"[[:space:]]*:[[:space:]]*\"PostToolUse\" ]]; then
  # 裏に回っていない呼び出しはここで抜ける。JSON の空白の有無（"run_in_background": true と
  # "run_in_background":true）で判定を変えない
  if ! [[ $payload =~ \"backgroundTaskId\" ]] &&
    ! [[ $payload =~ \"run_in_background\"[[:space:]]*:[[:space:]]*true ]]; then
    exit 0
  fi
  {
    # shellcheck source=session-proc-reaper.sh
    . "$REAPER" || exit 0
    cmdf=$(mktemp "${TMPDIR:-/tmp}/srp-cmd.XXXXXX") || exit 0
    # 文字列で当たったら JSON を解いて確かめ直す。出力は 1 行目に agent_id（無ければ空）、
    # コマンドはファイルに書く。裏に回っていなければ何も出さず終了コード 3
    agent=$(printf '%s' "$payload" | perl -MJSON::PP -e '
      my $cmdf = shift;
      local $/; my $in = <STDIN>;
      my $d = eval { JSON::PP->new->utf8->allow_nonref->decode($in) };
      exit 3 unless ref $d eq "HASH";
      my $ti = ref $d->{tool_input} eq "HASH" ? $d->{tool_input} : {};
      my $tr = ref $d->{tool_response} eq "HASH" ? $d->{tool_response} : {};
      my $rib = $ti->{run_in_background};
      my $bg = (defined $tr->{backgroundTaskId} && $tr->{backgroundTaskId} ne "")
            || (defined $rib && JSON::PP::is_bool($rib) && $rib);
      exit 3 unless $bg;
      my $cmd = $ti->{command};
      exit 3 unless defined $cmd && !ref $cmd && $cmd ne "";
      open(my $fh, ">:utf8", $cmdf) or exit 3;
      print $fh $cmd; close $fh;
      my $a = $d->{agent_id};
      print((defined $a && !ref $a) ? $a : "");
    ' "$cmdf") || { rm -f "$cmdf"; exit 0; }
    if [ -z "$agent" ]; then
      agent=main
    elif ! srp_valid_agent "$agent"; then
      agent=-   # 形の合わない agent_id はセッション終了時だけ止める側に倒す
    fi
    owner=$(srp_find_owner "${SESSION_REAPER_HOOK_PID:-$$}") || owner=""
    if [ -n "$owner" ] && mark=$(srp_mark_for "$owner"); then
      srp_record "$mark" "$owner" "$agent" "$cmdf"
    else
      srp_log "no-owner hook_pid=${SESSION_REAPER_HOOK_PID:-$$} trigger=post-tool-use"
    fi
    rm -f "$cmdf"
  } >/dev/null 2>&1
  exit 0
fi

{
  # shellcheck source=session-proc-reaper.sh
  . "$REAPER" || exit 0

  owner=$(srp_find_owner "${SESSION_REAPER_HOOK_PID:-$$}") || owner=""
  if [ -n "$owner" ] && mark=$(srp_mark_for "$owner"); then
    if [ -n "${CLAUDE_ENV_FILE:-}" ]; then
      # 他のプラグインも同じファイルに書くので追記だけする。export を落とすと子プロセスに渡らない
      printf 'export %s=%s\n' "$SRP_MARK_VAR" "$mark" >>"$CLAUDE_ENV_FILE" 2>/dev/null || true
    fi
  else
    srp_log "no-owner hook_pid=${SESSION_REAPER_HOOK_PID:-$$} trigger=session-start"
  fi

  # --- 落ちたセッションの掃除 ---
  stamp="$(srp_log_dir)/$SRP_STAMP_NAME"
  interval=${SESSION_REAPER_SWEEP_INTERVAL_SECS:-600}
  due=1
  if [ -f "$stamp" ]; then
    age=$(perl -e 'my @s = stat($ARGV[0]) or exit 1; print time - $s[9]' "$stamp" 2>/dev/null) || age=""
    case "$age" in
      ''|*[!0-9-]*) ;;
      *) [ "$age" -lt "$interval" ] && due=0 ;;
    esac
  fi
  if [ "$due" -eq 1 ]; then
    mkdir -p "$(dirname "$stamp")" 2>/dev/null
    # 先にスタンプを更新してから起動する（同時に始まったセッションが重ねて起動しないため）
    touch "$stamp" 2>/dev/null
    srp_detach env -u "$SRP_MARK_VAR" "$REAPER" --sweep
  fi
} >/dev/null 2>&1

exit 0

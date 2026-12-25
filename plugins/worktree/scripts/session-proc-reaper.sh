#!/usr/bin/env bash
# session-proc-reaper.sh — Claude のセッションが起動したプロセスを止める本体（issue #470）
#
#   session-proc-reaper.sh --session-end <mark>   持ち主の終了を待ってから、その目印のプロセスを止める
#   session-proc-reaper.sh --sweep                持ち主がもういない目印のプロセスを全部止める
#   session-proc-reaper.sh --subagent-stop <mark> <agent_id>
#                                                 そのサブエージェントが記録し、シェルがもう終わった記録を止める
#
# 記録: PostToolUse（Bash）で、裏に回った呼び出しのシェルの子孫のうち
# 環境変数が読めないもの（tail 等。目印でたどれない）を session-proc-ledger/<mark> に 1 行ずつ残す
# （srp_record。session-proc-mark.sh から呼ぶ）。行の形は
#   <pid> <start_token> <shell_pid> <shell_start_token> <持ち主の欄> <comm>
# 持ち主の欄はサブエージェントの agent_id、メインは main、どの呼び出しか決まらなければ -。
# セッション終了・掃除・SubagentStop は、記録のうち同じ PID・同じ開始時刻・同じ comm で生きている
# ものを止める（kind ledger）。
#
# 目印: 環境変数 CLAUDE_SESSION_PROC_MARK=<claude_pid>.<start_token>。SessionStart フック
# （session-proc-mark.sh）が CLAUDE_ENV_FILE に書き、Bash ツールから起動したプロセスが引き継ぐ。
#
# 止める対象（守備範囲）: 入力は `ps -U <自分の uid>` の一覧と上の記録だけ。拾うのは目印を持つ
# プロセス、そこから環境変数が読めないプロセスだけを経由して届く子孫、記録と一致して生きている
# もの（目印を持つ祖先がいなくなっていても拾う）。目印からたどるときは、環境変数が読めて目印を持たない
# プロセス（無い・空・別の値）に当たったら、そのプロセスも配下も見ない。止め漏れは wt-clean の
# kill_devserver_under が最後に拾うので、報告のたびに判定規則を足していかない。
#
# このファイルは session-proc-mark.sh / session-proc-end.sh からも source される。
# source されたときは関数の定義だけを行い、main は走らせない。
#
# テスト用の環境変数（本番で設定する想定はない）:
#   SESSION_REAPER_OWNER_WAIT_SECS      持ち主の終了を待つ上限（既定 30）
#   SESSION_REAPER_TERM_GRACE_SECS      TERM から生存確認までの待ち（既定 3）
#   SESSION_REAPER_SWEEP_INTERVAL_SECS  掃除の最小間隔（既定 600。session-proc-mark.sh が読む）
#   SESSION_REAPER_PS_FIXTURE_DIR       ps を実行せずこのディレクトリの固定出力を読む。このときは
#                                       信号を送らず DRY 行をログに書くだけにする
#                                       （ps-env.txt: pid ppid command+env / ps-comm.txt: pid stat comm /
#                                        lstart.txt: pid lstart / ps-args.txt: pid ppid pgid command）
#   SESSION_REAPER_LOG_DIR              ログとスタンプファイルの置き場所
#   SESSION_REAPER_HOOK_PID             持ち主を探し始める PID（既定はフック自身の $$）
#
# bash 3.2（macOS 標準）で動くように書く。zsh の落とし穴（`for pid in $pids`・ループ内の
# `local` の再宣言・`(` をパターンに使う）も避ける（wt-clean の kill_devserver_under と同じ注意）。

SRP_MARK_VAR=CLAUDE_SESSION_PROC_MARK
SRP_LOG_NAME=session-devserver-cleanup.log
# shellcheck disable=SC2034  # session-proc-mark.sh が使う
SRP_STAMP_NAME=session-devserver-cleanup.sweep-stamp
SRP_LOG_MAX_BYTES=1048576
SRP_LEDGER_DIR_NAME=session-proc-ledger

# --- ps の出どころ（固定出力か実際の ps か） ---

# pid ppid command（argv と環境変数が空白でつながったもの）
srp_ps_env_list() {
  if [ -n "${SESSION_REAPER_PS_FIXTURE_DIR:-}" ]; then
    cat "$SESSION_REAPER_PS_FIXTURE_DIR/ps-env.txt" 2>/dev/null
  else
    # macOS の ps は BSD 形式の eww と -U を同時に使えないので -E を使う
    LC_ALL=C ps -U "$(id -u)" -ww -E -o pid=,ppid=,command= 2>/dev/null
  fi
}

# pid stat comm（comm は空白を含みうるので最後の列）
srp_ps_comm_list() {
  if [ -n "${SESSION_REAPER_PS_FIXTURE_DIR:-}" ]; then
    cat "$SESSION_REAPER_PS_FIXTURE_DIR/ps-comm.txt" 2>/dev/null
  else
    LC_ALL=C ps -U "$(id -u)" -o pid=,stat=,comm= 2>/dev/null
  fi
}

# 固定出力のファイル $1 から pid $2 の行の 2 列目以降を返す
srp_fixture_field() { # <file> <pid>
  awk -v p="$2" '$1 == p { sub(/^[ \t]*[0-9]+[ \t]+/, ""); print; exit }' \
    "$SESSION_REAPER_PS_FIXTURE_DIR/$1" 2>/dev/null
}

srp_proc_ppid() { # <pid>
  if [ -n "${SESSION_REAPER_PS_FIXTURE_DIR:-}" ]; then
    srp_fixture_field ps-env.txt "$1" | awk '{print $1}'
  else
    ps -o ppid= -p "$1" 2>/dev/null | tr -d ' '
  fi
}

srp_proc_comm() { # <pid>
  if [ -n "${SESSION_REAPER_PS_FIXTURE_DIR:-}" ]; then
    srp_fixture_field ps-comm.txt "$1" | sed -E 's/^[^[:space:]]+[[:space:]]+//'
  else
    ps -o comm= -p "$1" 2>/dev/null
  fi
}

# 固定出力 $1 の各行の、先頭 $2 列のうしろに lstart.txt の開始時刻（5 列。無ければ -）を挟む
srp_fixture_with_lstart() { # <file> <lead_columns>
  awk -v lead="$2" '
    FILENAME == ARGV[1] { p = $1; $1 = ""; sub(/^ +/, ""); ls[p] = $0; next }
    {
      p = $1; head = ""
      for (i = 1; i <= lead; i++) { head = head $1 " "; sub(/^[ \t]*[^ \t]+[ \t]*/, "") }
      print head ((p in ls) ? ls[p] : "- - - - -") " " $0
    }
  ' "$SESSION_REAPER_PS_FIXTURE_DIR/lstart.txt" "$SESSION_REAPER_PS_FIXTURE_DIR/$1" 2>/dev/null
}

# pid ppid lstart（5 列） command（argv と環境変数）。記録で子孫を特定するのに使う。開始時刻を同じ
# 1 回の ps で取る（あとから PID ごとに読むと、間に別のプロセスへ渡った PID の開始時刻を記録する）。
srp_ps_env_start_list() {
  if [ -n "${SESSION_REAPER_PS_FIXTURE_DIR:-}" ]; then
    srp_fixture_with_lstart ps-env.txt 2
  else
    LC_ALL=C TZ=UTC ps -U "$(id -u)" -ww -E -o pid=,ppid=,lstart=,command= 2>/dev/null
  fi
}

# pid ppid pgid lstart（5 列） command（環境変数を含まない argv）。今の呼び出しのシェルを探すのに使う。
# ps は argv の制御文字を \ooo（改行は \012）で、ロケールが C だと非 ASCII を M- の形で表示する。
# 呼び出しのコマンドと比べるので、文字だけ UTF-8 のロケールで読む（macOS の en_US.UTF-8）。lstart の
# 書式は srp_start_token と同じ C・UTC に揃える（LC_ALL は個別の指定より強いので空にする）。
srp_ps_args_list() {
  if [ -n "${SESSION_REAPER_PS_FIXTURE_DIR:-}" ]; then
    srp_fixture_with_lstart ps-args.txt 3
  else
    LC_ALL='' LC_CTYPE=en_US.UTF-8 LC_TIME=C TZ=UTC \
      ps -U "$(id -u)" -ww -o pid=,ppid=,pgid=,lstart=,command= 2>/dev/null
  fi
}

srp_proc_args() { # <pid>
  if [ -n "${SESSION_REAPER_PS_FIXTURE_DIR:-}" ]; then
    srp_fixture_field ps-env.txt "$1" | sed -E 's/^[0-9]+[[:space:]]+//'
  else
    ps -ww -o command= -p "$1" 2>/dev/null
  fi
}

# comm の basename（ログインシェルの先頭の `-` を落とす）
srp_basename() {
  local c=$1
  c=${c#-}
  c=${c##*/}
  printf '%s' "$c"
}

# --- 持ち主と目印 ---

# 開始時刻から英数字以外を除いたもの。LC_ALL=C を付けないと macOS の lstart はロケールで
# 書式が変わり、目印付けと生存判定が別ロケールで走ると生きている持ち主を死んだと誤判定する。
# lstart は TZ の現地時刻で出るので、TZ=UTC も固定する（TZ の違う環境で走っても同じ値になる）。
# プロセスが無ければ空。
srp_start_token() { # <pid>
  if [ -n "${SESSION_REAPER_PS_FIXTURE_DIR:-}" ]; then
    srp_fixture_field lstart.txt "$1" | LC_ALL=C tr -cd 'A-Za-z0-9'
  else
    LC_ALL=C TZ=UTC ps -o lstart= -p "$1" 2>/dev/null | LC_ALL=C tr -cd 'A-Za-z0-9'
  fi
}

# $1 から親をたどり（上限 8 段）、最初に見つかった Claude Code の PID を返す。
# comm の basename が claude（ネイティブ版）か、node で引数に @anthropic-ai/claude-code を含む（npm 版）。
srp_find_owner() { # <start_pid>
  local pid=$1 i=0 comm
  while [ "$i" -lt 8 ]; do
    case "$pid" in ''|0|1|*[!0-9]*) return 1 ;; esac
    comm=$(srp_basename "$(srp_proc_comm "$pid")")
    case "$comm" in
      claude) printf '%s' "$pid"; return 0 ;;
      node)
        case "$(srp_proc_args "$pid")" in
          *@anthropic-ai/claude-code*) printf '%s' "$pid"; return 0 ;;
        esac ;;
    esac
    pid=$(srp_proc_ppid "$pid")
    i=$((i + 1))
  done
  return 1
}

srp_mark_for() { # <owner_pid>
  local tok
  tok=$(srp_start_token "$1")
  [ -n "$tok" ] || return 1
  printf '%s.%s' "$1" "$tok"
}

srp_valid_mark() { # <mark>
  printf '%s' "$1" | grep -Eq '^[0-9]+\.[A-Za-z0-9]+$'
}

# 目印の持ち主（PID と開始時刻の組）が生きているか
srp_owner_alive() { # <mark>
  local pid=${1%%.*} tok=${1#*.}
  [ "$(srp_start_token "$pid")" = "$tok" ]
}

# --- 止める対象の決定 ---

# 「環境変数が読めない」= `[A-Za-z_][A-Za-z0-9_]*=` の形の語が 1 つも無い（srp_select_targets の awk が判定する）。

# 目印 $1 の対象を「pid kind ppid comm」で 1 行ずつ出す（kind は mark か desc）。子を親より先の順に出す。
# $2 は除く PID の空白区切り（自分自身とその祖先）。除いた PID の配下にも降りない。
srp_select_targets() { # <mark> <exclude_pids>
  local commf envf
  commf=$(mktemp "${TMPDIR:-/tmp}/srp-comm.XXXXXX") || return 1
  envf=$(mktemp "${TMPDIR:-/tmp}/srp-env.XXXXXX") || { rm -f "$commf"; return 1; }
  srp_ps_comm_list >"$commf"
  srp_ps_env_list >"$envf"
  if [ ! -s "$commf" ]; then
    srp_log "none mark=$1 trigger=- reason=ps-comm-empty"
    rm -f "$commf" "$envf"
    return 1
  fi
  awk -v want="${SRP_MARK_VAR}=$1" -v excl=" $2 " '
    FILENAME == ARGV[1] {
      p = $1
      if ($2 ~ /^Z/) { zombie[p] = 1; next }   # ゾンビは止める対象ではない（kill しても残る）
      sub(/^[ \t]*[0-9]+[ \t]+[^ \t]+[ \t]+/, ""); comm[p] = $0; next
    }
    {
      p = $1; pp = $2
      if (p !~ /^[0-9]+$/ || (p in zombie)) next
      parent[p] = pp; seen[p] = 1; order[n++] = p
      kids[pp] = kids[pp] " " p
      readable[p] = 0; marked[p] = 0
      for (i = 3; i <= NF; i++) {
        if ($i ~ /^[A-Za-z_][A-Za-z0-9_]*=/) readable[p] = 1
        if ($i == want) marked[p] = 1
      }
    }
    END {
      qh = 0; qt = 0
      for (k = 0; k < n; k++) {
        p = order[k]
        if (!marked[p] || index(excl, " " p " ")) continue
        add[p] = "mark"; q[qt++] = p
      }
      while (qh < qt) {
        x = q[qh++]
        m = split(kids[x], ch, " ")
        for (j = 1; j <= m; j++) {
          c = ch[j]
          if (c == "" || (c in add) || index(excl, " " c " ")) continue
          if (marked[c]) continue          # 目印ありはそれ自体が根として拾われている
          if (readable[c]) continue        # 読めて目印が無い・空・別の値 -> 打ち切り
          add[c] = "desc"; q[qt++] = c
        }
      }
      # 子を親より先に出す（q の逆順）。親を先に止めると読めない子は PPID が 1 に変わり、
      # 送る直前の読み直し（同じ PPID か）で外れて止まらずに残る
      for (k = qt - 1; k >= 0; k--) {
        p = q[k]
        print p, add[p], parent[p], comm[p]
      }
    }
  ' "$commf" "$envf"
  rm -f "$commf" "$envf"
}

# 自分自身とその祖先の PID（空白区切り）
srp_self_and_ancestors() {
  local pid=$$ out="" i=0
  while [ "$i" -lt 64 ]; do
    case "$pid" in ''|0|*[!0-9]*) break ;; esac
    out="$out $pid"
    [ "$pid" = 1 ] && break
    pid=$(ps -o ppid= -p "$pid" 2>/dev/null | tr -d ' ')
    i=$((i + 1))
  done
  printf '%s' "${out# }"
}

# --- ログ ---

srp_log_dir() {
  if [ -n "${SESSION_REAPER_LOG_DIR:-}" ]; then
    printf '%s' "$SESSION_REAPER_LOG_DIR"
  elif [ -n "${CLAUDE_PLUGIN_DATA:-}" ]; then
    printf '%s' "$CLAUDE_PLUGIN_DATA"
  else
    printf '%s' "$HOME/.claude/logs"
  fi
}

srp_log() { # <message>
  local dir f size
  dir=$(srp_log_dir)
  mkdir -p "$dir" 2>/dev/null || return 0
  f="$dir/$SRP_LOG_NAME"
  if [ -f "$f" ]; then
    size=$(wc -c <"$f" 2>/dev/null | tr -d ' ')
    if [ "${size:-0}" -gt "$SRP_LOG_MAX_BYTES" ] 2>/dev/null; then
      mv -f "$f" "$f.1" 2>/dev/null || true
    fi
  fi
  printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$1" >>"$f" 2>/dev/null || true
}

# --- 記録（裏に回した Bash のシェルの子孫） ---

srp_ledger_dir() { printf '%s/%s' "$(srp_log_dir)" "$SRP_LEDGER_DIR_NAME"; }

srp_ledger_file() { # <mark>
  printf '%s/%s' "$(srp_ledger_dir)" "$1"
}

# 持ち主 $1 の直接の子でグループのリーダーのシェルのうち、引数の最初の `eval '` と最後の
# `' < /dev/null` に挟まれた部分が、ファイル $2 のコマンドを引用の形（' -> '"'"'、制御文字 -> \ooo）に
# したものと完全に一致するものを「PID.開始時刻」で 1 行ずつ返す。空白や引用符だけが違うものも別のコマンドなので、
# ゆるめた比べ直しはしない（完全一致が無ければ何も返さない）。
#
# 守備範囲: 入力は候補の引数とフックの入力のコマンドだけ。拾いたい誤りは別の呼び出しのシェルを
# 今の呼び出しのものとして記録すること。同じコマンドの並行起動（2 本以上）・自分のシェルが先に
# 終わった（0 本）・引数の形が変わった（0 本）は呼び出し側が - と record-miss に倒す。
# 引数の形が変わるたびに取り出し方を足していくことを完了条件にしない。ps は改行を \012 と出すので、
# 改行と、コマンドに文字で書いた \012 は区別できない（ps の出力に違いが残らない。守備範囲の外）。
srp_find_tool_shells() { # <owner_pid> <command_file>
  srp_ps_args_list | perl -e '
    my ($owner, $cmdf) = @ARGV;
    open(my $fh, "<", $cmdf) or exit 0;
    local $/; my $cmd = <$fh>; close $fh;
    $cmd = "" unless defined $cmd;
    (my $q = $cmd) =~ s/\x27/\x27"\x27"\x27/g;
    $q =~ s/([\x00-\x1f\x7f])/sprintf("\\%03o", ord $1)/ge;
    $/ = "\n";
    while (my $l = <STDIN>) {
      chomp $l;
      next unless $l =~ /^\s*(\d+)\s+(\d+)\s+(\d+)\s+((?:\S+\s+){4}\S+)\s(.*)$/;
      my ($pid, $ppid, $pgid, $tok, $args) = ($1, $2, $3, $4, $5);
      $tok =~ s/[^A-Za-z0-9]//g;
      next unless $ppid eq $owner && $pid eq $pgid;
      my $a = index($args, "eval \x27");
      my $b = rindex($args, "\x27 < /dev/null");
      next if $a < 0 || $b < 0;
      $a += 6;
      next if $b < $a;
      print "$pid.$tok\n" if substr($args, $a, $b - $a) eq $q;
    }
  ' "$1" "$2" 2>/dev/null
}

# シェル（空白区切りの「PID.開始時刻」）の子孫のうち、環境変数が読めないものだけを経由して届く読めない
# ものを「pid start_token shell_pid shell_start_token comm」で親を先に出す。開始時刻は子孫を特定した
# 一覧のもの。シェルの PID がその一覧で別の開始時刻なら使い回しなので、配下を出さない。シェル自身は含めない。環境変数が読めるもの（目印の有無・値を
# 問わない）に当たったら、そのプロセスも配下も出さない（目印を持つ dev サーバーは目印の側で止まる）。
srp_select_shell_descendants() { # <pid.start_token ...>
  local commf envf
  commf=$(mktemp "${TMPDIR:-/tmp}/srp-comm.XXXXXX") || return 1
  envf=$(mktemp "${TMPDIR:-/tmp}/srp-env.XXXXXX") || { rm -f "$commf"; return 1; }
  srp_ps_comm_list >"$commf"
  srp_ps_env_start_list >"$envf"
  awk -v shells=" $1 " '
    FILENAME == ARGV[1] {
      p = $1
      if ($2 ~ /^Z/) { zombie[p] = 1; next }
      sub(/^[ \t]*[0-9]+[ \t]+[^ \t]+[ \t]+/, ""); comm[p] = $0; next
    }
    {
      p = $1; pp = $2
      if (p !~ /^[0-9]+$/ || (p in zombie)) next
      kids[pp] = kids[pp] " " p
      readable[p] = 0
      t = $3 $4 $5 $6 $7; gsub(/[^A-Za-z0-9]/, "", t); tok[p] = t
      for (i = 8; i <= NF; i++) if ($i ~ /^[A-Za-z_][A-Za-z0-9_]*=/) { readable[p] = 1; break }
    }
    END {
      ns = split(shells, sh, " ")
      for (s = 1; s <= ns; s++) {
        split(sh[s], id, ".")
        if (id[1] == "" || id[2] == "" || tok[id[1]] != id[2]) continue
        qh = 0; qt = 0; q[qt++] = id[1]
        while (qh < qt) {
          x = q[qh++]
          m = split(kids[x], ch, " ")
          for (j = 1; j <= m; j++) {
            c = ch[j]
            if (c == "" || (c in done) || readable[c] || !(c in comm)) continue
            if (tok[c] == "") continue
            done[c] = 1; q[qt++] = c
            print c, tok[c], id[1], id[2], comm[c]
          }
        }
      }
    }
  ' "$commf" "$envf"
  rm -f "$commf" "$envf"
}

# 今の呼び出しのシェルの子孫を記録に追記する。<agent> はサブエージェントの agent_id か main。
# 失敗しても呼び出し元を失敗させない（mark.sh は出力を捨てて exit 0 で終わる）。
srp_record() { # <mark> <owner_pid> <agent> <command_file>
  local mark=$1 owner=$2 agent=$3 cmdf=$4 shells n who lines="" pid shell comm tok stok f
  # コマンドが目印の変数名を書いていれば（CLAUDE_SESSION_PROC_MARK= nohup ... 等）、残すつもりの
  # 起動とみなして呼び出しごと記録しない。OS 付属の子は環境変数が読めず、目印を外したことを後から見分けられない
  grep -qF "$SRP_MARK_VAR" "$cmdf" 2>/dev/null && return 0
  shells=$(srp_find_tool_shells "$owner" "$cmdf" | tr '\n' ' ')
  shells=${shells% }
  n=0
  for pid in $shells; do n=$((n + 1)); done
  if [ "$n" -eq 0 ]; then
    srp_log "record-miss mark=$mark agent=$agent trigger=post-tool-use"
    return 0
  fi
  who=$agent
  [ "$n" -gt 1 ] && who=-
  while IFS=' ' read -r pid tok shell stok comm; do
    [ -n "$pid" ] || continue
    lines="$lines$pid $tok $shell $stok $who $comm
"
  done <<EOF
$(srp_select_shell_descendants "$shells")
EOF
  [ -n "$lines" ] || return 0
  f=$(srp_ledger_file "$mark")
  mkdir -p "$(srp_ledger_dir)" 2>/dev/null || return 0
  # 1 回の書き込みで追記する（並行のフックの行と混ざらない）
  printf '%s' "$lines" >>"$f" 2>/dev/null || true
}

# 記録の行（ファイル $1）のうち、条件に合い同じ PID・同じ開始時刻・同じ comm で生きているものを
# 「pid ledger start_token comm」で子を先に（記録の逆順に）出す。$2 は除く PID、$3 が空でなければ
# 持ち主の欄がそれと一致し、記録したシェルがもういない行だけに絞る（SubagentStop）。
srp_select_ledger_targets() { # <ledger_file> <exclude_pids> [agent]
  local f=$1 excl=" $2 " agent=${3:-} pid tok shell stok who comm out=""
  [ -f "$f" ] || return 0
  while IFS=' ' read -r pid tok shell stok who comm; do
    case "$pid" in ''|*[!0-9]*) continue ;; esac
    case "$excl" in *" $pid "*) continue ;; esac
    if [ -n "$agent" ]; then
      [ "$who" = "$agent" ] || continue
      [ "$(srp_start_token "$shell")" = "$stok" ] && continue
    fi
    [ "$(srp_start_token "$pid")" = "$tok" ] || continue
    [ "$(srp_proc_comm "$pid")" = "$comm" ] || continue
    case "$out" in *"
$pid ledger "*) continue ;; esac
    out="
$pid ledger $tok $comm$out"
  done <"$f"
  printf '%s\n' "${out#
}" | sed '/^$/d'
}

# 記録の行のうち持ち主の欄が $2 のものが 1 件でもあるか
srp_ledger_has_agent() { # <ledger_file> <agent>
  [ -f "$1" ] && awk -v a="$2" '$5 == a { f = 1; exit } END { exit(f ? 0 : 1) }' "$1"
}

# --- 停止 ---

# 信号を送る直前の読み直し（PID の使い回し対策）。目印ありは同じ目印を、子孫は同じ comm・PPID を、
# 記録から加えたもの（ledger。3 列目は開始時刻）は同じ開始時刻・同じ comm を持つか。
srp_still_same() { # <pid> <kind> <ppid|start_token> <comm> <mark>
  if [ "$2" = ledger ]; then
    [ "$(srp_start_token "$1")" = "$3" ] || return 1
    [ "$(ps -o comm= -p "$1" 2>/dev/null)" = "$4" ]
  elif [ "$2" = mark ]; then
    ps -ww -E -o command= -p "$1" 2>/dev/null |
      awk -v want="${SRP_MARK_VAR}=$5" '{ for (i = 1; i <= NF; i++) if ($i == want) { f = 1; exit } } END { exit(f ? 0 : 1) }'
  else
    [ "$(ps -o ppid= -p "$1" 2>/dev/null | tr -d ' ')" = "$3" ] || return 1
    [ "$(ps -o comm= -p "$1" 2>/dev/null)" = "$4" ]
  fi
}

# 対象一覧（srp_select_targets の出力）に TERM → 待ち → 生存確認 → KILL を行い、ログに残す。
# 止めた件数を標準出力に返す。
srp_stop_targets() { # <targets> <mark> <trigger>
  local targets=$1 mark=$2 trig=$3 pid kind ppid comm name sent="" count=0
  [ -n "$targets" ] || { printf '0'; return 0; }
  while IFS=' ' read -r pid kind ppid comm; do
    [ -n "$pid" ] || continue
    name=$(srp_basename "$comm")
    if [ -n "${SESSION_REAPER_PS_FIXTURE_DIR:-}" ]; then
      srp_log "DRY pid=$pid comm=$name mark=$mark trigger=$trig"
      count=$((count + 1))
      continue
    fi
    if srp_still_same "$pid" "$kind" "$ppid" "$comm" "$mark" && kill -TERM "$pid" 2>/dev/null; then
      srp_log "TERM pid=$pid comm=$name mark=$mark trigger=$trig"
      sent="$sent$pid $kind $ppid $comm
"
      count=$((count + 1))
    else
      srp_log "GONE pid=$pid comm=$name mark=$mark trigger=$trig"
    fi
  done <<EOF
$targets
EOF
  if [ -n "$sent" ]; then
    sleep "${SESSION_REAPER_TERM_GRACE_SECS:-3}"
    while IFS=' ' read -r pid kind ppid comm; do
      [ -n "$pid" ] || continue
      kill -0 "$pid" 2>/dev/null || continue
      srp_still_same "$pid" "$kind" "$ppid" "$comm" "$mark" || continue
      kill -KILL "$pid" 2>/dev/null &&
        srp_log "KILL pid=$pid comm=$(srp_basename "$comm") mark=$mark trigger=$trig"
    done <<EOF
$sent
EOF
  fi
  printf '%s' "$count"
}

# --- 切り離し起動 ---

# 新しいセッション（プロセスグループも新しくなる）で起動し、呼び出し元はすぐ戻る。
# fork してから setsid するので、呼び出し元がプロセスグループリーダーでも失敗しない。
# 3 以上の fd は閉じる（フックの呼び出し元のパイプを握ったまま残らないため）。
srp_detach() { # <cmd> [args...]
  perl -MPOSIX -e '
    my $p = fork;
    exit 1 unless defined $p;
    exit 0 if $p;
    POSIX::setsid();
    POSIX::close($_) for 3 .. 255;
    exec @ARGV or exit 127;
  ' -- "$@" </dev/null >/dev/null 2>&1
}

# --- モード ---

srp_run_session_end() { # <mark>
  local mark=$1 waited=0 limit targets n excl
  limit=${SESSION_REAPER_OWNER_WAIT_SECS:-30}
  while srp_owner_alive "$mark"; do
    if [ "$waited" -ge "$limit" ]; then
      srp_log "none mark=$mark trigger=session-end reason=owner-alive"
      return 0
    fi
    sleep 1
    waited=$((waited + 1))
  done
  excl=$(srp_self_and_ancestors)
  targets=$(srp_select_targets "$mark" "$excl")
  targets=$(srp_merge_ledger_targets "$targets" "$(srp_ledger_file "$mark")" "$excl")
  n=$(srp_stop_targets "$targets" "$mark" session-end)
  [ "$n" -gt 0 ] || srp_log "none mark=$mark trigger=session-end"
  rm -f "$(srp_ledger_file "$mark")" 2>/dev/null
  return 0
}

# 目印による対象 $1 に、記録 $2 から選んだものを合わせる。
# - 目印の側に無い PID は先に置く（記録したものはシェルの子孫で、目印を持つプロセスの親ではない）
# - 目印の側に desc である PID は、その位置のまま記録の行に置き換える。desc は送る直前に親 PID で
#   照合するので、シェルが先に終わると外れて残り、記録も消えて次の掃除で拾えない
# - 目印を持つ PID（mark）は親 PID に頼らず照合できるのでそのまま
srp_merge_ledger_targets() { # <targets> <ledger_file> <exclude_pids>
  local base=$1 led
  led=$(srp_select_ledger_targets "$2" "$3")
  printf '%s\n--\n%s\n' "$led" "$base" | awk '
    $0 == "--" && !b { b = 1; next }
    $0 == "" { next }
    !b { led[$1] = $0; lo[n++] = $1; next }
    { base[m++] = $0; seen[$1] = 1 }
    END {
      for (i = 0; i < n; i++) if (!(lo[i] in seen)) print led[lo[i]]
      for (i = 0; i < m; i++) {
        split(base[i], f, " ")
        print ((f[2] == "desc" && (f[1] in led)) ? led[f[1]] : base[i])
      }
    }
  '
}

srp_run_sweep() {
  local marks mark excl targets total=0 n
  marks=$({
    srp_ps_env_list | awk -v pre="${SRP_MARK_VAR}=" '
      { for (i = 3; i <= NF; i++) if (index($i, pre) == 1) { v = substr($i, length(pre) + 1); if (v != "") print v } }
    '
    # 目印を持つプロセスが 1 本も残っていなくても、記録のファイルがあれば処理する
    ls "$(srp_ledger_dir)" 2>/dev/null
  } | sort -u)
  excl=$(srp_self_and_ancestors)
  while IFS= read -r mark; do
    [ -n "$mark" ] || continue
    srp_valid_mark "$mark" || continue
    srp_owner_alive "$mark" && continue
    targets=$(srp_select_targets "$mark" "$excl")
    targets=$(srp_merge_ledger_targets "$targets" "$(srp_ledger_file "$mark")" "$excl")
    n=$(srp_stop_targets "$targets" "$mark" sweep)
    total=$((total + n))
    rm -f "$(srp_ledger_file "$mark")" 2>/dev/null
  done <<EOF
$marks
EOF
  [ "$total" -gt 0 ] || srp_log "none mark=- trigger=sweep"
  return 0
}

# サブエージェントの終了時: そのサブエージェントが記録し、記録したシェルがもういないものだけを止める。
# 記録のファイルは書き換えない（並行の追記と競合するため）。持ち主の終了は待たない。
srp_run_subagent_stop() { # <mark> <agent_id>
  local mark=$1 agent=$2 f targets n
  f=$(srp_ledger_file "$mark")
  srp_ledger_has_agent "$f" "$agent" || return 0
  targets=$(srp_select_ledger_targets "$f" "$(srp_self_and_ancestors)" "$agent")
  n=$(srp_stop_targets "$targets" "$mark" subagent-stop)
  [ "$n" -gt 0 ] || srp_log "none mark=$mark agent=$agent trigger=subagent-stop"
  return 0
}

# agent_id として受け付ける形（記録の 1 列になるので空白・改行を含めない。main と - は予約）
srp_valid_agent() { # <agent_id>
  case "$1" in ''|main|-) return 1 ;; esac
  printf '%s' "$1" | grep -Eq '^[A-Za-z0-9_-]+$'
}

srp_main() {
  case "${1:-}" in
    --session-end)
      if ! srp_valid_mark "${2:-}"; then
        echo "session-proc-reaper: invalid mark: '${2:-}'" >&2
        return 2
      fi
      srp_run_session_end "$2" ;;
    --sweep)
      srp_run_sweep ;;
    --subagent-stop)
      if ! srp_valid_mark "${2:-}" || ! srp_valid_agent "${3:-}"; then
        echo "session-proc-reaper: invalid mark or agent_id" >&2
        return 2
      fi
      srp_run_subagent_stop "$2" "$3" ;;
    *)
      echo "usage: session-proc-reaper.sh --session-end <mark> | --sweep | --subagent-stop <mark> <agent_id>" >&2
      return 2 ;;
  esac
}

# source されたときは関数の定義だけ（mark.sh / end.sh から読み込まれる）
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  set -u
  srp_main "$@"
  exit $?
fi

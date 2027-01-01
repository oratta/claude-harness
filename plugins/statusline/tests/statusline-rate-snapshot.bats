#!/usr/bin/env bats
# Writer A-I from flatmate/scripts/test-statusline.sh, with all paths isolated.

setup() {
  SL="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)/scripts/statusline.sh"
  WORK="$(mktemp -d)"
  export HOME="$WORK/home" CLAUDE_CONFIG_DIR="$WORK/config"
  export FLATMATE_RATE_SHARE_CONF="$WORK/no-conf" STATUSLINE_API_PACE=0 STATUSLINE_CODEX=0
  unset FLATMATE_RATE_SHARE_DIR CLAUDE_RATE_SHARE_DIR CLAUDE_RATE_SHARE_CONF CLAUDE_SECURESTORAGE_CONFIG_DIR USAGE_SESSIONS_DIR CLAUDE_ACCOUNTS_FILE
  mkdir -p "$HOME" "$CLAUDE_CONFIG_DIR"
  SNAP="$CLAUDE_CONFIG_DIR/.rate-limit-snapshot"
  NOW="$(date +%s)"
  export NOW
  # `date +%s` を NOW に固定する。2 回描いて cmp する writer G が、実時計の秒の切れ目をまたぐと
  # 残り時間の分の桁（~2h 30m と ~2h 29m）がずれて落ちていた（#641）。
  # statusline-session-records.bats と同じ方式。statusline.sh は子プロセスの bash なので export -f で渡す。
  date() {
    if [ "$1" = "+%s" ]; then
      printf '%s\n' "$NOW"
    else
      command date "$@"
    fi
  }
  export -f date
}

teardown() { rm -rf "$WORK"; }

payload() {
  jq -cn --arg cwd "$WORK" --argjson five "$1" --argjson seven "$2" --argjson now "$NOW" \
    '{session_id:"writer-a",workspace:{current_dir:$cwd},model:{display_name:"Opus"},context_window:{remaining_percentage:80},rate_limits:{five_hour:{used_percentage:$five,resets_at:($now+9000)},seven_day:{used_percentage:$seven,resets_at:($now+302400)}}}'
}

render() { printf '%s' "$1" | bash "$SL"; }

@test "writer A-D: values and timestamps distinguish redraw from a new observation" {
  render "$(payload 12.5 34.5)" > /dev/null
  [ -f "$SNAP" ]
  run jq -e --argjson now "$NOW" '.five_hour_pct == 12.5 and .seven_day_pct == 34.5 and .ts == .observed_at and .written_at >= $now and .observed_at >= $now' "$SNAP"
  [ "$status" -eq 0 ]
  jq '.observed_at=1 | .ts=1 | .written_at=1' "$SNAP" > "$WORK/old"
  mv "$WORK/old" "$SNAP"
  render "$(payload 12.5 34.5)" > /dev/null
  run jq -e '.observed_at == 1 and .ts == 1 and .written_at > 1' "$SNAP"
  [ "$status" -eq 0 ]
  render "$(payload 13.5 34.5)" > /dev/null
  run jq -e '.observed_at > 1 and .ts == .observed_at' "$SNAP"
  [ "$status" -eq 0 ]
}

@test "writer E-F: shared file matches local and no share is created by default" {
  render "$(payload 12.5 34.5)" > /dev/null
  [ ! -d "$WORK/share" ]
  export FLATMATE_RATE_SHARE_DIR="$WORK/share"
  render "$(payload 21 35)" > /dev/null
  host="$(jq -r .host "$SNAP")"
  [ -f "$WORK/share/$host.json" ]
  cmp "$SNAP" "$WORK/share/$host.json"
  [ "$(find "$WORK/share" -name '*.json' | wc -l | tr -d ' ')" = 1 ]
}

@test "writer G: inaccessible share preserves local and display" {
  render "$(payload 23 37)" > "$WORK/baseline"
  : > "$WORK/blocked"
  FLATMATE_RATE_SHARE_DIR="$WORK/blocked/dir" render "$(payload 23 37)" > "$WORK/failed"
  cmp "$WORK/baseline" "$WORK/failed"
  [ "$(jq -r .seven_day_pct "$SNAP")" = 37 ]
}

@test "writer H: missing rate limits leaves snapshot unchanged" {
  render "$(payload 23 37)" > /dev/null
  cp "$SNAP" "$WORK/before"
  render "$(payload 23 37 | jq 'del(.rate_limits)')" > "$WORK/output"
  cmp "$SNAP" "$WORK/before"
  grep -q Opus "$WORK/output"
}

# --- 5 時間枠が返らない入力（#1547）---
# 週次だけの観測も書く。5h は null で、0 にしない。

seven_only() { payload 0 "$1" | jq -c 'del(.rate_limits.five_hour)'; }

@test "seven-only: five_hour fields are null, seven_day matches, the keys stay" {
  render "$(seven_only 11)" > /dev/null
  [ -f "$SNAP" ]
  run jq -e --argjson r "$((NOW + 302400))" \
    'has("five_hour_pct") and has("five_hour_resets_at") and .five_hour_pct == null and .five_hour_resets_at == null
     and .seven_day_pct == 11 and .seven_day_resets_at == $r' "$SNAP"
  [ "$status" -eq 0 ]
}

@test "seven-only: the shared file has the same body as the local one" {
  export FLATMATE_RATE_SHARE_DIR="$WORK/share"
  render "$(seven_only 11)" > /dev/null
  cmp "$SNAP" "$(shared_file "$WORK/share")"
  [ "$(jq -r .five_hour_pct "$(shared_file "$WORK/share")")" = null ]
}

@test "seven-only: neither window leaves the snapshot unchanged" {
  render "$(seven_only 11)" > /dev/null
  cp "$SNAP" "$WORK/before"
  render "$(seven_only 11 | jq -c 'del(.rate_limits.seven_day)')" > /dev/null
  cmp "$SNAP" "$WORK/before"
  rm -f "$SNAP"
  render "$(seven_only 11 | jq -c '.rate_limits = {}')" > /dev/null
  [ ! -e "$SNAP" ]
}

@test "seven-only: a seven-day value without a session_id writes nothing" {
  render "$(seven_only 11 | jq -c 'del(.session_id)')" > /dev/null
  [ ! -e "$SNAP" ]
}

@test "seven-only: a redraw of the same value keeps observed_at and advances written_at" {
  render "$(seven_only 11)" > /dev/null
  [ "$(jq -r .obs_sig "$SNAP")" = "null|null|11|$((NOW + 302400))" ]
  jq '.observed_at=1 | .ts=1 | .written_at=1' "$SNAP" > "$WORK/old"
  mv "$WORK/old" "$SNAP"
  render "$(seven_only 11)" > /dev/null
  run jq -e '.observed_at == 1 and .ts == 1 and .written_at > 1' "$SNAP"
  [ "$status" -eq 0 ]
}

@test "seven-only: five_hour coming back is a new observation" {
  render "$(seven_only 11)" > /dev/null
  jq '.observed_at=1 | .ts=1 | .written_at=1' "$SNAP" > "$WORK/old"
  mv "$WORK/old" "$SNAP"
  render "$(payload 12.5 11)" > /dev/null
  run jq -e --argjson now "$NOW" '.observed_at == $now and .ts == $now and .five_hour_pct == 12.5' "$SNAP"
  [ "$status" -eq 0 ]
}

@test "obs_sig: the string is unchanged when both windows are present" {
  render "$(payload 12.5 34.5)" > /dev/null
  [ "$(jq -r .obs_sig "$SNAP")" = "12.5|$((NOW + 9000))|34.5|$((NOW + 302400))" ]
}

@test "writer I: config file resolves share; empty override disables it" {
  printf '# comment\n\n  ~/shared  \n' > "$FLATMATE_RATE_SHARE_CONF"
  render "$(payload 24 38)" > /dev/null
  host="$(jq -r .host "$SNAP")"
  cmp "$SNAP" "$HOME/shared/$host.json"
  rm -rf "$HOME/shared"
  FLATMATE_RATE_SHARE_DIR='' render "$(payload 24 38)" > /dev/null
  [ ! -e "$HOME/shared" ]
}

# --- 中立の名前（CLAUDE_RATE_SHARE_*）を主に、旧名（FLATMATE_RATE_SHARE_*）を互換で読む（#1168）---
# 優先順: 新 DIR -> 旧 DIR -> 新 CONF -> 旧 CONF。

shared_file() { printf '%s/%s.json' "$1" "$(jq -r .host "$SNAP")"; }

@test "new name: CLAUDE_RATE_SHARE_DIR writes the shared file" {
  CLAUDE_RATE_SHARE_DIR="$WORK/new" render "$(payload 21 35)" > /dev/null
  cmp "$SNAP" "$(shared_file "$WORK/new")"
}

@test "old name DIR still works when the new DIR is undefined, and beats both conf files" {
  printf '%s\n' "$WORK/newconf" > "$WORK/nc"
  CLAUDE_RATE_SHARE_CONF="$WORK/nc" FLATMATE_RATE_SHARE_DIR="$WORK/olddir" render "$(payload 21 35)" > /dev/null
  cmp "$SNAP" "$(shared_file "$WORK/olddir")"
  [ ! -e "$WORK/newconf" ]
}

@test "new DIR wins over old DIR" {
  CLAUDE_RATE_SHARE_DIR="$WORK/new" FLATMATE_RATE_SHARE_DIR="$WORK/old" render "$(payload 21 35)" > /dev/null
  cmp "$SNAP" "$(shared_file "$WORK/new")"
  [ ! -e "$WORK/old" ]
}

@test "new CONF wins over old CONF when both dirs are undefined" {
  printf '%s\n' "$WORK/new" > "$WORK/nc"
  printf '%s\n' "$WORK/old" > "$WORK/oc"
  CLAUDE_RATE_SHARE_CONF="$WORK/nc" FLATMATE_RATE_SHARE_CONF="$WORK/oc" render "$(payload 21 35)" > /dev/null
  cmp "$SNAP" "$(shared_file "$WORK/new")"
  [ ! -e "$WORK/old" ]
}

@test "old CONF is read when the new CONF is missing or has no effective line" {
  printf '%s\n' "$WORK/old" > "$WORK/oc"
  CLAUDE_RATE_SHARE_CONF="$WORK/missing" FLATMATE_RATE_SHARE_CONF="$WORK/oc" render "$(payload 21 35)" > /dev/null
  cmp "$SNAP" "$(shared_file "$WORK/old")"
  rm -rf "$WORK/old"
  printf '# only a comment\n\n' > "$WORK/nc"
  CLAUDE_RATE_SHARE_CONF="$WORK/nc" FLATMATE_RATE_SHARE_CONF="$WORK/oc" render "$(payload 22 35)" > /dev/null
  cmp "$SNAP" "$(shared_file "$WORK/old")"
}

@test "old DIR beats the new CONF" {
  printf '%s\n' "$WORK/new" > "$WORK/nc"
  CLAUDE_RATE_SHARE_CONF="$WORK/nc" FLATMATE_RATE_SHARE_DIR="$WORK/oldenv" render "$(payload 21 35)" > /dev/null
  cmp "$SNAP" "$(shared_file "$WORK/oldenv")"
  [ ! -e "$WORK/new" ]
}

@test "empty or blank new DIR disables sharing even with conf files and an old DIR" {
  printf '%s\n' "$WORK/viaconf" > "$WORK/nc"
  CLAUDE_RATE_SHARE_CONF="$WORK/nc" FLATMATE_RATE_SHARE_DIR="$WORK/old" CLAUDE_RATE_SHARE_DIR='' render "$(payload 21 35)" > /dev/null
  [ ! -e "$WORK/viaconf" ] && [ ! -e "$WORK/old" ]
  CLAUDE_RATE_SHARE_CONF="$WORK/nc" FLATMATE_RATE_SHARE_DIR="$WORK/old" CLAUDE_RATE_SHARE_DIR='   ' render "$(payload 22 35)" > /dev/null
  [ ! -e "$WORK/viaconf" ] && [ ! -e "$WORK/old" ]
}

@test "empty or blank old DIR (new DIR undefined) disables sharing" {
  printf '%s\n' "$WORK/viaconf" > "$WORK/nc"
  CLAUDE_RATE_SHARE_CONF="$WORK/nc" FLATMATE_RATE_SHARE_DIR='' render "$(payload 21 35)" > /dev/null
  [ ! -e "$WORK/viaconf" ]
  CLAUDE_RATE_SHARE_CONF="$WORK/nc" FLATMATE_RATE_SHARE_DIR='  ' render "$(payload 22 35)" > /dev/null
  [ ! -e "$WORK/viaconf" ]
}

# --- 値が変わっていない描画は、他のセッションが書いた中身を戻さない（#2413）---

as_session() { payload 10 "$2" | jq -c --arg s "$1" '.session_id=$s'; }
age_snapshot() {
  jq '.observed_at=1 | .ts=1 | .written_at=1' "$SNAP" > "$WORK/old"
  mv "$WORK/old" "$SNAP"
}

@test "stale redraw: an unchanged session keeps the newer body locally and in the share" {
  export CLAUDE_RATE_SHARE_DIR="$WORK/share"
  render "$(as_session b 30)" > /dev/null
  render "$(as_session a 46)" > /dev/null
  age_snapshot
  jq -S 'del(.written_at)' "$SNAP" > "$WORK/expected"
  render "$(as_session b 30)" > /dev/null
  [ "$(jq -r '.session_id, .seven_day_pct' "$SNAP" | paste -sd' ' -)" = "a 46" ]
  [ "$(jq -r .written_at "$SNAP")" = "$NOW" ]
  jq -S 'del(.written_at)' "$SNAP" | cmp - "$WORK/expected"
  cmp "$SNAP" "$(shared_file "$WORK/share")"
}

@test "stale redraw: a session that received a new value overwrites, even when lower" {
  render "$(as_session b 30)" > /dev/null
  render "$(as_session a 46)" > /dev/null
  age_snapshot
  render "$(as_session b 31)" > /dev/null
  run jq -e --argjson now "$NOW" '.session_id == "b" and .seven_day_pct == 31 and .observed_at == $now' "$SNAP"
  [ "$status" -eq 0 ]
}

@test "stale redraw: without a keepable file the session writes its own values" {
  render "$(as_session b 30)" > /dev/null
  for broken in missing garbage binding account observed; do
    render "$(as_session a 46)" > /dev/null
    case "$broken" in
      missing) rm "$SNAP" ;;
      garbage) printf '{"session_id":' > "$SNAP" ;;
      binding) jq '.storage_binding="other"' "$SNAP" > "$WORK/t" && mv "$WORK/t" "$SNAP" ;;
      account) jq '.account_id="other"' "$SNAP" > "$WORK/t" && mv "$WORK/t" "$SNAP" ;;
      observed) jq 'del(.observed_at)' "$SNAP" > "$WORK/t" && mv "$WORK/t" "$SNAP" ;;
    esac
    render "$(as_session b 30)" > /dev/null
    [ "$(jq -r '.session_id, .seven_day_pct' "$SNAP" | paste -sd' ' -)" = "b 30" ] || { echo "$broken"; return 1; }
    rm -f "$CLAUDE_CONFIG_DIR/.usage-sessions/.sessions/"*
    render "$(as_session b 30)" > /dev/null
  done
}

@test "stale redraw: without a memory the session writes as before" {
  render "$(as_session b 30)" > /dev/null
  render "$(as_session a 46)" > /dev/null
  rm -f "$CLAUDE_CONFIG_DIR/.usage-sessions/.sessions/"*
  age_snapshot
  render "$(as_session b 30)" > /dev/null
  run jq -e --argjson now "$NOW" '.session_id == "b" and .seven_day_pct == 30 and .observed_at == $now' "$SNAP"
  [ "$status" -eq 0 ]
}

@test "stale redraw: without a memory the same session and values keep observed_at" {
  render "$(as_session b 30)" > /dev/null
  age_snapshot
  rm -f "$CLAUDE_CONFIG_DIR/.usage-sessions/.sessions/"*
  render "$(as_session b 30)" > /dev/null
  run jq -e --argjson now "$NOW" '.observed_at == 1 and .ts == 1 and .written_at == $now' "$SNAP"
  [ "$status" -eq 0 ]
}

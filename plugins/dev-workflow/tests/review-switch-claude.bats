#!/usr/bin/env bats
#
# review-switch-claude.sh: Codex から Claude のレビュー役への切り替えの記録と準備を 1 コマンドで行う。
# 一時ディレクトリ → profile-file → 投稿の順。承認なし・パス超過・投稿失敗では何も残さない。
#
# spec: openspec/changes/codex-to-claude-review-switch（manual-codex-develop）

bats_require_minimum_version 1.5.0

setup() {
  export LC_ALL=C.UTF-8
  PLUGIN_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  SCRIPT="${PLUGIN_DIR}/scripts/review-switch-claude.sh"
  # 一時パスが長いと落ちるので、この bats 自身も短い置き場に作る
  WORK="$(cd "$(mktemp -d /tmp/rsc.XXXXXX)" && pwd -P)"
  BASE="${WORK}/b"
  mkdir -p "${WORK}/bin" "$BASE"
  cat > "${WORK}/bin/gh" <<'SH'
#!/usr/bin/env bash
echo "$*" >> "${GH_STUB_DIR}/calls"
if [ -e "${GH_STUB_DIR}/fail" ]; then echo "gh: HTTP 401" >&2; exit 1; fi
exit 0
SH
  chmod +x "${WORK}/bin/gh"
  export GH_STUB_DIR="$WORK"
  export PATH="${WORK}/bin:${PATH}"
  unset REVIEW_SWITCH_TMP_BASE
}

teardown() {
  rm -rf "${WORK:?}"
}

run_switch() {
  run "$SCRIPT" --repo o/r --target 7 --kind issue --tmp-base "$BASE" "$@"
}

@test "approved switch posts one comment and returns TMPDIR / PROFILE / PROFILE_FILE" {
  run_switch --from codex-standard --approval "主: 切り替えてよい"
  [ "$status" -eq 0 ]
  [[ "$output" == *"TMPDIR=${BASE}/rv-"* ]] || return 1
  [[ "$output" == *"PROFILE=codex-standard-claude-review"* ]] || return 1
  [[ "$output" == *"PROFILE_FILE=${BASE}/rv-"* ]] || return 1
  [ "$(grep -c '^issue comment ' "${WORK}/calls")" -eq 1 ]
  grep -q '^issue comment 7 -R o/r --body profile 変更: codex-standard → codex-standard-claude-review' "${WORK}/calls"
  grep -q '主: 切り替えてよい' "${WORK}/calls"
}

@test "no approval: nothing created, nothing posted, non-zero" {
  run_switch --from codex-standard
  [ "$status" -ne 0 ]
  [ ! -e "${WORK}/calls" ]
  [ -z "$(ls -A "$BASE")" ]
}

@test "empty approval string is also non-zero" {
  run_switch --from codex-standard --approval ""
  [ "$status" -ne 0 ]
  [ -z "$(ls -A "$BASE")" ]
}

@test "--prepare-only: no post, no profile-file, only TMPDIR" {
  run_switch --prepare-only
  [ "$status" -eq 0 ]
  [[ "$output" == TMPDIR=${BASE}/rv-* ]] || return 1
  [ ! -e "${WORK}/calls" ]
  [[ "$output" != *PROFILE* ]] || return 1
  d="${output#TMPDIR=}"
  [ -d "$d" ]
  [ -z "$(ls -A "$d")" ]
}

@test "path too long: resolved path over 40 chars creates nothing and is non-zero" {
  long="${BASE}/aaaaaaaaaaaaaaaaaaaaaaaaaaaa"
  mkdir -p "$long"
  run "$SCRIPT" --repo o/r --target 7 --kind issue --tmp-base "$long" --prepare-only
  [ "$status" -ne 0 ]
  [ -z "$(ls -A "$long")" ]
}

@test "resolved path: a symlinked --tmp-base returns the resolved absolute path" {
  mkdir -p "${WORK}/real"
  ln -s "${WORK}/real" "${WORK}/link"
  run "$SCRIPT" --repo o/r --target 7 --kind issue --tmp-base "${WORK}/link" --prepare-only
  [ "$status" -eq 0 ]
  [[ "$output" == TMPDIR=${WORK}/real/rv-* ]] || return 1
}

@test "post failure: removes the temp dir, prints nothing on stdout, non-zero" {
  : > "${WORK}/fail"
  run --separate-stderr "$SCRIPT" --repo o/r --target 7 --kind issue --tmp-base "$BASE" --from codex-standard --approval "主: ok"
  [ "$status" -ne 0 ]
  [ -z "$output" ]
  [ -z "$(ls -A "$BASE")" ]
}

@test "--kind pr posts with gh pr comment" {
  run "$SCRIPT" --repo o/r --target 9 --kind pr --tmp-base "$BASE" --from codex-standard --approval "主: ok"
  [ "$status" -eq 0 ]
  grep -q '^pr comment 9 -R o/r --body ' "${WORK}/calls"
}

@test "profile-file: only review / impl-review become claude, other roles unchanged" {
  run_switch --from codex-standard --approval "主: ok"
  [ "$status" -eq 0 ]
  f="$(printf '%s\n' "$output" | sed -n 's/^PROFILE_FILE=//p')"
  run jq -e '.version == 2 and ((.profiles | keys) == ["codex-standard-claude-review"])' "$f"
  [ "$status" -eq 0 ]
  run jq -r '.profiles["codex-standard-claude-review"].roles | [.review.executor, .["impl-review"].executor, .review.account, .review.effort, .implement.executor, .decider.executor] | join(",")' "$f"
  [ "$output" = "claude,claude,current,high,codex,codex" ]
}

@test "--auto: the recorded before-value reads as unspecified (previous config NAME)" {
  run_switch --auto --from codex-standard --approval "主: ok"
  [ "$status" -eq 0 ]
  grep -q 'profile 変更: 無指定（直前の構成 codex-standard） → codex-standard-claude-review' "${WORK}/calls"
}

@test "--auto --codex-account makes the account of Codex roles, Claude roles stay current" {
  run_switch --auto --from codex-standard --codex-account work --approval "主: ok"
  [ "$status" -eq 0 ]
  f="$(printf '%s\n' "$output" | sed -n 's/^PROFILE_FILE=//p')"
  run jq -r '.profiles["codex-standard-claude-review"].roles | [.implement.account, .decider.account, .review.account] | join(",")' "$f"
  [ "$output" = "work,work,current" ]
}

@test "--base-file: builds from a profile in an external file" {
  cat > "${WORK}/ext.json" <<'J'
{"version":2,"profiles":{"mine":{"roles":{"spec-write":{"executor":"codex","account":"current","effort":"low"},"review":{"executor":"codex","account":"current","effort":"medium","tier_cap":"中位"},"impl-review":{"executor":"codex","account":"current","effort":"medium","tier_cap":"中位"}}}}}
J
  run_switch --from mine --base-file "${WORK}/ext.json" --approval "主: ok"
  [ "$status" -eq 0 ]
  f="$(printf '%s\n' "$output" | sed -n 's/^PROFILE_FILE=//p')"
  run jq -r '.profiles["mine-claude-review"].roles | [.review.executor, .review.effort, .review.tier_cap, .["spec-write"].executor] | join(",")' "$f"
  [ "$output" = "claude,medium,中位,codex" ]
}

@test "without --auto: --codex-account is ignored and other roles keep their accounts" {
  cat > "${WORK}/acct.json" <<'J'
{"version":2,"profiles":{"mine":{"roles":{"implement":{"executor":"codex","account":"alt","effort":"low"},"review":{"executor":"codex","account":"alt","effort":"high"},"impl-review":{"executor":"codex","account":"alt","effort":"high"}}}}}
J
  run_switch --from mine --base-file "${WORK}/acct.json" --codex-account work --approval "主: ok"
  [ "$status" -eq 0 ]
  f="$(printf '%s\n' "$output" | sed -n 's/^PROFILE_FILE=//p')"
  run jq -r '.profiles["mine-claude-review"].roles | [.implement.account, .review.account, .review.executor] | join(",")' "$f"
  [ "$output" = "alt,current,claude" ]
}

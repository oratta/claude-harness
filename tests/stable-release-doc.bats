#!/usr/bin/env bats
# issue #2074: 安定版（stable ブランチとタグ）の導入先と手順書を固定する。
# 守備範囲: docs/stable-release.md があり、そこの公開コマンドが README の導入するブランチとタグを
# 早送りだけで公開すること、集計 CLI の --help に手順書が使う 4 つの引数名があること。
# 文面の意味や数字の妥当性は PR のゲートと主のレビューが見る。

load lib/git-isolate

setup() {
  REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  DOC="$REPO_ROOT/docs/stable-release.md"
  README="$REPO_ROOT/README.md"
  SUMMARY="$REPO_ROOT/plugins/dev-workflow/scripts/develop-record-summary.py"
}

@test "stable-release doc exists" {
  [ -f "$DOC" ]
}

@test "summary CLI --help lists the four arguments the doc uses" {
  run python3 "$SUMMARY" --help
  [ "$status" -eq 0 ]
  for a in --harness-from --harness-to --repo --harness-git; do
    [[ "$output" == *"$a"* ]] || { echo "missing: $a"; return 1; }
  done
}

@test "stable-release doc publishes the branch README installs, together with the tag, fast-forward only" {
  git_isolate_config
  local pub="$BATS_TEST_TMPDIR/publish.sh" remote="$BATS_TEST_TMPDIR/remote.git" repo="$BATS_TEST_TMPDIR/repo" branch old new side main
  awk '/^```bash$/ {on=1; buf=""; next} on && /^```$/ {if (buf ~ /git push --atomic/) {printf "%s", buf; exit} on=0; next} on {buf = buf $0 "\n"}' "$DOC" >"$pub"
  [ -s "$pub" ]
  # 利用者がクイックスタートで入れるブランチ
  branch="$(sed -n '/^## クイックスタート/,/^### /s|^/plugin marketplace add oratta/claude-harness#||p' "$README")"
  [ -n "$branch" ]

  git init -q --bare "$remote"
  git init -q -b main "$repo"
  cd "$repo"
  git config user.email t@example.com
  git config user.name t
  git remote add origin "$remote"
  git commit -q --allow-empty -m one; old="$(git rev-parse HEAD)"
  git commit -q --allow-empty -m two; new="$(git rev-parse HEAD)"
  # main は候補より先へ進めておく（main へ公開しても候補と同じ先端だと、違いが出ない）
  git commit -q --allow-empty -m three; main="$(git rev-parse HEAD)"
  git push -q origin main
  side="$(git commit-tree -p "$old" -m side "$old^{tree}")"

  candidate="$new" tag=stable-20260101 run bash "$pub"
  [ "$status" -eq 0 ]
  [ "$(git -C "$remote" rev-parse "refs/heads/$branch")" = "$new" ]
  [ "$(git -C "$remote" rev-parse refs/tags/stable-20260101)" = "$new" ]
  # main には触れない
  [ "$(git -C "$remote" rev-parse refs/heads/main)" = "$main" ]

  # 早送りにならない候補は、枝もタグも届かない
  candidate="$side" tag=stable-20260102 run bash "$pub"
  [ "$status" -ne 0 ]
  [ "$(git -C "$remote" rev-parse "refs/heads/$branch")" = "$new" ]
  run git -C "$remote" rev-parse -q --verify refs/tags/stable-20260102
  [ "$status" -ne 0 ]
}

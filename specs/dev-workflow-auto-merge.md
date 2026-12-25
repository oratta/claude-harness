# dev-workflow の自動マージの判定と聖域

## 目的

自動マージが、レビューと CI の済んでいない HEAD をマージせず、合格済みの PR も残さないための決まり。あわせて、エージェントが自分の縛り（権限の設定・ガードの hooks・マージの条件）を緩める変更を自分でマージに通さないよう、その場所に触れる PR だけを人のマージに回し、指示文・スキル・手順書だけの PR は自動でマージする。

守備範囲: 入力は GitHub API の応答（PR・ラベル・コメント・差分・CI）、起動したイベント、手動実行の入力。PR の題名・本文・ブランチ名は判定に使わない。拾いたい誤りは、レビューしていない HEAD のマージ、CI の途中や読み切れていない一覧でのマージ、聖域の見落とし、判定や待ち行列のせいで合格済みの PR が残ること。すべての抜け道を塞ぐことは完了条件にしない。

## 壊してはいけない決まり

- テンプレートの既定の SACRED は `.github/workflows/`・`.claude/settings*.json`・`.claude/hooks/` に一致し、`CLAUDE.md`・`docs/agent-loop*`・`.claude/skills/` に一致しない。テスト: plugins/dev-workflow/tests/automerge-templates.bats「self-test: bundled attack-reproduction suite passes against the template tree」
- harness の SACRED は CLAUDE.md・`rules/`・`docs/agent-loop*`・`.claude/skills/` だけの差分に一致せず、`.github/workflows/auto-merge.yml`・`plugins/dev-workflow/scripts/git-destructive-guard.sh`・`.claude/settings.json`・`tests/injection-budget.bats` に一致する。テスト: plugins/dev-workflow/tests/automerge-templates.bats「sacred: deployed workflow matches only agent-authority and merge-condition paths」
- 聖域とマージ条件の判定は大文字小文字を区別しない（`.claude/Settings.json`・`.Claude/hooks/x.sh` も聖域）。テスト: plugins/dev-workflow/tests/automerge-templates.bats「sacred: deployed workflow matches only agent-authority and merge-condition paths」 テスト: plugins/dev-workflow/tests/automerge-templates.bats「self-test: bundled attack-reproduction suite passes against the template tree」
- 未完了の check-run が 1 つでもあれば、前回の CI の success が残っていてもマージしない（自動マージ自身のジョブは除く）。check-run は既定の `filter=latest` で全ページを読み、前の回の success を拾わない。テスト: scripts/test-auto-merge-workflow.sh「CI: 前回の成功が残っていても、未完了の check-run があればマージしない」 テスト: scripts/test-auto-merge-workflow.sh「CI: 未完了の check-run が 2 ページ目にあってもマージしない」 テスト: scripts/test-auto-merge-workflow.sh「CI: 全ジョブの再実行の直後（check-run が 0 件）は、前の回の成功を拾わない」
- 自分のジョブ以外の check-run を持つ GitHub Actions の check-suite が未完了なら、見える check-run が全部終わっていてもマージしない。check-run が 0 件の suite と自分のジョブだけの suite は数えない。テスト: scripts/test-auto-merge-workflow.sh「CI: check-run が全部終わっていても、suite が未完了ならマージしない」 テスト: scripts/test-auto-merge-workflow.sh「CI: 自分のジョブの未完了と、check-run が 0 件の未完了の suite は数えない」 テスト: scripts/test-auto-merge-workflow.sh「自分のジョブ名の定数が自動マージのジョブの name: と一致する」
- 必須チェックは、開始時刻が最も新しい同名の check-run が全部 success のときだけ通す（同じ時刻のものが複数あれば、返る順で決めない）。 テスト: scripts/test-auto-merge-workflow.sh「CI: 必須チェックの最新の結果が success でなければマージしない」 テスト: scripts/test-auto-merge-workflow.sh「CI: 同じ時刻に始まった同名の必須チェックが」
- 見送りラベルは、最初の判定でもマージ直前でも一覧の全ページから見る。見送りラベルかマージ条件の照合の grep が終了コード 2 以上なら、一致なしと見なさずその PR の失敗にする。 テスト: scripts/test-auto-merge-workflow.sh「見送りラベル: 一覧の 2 ページ目にあってもマージしない」 テスト: scripts/test-auto-merge-workflow.sh「見送りラベル: マージ直前に付いた分が一覧の 2 ページ目にあってもマージしない」 テスト: scripts/test-auto-merge-workflow.sh「の grep が終了コード 2 なら、一致なしと見なさず失敗で終える」
- check-runs か check-suites の取得が途中のページを含めて失敗するか、読んだ件数が `total_count` より少なければマージしない。テスト: scripts/test-auto-merge-workflow.sh「の途中のページで失敗したら、出力済みのページを使わない」 テスト: scripts/test-auto-merge-workflow.sh「CI: check-runs の件数が total_count より少なければマージしない」 テスト: scripts/test-auto-merge-workflow.sh「CI: check-suites の件数が total_count より少なければマージしない」
- 最初と同じ CI の判定を、PR の状態とラベルの再確認のあと、マージの呼び出しの直前にもう一度行う。テスト: scripts/test-auto-merge-workflow.sh「CI: 最初の判定のあとに CI のやり直しが始まったらマージしない」 テスト: scripts/test-auto-merge-workflow.sh「CI: 直前の見直しは、PR の状態とラベルの再確認のあと、マージの呼び出しの直前に行う」
- 1 行目が `## リスク宣言` のコメントと 1 行目が `## 動作確認` の別のコメントの両方が、2 行目に `対象 HEAD: <今の HEAD>` を持つときだけ通す。コメントを取れなければ通さない。テスト: scripts/test-auto-merge-workflow.sh「宣言だけ」 テスト: scripts/test-auto-merge-workflow.sh「証拠だけ」 テスト: scripts/test-auto-merge-workflow.sh「1 つのコメントに両方の見出し」 テスト: scripts/test-auto-merge-workflow.sh「HEAD が 2 行目に無い宣言」 テスト: scripts/test-auto-merge-workflow.sh「照合: A で合格したあと B を push したらマージしない」 テスト: scripts/test-auto-merge-workflow.sh「照合: コメントの取得に失敗したらマージしない」
- 宣言と証拠は、投稿者の `author_association` が OWNER・MEMBER・COLLABORATOR のコメントだけを数える。関係者でない投稿者のコメントが混じっていても、関係者の分がそろっていれば通す。テスト: scripts/test-auto-merge-workflow.sh「宣言も証拠も投稿者が関係者でない」 テスト: scripts/test-auto-merge-workflow.sh「の宣言と証拠は数える」 テスト: scripts/test-auto-merge-workflow.sh「照合: 関係者の宣言と証拠がそろっていれば、関係者でない投稿者の同じ書式のコメントが混じってもマージする」
- 宣言と証拠の照合は、うしろに 64KB を超えるコメントが続いても成功する。テスト: scripts/test-auto-merge-workflow.sh「照合: 一致するコメントのうしろに 64KB を超えるコメントが続いてもマージする」
- 共有の待ち行列（group `auto-merge`）に入るのは、合格済みの全 open PR を見る実行だけ。判定に関係ないラベル・`dry_run`・`pr` 指定の実行は入らず、待っている実行を取り消さない。テスト: scripts/test-auto-merge-workflow.sh「判定に関係ないラベルの実行は共有の group に入らない」 テスト: scripts/test-auto-merge-workflow.sh「dry_run の手動実行は共有の group に入らない」 テスト: scripts/test-auto-merge-workflow.sh「pr 指定の手動実行は共有の group に入らない」 テスト: scripts/test-auto-merge-workflow.sh「合格ラベルの実行は共有の group に入る」
- ラベルの実行は、その PR を先に見てから、合格ラベルの付いた全 open PR を一覧の全ページから 1 回ずつ見る。テスト: scripts/test-auto-merge-workflow.sh「見直し: ラベルの実行は、その PR を先に見て、合格済みの全 open PR も 1 回ずつ見る」 テスト: scripts/test-auto-merge-workflow.sh「見直し: 置き換えられた実行の PR が一覧の 2 ページ目にあってもマージする」
- 1 つの PR の処理で、マージ前の個別に扱っていないコマンドが失敗したら、その PR をマージせず `::error::` で番号を出し、残りの PR を判定してから実行を失敗で終える。`human-merge` を付けた履歴と親の判断のコメントの取得の失敗は、見送りになる。テスト: scripts/test-auto-merge-workflow.sh「が失敗しても後続を判定する」 テスト: scripts/test-auto-merge-workflow.sh「失敗の切り離し: 個別に扱っていないコマンドが失敗したら後ろの行へ進まない」
- open PR の一覧を取れなければ、途中までの一覧を使わず実行を失敗で終える。ラベルの実行だけは、その PR を判定してから失敗で終える。テスト: scripts/test-auto-merge-workflow.sh「見直し: open PR の一覧が途中のページで失敗したら、途中までを使わず失敗で終える」 テスト: scripts/test-auto-merge-workflow.sh「見直し: 一覧に失敗しても、ラベルの実行はその PR だけを判定してから失敗で終える」
- 聖域とマージ条件の判定は、マージ先の今の先端との実差分（compare。rename 元を含む）で行い、main から取り込んだだけのファイルは数えない。テスト: scripts/test-auto-merge-workflow.sh「実差分: main から取り込んだ聖域のファイルが pulls の一覧にだけあるなら human-merge を付けない」 テスト: scripts/test-auto-merge-workflow.sh「実差分: 聖域のファイルを別名に移す PR も見送る」 テスト: scripts/test-auto-merge-workflow.sh「実差分: マージ条件のパスが長い一覧の先頭にあっても見落とさない」
- 実差分が聖域に触れる PR は `human-merge` を付けて見送る。ほかの見送りラベルがすでにあれば足さずに見送るが、マージ条件そのものに触れるならその場合も付ける。今の HEAD への有効な親の判断の印で進めるのは、マージ条件そのものに触れない聖域だけで、CI などの残りの判定は省かない。テスト: scripts/test-auto-merge-workflow.sh「実差分: 聖域に触れる PR には human-merge を付けて見送る」 テスト: scripts/test-auto-merge-workflow.sh「実差分: 通常の聖域だけなら、有効な親の印でマージする」 テスト: scripts/test-auto-merge-workflow.sh「実差分: 親の印があっても CI が未完了ならマージしない」 テスト: scripts/test-auto-merge-workflow.sh「実差分: マージ条件そのものに触れるなら、親の印があってもマージしない」
- compare が 3 回続けて失敗する・`files` が無い・300 件以上あるときは、親の印があっても見送る。見送りラベルが無ければ `human-merge` を付け、そのあとに理由のコメントを投稿する。テスト: scripts/test-auto-merge-workflow.sh「compare が 3 回続けて失敗した」 テスト: scripts/test-auto-merge-workflow.sh「compare に files が無かった」 テスト: scripts/test-auto-merge-workflow.sh「compare の files が 300 件あった」 テスト: scripts/test-auto-merge-workflow.sh「親の印があっても見送り、ラベルもコメントも足さない」
- `human-merge` を自動で外すのは、実差分が聖域に触れておらず、最後に付けたのが `github-actions[bot]` で、その時刻以後に同じロボットの「差分を確かめられない」のコメントがあるときだけ。履歴かコメントを取れなければ外さない。テスト: scripts/test-auto-merge-workflow.sh「取り外し: 実差分を取れずにロボットが付けた human-merge を外してマージする」 テスト: scripts/test-auto-merge-workflow.sh「ロボットのあと人が付け直した human-merge」 テスト: scripts/test-auto-merge-workflow.sh「同じ文面を人が書いただけの human-merge」 テスト: scripts/test-auto-merge-workflow.sh「取り外し: ラベルの履歴を取れなければ外さず見送る」 テスト: scripts/test-auto-merge-workflow.sh「取り外し: 実差分が聖域に触れていれば外さない」
- `dry_run` の実行は、リポジトリのラベルの作成と、PR のラベル・コメント・マージのどれも書き込まず、本番ですることをログに出す。テスト: scripts/test-auto-merge-workflow.sh「でも PR に何も書かず、することをログに出す」
- 自リポ配備分とテンプレートの判定の本体は同じで、違ってよいのは branch protection の説明と SACRED・MERGE_CONDITION（値と説明）だけ。判定を実際に動かす検査も両方で同じにする。テスト: plugins/dev-workflow/tests/automerge-templates.bats「sync: the deployed workflow and the template share the same judgment」 テスト: plugins/dev-workflow/tests/automerge-templates.bats「sync: the behavior checks are the same in the deployed and bundled scripts」

## 守らないもの

- 関係者のうち誰がレビュー担当か、宣言と証拠の中身が正しいか（関係者が書いたものなら数える）
- 直前の再確認が終わってからマージの呼び出しまでの数秒に、同じ HEAD で始まった CI のやり直しやラベルの変更
- CI のやり直しを始めてから新しい check-run が API に見えるまでの短い時間に、別の suite の古い success がそろって見えている場合
- 自動マージのジョブと同じ名前を付けた、ほかの CI ジョブの未完了
- ラベルを付けたあと理由のコメントの投稿に失敗した `human-merge` を自動で外すこと（人が見て外す）
- 指示文（CLAUDE.md・rules/・スキル・コマンド）の書き換えや、その frontmatter（`allowed-tools`・`tools:`・`hooks:`・`permissionMode`）で振る舞いや権限を変える経路（PR レビューで見る。`permissions.deny` と PreToolUse のガードの hooks が先に効く）
- `.mcp.json`（未決）

## 入口

- plugins/dev-workflow/templates/auto-merge/.github/workflows/auto-merge.yml
- .github/workflows/auto-merge.yml

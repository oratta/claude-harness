# dev-workflow の PR の CI の見張り

## 目的

PR の CI が決着したかを読み違えて、CI の結果を見ないままゲートやマージ依頼へ進まないための決まり。

## 壊してはいけない決まり

- `ci-watch.sh next` が `ready` を返すのは、同じ HEAD の workflow run が全部 completed のときだけ。Draft のときの `skipping` だけがチェックに残り、別の run が queued / in_progress なら `wait` の観測として `none` を返す。テスト: plugins/dev-workflow/tests/ci-watch.bats「next: only skipped checks and a queued run on the same HEAD is not ready」 テスト: plugins/dev-workflow/tests/ci-watch.bats「next: only skipped checks and every run completed is ready」
- `ci-watch.sh wait`（`--until-merged` なし）は、同じ HEAD の run が終わるまで `ready` を決着にせず待ち続ける。テスト: plugins/dev-workflow/tests/ci-watch.bats「wait: keeps waiting while a run on the HEAD is queued and settles once it completes」
- run の一覧を取れなかったときを `ready` に読み替えない。`next` は状態を書き換えずに非 0、`wait` は 5 回続けば `error`。テスト: plugins/dev-workflow/tests/ci-watch.bats「next: a run list failure exits non-zero and leaves the state file unchanged」 テスト: plugins/dev-workflow/tests/ci-watch.bats「wait: five consecutive run list failures print error, not ready」
- run の状態が変えるのは `ready` だけで、`ci-fail` と `conflict` は run の終わりを待たない。テスト: plugins/dev-workflow/tests/pr-state.bats「observe --runs: ci-fail and conflict do not wait for a queued run」
- `mergeable` が `UNKNOWN` の観測は、落ちたチェックがあっても `wait` にする（`ci-fail` にすると、落ちたチェックを残したまま `conflict` と交互に観測されて、直しが進まないまま修正回数が進む）。`UNKNOWN` が続くあいだ CI 失敗の依頼とやり直しが遅れるのは許す。テスト: plugins/dev-workflow/tests/pr-state.bats「observe: UNKNOWN mergeable is wait even with a failed check (#1849)」 テスト: plugins/dev-workflow/tests/pr-state.bats「decide: CONFLICTING and UNKNOWN alternating with a failed check keeps fixes at 1 (#1849)」

- 取り消されたジョブの上限時間の通知は、ランナー名を含まない `The job has exceeded the maximum execution time of 40m0s` の形でも `job-timeout` と判定し、再試行可能とする。テスト: plugins/dev-workflow/tests/pr-state.bats「observe: a job cut off at its time limit is job-timeout and retryable」

## 守らないもの

- Ready 化から新しい run が `gh run list` に現れるまでの数秒に観測した場合と、新しい順で 101 件目より古い未完了の run は通ることを許す。穴を塞ぎ切ることを完了条件にしない
- 導入など個別ステップの時間切れは、ジョブ全体の時間切れの判定の対象外。

## 入口

- plugins/dev-workflow/scripts/ci-watch.sh
- plugins/dev-workflow/scripts/pr-state.sh

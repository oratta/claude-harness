## MODIFIED Requirements

### Requirement: launch は子のワークツリーを作る前に記録を書く

`launch` は、子ごとに、記録があれば（`worktree` が空でない）`skipped <N>` とし、`worktree` が空の記録が残っていれば（前の `launch` が書いたあとで殺された）、Orca の一覧にその子のワークツリーがちょうど 1 つあるときは記録の `worktree`・`branch` をその `path`・`branch` で埋めて `skipped <N>` とし（埋められなくても `skipped <N>`）、無いときは、dev-workflow-develop の要件「launch は触る予定のファイルが重なる子を後回しにする」で後回しにならなければ上書きして作成に進み（この記録は要件「同時に枠を使う子は記録から数える」の数えで使用中に入るので、その子は空き枠をもう 1 つ減らさず、空き枠の判定も行わない）、後回しになれば記録を消さずに残し（その記録は今までどおり 1 枠を使い続ける）、記録が無ければ（`deferred` の判定のあと）`status` が `running`・`worktree` が空の記録を書いてから子のワークツリーを作らなければならない（MUST）。ワークツリーの作成に失敗したら記録を消し（MUST）、作れたら `worktree`・`branch` を書き足す。ワークツリーを作ったあとで端末・起動待ち・送信に失敗したら、記録を残して `launch_failed` に段の名前を書く（MUST）。Orca の一覧に同じ子のワークツリーがあって記録が無いとき（この変更の前に起動した子）は、今と同じく `skipped <N>` とし、記録は作らない（取り込みは `adopt`）。

#### Scenario: 作成に失敗したら記録が残らない
- **WHEN** `orca worktree create` が非 0 で終わる環境で `epic-dispatch.sh launch 1122 11` を実行する
- **THEN** stdout は `failed 11` で、子 11 の記録は無い

#### Scenario: 送信に失敗したら記録が残り次の launch では skipped
- **WHEN** `orca terminal send` の stages に `turn_started` が無い環境で `epic-dispatch.sh launch 1122 11` を実行し、続けてもう一度実行する
- **THEN** 1 回目の stdout は `failed 11` で記録の `launch_failed` は `send`、2 回目の stdout は `skipped 11` である

#### Scenario: worktree が空の自分の記録があっても重なりの判定を受ける
- **WHEN** 子 12 の `worktree` が空の記録があり、起動部品の一覧に子 12 のワークツリーが無く、重なりの相手の子 11 と予定が重なる状態で `launch 1122 12` を実行する
- **THEN** stdout は `deferred 12 overlap 11=<パス>` で、記録は上書きも削除もされずに 1 枠を使い続け、ワークツリーは作られない

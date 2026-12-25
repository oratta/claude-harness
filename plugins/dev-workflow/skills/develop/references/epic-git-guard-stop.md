# 親が git ガードに止められた子を扱うとき（develop）

`references/epic-stop.md` 手順 8 で、`stopped <N>` の子の最後の発言（`child-log --last <N>` の `.text`）に git ガードの拒否の記録のパス（`.../denied/<key>.json`）があるときに読む。

`epic-dispatch.sh` の `launch` と `reply` の起こし直しは、Claude の子の起動に `DEV_WORKFLOW_GIT_GUARD_NO_ASK=1` を付ける。そのため子のメインセッションの破壊的 git 操作は確認画面でなく deny になり、子は承認を求めて最終行に `状態: 主の返事待ち — <理由>` を書いてターンを終える（`wait --watch-stopped` は状態の記録でこれを拾う）。

1. **禁止の一覧** と `parent-pass-criteria.md` への照らし直しより先に、`scripts/git-guard-permit.sh --epic-child-main <記録のパス> <理由>` を呼ぶ。許可を書くのは、記録のコマンドの行き先がすべてその子のセッションの scratchpad の中にあるときだけ（15 分・1 回限り）
2. exit 0 なら `scripts/epic-dispatch.sh reply --as parent <エピック番号> <N> '--epic-child-main で許可を書いた。同じコマンドをそのまま 1 回だけ打ち直す'` で送り、送れたらエピックに `親の判断: 子 #N 通した — git ガードの許可（scratchpad の中だけ） 発言 <止まりの uuid か 不明>` の 1 行を残す
3. exit 1 は `epic-stop.md` 手順 8 の主に上げる手順で上げる。exit 3 は、変数や置換を使わず実パスで単独のコマンドに打ち直すよう `reply --as parent` で子に返してよい（打ち直しの拒否で新しい記録が来るので、1 からやり直す）

`reply` が子を起こし直した（`relaunched`）ときは session が変わるので、許可は使われないまま切れる。`--epic-child-main` は子のメインの記録にだけ使い、子のサブエージェントの記録（agent_id がある）には付けない（付けると書かれない）。

## MODIFIED Requirements

### Requirement: develop のループの終わりは片付けを聞かず、ワークスペースに印を付ける
develop の SKILL.md は「ループの終わり」の節を持ち、次を規定しなければならない（MUST）。

- 本体は、完了報告でも途中でも、worktree の片付けを提案も質問もしてはならない（MUST NOT）。片付けは、Orca 経路のエピックの子なら親セッションが行い、それ以外はオーナーが別のセッションで `/wt-clean` を使う
- 記録先が issue で、記録先を閉じる PR（本文の最初の参照が `Closes` か `Fixes`）がマージ済みのとき、本体はそのループの最後のツール呼び出しとして `scripts/epic-dispatch.sh mark <done|waiting> <記録先の issue 番号>` を 1 回呼ぶ（MUST）。オーナーに頼むことが残っていなければ `done`、完了報告にマージ後の依頼（動作確認など）を書いたなら `waiting` とし、オーナーが済んだと返事をしたら `done` で呼び直す（MUST）
- PR を伴わない記録先 issue（調査だけの issue など、受け入れ条件がリポジトリの変更を求めないもの）で受け入れ条件を満たしたら、本体は結果を記録先にコメントし、`gh issue close <N> --reason completed` で閉じる（MUST）。閉じる操作を主に渡してはならない（MUST NOT）。受け入れ条件が推奨を出すことなら、推奨を出した時点で満たしたと数え、主が推奨を採るかを閉じる条件にしてはならない（MUST NOT）。閉じたあとは、PR がマージ済みのときと同じく最後のツール呼び出しで `scripts/epic-dispatch.sh mark <done|waiting> <記録先の issue 番号>` を呼ぶ（MUST）
- PR がマージされていないとき（保留・マージ待ち・unmanned）と、記録先が Draft PR のときは呼ばない（MUST NOT。PR を伴わない記録先 issue を閉じたときを除く）。区切りの PR（本文の最初の参照が `Refs`）がマージされただけのときも呼ばず、ループを終えずに残りの項目へ進む（MUST NOT 呼ぶ）
- 出力が `marked` / `skipped` なら何もせず、`failed` なら完了報告に 1 行書く。どの出力でも止まらない（SHALL）
- 印を最後に置く理由（印が付くと親セッションがそのワークスペースの端末を閉じること）を書く（SHALL）

この規定は SKILL.md に置き、`launch --note` で子に渡す指示に頼ってはならない（MUST NOT。起動し直したセッションにも効かせるため）。

#### Scenario: SKILL.md にループの終わりの節がある
- **WHEN** SKILL.md の「ループの終わり」の節を読む
- **THEN** worktree の片付けを提案も質問もしないこと、片付けは親セッションか別セッションの `/wt-clean` が担うこと、記録先が issue で PR がマージ済みのときに最後のツール呼び出しとして `epic-dispatch.sh mark` を呼ぶこと、`done` と `waiting` の使い分け、オーナーの返事のあとに `done` で呼び直すこと、マージされていないときと記録先が Draft PR のときは呼ばないことが書かれている

#### Scenario: 区切りの PR のマージでは印を付けない
- **WHEN** 記録先 issue の区切りの PR（本文が `Refs #<issue>`）がマージされ、残りの項目がある
- **THEN** 本体は `epic-dispatch.sh mark` を呼ばず、`origin/main` を作業ブランチにマージして残りの項目へ進む。最後の PR（`Closes #<issue>`）がマージされたときに印を付ける

#### Scenario: 片付けの記述を grep で確かめられる
- **WHEN** `grep -rn "worktree" plugins/dev-workflow/skills/develop/SKILL.md` を実行する
- **THEN** 「worktree の片付けを提案も質問もしない」に当たる行が出る

#### Scenario: PR を伴わない調査の issue は本体が閉じる
- **WHEN** 調査だけの記録先 issue で、受け入れ条件（測った結果と推奨のコメント）を満たした
- **THEN** 本体は結果を記録先にコメントし、`gh issue close <N> --reason completed` で閉じてから `epic-dispatch.sh mark` を呼び、主に閉じる操作も推奨の採否も渡さない

### Requirement: エピックの子は主にマージを頼むとき、マージ後の連絡を頼まない

develop の `SKILL.md`「ループの終わり」は、エピックの子（`scripts/epic-dispatch.sh route`（子の番号なし）が `nested`）が PR のマージを主に頼んで（PR がマージされていないので `mark` を呼ばずに）ループを終えるとき、完了報告で「マージしたら教えてください」「ステータスを変えます」のような、マージ後に子のタブへ戻る連絡を主に頼んではならない（MUST NOT）と書き、代わりに「マージしたらこのタブは放っておいてよい。記録先が閉じれば親が完了にしてワークツリーを片付ける」と書くことを規定しなければならない（MUST）。親の `wait --watch-done` が完了を推定することを理由として添える（SHALL）。エピックの子でないセッションの完了報告には、この規定を当てない。ただし、マージを頼む PR が区切りの PR（本文の最初の参照が `Refs`）のときはこの規定を当てず、`dev-workflow-pr-split` の「区切りの PR のマージを主に頼むときは、引き継ぎを書いて合図を頼む」に従って、引き継ぎを書き、アクションの行に「マージしたら、このタブ（エピックの子は子のタブ）で『続けて』と打つ」と書く（MUST。区切りの PR のマージでは記録先が閉じず、親が子を起こさないため）。`references/ci-watch.md` の同じ文面の段落にも同じ例外を書く（MUST）。

#### Scenario: ループの終わりにマージ後の連絡を頼まない規定がある
- **WHEN** SKILL.md の「ループの終わり」を読む
- **THEN** エピックの子が主にマージを頼んで終えるとき、マージ後の連絡を頼まず「マージしたらこのタブは放っておいてよい。記録先が閉じれば親が完了にしてワークツリーを片付ける」と書くことと、その理由（親の `wait` が完了を推定する）が書かれている

#### Scenario: 区切りの PR のマージを頼むときは合図を頼む
- **WHEN** SKILL.md の「ループの終わり」と `references/ci-watch.md` の、エピックの子がマージを頼む文面の段落を読む
- **THEN** 区切りの PR（最初の参照が `Refs`）のときは「放っておいてよい」と書かず、引き継ぎを書いて「マージしたら、このタブで『続けて』と打つ」と頼むことが書かれている

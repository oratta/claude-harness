# Design

## Context

現状は `ROLES` が review / impl-review を read-only にし、thread と turn の policy をそこから作る。`run` は結果 JSON と exit 0/2 を返すが、対象の前後比較はしない。develop の phase review は impl-review を使い、profile は review と impl-review の entry の一致を要求する。一時書き込みレビューだけは Claude 固定の例外で、全工程 Codex では保留になる。

主は PR レビュー役を砂場なし・指示で編集禁止とする方針と、対象外の変更を防げないリスクを承認済み。使い捨てのファイルだけ書ける砂場は採らない。他の読む役の権限は変えない。

## Goals / Non-Goals

worker を直接起動しても develop 経由でも、PR レビューの対象変化を機械で判別できることを目標にする。git status に現れない内容変更、変更後に元へ戻す操作、対象外・ignored ファイルの変更の検出は含めない。排他・常時監視・全ファイルのハッシュ・新しい台帳は作らない。既存の利用枠・認証・hook 配布・モデル解決は維持し、Claude hook が実行済みとはみなさない。

## Decisions

### PR レビューは砂場なしでも編集担当にしない

`ROLES` の review / impl-review だけを danger-full-access にし、thread/start は `danger-full-access`、turn/start は `{"type":"dangerFullAccess"}`、approvalPolicy は never とする。policy に writableRoots や networkAccess 等を足さない。他の読む役は既存の readOnly と networkAccess を維持する。

`codex-develop.py` の prompt は PR レビュー専用の指示を選ぶ。対象コード・仕様・Git 状態を変更せず、commit / push / GitHub 投稿もしない。固定 HEAD を独立 thread で読み、関連テスト・lint を自分で再実行し、一時領域は親環境を使えることを伝える。投稿は本体が行う。WRITER_TRANSPORT を流用すると編集・投稿の指示まで付くため採用しない。spec-review 等の READER_TRANSPORT は維持する。profile の review と impl-review の entry 一致も維持する。

### 前後比較は worker の前景結果に追加する

比較を本体の手順だけに置く案は、`codex-worker.py run` を直接使う場合に比較を欠きやすいため採らない。worker が PR レビューの thread 開始前と、app-server を終了させた後の結果出力前に、依頼の cwd を対象に次を取得する。既存の worker の Git 用の最小環境を使い、親の GIT_DIR 等で対象を変えない。

- `git rev-parse HEAD`
- `git status --porcelain=v1 --untracked-files=all -z` の出力全体

出力は省略・整形せず比較する。開始時から dirty でも前後が一致すれば、この比較だけを理由に無効にしない。既存変更の編集で status 表示が同じ場合は検出できない。HEAD だけの変更、tracked の状態変化、untracked の追加・削除をそれぞれ検証する。並行操作による変化も同じ扱いであり、犯人の特定や自動復元はしない。

既存の 1 行 JSON に `review_integrity` を追加する。他の role は null、PR レビューでは `{valid, reason, before, after}` とし、before/after は `{head, status}` または取得不能時 null とする。status の NUL は JSON でエスケープする。両方取得でき一致なら valid=true / reason=null、差があれば valid=false / reason=`target_changed`、取得不能なら valid=false / reason=`snapshot_failed`。開始側を取得できなければレビューを起動しない。起動後の完了・失敗・中断でも終了側の取得を試す。

差または取得失敗では exit 2。既存 error_kind が無い場合は `review_target_changed` / `review_snapshot_failed` を設定し、既存の失敗理由があれば保持する。text・usage・thread_id・turn_id・実行時刻・execution は既存どおり返す。status は transport の状態のままなので completed でも無効になりうる。本体が合格の根拠に渡せる必要条件は completed・error_kind=null・exit 0・review_integrity.valid=true であり、これを満たしても内容の品質合格ではない。旧形式で比較結果が無い PR レビューも合格の根拠にせず、更新済み worker で取り直す。

### 一時書き込みレビューを通常の profile 解決へ戻す

`--request-kind temp-write-review` は既存呼び出しとの互換入力として残し、phase review の通常依頼と同じ解決へ正規化する。model / effort / account / 格による選択も通常レビューに従い、Claude へ強制切替しない。codex-standard・codex-economy・全役 Codex の独自 profile・旧指定経路でも実行可能な Codex 依頼を返す。Claude reviewer が選ばれている構成は通常どおり Claude に渡す。残る visual-check / carryover-judge / no-point-check の非起動・保留契約には触れない。

主の再実行証拠で復帰する限定例外は撤去する。旧 `一時書き込みレビュー待ち` の記録は読めるままにし、本体が同じ固定 HEAD を照合して通常 review を再依頼し、独立レビューを完了して fresh G へ渡す。主の再実行は求めない。他の保留理由があれば残し、HEAD が変わった場合は既存の再開確認に従う。G 自身は役を起こさず、必要な再レビューは本体へ返す。

## Risks / Trade-offs

- 対象外への書き込み・ignored ファイルや status に現れない変更は検出できない → 承認済みの限界として文書に明記し、編集禁止の指示と人のレビューを維持する。より広い検出の達成は主張しない。
- 関連テストが tracked/untracked の状態を変えると結果を使えなくなる → 自動復元せず、差を報告して通常の修正・再レビューへ戻す。前後比較は常時監視の代わりにはならない。
- 古い文書や結果だけで復帰すると自己再実行を飛ばせる → 保留・手渡し・G への結果の参照と既存回帰テストを同時に揃える。

## Migration Plan

1. 権限変更・比較結果・通常 request 解決を、それぞれのテストと参照文書とともに反映する。main spec の Purpose に残る「読む役は書き込み許可を持たない」も、PR レビュー役を除く説明に揃える。
2. 実装工程で実 Codex の impl-review を `codex-worker.py run` 経由で起動し、`bats plugins/dev-workflow/tests/pr-state.bats` と、repo 外に置いた mktemp を使うテスト 1 件を再実行させる。コマンド・出力・exit code・対象 HEAD・比較結果・実行モデルを PR に記録する。砂場なしによる cwd 外への書き込みは、この外部一時領域での mktemp 成功を含むプローブで確認し記録する。
3. `bash scripts/test.sh` と strict validate を通し、変更記録を残す。仕様段階では実装・テストコード・実測は実行しない。

撤回が必要な場合は新しい変更として PR レビュー役を readOnly へ戻し、再実行不能の扱いと仕様・文書も揃える。履歴の書き換えや無断での作業破棄は行わない。

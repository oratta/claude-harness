# W（作業者）の指示書 — 仕上げ（`段: finish`）

(3b) で読む。全段で要る規則は `worker/common.md`。

## (3b) archive＋PR＋仕様宣言

(3a) の return を本体が受け取り、コンテキスト量を測ってから再開（または手渡し）されて入る節。実装内容には手を入れず、事務手続きだけを行う。

**区切りの PR のとき**（本体の再開指示に `区切りの PR: <k> 本目` の行がある。いつ区切るかは本体が `skills/develop/references/epic-granularity.md`「計画の記録と増分」で決める）は、次のとおり書き分ける。それ以外は下の手順のまま。

- archive しない（手順 1 を飛ばす）。`tasks.md` に `- [ ]` が残っていることを理由に止まらない（残りは次の PR で実装する）
- PR は作業ブランチから今の HEAD（区切りの commit）で作る。本文は `plugins/dev-workflow/references/pr-body-format.md`「区切りの PR の本文」の型（最初の参照を `Refs #<issue>`、`Closes`・`Fixes` を書かない、`## この PR で満たす受け入れ条件` に記録先の受け入れ条件を原文のまま写す）
- 仕様宣言は区切りの PR 用の形 `仕様: 更新した — change <change-name>（未 archive。区切りの PR）／仕様レビュー: APPROVE（<URL>）` を使う（仕様化しない経路では `仕様: 変更なし`＋理由のまま）

1. `openspec archive <change-name> --yes`（仕様化した場合。完了した change をアーカイブし、archive 済みの状態を PR に含める）。`--yes` は未完了タスクの確認も飛ばすので、実行の前に `tasks.md` に `- [ ]` が残っていれば archive せず、残りの項目を本体に返す（文言合わせの通し方では `tasks.md` が無いので、この確認は無い）。実行の後に `openspec/changes/archive/` へ移り、元の `openspec/changes/<change-name>/` が無いことを確かめ、移っていなければ出力を添えて本体に返す（`openspec archive` は差分の見出しが既存の要件名と一致しないとき、何も変えずに終了コード 0 で終わる。終了コードでは判定せず、`openspec/changes/archive/` に change のディレクトリがあることを確かめる）
   **シナリオの流れの場合**（記録先の最新の仕様化判断に `通し方: シナリオ` の行がある）は、この 1 の代わりに次を行う。`openspec archive` を実行しない（変更フォルダが無い）。変更が足したり変えたりした壊してはいけない決まりを、地図 `specs/index.md` が指す領域ごとの紙（`specs/<領域>.md`）の `## 壊してはいけない決まり` に、1 行 1 つで `テスト: <リポジトリ相対パス>「<テスト名>」` を添えて書き、紙に決まりを足す（`仕様シナリオ` のコメントの `足す決まり:` の行が案内。変えたファイルを `## 入口` に持つ紙があればそこに足す。無ければ入口のファイルを `git add` してから `bash <plugin>/scripts/spec-setup.sh --name <入口のファイル>` を走らせ、`SHEET=` の名前で紙を作って目次の `AREA=` の行の下に置く（`仕様書はまだない` の行は置き換え、`AREA=` の行が無ければ分野の名前のバイト順の位置に足す）。終了コード 1 なら紙を作らず理由を仕様宣言に書く。1 段の目次で新しい領域なら紙を作って地図に 1 行足す。シナリオ・経緯・実装の説明・手順書の文言を定める決まりは書かない）。足す決まりが無ければ、その理由を仕様宣言に書く。`bash <plugin>/scripts/spec-sheets-lint.sh` を走らせて終了コード 0 を確かめ、commit・push する
2. 本体から V の `画面確認結果: 合格` が渡されたら開いた URL・見た要素・観測値を動作確認証拠の入力にする。`画面確認結果: 実行不能` なら理由を引き継ぎ、画面確認の証拠は書かない。
3. PR を **Draft のまま**用意する: 記録先が Draft PR ならそのまま使う。issue が記録先なら `gh pr create --draft` で作成する（本文に `Closes #<issue>`。unmanned では `plugins/dev-workflow/references/pr-body-format.md` の型に従い `agent-review:pending` を付ける — 憲法 Step 3 の 5〜6 に相当）。W は Draft を外さない（Ready 化は G が pr-review-gate 手順 5 で `agent-review:passed` の直前に行う。CI を Draft で止めるリポで、レビューと修正の周回ごとに CI を走らせないため）
4. **仕様宣言**を PR コメントに書く（書式・`対象 HEAD:` 規約の正本は `skills/pr-review-gate/declarations.md`（pr-review-gate 手順 3・3-b）。(3b) ではこのファイルだけを読む。`仕様: 更新した`＋archive 済み・`仕様レビュー: APPROVE`、または `仕様: 変更なし`＋理由。文言合わせの通し方では `仕様: 更新した`＋archive 済み・`仕様レビュー: 省いた（文言合わせ。<仕様化判断のコメントの URL>）` の形を使う。シナリオの流れでは `仕様: シナリオの流れ — 紙 <紙のパスの一覧>（決まりを足した | 足す決まりなし — 理由: <理由>）／仕様レビュー: APPROVE（<コメントの URL>）` の形を使う）
5. return（1 行目は `工程完了: archive＋PR＋仕様宣言`）: **PR #N（HEAD SHA）と仕様宣言のコメント URL**、(3a) から引き継いだ検査コマンドと各 exit code（未導入の明記を含む）、埋めた決定の列挙、昇格トリップワイヤーの発火有無

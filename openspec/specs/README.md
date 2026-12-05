# openspec/specs について

このフォルダは、いままでの流れ（openspec の変更フォルダを作り、`openspec archive` で写す流れ）の仕様の置き場です。

## シナリオの流れの変更からは更新しない

記録先の最新の仕様化判断に `通し方: シナリオ` の行がある変更（シナリオの流れ）は、`openspec/specs/` を更新しません。シナリオの流れで残す決まりの正は、地図 `specs/index.md` が指す領域ごとの紙（`specs/<領域>.md`）と、紙の決まりが指すテストです。

流れは `plugins/dev-workflow/scripts/spec-flow.sh` が記録先とリポジトリの状態から決めます。地図 `specs/index.md` が無いリポジトリと、`通し方:` の行の無い `仕様化判断: する` が既にある変更は、いままでの流れのままで、このフォルダの要件がこれまでどおり当たります。

## 優先の要件

シナリオの流れには、`dev-workflow-scenario-flow` の要件「シナリオの流れには既存の openspec 前提の要件を当てない」が優先します（archive の前は `openspec/changes/scenario-spec-flow/specs/dev-workflow-scenario-flow/spec.md`、archive の後は `openspec/specs/dev-workflow-scenario-flow/spec.md`）。シナリオの流れの変更には、下の要件のうち変更フォルダ・delta spec・archive・`openspec/` の差分・既存 spec との整合を前提にする文を当てず、`dev-workflow-scenario-flow` の要件を当てます。

同じ要件の名前が「当てない要件」と「読み替える要件」の両方にあるのは、1 つの要件の中で文ごとに扱いを分けているためです（openspec を前提にする文は当てず、軽い通し方から戻す文は読み替えて当てる）。

### 当てない要件

openspec の変更フォルダ・delta spec・archive・`openspec/` の差分・既存 spec との整合を前提にする文を、シナリオの流れの変更には当てない要件です。

- `dev-workflow-develop`
  - 1 ループは W→R1→W→G の順で回る
  - W の (3) は 2 回の return に分かれる
  - W の仕様化経路は openspec CLI だけで進める
  - G は段ごとに新しく起こし、SendMessage で再開しない
  - G が passed を返したら本体が CI を見張る
- `dev-workflow-spec-review`
  - 書いた仕様は実装前に別コンテキストがレビューする
  - 仕様レビューの観点は既存 spec との整合と受け入れ条件の一意性を含む
  - 軽い通し方を途中で外れたら W を起こして通常の通し方に戻す
- `dev-workflow-pr-review-gate`
  - 仕様宣言を通過の必須点に加える
  - 合格処理は仕様宣言の実在と issue 記録との整合を実測する
  - spec-touch-check スクリプトが規範パス接触と openspec 差分を報告する
  - マージを止めるかの判定は全周共通にする
  - 2 周目終了時に残った指摘を違反文の引用で仕分ける

### 読み替える要件

軽い通し方から戻す文の「`通し方:` の行の無い仕様化判断」を、「`通し方: 軽い` と `通し方: 文言合わせ` の行の無い仕様化判断」と読み替える要件です（`通し方: シナリオ` の行のある判断も、通常の通し方に戻った判断として扱う）。

- `dev-workflow-develop`
  - 1 ループは W→R1→W→G の順で回る
  - G が passed を返したら本体が CI を見張る
- `dev-workflow-spec-review`
  - 軽い通し方を途中で外れたら W を起こして通常の通し方に戻す

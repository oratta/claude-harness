# dev-workflow の主への依頼の検査（論点・禁止事項の行と番号）

## 目的

主に判断・操作を求める発言が、聞くべき理由の無いまま、または番号で物を指したまま主に届かないように、ターンの終わりに書き直させるための決まり。

## 壊してはいけない決まり

- 2 行目がアクションの行の発言に、`論点:` の行も `禁止事項:` の行も無ければ、番号が無くても 1 ターンに 1 回だけ差し戻す。テスト: plugins/dev-workflow/tests/owner-message-number-check.bats「ask reason: an action line without a ronten or kinshi line is sent back even without numbers」 テスト: plugins/dev-workflow/tests/owner-message-number-check.bats「ask reason: the words in the middle of a line or in a fence do not count as the line」
- `論点:` か `禁止事項:` の行がどちらか 1 つでもあれば、この理由では差し戻さない（項目名の太字・箇条書きの記号・全角コロンも受ける）。テスト: plugins/dev-workflow/tests/owner-message-number-check.bats「ask reason: a ronten line or a kinshi line lets the request through」
- 2 行目がアクションの行でない答えと、1 行目が `主がすること: なし` の報告は、この理由では差し戻さない。テスト: plugins/dev-workflow/tests/owner-message-number-check.bats「ask reason: an answer to the owner and a no-action report are not sent back」
- アクションの行は、2 行目が `*` を除いて `アクション` で始まり、`*` を挟んで `:` か `：` が続く行とする（`**アクション**:` も当たる）。テスト: plugins/dev-workflow/tests/owner-message-number-check.bats「target: line 2 starting with action (asterisks ignored, also between the label and the colon) is a target」

## 守らないもの

- `論点:`・`禁止事項:` の欄の中身が妥当か（空や `なし` でも通る）。機械で判定できないので、読み手の指摘で直す
- 2 行目にアクションの行が無い形の依頼（1 行目が質問の発言など）に、聞く理由があるか。番号の検査だけが当たる
- 主の質問への答えでも、2 行目をアクションの行にした発言。依頼と見分けられないので差し戻す
- 差し戻したあとに出し直した発言。1 ターンに 1 回だけで、2 回目は確かめない

## 入口

- plugins/dev-workflow/scripts/owner-message-number-check.sh

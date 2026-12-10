# dev-workflow の安定版（stable ブランチとタグ）

## 目的

利用者が main の途中の状態を入れてしまわないよう、主が日常の作業で確かめた版だけを `stable` ブランチとして配り、いつどの条件で進めるかを決める。

## 壊してはいけない決まり

- 利用者向けの導入手順（README のクイックスタート）は、`/plugin marketplace add oratta/claude-harness#stable` で安定版のブランチを指す。テスト: tests/stable-release-doc.bats「README quickstart marketplace add line ends with #stable」
- 公式以外の marketplace は自動更新が既定で切れているので、stable が進んだ版を受け取る手順（`/plugin` の Marketplaces タブで自動更新を入れる）を README に書く。テスト: tests/stable-release-doc.bats「README tells users to turn on auto update for the marketplace」
- 打つ条件・タグ名の形・同時公開（`git push --atomic`）・fast-forward のみ・進めるのは主・戻し方・期間の切り方（半開区間）・指標ごとの式（トークンと周回は中央値、マージ後の直しは合計 ÷ 有効件数）は docs/stable-release.md にあり、この語が消えない。テスト: tests/stable-release-doc.bats「stable-release doc keeps the words the release procedure depends on」
- stable を進める条件は、比べられない指標や 1.10 倍以内の悪化を許し、指標が下がり続けることの確認とは別である。テスト: tests/stable-release-doc.bats「stable-release doc says stable condition is separate from improvement」
- 手順書が使う集計の引数 `--harness-from`・`--harness-to`・`--repo`・`--harness-git` が集計 CLI に残る。テスト: tests/stable-release-doc.bats「summary CLI --help lists the four arguments the doc uses」

## 守らないもの

- 文面の意味が正しいか、数字の閾値が妥当か、タグが実在するかの継続的な検査（PR のゲートと主のレビューが見る）
- 条件を満たしたかの機械判定（主が集計の表を読んで判定する）
- 親エピック #2072 の完了の確かめ方（一回限りで docs に書かない）

## 入口

- docs/stable-release.md
- README.md

# dev-workflow の tmux の起動部品

## 目的

エピックやジョブの子を tmux のペインに起こし、最初の依頼が確実に届いて動き出すようにする。届かなかったときは、誰も見ていない依頼を残さない。

## 壊してはいけない決まり

- 画面の高さを超える依頼でも、最初の Enter が取りこぼされたら、文を打ち直さずに Enter だけを届くまで重ねる。テスト: plugins/dev-workflow/tests/epic-launch-tmux.bats「start: a prompt taller than the screen gets Enter again until it arrives (top border shows N more)」
- 起動した子に依頼が届かず、ターンが動いている印も画面に無ければ、そのペインを閉じる。テスト: plugins/dev-workflow/tests/epic-launch-tmux.bats「start: a tall prompt that never arrives closes the pane」
- 既に動いている子に文が届かなければ、実行中のターンを中断させないキーだけで入力欄を空にし、ペインは閉じない。テスト: plugins/dev-workflow/tests/epic-launch-tmux.bats「deliver: failed send empties the input line with C-u and keeps the pane」

## 守らないもの

- 末尾 20 文字が、同じ文の前のほうにも出てくる場合の見分け
- Claude Code の版が変わって、罫線や実行中の印の見え方が変わった場合
- `failed send` のあとに残るワークツリーと子の状態の記録の片付け（呼び出し元が行う）
- Codex の子と Orca の部品の送信

## 入口

- plugins/dev-workflow/scripts/epic-launch-tmux.sh

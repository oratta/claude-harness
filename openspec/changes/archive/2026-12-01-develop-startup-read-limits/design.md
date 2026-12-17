# 設計

## 置き場
規則は SKILL.md の `<!-- startup-core-end -->` の直前（本体の骨格の節）に 1 項目 1 行の箇条書きで足す。起動時に確実に目に入るため。骨格は 5000 バイト以内（`tests/develop_startup_contract.py` structure。現在 2932）に収め、足す分は約 1,500 バイト以内にする。SKILL.md の実測が増えるので `tests/develop-startup-budget.txt` の SKILL.md の行を実測に合わせて上げる（実測の 1.1 倍以内。余白は 3 バイトしかない）。理由は PR 本文に書く。詳細が要る規則は既存の節を指す。

## 規則 1 の書き方
配布先のリポジトリには `tests/develop-startup-budget.txt` が無いので、SKILL.md は予算ファイルを指さず、plugin ルートからのパスで 3 ファイルを挙げる（`skills/develop/SKILL.md`・`commands/develop.md`・`references/codex-develop.md`。`references/` だけではスキル側の references と区別できないため、plugin ルートからと明記）。bats は予算ファイルの 3 行と SKILL.md の 3 つのパスの一致を確かめる。

「必要な節だけ」は、読む節が範囲を定めていればそれに従い、ファイル全体と定めていれば全体を読む。

## 既存の「必ず Read」との整合（SKILL.md に書く 1 文）
SKILL.md に「各節が定める Read・確認（工程直前の読み直し、コンパクト後の読み直し、注意書きコメントの投稿者確認、主の返事の引き継ぎ確認）は、条件が成立した時点で従来どおり行う。4 つの規則はそれらを省く理由にならない」旨を書く。bats はこの文（固定語句）の存在を見る。

## 規則 2 の範囲
禁じるのは実装の調べ（対象リポジトリのソース・テスト・差分の中身を読むこと）。既存の節が定める作業ツリー・HEAD の状態の確認（CI fix の引き継ぎ照合の `git status` / `git diff` による有無と一致の確かめ。`references/handover.md`「W を把握しない本体の読取りと停止先」）は対象から除く。手順書・参照文書・記録先・return・G の Status も対象外。親エピックの本体にも当てる（SKILL.md の規則 2 に「親エピックの本体にも」と書く）。

## 規則 3 の書き方
コメントの一覧には 1 行目と投稿者の `author_association` を含める（注意書き・主の返事の投稿者確認に必要）。1 行目が決まった書式でない人間のコメントも、一覧で中身が分からなければ読む対象に含める。規則が読むと定めたコメントは一覧から選んで従来どおり読む。

## 親エピック
別セッション方式の親は W を起こさないので、「W を起こす前」だけでは当たらない。`epic-loop.md` の冒頭と要件には「子の PR の差分・コードを自分で読んで調べず、要る調査は子の W かサブエージェントに任せる」と書く（任せ先は要件と同じ「子の W かサブエージェント」に揃える）。マージ判断の入力を `parent-merge-inputs.sh` の出力で決める役に貼る既存の手順は、読んで調べることに入らない旨を 1 句添える。

### epic-loop.md の予算（差し引き 0 以下にする手順）
`tests/develop-epic-scene-budget.txt` は parent-start が 62297 で、実測も 62297（余白 0）。7 場面（parent-start・parent-stopped・parent-delegated・parent-merge-wait・parent-merge-delegated・parent-multirepo・parent-subagent）が epic-loop.md を含むので、1 文足すと全部超える。予算ファイルは上げない（触るファイルの外）。手順:
1. 足す文のバイト数 N を `wc -c` で測る
2. epic-loop.md の既存文から、意味を変えずに N バイト以上削れる箇所を選ぶ（重複する言い換え・同じ内容を別の節が正本として持つ説明など）。削る前後の文を `changes/1902.md` に並べる
3. `bats tests/develop-epic-scene-budget.bats` が exit 0。削り過ぎで予算の 1.1 倍の下限（予算が実測の 1.1 倍を超えると fail）に当たらないことも同じテストで確かめる

## 検査
`plugins/dev-workflow/tests/develop-skill.bats` に次の 4 テスト（名前は `startup reads:` で始まる）を足した。
- `startup reads: the skeleton has the 4 read-limit rules and stays within 5000 bytes (#1902)` — 骨格内に 4 つの規則・「親エピックの本体にも」・軽い通し方と作業ツリー・HEAD の状態確認の除外・`author_association` の一覧の語句があり、5000 バイト以内
- `startup reads: the 3 files named in SKILL.md match the startup budget file (#1902)` — 3 つのパスが `tests/develop-startup-budget.txt` の 3 行と一致し、SKILL.md が予算ファイルを指さない
- `startup reads: the rules do not excuse skipping the per-section Reads (#1902)` — 各節の Read・確認を省く理由にならない旨の文がある
- `startup reads: epic-loop applies the rules to the parent and exempts parent-merge-inputs.sh (#1902)` — `epic-loop.md` の冒頭に親への適用と `parent-merge-inputs.sh` の除外がある

## 捨てた案
- 規則を `references/` の新ファイルに置く案: 起動時に読む対象を増やす規則に反する
- 3 ファイルを機械で強制する hook: 本体の読み込みを hook で見る手段がなく範囲外
- 親の場面別予算を上げる案: 触るファイルの外

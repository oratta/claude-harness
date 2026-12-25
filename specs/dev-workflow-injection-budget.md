# 毎回読み込まれる文の量と禁止句の検査

## 目的

どのセッションにも最初から載る文が、誰も気づかないまま増えたり、一度消した「思考の深さを文で指示する句」が戻ったりしたら、その変更の CI で止める。

## 壊してはいけない決まり

- 毎回読み込まれる文の合計が予算（`tests/injection-budget.txt`）を超えるか、予算が合計の 1.1 倍を超えると落ちる。テスト: tests/injection-budget.bats「current total stays inside the budget (resident ratchet, both directions)」 テスト: tests/injection-budget.bats「removing more than ten percent of the total fails on the under side」
- 合計には、`rules/`・`CLAUDE.md`・`output-styles/`・各種 description と、起動時の hook `session-tripwires.sh` が入れる本文（残量モードと使用量データの有無を変えた 14 通りのうち一番長いもの）が入る。テスト: tests/injection-budget.bats「the over-budget report lists all nine categories」
- 起動時の hook が入れる本文は、予算の余裕とは別に、どの残量モードの文でも、使用量データがあるとき・無いときだけの行でも、1 バイト変われば落ち、書き換える値が出る。テスト: tests/injection-budget.bats「the SessionStart hook text matches the pinned byte count」 テスト: tests/injection-budget.bats「one more byte in the hook text changes the counts, in the template or in any line」
- 禁止句は、毎回読み込まれる文書・プラグインのスキルとサブエージェントの指示文とコマンドの本文・`.claude/` と `.agents/` のファイル・起動時の hook が入れる本文のどれにあっても落ちる。テスト: tests/injection-budget.bats「no depth-of-thinking phrase in any always-read or plugin prompt text」 テスト: tests/injection-budget.bats「the phrase check covers plugin skills, agents, commands and the .claude and .agents files」 テスト: tests/injection-budget.bats「a depth-of-thinking phrase in a usage line of the hook text is detected」
- `rules/README.md` は配布されず読み込まれないので、量にも禁止句にも数えない。テスト: tests/injection-budget.bats「README.md is excluded from rules and output-styles listings」 テスト: tests/injection-budget.bats「rules carry no yoku-kangae phrase (issue 712 acceptance)」
- `tests/injection-budget.txt` は自動マージの聖域に入り、予算を動かす PR は人がマージする。テスト: tests/injection-budget.bats「the budget file is matched by the SACRED regex of auto-merge.yml」 テスト: tests/injection-budget.bats「the auto-merge invariants script lists the budget file as a must-match path」

## 守らないもの

- サブエージェントの指示文とコマンドの本文の量（呼んだときにだけ読み込まれる。description は合計に入る）
- 起動時の hook のうち、条件に当たったときだけ文を出すもの（メモリの索引の警告、`team-mode-warning.sh`・`develop-compact-reread.sh`、ほかのプラグインの hook）と、使用量の数字の桁数で変わる数バイト
- 禁止句の言い換えと、行をまたいだ句（見直しの手順 `docs/injection-budget-review.md` で見つける）

## 入口

- tests/injection-budget.bats
- tests/injection-budget.txt

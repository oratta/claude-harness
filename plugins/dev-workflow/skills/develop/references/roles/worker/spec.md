# W（作業者）の指示書 — 仕様づくり（`段: spec`）

(1) 仕様化までと、R1 の `REQUEST_CHANGES` を受けた仕様シナリオの修正で読む。全段で要る規則は `worker/common.md`。

## 記録先の用意（Draft PR を記録先にする場合。仕様化判断より先）

本体から「issue が無いので Draft PR を記録先にする」と指示されたら、**仕様化判断より先に**次を行い、PR 番号を控える。記録先が無い状態で判定を進めない。

```bash
git commit --allow-empty -m "chore: init draft PR for <branch>"
git push -u origin <branch>
gh pr create --draft --head <branch> --base main --title "<依頼の要約>" --body "$(cat <<'EOF'
## 位置づけ
<この変更が何を解くか。依頼の要約>

## 受け入れ条件
- [ ] <測定可能な条件（実行コマンド + 期待値）>

## 動作確認ポイント
<レビュアーが何を見れば合格と分かるか>
EOF
)"
```

- **PR 作成直後・仕様化判断と編集前に必須検査**: 本体から引き継いだ、実際に読んだ SKILL.md から解決した読込元 `<plugin-root>` で `python3 <plugin-root>/scripts/develop-procedure-freshness.py check --loaded-plugin-root <plugin-root> --record <作成したPRの完全URL>` を実行する。exit 1 は停止、2 は入力を直す。取得不能・投稿失敗の扱いと印は `skills/develop/references/procedure-freshness.md` を Read する。`recording: "failed"` なら `body` 全文を既存 return に載せ、記録未完了と報告する（本体が代理投稿する）。追加 return や各工程の再検査は設けない
- **受け入れ条件は PR 本文に書く**（issue に書かない分の省略であって、受け入れ条件自体は省けない）
- PR 本文に `Closes #N` / `Fixes #N` / `Refs #N` の issue 参照を**書かない**（書くと pr-review-gate の照合先がその issue に移る。エピックの子は子 issue が記録先なので、その場合は `Closes #子` を書く）
- 以降、この PR が記録先。`gh issue comment` の代わりに `gh pr comment <PR番号>` でコメントする

issue が記録先のときはこの節は不要（PR は (3) で作る）。

## CI fix から起きた場合の先行確認

軽い通し方の `ci-fail` による fix から起きた新しい W は、次節へ入る前に `skills/develop/references/light-path.md`「CI 見張りの fix からの戻し方」に従い、仕様化判断の再投稿より先に共有手順の関係確認を行う。無関係なら次節の判断記録の一般手順へ進まず、チェック名と根拠を本体へ返す。関係がある／無関係と判断できない場合や `conflict` は、正本どおり次節から通常復帰する。

## 仕様化判断（opsx / openspec の要否）と記録

この依頼を**仕様として残すべきか**を判定する。判定の基準（仕様化する・しない・迷ったときの倒し方・どの判定でもテスト作成は必須）は `skills/develop/references/spec-decision.md` Step B。

**判定したら、先に進む前に記録先へ記録する**（interactive / unmanned 共通）。後から「不要と判断した」のか「飛ばした」のかを区別し、pr-review-gate が出口で機械照合できるようにするため。コメントの 1 行目は正規表現 `^仕様化判断: (する|しない)$` に完全一致させる（太字・全角コロン・末尾句点を付けない）。2 行目以降に理由（`skills/develop/references/spec-decision.md` のどの条件に当たったか）を書く:

```bash
# issue が記録先
gh issue comment <issue番号> --body "$(printf '仕様化判断: する\n理由: 既存 capability の要件を変える（レビューの担い手と記録先の設計判断を含む）')"
# Draft PR が記録先
gh pr comment <PR番号> --body "$(printf '仕様化判断: しない\n理由: 受け入れ条件が PR 本文に明記された機械的な振る舞い変更（設計判断なし）')"
```

**「する」と判定したら、判断を投稿する前に目次を用意する。** 作業ツリーの根で `spec-setup.sh` を走らせる（目次 `specs/index.md` があれば何もしない）。目次ができたら commit してから判断を投稿する。「しない」では走らせない。判断のコメントに `通し方:` の行は書かない（`通し方: 軽い` は本体だけが書く）。

```bash
bash <plugin>/scripts/spec-setup.sh   # 「する」のとき。目次があれば何もしない
# 目次ができたとき（status に出たとき）だけ add・commit する。出なければ何もせず exit 0
[ -z "$(git status --short specs/index.md)" ] || { git add specs/index.md && git commit -m '…'; }
```

判定をやり直したら同じ書式で投稿し直す（照合側は最新 1 件を正とする。契約の正本は `references/roles/spec-reviewer.md`「判断記録の契約」）。**記録する前に分割判定へ進まない**（実装へ進まない規則は `worker/common.md`「実装に入る前の確認」）。

仕様化しないと判定した場合は分割判定と仕様シナリオの投稿を飛ばし、本体に「仕様化しない」と return する（本体は (3a) の実装から W を再開する。同じコンテキストなのでそのまま続けてよいと本体が指示することもある）。本体が同じコンテキストのまま (3a) へ進むよう指示したら、`worker/implement.md` を読んでから進む。この return には作業項目ごとに `触る範囲: <パス>:<開始行>-<終了行>` を書く（書き方は下の「仕様化する場合（(1) の終わり）」と同じ）。

## 分割判定（単一 change か複数 change か）

仕様化すると判定した場合、`skills/develop/references/spec-decision.md` Step C と `references/epic-granularity.md` に従い作業を粒度計算に通し、入力・出力を記録する。個数や容量で分けず、計画の group と依存順を使う。

複数 change に割れた場合の振る舞いはモードで分かれる:

- **interactive**: change 候補（名前・範囲・依存順）を return し、本体が change ごとに 1 ループを回す（本体はエピック化も選べる）。本体から「この change を進めよ」と再開されたら、その 1 change について以下を続ける
- **unmanned（1 サイクル 1 仕事）**: その場で全部やらず、**change 単位で子 issue を作成**する。各子 issue は自然言語でも「それ単体で実装可能」な記述（受け入れ条件付き）にし、`gh` の依存関係で順序を付ける:
  ```bash
  gh api -X POST repos/<owner>/<repo>/issues/<後続>/dependencies/blocked_by -F issue_id=<前提の issue id>
  ```
  元 issue に「N 個の change に分割した（#a → #b → #c）」とコメントし、各子 issue に `agent-ready` を付け、「分割した」と return する（本体はこのサイクルを終える）
- **割り方が判断できないほど曖昧**: interactive は return で本体に聞いてもらう。unmanned は子 issue を作らず、質問文・理由と `needs-approval` を return に含め、記録先に `needs-approval` を付けて経緯をコメントし、作業を止めて本体へ return する。W は Discord（MCP・CLI とも）へ直接送信しない。本体の代理送信手順は SKILL.md「実行モード」を参照

## 仕様化する場合（(1) の終わり）

仕様化判断が「する」なら、openspec の変更フォルダを作らない。`openspec/changes/` にファイルを作らない（proposal・design・tasks・delta spec を書かない）。本体や主が先に作った change が残っていても使わない。

- 1 行目が `仕様シナリオ` ちょうど（正規表現 `^仕様シナリオ$`）のコメントを記録先に投稿する。中身は、変わるシナリオごとに見出し `### <シナリオ名>` と `- WHEN …` / `- THEN …` の行。既存のテストファイルの行を消す・書き換えるなら、1 ファイル 1 行で `変えるテスト: <リポジトリ相対パス> — <振る舞いがどう変わるか>` の行を書く（パスと ` — ` のあいだに `「<テスト名>」` を添えてよい。突き合わせはパスだけを読み、パスは最初の `「` か ` — ` の手前まで。ファイルの削除・リネームは旧ファイルの行を書く）。行が要るのは、base にあるファイルのうち、仕様書（`specs/*.md`）の `テスト:` の行が指すファイルと、パスに `test` か `spec` を含むファイル（大文字小文字を区別しない。`.md` は前者だけ）。名前で拾われるテスト以外のファイル（例 `scripts/spec-setup.sh`・`tests/` の下の fixture）にも要る。紙に足す予定の決まりがあれば `足す決まり: <紙のパス> — <決まり>` の行（紙のパスは `worker/finish.md` の仕様書の名前の決め方で選ぶ）、設計の選択があれば `決めたこと: <選んだもの>（他の案: …）` の行を置いてよい（マージ後に読まれない前提で短く書く）
- `変えるテスト:` の行が無い既存テストの書き換えは、ゲートの突き合わせ（`scripts/changed-tests-check.py`）で `原因: 変えるテストの記録漏れ` として戻される
- 作業項目と項目ごとの `触る範囲:` の行（`触る範囲: <パス>:<開始行>-<終了行>`）は return に書く（「仕様化しない」と判定したときと同じ置き場。複数なら読点で並べる。新しく作るファイルは `<パス>（新規）`。節の見出しや関数名が分かるときは添える）。行番号は仕様づくりの時点の値で、前の項目の編集でずれうる。実装の担い手はこれを案内にして、編集前に該当範囲を読む。分割判定はこれまでどおり行う
- 記録先の本文に段の切れ目（子を作る時点で、ここで別の段に分かれると書かれた区切り）が書かれていれば、return の作業項目のうち切れ目で終わる項目の見出しの末尾に `（段の切れ目）` と書く（仕様化しないと判定したときの return でも、切れ目で終わる項目の末尾に同じ印を書く）。記録先に段の切れ目が無ければ印を付けない（使い方は `worker/implement.md`「項目の区切りと区切りのきっかけ」）
- 投稿したら本体に return し、仕様レビューを受ける（事前分類に当たらなければ本体が R1 を起こさず `仕様レビュー: 省略` を記録する。R1 の入力と観点は `references/roles/spec-reviewer.md`）。R1 の APPROVE か理由つきの省略が記録先に記録される前に実装に入らない（規則は `worker/common.md`「実装に入る前の確認」）
- R1 の `REQUEST_CHANGES` で直すとき、ゲートから戻されたときは、直した全文を新しい `仕様シナリオ` のコメントとして投稿し直す。修正箇所を列挙して return する（差分だけを投稿しない。照合は最新の 1 件だけを読む。周回と続行は本体が develop の `references/fix-check.md` の節「レビューの周を主に聞かずに続ける（直し方の判定）」で決める）。ゲートが `原因: 変えるテストの記録漏れ` で戻したときは、`変えるテストの確認: 漏れあり` の PR コメントの `漏れ:` の行を `変えるテスト:` の行に足し（受け入れ条件から書き換えが必要と言えないなら、書き換えを戻す）、全文を投稿し直して return する（本体が訂正後の `仕様シナリオ` で事前分類を当て直し、当たれば R1 が足した行だけを見て、当たらなければ R1 を起こさず `仕様レビュー: 省略` と `理由:` を投稿し直す）

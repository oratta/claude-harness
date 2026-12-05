# W（作業者）の指示書 — 仕様づくり（`段: spec`）

(1) 仕様化までと、R1 の `REQUEST_CHANGES` を受けた artifact の修正で読む。全段で要る規則は `worker/common.md`。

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

まず `openspec --version` で CLI の有無を確認する。opsx コマンドがあっても openspec CLI が無ければ仕様化経路は発生せず、理由に「openspec 不在」と書いてコード直行する。

```bash
openspec --version
```
次に、この依頼を**仕様として残すべきか**を判定する。判定の基準（仕様化する・しない・迷ったときの倒し方・どの判定でもテスト作成は必須）は `skills/develop/references/spec-decision.md` Step B。

**判定したら、先に進む前に記録先へ記録する**（interactive / unmanned 共通）。後から「不要と判断した」のか「飛ばした」のかを区別し、pr-review-gate が出口で機械照合できるようにするため。コメントの 1 行目は正規表現 `^仕様化判断: (する|しない)$` に完全一致させる（太字・全角コロン・末尾句点を付けない）。2 行目以降に理由（`skills/develop/references/spec-decision.md` のどの条件に当たったか）を書く:

```bash
# issue が記録先
gh issue comment <issue番号> --body "$(printf '仕様化判断: する\n理由: 既存 capability の要件を変える（レビューの担い手と記録先の設計判断を含む）')"
# Draft PR が記録先
gh pr comment <PR番号> --body "$(printf '仕様化判断: しない\n理由: 受け入れ条件が PR 本文に明記された機械的な振る舞い変更（設計判断なし）')"
```

**仕様化すると判定したら、続けて文言合わせの通し方を当てるかを判定する**（対象・当てる条件・迷ったときの扱い・省くものは `skills/develop/references/spec-decision.md` Step B「仕様化するが軽く通す（仕様の文言合わせ）」）。当てるときは、同じコメントの 2 行目以降に `通し方: 文言合わせ` の行（この文字列ちょうどの 1 行）と、直す要件ごとの `直す文:` の行を書く（1 行目は変えない。行の書式の正本は `references/roles/spec-reviewer.md`「判断記録の契約」）:

```bash
# 文言合わせの通し方を当てる（issue が記録先）
gh issue comment <issue番号> --body "$(printf '仕様化判断: する\n理由: 既存 capability の要件の文言を実装に合わせて直すだけ（新しい要件なし・設計の選択なし）\n通し方: 文言合わせ\n直す文: openspec/specs/<capability>/spec.md「<要件名>」— <どう直すか>')"
```

判定をやり直したら同じ書式で投稿し直す（照合側は最新 1 件を正とする。契約の正本は `references/roles/spec-reviewer.md`「判断記録の契約」）。**記録する前に分割判定へ進まない**（実装へ進まない規則は `worker/common.md`「実装に入る前の確認」）。

仕様化しないと判定した場合は分割判定と `openspec new change` を飛ばし、本体に「仕様化しない」と return する（本体は (3a) の実装から W を再開する。同じコンテキストなのでそのまま続けてよいと本体が指示することもある）。本体が同じコンテキストのまま (3a) へ進むよう指示したら、`worker/implement.md` を読んでから進む。この return には作業項目ごとに `触る範囲: <パス>:<開始行>-<終了行>` を書く（書き方は下の「仕様化する場合（(1) の終わり）」の `tasks.md` と同じ。`tasks.md` が無いので return が置き場になる）。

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

**対象の change が既に存在し artifact（proposal / design / tasks / specs）が揃っているなら、`openspec new change` を再実行しない。** 本体や主が `/opsx:ff` で先に作った change もそのまま使い、「仕様できた: openspec/changes/<change-name>/」と本体に return する。

openspec CLI で artifact を作る場合は `openspec new change <change-name>` を実行し、`openspec status --change <change-name>` で依存順を確認する。`openspec instructions <artifact> --change <change-name>` で各 artifact の指示を得て、proposal / design / tasks / specs を直書きする。`tasks.md` の各タスクの末尾には `触る範囲: <パス>:<開始行>-<終了行>` を書く（複数なら読点で並べる。新しく作るファイルは `<パス>（新規）`。節の見出しや関数名が分かるときは添える）。行番号は仕様づくりの時点の値で、前のタスクの編集でずれうる。実装の担い手はこれを案内にして、編集前に該当範囲を読む。記録先の本文に段の切れ目（子を作る時点で、ここで別の段に分かれると書かれた区切り）が書かれていれば、その切れ目で終わる番号付きの節の見出しの末尾に `（段の切れ目）` と書く。仕様化しない経路では、return の作業項目のうち切れ目で終わる項目の末尾に同じ印を書く。記録先に段の切れ目が無ければ印を付けない（使い方は `worker/implement.md`「項目の区切りと区切りのきっかけ」）。揃ったら本体に return し、同じ仕様レビューを受ける。R1 の APPROVE を確認してから実装に入る規則は `worker/common.md`「実装に入る前の確認」。

R1 が記録先にコメントした仕様レビュー結果（書式は `worker/common.md`「実装に入る前の確認」）が `REQUEST_CHANGES` なら、本体からの再開指示を受けて artifact を直し、修正箇所を列挙して return する（再レビューは差分限定。周回と続行は本体が develop の `references/fix-check.md` の節「レビューの周を主に聞かずに続ける（直し方の判定）」で決める）。

**文言合わせの通し方を当てた場合**（仕様化判断のコメントに `通し方: 文言合わせ` の行を書いた場合）は、上の 2 段落の代わりに次のとおり進める。分割判定は行わない（対象が 1 つの capability の 1 ファイルに限られる）。`openspec new change <change-name>` のあと `openspec/changes/<change-name>/specs/<capability>/spec.md` の 1 ファイルだけを書き（中身は `## MODIFIED Requirements` だけ。見出しは既存の要件名と一致させる）、proposal・design・tasks を作らない（`openspec new change` が作る `.openspec.yaml` は成果物に数えない）。`openspec validate <change-name> --type change --strict` を通す（`--type change` を付けない形の結果は openspec の版で変わり、change を見つけられず `Unknown item` で終了コード 1 になる版もある。付ければ版によらず change として検証される）。`tasks.md` が無いので、文言合わせの通し方では作業項目と項目ごとの `触る範囲: <パス>:<開始行>-<終了行>` を return に書く（「仕様化しない」と判定したときと同じ置き場）。R1 のレビューは受けず、本体の再開指示を待つ（本体は記録先のコメントで `通し方: 文言合わせ` の行を確かめてから W を再開する）。書く途中で対象から外れると分かったら（新しい要件が要る・設計の選択が出た・2 つ以上の capability に広がった）、手を止めて return し、`通し方:` の行の無い仕様化判断を投稿し直してから artifact 一式を作り、R1 のレビューを受ける。R1 を一度起こした change は、あとから文言合わせの通し方に切り替えない。

# Codex develop の例外依頼

一時書き込みレビュー・V・引き継ぎ判定・論点なし確認を処理するときに読む。

- 一時書き込みが必要な関連テスト（bats、`mktemp` を使う bash、`TMPDIR` / `BATS_TMPDIR`、pytest 等）も通常の PR レビューで自己再実行する。`request --phase review --request-kind temp-write-review` は互換入力で、通常 review と同じ role/executor/model/effort/account を解決する。開始時の指定を保持し、Claude 固定へ切り替えない。Codex の review / impl-review は砂場なしで親の一時領域を使い、対象編集・commit/push/GitHub 投稿は禁止する。自己再実行不能は理由付きの未完了として返し、CI/W の結果では代用しない。返ってきたら切り替えるかどうかを `references/review-switch-claude.md` の条件表で決める。
- 残る 3 例外は V の `--phase implement --request-kind visual-check` と、判定の `--phase decider --request-kind carryover-judge` / `--request-kind no-point-check`。開始時の指定を保持して request を通し、`status: blocked` / `launchable: false`（exit 2）なら起こさず、dispatch に phase・request_kind・role・理由（error）・selection と構成/hash を記録する。Claude 不使用の構成では、V はその構成の implement の entry の Codex で、判定役の 2 つは decider の entry の Codex（読み取り専用の判定役）で起こす（Claude を使う構成では Claude で起こす）。未実行を合格にしない。

V が起動不可（claude が使えない Claude の構成、上限で止まった V の回し直し先が無いとき）なら本体は「実行不能」と request の error を (3b) の W に渡す。画面証拠を作らず既存の動作確認の保留へ進む。

引き継ぎ判定の入力は G の return の前 HEAD・新しい HEAD・前の宣言・EVIDENCE_PR_CHANGED= のファイルだけから作り、作業の文脈は渡さない。

## V（画面確認役）の起こし方

develop の (3a) の return が `画面確認: 要る — <開く URL か起動手順> / <見る点>` のときに使う（`画面確認: 不要` なら V を起こさず (3b) へ）。request の返す値で起こし方が決まる。どちらの経路でも、入力（`--input`）には W の `画面確認:` の行と worktree パスを入れる。

- `status: agent-required`（Claude を使う構成）: V を [op:role-start](develop-operations.md#op-role-start)（担当種別 `general-purpose`）・返却 model、名前 `V-<記録先番号>-<n>`、description `V: screen check for #N` で起こす。`isolation` は付けない。V の return の 1 行目を読む
- `status: request-written`（Claude を使わない構成）: 他の Codex role と同じく `codex-worker.py run --request <依頼ファイル>` を前景で起動し、結果 JSON の `text` の 1 行目を V の return の 1 行目として読む。worker が exit 2・`error_kind` 付きで終わったら実行不能とし、理由に `error_kind` を書く。exit 0 でも `text` の 1 行目が `画面確認結果: (合格|不合格|実行不能)` に当たらなければ実行不能とし、合格にしない
- 上限で止まった V は、Claude を使わない構成なら `--stopped` で回し直し、返った status に従ってどちらかで起こす。Claude を使う構成の V は `--stopped` を exit 2 で拒否するので回し直せない。止まったのが Claude なら実行不能にし、Codex なら `--stopped` を外して request し直す

V の合格は観測を (3b) の W に渡す。実行不能は起動不可と同じく理由を (3b) の W に渡し、画面証拠を作らず動作確認の保留へ進む。不合格なら (3a) に戻し、同じ画面確認の 2 回目の不合格は本体が失敗ループと数える。V は再開せず、再確認は新しい V を起こす。

## 判定役（引き継ぎ判定・論点なし確認）の起こし方

本体が `request --phase decider --request-kind carryover-judge` / `--request-kind no-point-check` を通し、返った status で起こし方が決まる。入力（`--input`）はどちらの経路でも、`skills/pr-review-gate/stages/carryover-judge.md` 3-c／`skills/pr-review-gate/stages/no-point-check.md` 6-0 の依頼文で作ったもの（Claude の判定役に渡すものと同じ）。`SHARED_BUDGET_MODE=depleted` では構成によらず起こさない。

- `status: agent-required`（Claude を使う構成。decider の entry が Codex の `claude-write-codex-review` も含む）: 今までどおり [op:role-start](develop-operations.md#op-role-start)（担当種別 `dev-workflow:decider`）・返却 model で起こし、return を読む
- `status: request-written`（Claude を使わない構成。旧形式の account・model を含む）: `codex-worker.py run --request <依頼ファイル>` を前景で起動し、結果 JSON の `text` を判定役の return として読む。依頼は role `decider`（読み取り専用）で、prompt は正本の文書を付けず、REQUEST だけから判定して 1 行目を 3 形のどれかにするよう求める。worker が exit 2・`error_kind` 付きで終わったとき、または `text` の 1 行目が `引き継ぎ判定: (同じ|変わった|判断できない)`／`判定: (論点なし|論点あり|判断できない)` のどれにも当たらないときは、依頼し直さず `判断できない` として、`理由:`／`根拠:` に `error_kind` か「1 行目が書式に当たらない」を書いて投稿する
- 記録は Claude の判定役と同じく 3-c／6-0 の書式で PR に代理投稿する。1 行目と `前 HEAD:`・`新しい HEAD:`・`根拠ファイル:`・`対象 HEAD:`・`宣言:` の行と記録の選び方は変わらず、担い手の欄だけ `判定役: dev-workflow:decider 相当（Codex decider・read-only） / <model> / 代理投稿 本体`、`確認者: dev-workflow:decider 相当（Codex decider・<request_id>）` と書く（model・request_id は request の返す値）
- 上限で止まった判定役は、自動選択で `codex-standard` が選ばれたときだけ `--stopped`・`--stop-reason` で request し直し、返った status に従ってどちらかで起こす（Claude に回れば `dev-workflow:decider`・`opus`）。Claude を使う構成の判定役への `--stopped` は exit 2 で拒否する。明示の profile と旧形式は回し直さない。回し直し先が無ければ起動不可として下の「判定役の非起動」に倒す

守備範囲（Codex の判定役の結果の振り分け）: 入力の出どころは `codex-worker.py run` の結果 JSON（exit・`error_kind`・`text`）と、それを起こした request の返す値（model・request_id）。拾いたい誤りは、worker の失敗や書式外の返答を `同じ`・`論点なし` と取り違えて主の許容を飛ばすこと。1 行目が書式どおりで理由が的外れな返答、Codex が差分を読み違えて `同じ`・`論点なし` と返した返答、読み取り専用でも cwd は読めるため REQUEST の外を読んで出した返答は止めない（Claude の判定役でも同じく通している。守備範囲は `carryover-judge.md` の「守備範囲」の項のまま）。穴が見つかるたびに塞ぎ切ることを完了条件にしない。

## 通常レビューへの復帰

旧一時書き込みレビュー待ちにはこの節を適用する。主の再実行は求めない。待ちの所有者は本体。G は役を起こさず、固定 HEAD・不足する確認・理由を本体へ返す。

本体が以下を実行する。HEAD が変わった場合は既存の handover の再開確認に従い、古い結果を流用しない。

1. 同じ固定 HEAD を確認し、W と別 thread の通常 review を `request --phase review --request-kind normal` で依頼する。コード/三表レビューと関連テスト・lint の自己再実行を完了させる。CI/W の結果では代用しない。独立性・三表・全体テストを手元で回さない規則は維持する。
2. 本体は Codex worker の exit 0 / completed / error_kind=null / review_integrity.valid=true を確認してから G に渡す。比較結果の欠落・無効、実行失敗、自己再実行不能は合格にしない。旧 worker 結果は更新版で取り直す。輸送成功だけでも品質合格にはしない。
3. 独立レビュー完了結果と証拠 URL を fresh G に渡す。G も比較の有効性を確認し、手順 5 に直行しない。本体は待ちの解消を記録して `needs-approval` を外す。別の保留理由があれば `needs-approval` を維持し、理由を明記する。

## 判定役の非起動

引き継ぎ判定・論点なし確認の request が起動不可なら、本体は error を dispatch に記録する。引き継ぎ判定は `skills/pr-review-gate/stages/carryover-judge.md` 3-c の書式で `引き継ぎ判定: 判断できない` と `理由:` に error を、論点なし確認は `skills/pr-review-gate/stages/no-point-check.md` 6-0 の書式で `論点なしの確認: 判断できない` と `根拠:` に error を PR に代理投稿する。その記録 URL を fresh G（合格処理）に渡す。request の拒否を共有枠 depleted の理由に置き換えない。

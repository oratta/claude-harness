# develop 共通入口

明示 `/develop`・alias `/work-issue`・Codex `$develop` はこの同じ本文を読む。実行先オプションの有無を問わず [op:plugin-root](../../../references/develop-operations.md#op-plugin-root) で同じpluginの `references/codex-develop.md` を読み、明示指定があるときだけ `references/codex-develop-explicit.md` も読む。追加依頼も同じ。実行モードは SKILL.md「実行モード」で一度決める。印やチャンネル依頼が無ければinteractive。humanがこの入口から起動したときは --unmanned を使わない。

## 型の照会と既存記録先

番号・issue URL・PR URL のowner/repo/番号を抽出し、`gh issue view <番号> -R <owner/repo> --json number,url,body,comments` と `gh pr view <番号> -R <owner/repo> --json number,url,body,comments,headRefName,baseRefName` で型を確認する。PR URLは最初からPRを明示照会する。番号だけのissue照会が失敗してもPRを確かめるまでは不存在としない。照会不能（認証・通信・権限・応答が不明）は不存在へ読み替えず、理由付きで停止する。両方の不存在を確認できたときだけ②へ進む。

PRが存在するときはPRを記録先にして、関連 issue・既存の仕様化判断・PR宣言・引継ぎを照会し、共有工程の記録された再開位置へ進む。既存PRを重複作成しない。新規の入口0へ戻さない。型を推測だけで確定しない。

## 引数の解釈（5分岐）

呼び出し元（command または Codex のスキル入口）が渡した引数から記録先を確定する。既存 issue が特定できる分岐（①③）は従来どおり。issue を特定できない分岐（②④⑤）の既定は **develop の入口 0（issue を切らず Draft PR を記録先にする）** で、issueify フォールバックは「追跡・キュー・議論が要る」とユーザーが選んだときだけ:

- **① 数字のみ（例: `42`）で issue が存在する** → カレントリポジトリの issue #42 を記録先にして develop パイプラインへ（従来どおり）
- **② 数字のみだが issue が存在しない** → 新規作成に直行せず **typo 確認を先に行う**（番号を打った人の意図は高確率で既存 issue 参照）。`gh issue list` で近い番号・タイトルの候補を提示して意図を確認し（channel ではチャンネルに送ってターンを終え、[op:owner-ask](../../../references/develop-operations.md#op-owner-ask) の interactive 用の質問画面を呼ばない）、ユーザーが「新規に issue 化したい」と明示した場合のみ後述の issueify フォールバックへ。希望しなければ入口 0（Draft PR を記録先）へ
- **③ GitHub issue URL、または自然文（例: `issue#12 のログイン不具合を直して`）で既存 issue が特定できる** → URL から owner/repo/番号を抽出、自然文なら番号を推測し `gh issue view <番号>` で存在確認し、その issue を記録先にして develop パイプラインへ（従来どおり）
- **④ 自然文がどの既存 issue にもマッチしない** → 既定は入口 0（issue を切らず Draft PR を記録先）へ。追跡・キュー・議論が要る（エピック／無人キューに載せたい／判断の経緯を issue に残したい）場合のみ、確認のうえ issueify フォールバックへ
- **⑤ 引数なし** → `gh issue list --state open` で開いている issue を一覧し、選択肢に「**新しいタスクを説明して着手する（issue は切らない）**」と「**新しいタスクを説明して issue 化する**」を加えて提示する（channel ではチャンネルに送ってターンを終え、[op:owner-ask](../../../references/develop-operations.md#op-owner-ask) の interactive 用の質問画面を呼ばない）。前者はタスクの説明を聞いて入口 0 へ、後者は issueify フォールバックへ

**引き継ぎのある記録先（①③）**: 特定した記録先に 1 行目が `引き継ぎ: 主の返事待ち` のコメントがあれば、`needs-approval` のラベルの有無によらず、入口 0 に進まず `skills/develop/references/handover.md` の「新しいセッションでの再開」に進む（ラベルの確認は再開手順が引き継ぎの「ラベルの付け先」で行い、ラベルが無ければ状態を組み立て直して報告する。待ち理由が `区切りの PR のマージ` なら再開手順の分岐に任せる）。引数の記録先より後ろの文字列は主の返事として本体に渡す（例: `/develop 42 許容する`）。

特定（または起票）した issue 番号、または「Draft PR を記録先にする」の指示を SKILL.md の入口 0 にそのまま渡す。①③の既存分岐の挙動はこの変更で変わっていない。

## issueify フォールバック（issue を切ると決めた場合）

追跡・キュー・議論が要るときに、**起票してから標準パイプラインに乗せる**ための手順。ユーザーが `/develop` を明示的に起動していることが入口ゲートであり、これは自動の入口分類（issue #26 で却下済み）には該当しない。

1. **同じプラグイン内の issueify スキルを解決する**: [op:plugin-root](../../../references/develop-operations.md#op-plugin-root) の本体別探索順で `skills/issueify/SKILL.md` を直接読む。他プラグインへ探索しない。
2. **見つかった場合**: その `skills/issueify/SKILL.md` を Read tool で読み込み、手順（原子化 → 測定可能な受け入れ条件のドラフト → 不足だけヒアリング → 承認 → 起票）をインライン実行する。Skill tool は使わない（この command の方針と同じ）。不足のヒアリングは、channel ではチャンネルに送ってターンを終え、[op:owner-ask](../../../references/develop-operations.md#op-owner-ask) の interactive 用の質問画面を呼ばない。
3. **見つからない場合（fail-soft）**: エラーで停止せず、最小手順に縮退する — 依頼内容から「これで何が変わるか（最大 3 行・技術用語禁止）/ やらないとどうなるか・今のコスト（最大 3 行）/ 概要 / 触るファイル（Grep で実在確認）/ 測定可能な受け入れ条件（実行コマンド + 期待値）」のドラフトを作って提示し、承認後に `gh issue create` で起票する。
4. **承認ゲート（両経路共通）**: ドラフトを提示してユーザーの**承認を得てから**起票する。承認なしに `gh issue create` を実行しない。channel ではチャンネルに送ってターンを終え、[op:owner-ask](../../../references/develop-operations.md#op-owner-ask) の interactive 用の質問画面を呼ばずに、チャンネルの返事で承認を受ける。
5. **複数 issue に割れた場合**: 原子化の結果が複数 issue になったら全件を起票した上で、**着手する1件**をユーザーに選択させ、その1件だけを SKILL.md の実行に渡す。残りは起票のみ（次回の `/develop` や loop-dev-agent が拾う）。複数 PR にまたがるなら epic.md「エピックの扱い」に従いエピックとして作る。
6. 起票された issue 番号で通常フロー（`skills/develop/SKILL.md` の入口 0 → 1 ループ）に接続する。

## エピックの入口

issueの本文・ラベル・既存エピック記録を実照会し、エピック・通常のissue・親を持つ子を区別する。エピックは `epic.md` に進み、実際の本体に対応する [op:child-session](../../../references/develop-operations.md#op-child-session) と [op:epic-watch](../../../references/develop-operations.md#op-epic-watch) を使う。通常の issue と親を持つ子は共有入口を続ける。

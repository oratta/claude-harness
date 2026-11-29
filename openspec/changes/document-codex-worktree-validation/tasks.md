# Tasks

## 1. Codex 本体の worktree 読込手順と隔離検査

- [x] 1.1 `test_codex_worktree_docs.py` に文書の準備ブロックを一時領域で実行するテストと負例を追加する。fake codex で一時 CODEX_HOME・正しい root/selector・cache 照合・非0/不一致停止・対照 home 不変・認証未作成を検査し、対象文書の準備節が無い状態では失敗することを確認する。触る範囲: plugins/dev-workflow/tests/test_codex_worktree_docs.py（新規）、plugins/dev-workflow/tests/test_codex_hook_inventory.py:1-100（既存fixtureの読み取り参考）
- [x] 1.2 既存 Codex 文書へ design の隔離手順・認証リンク・開始確認の境界・証拠条件を追加し、Claude 本体の従来例を識別する。marker 付き準備ブロックは認証/モデル呼出しを含めず、`python3 -m unittest discover -s plugins/dev-workflow/tests -p 'test_codex_worktree_docs.py' -v` を通す。触る範囲: plugins/dev-workflow/docs/codex-develop.md:1-30
- [x] 1.3 共通文書のマージ前確認から Codex 本体の手順へリンクし、リンク先の存在と既存 Claude 手順の維持を同じテストで確認する。触る範囲: docs/worktree-recovery.md:42-50、plugins/dev-workflow/tests/test_codex_worktree_docs.py（新規）

## 2. 更新時チェックと変更記録

- [x] 2.1 互換性更新文書に Codex 本体で一件を正本どおりに流す項目と、`claude -p --max-turns` の実効性を既存 live-check/launch で確認する項目を追加する。対象provider/費用/番号参照/失敗時停止/未実施の扱いを揃え、必須項目欠落の負例を含む文書テストを通す。このタスクで実 Claude を起動しない。触る範囲: plugins/dev-workflow/docs/provider-compat-update.md:18-54、plugins/dev-workflow/tests/test_codex_worktree_docs.py（新規）
- [x] 2.2 受け入れ条件が指定した `changes/1860.md` に今回の文書変更、検証範囲、未取得の実機項目と #1866 への参照を記す。plugin.json/marketplace.json に version を足していないことと、`python3 -m unittest discover -s plugins/dev-workflow/tests -p 'test_codex_hook_inventory.py' -v` の既存導線検査を確認する。触る範囲: plugins/dev-workflow/changes/1860.md（新規）、plugins/dev-workflow/tests/test_codex_worktree_docs.py（新規）

## 3. 本体による開始の実測と統合確認

- [ ] 3.1 本体が担当し、追加 worker からモデルを起動しない。commit 済みの候補と新しい一時 CODEX_HOME で文書どおりに登録/導入/ハッシュを再確認後、既存 profile/account 指定の文字どおりの `$develop` を Codex 本体へ入力する。design の同一セッション3点（入力・SKILL実読込・記録先への実操作）を観測し、編集/委譲前に停止する。必要なら既存 procedure-freshness の preview 印を用いる。秘密を除いたコマンド・版/HEAD・source/cache/hash・cwd/home・セッション/時刻・各exit・停止位置を #1866 へ投稿し、証拠が揃わなければ未チェックで止める。触る範囲: plugins/dev-workflow/docs/codex-develop.md:1-30（追加する節の手順を実行）、plugins/dev-workflow/skills/develop/references/procedure-freshness.md:1-80（読取と既存CLI利用のみ）
- [ ] 3.2 2つの unittest コマンドと `git diff --check` を実行し、実測の証拠URLを changes/1860.md へ反映する。開始だけの記録を一件完走・hook動作・品質合格としない。実ホーム設定/キャッシュ、既存 SKILL/references、role/hook/sync 実装を変更していないことを差分で確認する。触る範囲: plugins/dev-workflow/changes/1860.md（新規）、plugins/dev-workflow/tests/test_codex_worktree_docs.py（新規）

## Workflow follow-up

- R1 の APPROVE と本体の再開指示を待って実装へ進む。開始確認の本体作業中は同じ issue/worktree の他担当を止める。
- archive と PR/ゲートは本体が指定する後続段で実施する。PR の Closes は #1866 のみ。実機未取得を完了扱いしない。

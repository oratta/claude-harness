## MODIFIED Requirements

### Requirement: マージ前の印は元 worktree 固有の場所に内容を拘束して発行する

`mark-preview --loaded-plugin-root <root> --preview-worktree <worktree> --record <URL>` は元 linked worktree の `git rev-parse --absolute-git-dir` 配下の `develop-procedure-previews/<hash>.json` に記録先ごとの印を発行する（MUST）。キーは正規化 URL の UTF-8 の SHA-256 小文字16進表記とする。tracked ファイル・共有 git-common-dir・cache には置かない。読込元・元 worktree の `plugins/dev-workflow`・その HEAD tree の3者の指紋一致を要求し、対象手順書に未コミット変更があれば発行を拒否する（MUST）。

発行は同一ディレクトリ内の一時ファイルから原子的に置き換え、成功した発行が同じキーだけを上書きする（MUST）。失敗時は既存印を保つ。発行と検査は印を自動削除しない。個別に取り消す場合はそのキーのファイルを削除し、同じ URL の旧印もあるならそれも削除する。

#### Scenario: commit 済み候補に印を発行する
- **WHEN** 3者の指紋が一致する直接 worktree または Git 外コピーに印を発行する
- **THEN** フィールドは `schema_version: 1`、`loaded_plugin_root` と `worktree_root`（実体絶対パス）、`worktree_head`（完全な commit OID）、`procedure_fingerprint`（`sha256:<hex>`）、`record_url`（正規化 URL）の6個となる

#### Scenario: 対象手順書の編集をまだ commit していない
- **WHEN** 読込元または元 worktree の対象内容が HEAD tree と一致しない
- **THEN** 印を発行せず終了コード `2` を返し、先に commit が必要であると分かる

#### Scenario: 同じ候補に複数の印を発行する
- **WHEN** 別々の記録先の印を続けて、または同時に正常発行する
- **THEN** 両方の印が残り、片方の再発行・個別削除は他方に影響しない。同じキーを同時に発行した場合は最後に置き換えた完全な印が残る。検査は書きかけの印を読まない

### Requirement: 印は毎回 tuple を再照合し無効なら通常判定に戻る

`check` は `--preview-worktree` が渡されたとき元 worktree の今回の記録先に対応する印を読み、実体パス2個・現在の元 HEAD・3者の指紋・今回の記録先を再照合する（MUST）。記録先入力は完全な issue／PR URL とし、末尾 slash・query・fragment を除去して比較する（MUST）。無効な印は警告して無視し、通常の新旧判定に戻る（MUST）。同じ tuple の再利用は許す。別 worktree・別 cache・別記録先・HEAD 変更・対象改変・移動後は、その組に有効な印が必要である。印はテスト成功の証明として扱わない。

旧 `develop-procedure-preview.json` は、今回の記録先の新ファイルが存在せず、旧印の記録先が今回と一致する場合だけ全項目を再照合して受け入れる（MUST）。存在する新ファイルが不正または読取不能であっても旧印へ戻らない。新規発行時は旧印に書き込まない。

#### Scenario: 意図して古い内容の候補を試す
- **WHEN** 過去の main と同じ内容の直接 worktree または Git 外コピーに有効な印があり、今回の tuple が一致する
- **THEN** マージ前の検証対象として続行し、同じ tuple での再検査も続行する

#### Scenario: 印を使い回すか照合項目を改変する
- **WHEN** schema・いずれかの実体パス・HEAD・指紋・record URL の照合が不成立、または印を読めない
- **THEN** 警告して印を無視し、古い版の fixture なら停止する

#### Scenario: 一件分の旧印が残る
- **WHEN** 旧印が A 用に有効で、B の新ファイルだけを発行した
- **THEN** A は旧印、B は新ファイルで照合でき、C はいずれの印でも通らない。A の新ファイルを発行した後は A では新ファイルを使い、その内容が無効でも旧印を採用しない

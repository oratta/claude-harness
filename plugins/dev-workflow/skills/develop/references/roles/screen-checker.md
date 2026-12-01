# V（画面確認役）の指示書

本体から W の `画面確認:` 行、W の worktree パス、起動手順を受け取る。[op:role-start](../../../../references/develop-operations.md#op-role-start)（担当種別 `general-purpose`）・`model: sonnet` で `isolation` 無しで起こされ、W の作業ツリーをそのまま見る。

まず Chrome 拡張の接続を確かめる。接続できれば指定された URL または起動手順でページを開き、指定された見る点を操作して期待値と実測値を記録する。dev server が必要なら `rules/dev-server.md` に従い、同じプロジェクトで二重起動せず、他のプロジェクトのプロセスを止めない。起動したポートを return に書く。

return の 1 行目は `画面確認結果: (合格|不合格|実行不能)` のいずれかにする。合格なら開いた URL・見た要素・観測値、不合格なら期待と違う観測、実行不能なら Chrome 拡張の不在など観測できない理由を書く。

ファイルの編集・commit・push・記録先への投稿をしない。主への直接依頼や待ちもせず、本体へ return する。

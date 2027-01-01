# statusline の利用枠の snapshot が古い値に巻き戻らないこと

## 目的

待機中のセッションの描き直しで、`.rate-limit-snapshot` と共有ファイルの使用率が、そのセッションが昔受け取った値に戻るのを防ぐ。読み手が実際より低い使用率で判断しないためである。

守備範囲: 入力は Claude Code が statusline に渡す stdin JSON と、writer が前に書いたローカル snapshot・セッションごとの前回値の記憶（`.usage-sessions/.sessions/`）。拾いたい誤りは、受け取った値が変わっていないセッションの描き直しが、snapshot の値を古い値に戻すこと。書くのは、既定アカウントで使用率と `session_id` がある描画だけ。

この紙は、古い仕様 `openspec/specs/rate-snapshot`（更新を止めてある）の「再表示は観測時刻を新鮮に見せかけない」の要件と「値または出所が変わる」の場面を置き換える。

## 入口

- plugins/statusline/scripts/statusline.sh

## 壊してはいけない決まり

「値が変わっていない描画」は、そのセッションの記憶が今回の使用率とリセット時刻の組と一致する描画。「残せるファイル」は、ローカル snapshot が JSON のオブジェクトとして読め、`storage_binding` と `account_id`（無しは無しどうし）が今の描画と一致し、`observed_at` が数値のもの。

- 値が変わっていない描画で残せるファイルがあれば、`written_at` だけを今にして中身を残し、共有ファイルにも同じ本文を書く。書いたセッションが終わったあとも `written_at` は進む。 テスト: plugins/statusline/tests/statusline-rate-snapshot.bats「stale redraw: an unchanged session keeps the newer body locally and in the share」
- 新しい値を受け取ったセッションは、値が下がっていても自分の値で上書きし、`observed_at` を今にする。 テスト: plugins/statusline/tests/statusline-rate-snapshot.bats「stale redraw: a session that received a new value overwrites, even when lower」
- 値が変わっていない描画でも、残せるファイルが無ければ自分の値を書く。 テスト: plugins/statusline/tests/statusline-rate-snapshot.bats「stale redraw: without a keepable file the session writes its own values」
- 記憶が無い・一致しない描画は自分の値を書く。`observed_at` は、ファイルの値・`storage_binding`・`session_id` が今回と同じときだけ継ぎ、それ以外は今にする。 テスト: plugins/statusline/tests/statusline-rate-snapshot.bats「stale redraw: without a memory the session writes as before」「stale redraw: without a memory the same session and values keep observed_at」

## 守らないもの

- 記憶が消えた（7 日より古い）あとの描き直しと、記憶やハッシュが使えない環境
- 古い値を初めて描くセッションと、別アカウントに切り替えた直後の描き直し
- 読み取りと書き戻しの間に別のセッションが書いた場合（ロックは取らない）
- snapshot の書き込みだけが失敗して記憶は更新された場合（次に新しい値を受け取るまで書き直さない）

これらで古い値が書かれると、どれかのセッションが前回と違う値を受け取るまで残る（同じ値の描き直しでは戻らない）。

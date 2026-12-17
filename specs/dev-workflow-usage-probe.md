# dev-workflow の usage-probe が観測に付けるアカウントの印

## 目的

usage-probe が書く使用量の観測（`.usage-snapshot`）に、どの認証ストアのどのアカウントの値かの印（`storage_binding` と `account_id`）を付け、印で観測を選ぶ読み手（flatmate の burn と rate-guard）が statusline の観測と同じ規則で使えるようにするための決まり。

## 壊してはいけない決まり

- `CLAUDE_SECURESTORAGE_CONFIG_DIR` が未設定または空文字の環境で取り直した既定スロット（`securestorage` が無いスロット）には `storage_binding: "storage-v1:default"` と、`$HOME/.claude.json` の `oauthAccount.accountUuid` の前後の空白を除いた値の `account_id` が入り、active がそのスロットならトップレベルにも同じ 2 つが写る。テスト: plugins/dev-workflow/tests/usage-probe-account-binding.bats「binding: default store writes storage_binding and account_id to the default slot and top level」 テスト: plugins/dev-workflow/tests/usage-probe-account-binding.bats「binding: an empty CLAUDE_SECURESTORAGE_CONFIG_DIR counts as the default store」
- `accountUuid` が無い・文字列でない・空・256 文字超・CR/LF を含む、または `$HOME/.claude.json` が無い・壊れているときは `account_id` のキーを出さず、`storage_binding` と使用量は今までどおり書く。テスト: plugins/dev-workflow/tests/usage-probe-account-binding.bats「binding: no ~/.claude.json omits account_id but keeps storage_binding and usage」 テスト: plugins/dev-workflow/tests/usage-probe-account-binding.bats「binding: invalid accountUuid values omit account_id」 テスト: plugins/dev-workflow/tests/usage-probe-account-binding.bats「binding: a broken ~/.claude.json omits account_id」
- `securestorage` のあるスロットと、`CLAUDE_SECURESTORAGE_CONFIG_DIR` が空でない環境で取り直したスロットには 2 つの欄を書かない。テスト: plugins/dev-workflow/tests/usage-probe-account-binding.bats「binding: a slot with securestorage gets neither field under the default store」 テスト: plugins/dev-workflow/tests/usage-probe-account-binding.bats「binding: a non-default store writes neither field to any slot or the top level」
- 取り直さず前回値を引き継いだスロットは、前回の 2 つの欄も一緒に引き継ぎ、前回に無ければ無いまま。テスト: plugins/dev-workflow/tests/usage-probe-account-binding.bats「binding: a slot that keeps its previous values keeps its previous fields」 テスト: plugins/dev-workflow/tests/usage-probe-account-binding.bats「binding: a slot that keeps previous values without fields stays without them」

## 守備範囲（account_id の判定）

判定する入力はこのマシンの `$HOME/.claude.json` の `oauthAccount.accountUuid` だけ。拾いたい誤りは、欠損・破損したファイルや、文字列でない・空・CR/LF 入り・256 文字超の値を `account_id` に書くこと。UUID の形でない値（`acct-a` など）は通してよい。ID が実在するか、認証の状態（取得の前後に再ログインしたかを含む）は確かめない。新しい穴が見つかるたびに塞ぎ切ることを完了条件にしない（openspec/specs/rate-snapshot/spec.md「有効なアカウント ID だけを追加する」の守備範囲と同じ）。

## 守らないもの

- 既定以外の認証ストアのスロットの観測を、印で選べるようにすること（burn の候補にしない既知の限界のまま）
- 読み手が観測を採用するか（flatmate 側のテストが見る）

## 入口

- plugins/dev-workflow/scripts/usage-probe.sh

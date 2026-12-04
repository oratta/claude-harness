# Codex から Claude のレビュー役への切り替え

Codex のレビュー役が関連テスト（bats など）を自己再実行できないとき、切り替えるかどうかを次の表で決める。決めるのは本体で、G は決めず、固定 HEAD・不足する確認・理由を本体へ返す。`references/codex-develop-exceptions.md` のとおり、`request` は一時書き込みレビューを Claude へ強制切替しない。(a) の切り替えはそれとは別の、主の承認による `profile 変更:` で、自己再実行不能を理由つきの未完了で返したあとに限って使う。

| 条件 | 切り替え | 動き |
|---|---|---|
| (a) Codex のレビュー役が関連テストを自己再実行できず、理由つきの未完了で返った | 主が承認したら切り替える | 下の 1 コマンドを使う（記録先に `profile 変更:` と承認の引用が残る） |
| (b) 一時パスが長いだけで落ちた（全体テストが 1 件落ちる等） | 切り替えない | `review-switch-claude.sh --prepare-only` が返した短い `TMPDIR=` を、展開済みの値のまま起動文に書き、同じ Codex に再実行させる |
| (c) Codex が使えない（バイナリ無し・認証切れ・総待ち上限）、または Codex オフ | この手順は使わない | 既存の `needs-reviewer`（`skills/pr-review-gate/stages/review-run.md` の手順 2-1・G の表）と `claude-default` の選択に従う |
| (d) 旧形式（`--account` / `--model`）で始めた | スクリプトは使わない | 旧形式は `execution_config` が無いので、主に聞く |
| (e) `request` が `role: decider` を返したレビュー（`--pre-class merge` / `contract` / `billing`） | スクリプトでは切り替わらない | 主に聞く |

**変更後の指定**は 1 つ。変更前の構成のうち `review` と `impl-review` の entry だけを `executor: claude`（account=current。effort と `tier_cap` は変更前のまま）にした profile を含む `--profile-file` と、その名前 `<変更前の名前>-claude-review`。他の role は変えない。profile-file はスクリプトが作る。

**呼び方**（`<...>` は未完了を返した Codex レビューの `request` 結果の値）:

```bash
plugins/dev-workflow/scripts/review-switch-claude.sh --repo <owner/repo> --target <記録先の番号> --kind issue|pr \
  --from <execution_config.profile> [--auto] --codex-account <account> --approval "<主の承認の発言の引用>"
```

- 開始時に profile を指定していたなら `--auto` は付けず、`--from` に指定していた名前（外部ファイルなら `--base-file` も）を渡す。profile 無指定（自動選択）で始めていたなら `--auto` を付ける。記録の変更前が `無指定（直前の構成 <名前>）` になる。`--codex-account` は `--auto` のときだけ効き、`request` 結果の `account` を渡す（省略すると `current`）
- 標準出力の `TMPDIR=` `PROFILE=` `PROFILE_FILE=` は展開済みの絶対パスと名前。起動文に `$TMPDIR` などの変数を埋めず、この値をそのまま書く
- 以後の `request` には `--profile <PROFILE> --profile-file <PROFILE_FILE>` に加え、`--account-home <account>=<その request 結果の codex_home>`（Codex の役の account=current に当たる対応）を渡す。開始時に account-home の対応表を明示していたなら、その表を渡し続ける
- 主への承認依頼には「切り替えると以後は明示指定になり、phase ごとの構成の選び直しが止まる」と書く（無指定で始めた場合）
- 投稿が失敗したら一時ディレクトリは消えて非ゼロで終わる。承認の引用が空なら何もせず非ゼロで終わる。承認の真偽と (a) の条件を満たしたかは検査しない

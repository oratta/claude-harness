## ADDED Requirements

### Requirement: worktree の版を Codex 本体で隔離検証する手順を持つ
Codex 向け文書は、明示指定した worktree とログイン済み account home を使い、新しい一時 CODEX_HOME へ local marketplace と dev-workflow を導入する手順を提供しなければならない（MUST）。実ホームの設定・キャッシュを変えず、認証の中身を表示・複製・記録せず、インストール結果と読込元の一致を照合しなければならない（MUST）。端末固有の絶対パスを公開例に固定してはならない（MUST NOT）。共通の worktree 文書から案内し、既存の品質正本を参照する。

#### Scenario: 別アカウントの利用者が試す
- **WHEN** 利用者が自分の worktree root と account home を明示して文書に従う
- **THEN** marketplace add と plugin add は専用の一時 CODEX_HOME を使い、通常の設定・キャッシュを更新せず、ハードコードされた個人パスや既定アカウントへの fallback を必要としない

#### Scenario: 読み込む版を照合する
- **WHEN** 一時 home への dev-workflow 導入が成功する
- **THEN** local 登録元と installedPath を確認し、cache と元 worktree の develop SKILL のハッシュを照合する。不一致または導入失敗なら開始確認へ進まない

#### Scenario: 認証を使うモデル実測を行う
- **WHEN** 本体が指定 account の認証を一時 home から使う
- **THEN** 既存 worker と同様のリンクを使い、内容をコピー/表示せず、更新が必要なら停止する。終了後は所有する実行の終了を確認してリンクを外す

### Requirement: Codex の develop 開始を実セッションの証拠で記録する
開始の確認は、同一セッションの `$develop` 入力、一時 cache 由来の SKILL 実読込、記録先への入口処理の実操作を証跡として記録しなければならない（MUST）。元 HEAD、CLI 版、読込元とハッシュ、cwd、一時 home、時刻、セッション識別、停止位置を含める。インストールの exit 0、worker completed、モデルの自己申告だけを開始成功にしてはならない（MUST NOT）。証跡は repo 外に置き、秘密を除いた抜粋を記録先へ投稿する。

#### Scenario: 現 main 由来の手順で入口を確認する
- **WHEN** 本体が照合済み worktree の版を一時 home へ読み、入口だけを確認する
- **THEN** 文字どおりの `$develop` と既存 profile/account 指定で実セッションを開始し、SKILL 実読込と記録先の実読取を観測して、編集や委譲の前で止める。新しい provider 別入口を実装して成功に読み替えない

#### Scenario: 後続が未対応で止まる
- **WHEN** 入口処理の後に provider 固有操作や認証・権限の不足で続行できない
- **THEN** 開始の観測と後続の停止を分け、観測した操作・理由・停止位置を記録する。一件完走・hook 有効性・品質承認として報告しない

#### Scenario: 証拠が足りない
- **WHEN** インストール成功だけ、別 SKILL の読込だけ、または開始したという最終文だけがある
- **THEN** 開始の受け入れ条件を完了にせず、未取得または失敗と記録する

### Requirement: provider 更新時に本体と turn 上限の互換性を確認する
provider 互換性更新文書は、既存の Codex role の確認とは別に、Codex を本体として正本の develop を一件流す項目と、現在の `claude -p --max-turns` の実効上限を確認する項目を持たなければならない（MUST）。上限検証は既存 live-check/launch 手順を参照し、実施した版・要求値・終了理由・観測・exit と未実施を記録しなければならない（MUST）。

#### Scenario: Codex 本体の更新確認を行う
- **WHEN** 版更新の互換性チェックを行う
- **THEN** Codex 本体で一件を正本どおりに流し、入口だけの証拠や worker 単体の completed を完走の代わりにしない。未実施は未実施と記録する

#### Scenario: Claude の turn 上限を検査する
- **WHEN** 現在の CLI に正整数の max-turns を渡して既存 probe を実行する
- **THEN** オプションの受理だけでなく実際の上限停止と回収を照合し、拒否・不作動なら上限を外して再試行せずに停止と版を記録する

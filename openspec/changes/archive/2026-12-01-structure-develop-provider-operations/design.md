# Design
## Context
基準 HEAD は `b8a8bda8854737b87f33361f20e54805ece5a03c`（Dispatch HEAD `776e6912` に origin/main `6585e49c` を merge、競合なし）。記録先は https://github.com/oratta/claude-harness/issues/1856 。[主の決定](https://github.com/genetta-inc/flatmate/issues/2216#issuecomment-7249256055) に従い、容量だけを理由に分割せず PR 1 本にする。[親エピックの権限内の決定](https://github.com/oratta/claude-harness/issues/1856#issuecomment-7297362323) で現上限は 130,000,000 tokens、続行する。既消費 17,419,949 は見積時点の記録を据え置く。実行指定は `--profile codex-standard --account-home current=/Users/oratta/.codex` のまま。

## Goals / Non-Goals
工程・判断・独立レビューを一つの共有手順に残し、実行方法だけを本体別にする。対象/語/行/聖域は [固定一覧](target-inventory.md)、単一 item の CLI 値と実測見込みは [見積記録](estimate.md) を参照する。以下は計画であり実機成功の主張ではない。

別の workflow、汎用 provider framework、transport state、未移行管理は作らない。#1857 等の新実装を利用するが、それ自体の動作は変更しない。聖域の実装承認・実機の開始判断・品質判定は本体の担当である。

## Decisions
### 操作台帳と二つの対応（設計 Y）
`references/develop-operations.md` は操作名、入力/出力、停止条件、参照すべき既存正本を持つ。各使用箇所には局所の条件と `[op:role-start](<台帳への相対パス>#op-role-start)` のような参照を残す。台帳は `## op:role-start` と明示 anchor `op-role-start`、両対応も同じ見出しを一度ずつ持つ。本文使用集合は台帳集合の部分集合、Claude/Codex の対応集合はそれぞれ台帳と完全一致する。

X（使用箇所ごとの契約展開）は説明が重複するため採らない。元の専用語を読み替えで残す案は本文禁止の受け入れ条件を満たさない。Y は契約の所在を一つにできる。旧比較の計算詳細は git 履歴に残し、14 group の分割・担当別 state/fixture・未移行 hash・段階移行規則は設けない。

| 操作名 | 台帳に残す契約（使用箇所の局所条件は保持） |
|---|---|
| role-start | role/phase、固定 HEAD、記録先、実行モード、名前、解決済み tuple を渡し、要求/適用/reason と結果を分けて記録 |
| role-resume | 同じ phase・格入力・実行先で再解決し tier/model を比較。低い tier、異なる model、role 境界、独立レビューは工程完了/停止確認後 fresh。G は各段 fresh |
| owner-ask | interactive/channel/unmanned の連絡正本と実際の返事を使う。役は return で本体へ返す |
| workspace-prepare | 本体が専用 worktree と既存セットアップを用意し、役へ準備済み cwd を渡す。未実行 hook を済んだことにしない |
| role-stop | 所有する元作業 ID の停止と生存確認。停止通知と実作業を区別 |
| role-wait | 元作業 ID/通知種別を保持して結果を回収。名前付き役自身は前景で待つ。輸送完了を品質合格にしない |
| usage-record | 実測ログ、登録 account、消費の印、上限を既存正本で扱う。不明量を 0 としない |
| plugin-root | 実際に読んだ同じ plugin の root から相対正本を読む。cwd/開発 clone で代用しない |
| context-refresh | 起動・各 prompt/再開・compact 後の既存計測/再読込を扱い、欠測や上限超の停止条件を保つ |
| idle-config | 本体と子の設定対象を区別し、起動前の既存設定と適用証拠を確認 |
| launch-account | 起動 account と役 executor を区別。固定 account-home と要求 tuple を保持 |
| record-result | writer 自身の記録、read-only 結果の本体による代理投稿を既存規則どおり行う |

### 対応本文は実装で書き、具体的な起動情報を失わない
予定全文はこの仕様に複製しない。実装 W が `references/codex-develop.md:5-77` と `references/claude-role-launch.md:1-112` を読み、以下を `references/develop-providers/{claude,codex}.md` に書く。共通 adapter は台帳/対応への薄い入口にする。

両本体の request は次の書式を基にする。Claude 本体は `--coordinator claude`（既定）、Codex 本体は毎回 `--coordinator cli` を付ける。executor で一度だけ分岐し、host と executor を混同しない。

```sh
python3 <plugin>/scripts/codex-develop.py request --phase PHASE --input <UTF-8指示ファイル> \
  --cwd <準備済みworktree-root> --profile codex-standard \
  --account-home current=/Users/oratta/.codex --coordinator <claude|cli> \
  [<格の入力>] --out <外部private依頼ファイル>
python3 <plugin>/scripts/codex-worker.py run --request <外部private依頼ファイル>
```

`PHASE` は正本が選ぶ spec/spec-review/implement/finish/gate/review/decider（探索/要約も既存 PHASES に従う）。profile 一般形は `--profile NAME [--profile-file PATH]`、旧形式は `--account NAME --model MODEL`、自動選択は両方省略。profile/旧形式は併用しない。account 対応は `--account-home NAME=PATH` の繰り返しまたは `--account-home-file PATH` の一方で既存絶対 directory を渡す。自動選択だけの既存 CODEX_HOME/current 解決、未登録 account の拒否を維持する。この issue の明示指定を他の profile へ差し替えない。

格入力は該当する `--pre-class sacred|merge|contract|billing`（繰り返し可）、`--design-judgment`、`--failure first|executor|judgment`、`--unmanned`。旧形式は格入力を受けて無視する。両本体で工程限定指示（固定 HEAD/記録先/完了条件、秘密や全会話履歴なし）→ private request → 前景 run → stdout 1 行 JSON 回収の具体的 3 手順を残す。実行失敗を別 provider/account へ代行させない。

Codex 結果の `text/status/usage/execution/thread_id/turn_id/error_kind/started_at/ended_at`、成功 exit 0 / 失敗 exit 2、`execution.model_resolution.requested` / `.resolved` / 観測できた `execution.effective.model` を区別する。executor/account/effort/head/selection、requested_model/model/tier_reason、requested_tier/tier/executed_tier/tier_cap、budget_modes と観測元も記録する。未観測は null/missing のままとし、completed だけで品質合格にしない。結果なしの中断は記録先と差分から同じ工程を fresh でやり直し、保存 request の replay・job 照会・永続 transport state は戻さない。

Claude 本体で executor=claude は `status=agent-required` と返却 model を使い、canonical 種別で名前付きに起動する。W=dev-workflow:worker、G=dev-workflow:gate-runner、PR reviewer=dev-workflow:reviewer、R1=general-purpose、返却 role=decider は dev-workflow:decider。事前分類で切り替わる R1/reviewer も decider。effort を独自の起動 option に変換せず、要求/適用 model・tier/reason を監査する。再開時は同じ入力で request を呼び直し tier/model だけで判定、executor/account/構成を選び直さない。context 確認後、同じ model かつ tier 低下なしの W だけ名前付きで再開し、それ以外と G は停止確認後 fresh。

Codex 本体で executor=claude は既に提供済みの `references/claude-role-launch.md` / `scripts/claude-role-launch.py` に接続する。`--assignment W|G|reviewer|R1|decider --role <profile role> --model <返却model> --cwd <worktree> --instructions <外部指示> --max-turns <正整数> --record <番号> --session-records <外部JSONL> --plugin-dir <同じplugin> --verification <同じ候補のprobe証拠>` を渡す。役本文/ツール集合/禁止/turn 上限の verification、Codex 本体の登録と起動前/再開前の計測を同正本から使う。再開可能な Claude W は同一 `--resume <session_id> --transcript <transcript_path>` で再開し、launcher の context 検査と終了理由を照合する。model/tier の再開判定は共通契約どおり。session_id/transcript_path/requested_model/applied_models/cli_exit_code/termination_reason/role_return/cleanup/phase_declaration を別々に読む。exit 0 は正常輸送、1 は起動不可、2 は中断。verification や計測の失敗は停止し、上限を外さない。「#1857 未提供だから停止」という旧条件は削除する。

### main で増えた正本の参照先
| 操作 | 再利用する正本と維持する条件 |
|---|---|
| role-start/resume、launch-account | #1857 の references/claude-role-launch.md、#1859 の request `--coordinator cli` と references/codex-develop-exceptions.md。PATH 不在や例外起動不可を推測で通さない |
| role-start/wait/record-result | #1895 の同 exceptions、codex-worker 契約と gate review-run。Codex PR review は砂場なしで関連テスト自己再実行、対象編集/commit/push/GitHub 投稿禁止。exit0/completed/error_kind=null/review_integrity.valid=true を本体と G が確認し、最終 verdict を独立に扱う |
| plugin-root/context-refresh | #1864 の skills/develop/references/procedure-freshness.md。記録先確定直後・編集前の一度の版検査、W の Draft PR 作成直後の検査、commit 後の mark-preview/check を維持。各 phase に再検査を増やさない |
| workspace-prepare/context-refresh/owner-ask | #1858 系の docs/codex-hook-inventory.md と scripts/CODEX-WORKER.md の runtime 導入契約。Codex の実装済み hook と未対応を区別し、Claude の起動/注入イベントを実行済みと仮定しない |
| workspace-prepare/context-refresh | #1853 の repo 直下 docs/codex-shared-instructions.md。検証用の一時 home/cache と実読込を確認し、通常 home・設定・生成 AGENTS をここで変更しない |
| role-wait/stop、launch-account | #1609 の subscription launcher と既存 provider CLI の契約を参照。wrapper/認証経路は再実装しない |

本体別の具体語を許す既存 5 ファイルと出力/配線の範囲は target-inventory.md の98パスに固定する。gate の SKILL.md・declarations.md は共通本文・聖域として含め、候補行の有無によらず取り込み元を本文検査する。新しい procedure-freshness.md は共通本文。共通ルール配布の生成物と transport の実装は読取依存にとどめる。

### 検査は受け入れ条件 1 の三点に限る
`check-develop-operations.py` と固定 `develop-procedure-targets.json`、一つの `develop-operations.bats` を設ける。対象一覧の一致、列挙した Claude 専用語の本文不在、台帳/両対応の操作名一致と参照解決だけを検査する。担当管理・hash 凍結・移行状態・一般 plugin registry は作らない。

既知の hook 注入/拒否/警告と全 PHASES の生成依頼は、既存 fixture/生成関数で実際の本文フィールドを取り出して同じ検査へ渡す。転送された template/役指示、root 未展開 fallback も含む。出力抽出用の小さい fixture を同じ test に置き、独立した fixture 管理層を作らない。payload のイベント名や allowed-tools は許す。正常 exit 0、本文の Agent 呼出し一行追加、片側の操作名削除、未知の対象追加/削除、重複/未知 ID と壊れた参照は非0を確認する。自然言語の全同義語や全未観測分岐を塞ぐことは完了条件にしない。

### 共通入口
`skills/develop/references/entry.md` に既存の 5 分岐・PR の型照会・issueify fallback・承認を一度だけ置く。commands/develop.md は Claude の薄いラッパー、SKILL は `$develop` の明示起動から同じ入口を読ませ、work-issue alias も維持する。専用の root 探索は対応へ移す。エピック/通常/親を持つ子を区別し、Codex のエピックは #1855 導入まで理由付き停止。

## Validation / Risks
実装順と実機担当/コマンド/証跡は tasks.md に書く。CLI の unplaced は当時の計画値として記録し、分割や上限変更の理由にしない。現上限130,000,000での続行決定を反映し、見積は取り直さない。R1 未取得・実装/回帰/実機未実施。文字列検査では運用互換性を保証できないため、Claude の Draft PR/ゲートと Codex の同一セッションでの開始証拠を必須にする。Claude の検証PRは候補HEAD起点の検証branchから `oratta/issue-1856` をbaseとし、1行追加だけを独立レビューする。同branchを固定してbaseを変更せず、既存auto-merge.ymlの非既定base除外により自動マージを防ぐ。外部への変更は検証用 Draft PR とコメント、終了後の close であり merge/auto-merge をしない。

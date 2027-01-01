#!/usr/bin/env bash
# PreToolUse hook（matcher: Bash）: 破壊的 git 操作を実行の直前に止め、主に確認を回す。
#
# 規範の正本は rules/destructive-git-guard.md（破壊的操作は例外なく事前承認）。このルールは常時注入の
# 文章だけで止める仕組みが無かったので、ルールを読み飛ばした Claude が一覧の操作をそのまま打ったときに
# ここで止める。セキュリティ境界ではない。変数で組み立てたコマンド・git の alias・スクリプトファイル
# 経由の git などは通る（通すことを許す入力の正本は spec destructive-git-hook の「守備範囲:」）。
#
# 判定はこのスクリプトに一本化し、hooks.json の `if` では絞らない。`if` は Claude Code の中で評価されるので
# bats から検査できず、一覧が 2 か所に分かれ、`git -C x reset --hard` のように大域オプションが前に来る形を
# 前方一致で拾えないため。
#
# コマンド文字列は引用状態を保ったまま 1 回で読む（spec の要件「コマンド文字列をシェルと同じ単位で読む」）。
# 扱う構文: 演算子と改行での区切り・行継続・コメント・リダイレクト・ヒアドキュメント・here-string・
# $(...) とバッククォート。扱わない構文: 算術式 $((...)) の中身・${...} の中の置換・プロセス置換の中身・
# case の ) ・予約語や記号が先頭に来る形（do / then / { / !）。扱わない形は通ることがある。
#
# 対象（spec の 9 種）: git checkout -- <path> / git checkout . ・git restore（--staged だけのものを除く）・
#   git reset --hard ・git clean -f（dry-run を除く）・main / master への git push（dry-run を除く）・
#   git push --force 系（dry-run を除く）・git branch -D ・--no-verify / git commit -n ・--no-gpg-sign
#   dry-run は、後ろの --no-dry-run で打ち消されていないものだけを指す。
#
# 返す値: payload の agent_id が空でない文字列（サブエージェントからの呼び出し）なら、permission_mode にも
#   DEV_WORKFLOW_GIT_GUARD_FORCE にもよらず deny（親は子の確認画面に応答できないため）。子への拒否の回数は
#   ${TMPDIR:-/tmp}/dev-workflow-git-guard/<sha256(session_id + NUL + agent_id)> に数え、2 回目以降は
#   直ちに親に返すよう理由文を強め、continue: false で子を打ち切る（数えられなければ 1 回目として扱い、
#   deny は必ず返す）。
#   子を拒否するたびに、拒否の記録を <base>/denied/<key>.json に書き（<base> は回数のファイルと同じ
#   ディレクトリ、<key> は sha256(session_id NUL agent_id NUL cwd NUL command)）、そのパスを子への理由に載せる。
#   親がその記録を git-guard-permit.sh に渡すと <base>/permits/<key>.json に 15 分・1 回限りの許可が置かれ、
#   子が同じ session_id・agent_id・cwd・コマンドで打ち直したときだけ allow を返す（回数は数えない）。allow の前に
#   使う時点の一時領域の判定（行き先がそのセッションの scratchpad の中か）をかけ直し、満たさなければ deny。
#   許可を書いた・使った・捨てたは <base>/permit-log.jsonl に残る。子が git-guard-permit.sh を自分で呼んだら deny。
#   ただし読むか表示するだけのコマンド（reads_only。READ_ONLY と、引数を表 READ_ARGS で読み分けた git・rg・sed）だけで
#   できたコマンドの中の名前では止めない。
#   key の計算・一時領域の判定・記録の追記は共通ファイル git-guard-scratchpad.py にあり、子の破壊的操作を
#   見つけたときだけ読む。読めなければ許可を探さず、記録も書かずに deny だけを返す。
#   子のコマンドに許可の置き場所の 2 つの名前（STORE_NAMES）が両方あれば permit-store で deny し、記録を書かず許可も使わない。
#   ほかの種類に当たらなければ回数も数えない。子の Write / Edit / NotebookEdit は git-guard-base-write-guard.sh が止める。
#   主の呼び出しで DEV_WORKFLOW_GIT_GUARD_NO_ASK（起動側が付ける git ガード専用の印）があれば、
#   permission_mode と FORCE によらず deny。前後の空白を除いて空か 0 なら印なし、それ以外は印あり。
#   理由文はコマンドの全文・対象・なぜ要るか・止まった理由を書いてオーナーに承認を求め、ターンを終えるよう
#   案内する。承認後もオーナーが自分で実行する。確認画面・!・チャンネルの案内は出さず、回数は数えない。
#   NO_ASK は UNATTENDED より先に決める。develop の実行モードは変えない。
#   主の呼び出しで、環境変数 DEV_WORKFLOW_UNATTENDED（画面を見ている人のいないセッションの印。起動する側が
#   claude の環境に入れる。前後の空白を除いて空か 0 なら印なし、それ以外は印あり）があれば、permission_mode
#   にも DEV_WORKFLOW_GIT_GUARD_FORCE にもよらず deny（確認画面は誰にも押されず、セッションが止まるため）。
#   理由文はチャンネルでオーナーに承認を求めるよう案内する。拒否の回数は数えない。
#   許可は子の呼び出しと、次のエピックの子のメインにだけ効き、ほかの印のある主の呼び出しには効かない。
#   エピックの子のメイン（#2263）: agent_id が空・NO_ASK の印・EPIC_DISPATCH_PARENT_EPIC が空でない・マーカー付き役でない
#   呼び出し（epic-dispatch.sh が起こした別セッション）。deny の理由で承認を求めて最終行に「状態: 主の返事待ち — <理由>」を
#   書いてターンを終えるよう案内する（親の wait --watch-stopped が拾う）。拒否の記録は agent_id を空にして子と同じ
#   <base>/denied/<key>.json に書き、epic_child_main と parent_epic を入れる。親が git-guard-permit.sh --epic-child-main で
#   書いた許可を子と同じ条件で 1 回だけ使う。回数は数えず continue: false も返さない。スクリプトの名前と専用オプションの
#   両方を含むコマンドは permit-self、置き場所の 2 つの名前を両方含むコマンドは permit-store として子と同じく止める
#   （オプションの無いスクリプトの呼び出しは自分のサブエージェントへの許可なので止めない）。
#   それ以外（印の無い主の呼び出し）は、permission_mode が default / acceptEdits / plan / bypassPermissions なら ask
#   （対話セッションでは確認画面が出て主が承認できる。claude -p では確認できず実行されない。どちらも実機で
#   確認済み）、それ以外（dontAsk・auto・未知・欠落）は deny。DEV_WORKFLOW_GIT_GUARD_FORCE=ask|deny は
#   実機確認と bats のための上書き（恒久設定にしない。子には効かない）。
# マーカー付き役以外は DEV_WORKFLOW_GIT_GUARD=off で全許可（セッションの起動時の環境に入れる。コマンドの前置きでは効かない）。
#
# ジョブに渡したリポジトリ（#2015。flatmate の job-run.sh start-child が子セッションの起動時に入れる）:
#   DEV_WORKFLOW_GIT_GUARD_GRANTED_REPOS（ASCII の空白 1 つ区切りの owner/name。形に合わない要素は捨てる）と
#   DEV_WORKFLOW_GIT_GUARD_GRANTED_WORKDIR（絶対パス 1 つ。realpath にする）が両方あれば、9 種のうち
#   --no-verify・--no-gpg-sign を除く 7 種だけでできたコマンドを、操作ごとに次をすべて満たすときに限り、何も出さずに
#   通す: 作業ツリーの根（payload の cwd に -C を順に重ねる）と git rev-parse --git-common-dir の realpath が置き場より
#   下にある・手元の操作は origin、push は書いた remote 名の get-url --push --all の全部か書いた URL を正規化した
#   名前が一覧にある。正規化は小文字にし、https://github.com/ ・git@github.com: ・ssh://git@github.com/ の後ろから
#   末尾の / と .git を除く（flatmate の task-store・start-child と同じ）。github.com 以外は当たらない。
#   決められないとき（cwd が無い・-C 以外の大域オプション・代入や wrapper を前に置いた git・bash -c / eval / 置換の中・
#   cd / pushd・remote を書かない push と --repo・URL への push で insteadOf がある・同じコマンドに git remote / config /
#   clone / init / worktree / submodule がある・同じ行に export / declare / typeset / set / source / . / readonly /
#   local / unset か代入だけの単純コマンドがある・hook の環境に行き先を変えうる GIT_* がある（GIT_EDITOR /
#   GIT_SEQUENCE_EDITOR / GIT_PAGER / GIT_TERMINAL_PROMPT は除く）・出力のリダイレクトがある（行き先が数字か - だけの
#   複製と /dev/null への捨ては除く）・予約語（{ if then do ! など）や関数定義のあとに上の止める語がある・trap がある・-C の値か push の行き先に $・先頭の ~・* ? [ {・バッククォートがある・
#   読み切れない）は通さず、今までの判定に進む。
#   同じ行のほかのコマンドは、判定のあとで symlink・.git・作業ディレクトリを変えうるので、一覧（GRANT_QUIET・git・
#   npm / pnpm / yarn の test と run <タスク名>）に無いコマンドが最後の破壊的操作より前にあれば通さない（#2330）。
#   run env と、-- より前にオプションがある npm 等は一覧に入れない（grant_runner_ok）。書いた順に走るとは
#   限らない行（パイプ・&・予約語・関数定義がある行）では、後ろにあっても通さない。判定はマーカー付き役の
#   deny のあと、子の分岐（許可の使用・回数・記録）と NO_ASK・UNATTENDED・FORCE の前に置く。git は GIT_* を外して呼ぶ。
#   2 つが揃わなければ git を起動せず、振る舞いは今までと変わらない。
#   force の付く push（#2056）はさらに、force の付く refspec（--force / -f / --force-with-lease があればすべて、
#   無ければ + の付いたもの）の行き先が main・master・既定のブランチ（手元の git symbolic-ref refs/remotes/<remote>/HEAD
#   だけで決め、ネットワークは使わない）なら通さない。行き先は書いた名前と、先頭の refs/heads/・heads/ を外した名前で
#   比べ、HEAD は git symbolic-ref --short HEAD の今のブランチ名にする。行き先を決められない force push も通さない:
#   refspec が無い（引数なしの --tags を含む）・--all / --mirror / --branches・* を含む・detached の HEAD・行き先が
#   HEAD か空・コロンの無い元が @ ~ ^ { } を含む式・URL への push・既定のブランチが取れない・remote.<名前>.push が
#   ある・push.default が upstream / tracking（元だけで書いたブランチ名の行き先が upstream に読み替わりうる）・
#   --recurse-submodules が no 以外・push.recurseSubmodules が no 以外・submodule.recurse が true（push.recurseSubmodules
#   の値によらない）・force の付く push で、push 用の URL の全部が fetch 用の URL（remote の 1 つ目の url）と同じ
#   リポジトリを指さない。force の付かない push ではこれらの設定と URL の比較を調べない。省略した長いオプション
#   （--force-w）と、設定の + で force になる push は force と見ない（守らないもの）。
#
# fail-open: payload が読めない・command が文字列でない・想定外の例外のときは、終了コード 1 と stderr の 1 行で知らせて
# 通す（references/hook-failure.md）。許可の確かめか記録だけの失敗では判定を変えず、拒否か許可の JSON に systemMessage を
# 足す。Bash 以外は何も出さず exit 0。python3 が無いことは team-mode-warning.sh が知らせる。
set -uo pipefail

# 独立した役は off でも対象。実在する子の off は Python の識別後に保つ。
if [ "${DEV_WORKFLOW_GIT_GUARD:-on}" = "off" ] && [ -z "${DEVELOP_ROLE:-}" ]; then
  exit 0
fi
command -v python3 >/dev/null 2>&1 || exit 0

# Bash 呼び出しの大多数は git を含まないので、python3 の起動コストを課さない。payload 全体の文字列で
# 必要条件だけを見る（context-tripwire.sh と同じ形）。git を生の文字以外で書く手段は \uXXXX だけで、
# g / i / t は U+0067〜U+0074 なので上位 2 桁は必ず 00。誤りは余計に python3 を起動する向きにしか起きない。
payload="$(cat)" || exit 0
case "$payload" in
  *git*) ;;
  *'\u00'*) ;;
  *) exit 0 ;;
esac

# Python 本体はヒアドキュメントで変数に読み、-c の引数で渡す。payload は stdin のまま読ませる
# （payload を環境変数や引数に載せると、長い入力で ARG_MAX を超えて hook が落ちる。本体は固定長で数十 KB）。
# 本体を fd 3 のヒアドキュメントに付けて /dev/fd/3 として python3 に読ませる形は使わない: Python 3.9（macOS 標準の
# /usr/bin/python3 など）は複数行の本体を実行せず rc=0・無出力で終わり、hook が何もしないまま通す（#869）。
# -I（隔離モード）で起動し、PYTHON* の環境変数・ユーザー site・カレントディレクトリを検索パスに使わない。
PY_SRC=""
IFS= read -r -d '' PY_SRC <<'PY' || true
import hashlib, json, os, re, sys, time

CHECK = "破壊的 git 操作の検査"
failures = []  # 効いていないもの。最後に 1 行にまとめて知らせる


def failed(what, cause):
    if isinstance(cause, BaseException):
        cause = "%s: %s" % (type(cause).__name__, cause)
    failures.append("%s（%s）" % (what, " ".join(str(cause).split())))


def notice():
    return "[dev-workflow git-destructive-guard] 効いていない: " + "／".join(failures)


def emit(out):
    """判定の JSON を出す。失敗があれば同じ JSON の systemMessage で知らせる。"""
    if failures:
        out["systemMessage"] = notice()
    print(json.dumps(out, ensure_ascii=False))


def give_up(what, cause):
    """判定できないので、知らせてコマンドを通す。"""
    failed(what, cause)
    print(notice(), file=sys.stderr)
    sys.exit(1)


def crashed(kind, error, tb):
    give_up(CHECK + "が途中で落ちた", error)


sys.excepthook = crashed

try:
    payload = json.load(sys.stdin)
except Exception as e:
    give_up(CHECK + "。入力を読めない", e)
if not isinstance(payload, dict):
    give_up(CHECK + "。入力を読めない", "JSON のオブジェクトでない")
if payload.get("tool_name") != "Bash":
    sys.exit(0)
# 子（サブエージェント）の呼び出しは agent_id が空でない文字列（context-tripwire.sh と同じ判定）。
# off は子に効き、独立した役には効かない。子の off では壊れた command も知らせないので、command より先に見る
agent_id = payload.get("agent_id")
is_child = isinstance(agent_id, str) and agent_id != ""
is_role = not is_child and bool(os.environ.get("DEVELOP_ROLE"))
if not is_role and os.environ.get("DEV_WORKFLOW_GIT_GUARD") == "off":
    sys.exit(0)
inp = payload.get("tool_input")
if not isinstance(inp, dict) or not isinstance(inp.get("command"), str):
    give_up(CHECK + "。入力を読めない", "tool_input.command が文字列でない")
command = inp["command"]

LABELS = {
    "checkout": "`git checkout -- <path>` / `git checkout .`（作業の破棄）",
    "restore": "`git restore <path>`（作業の破棄）",
    "reset": "`git reset --hard`",
    "clean": "`git clean -f`",
    "push-main": "main / master への `git push`",
    "push-force": "`git push --force`（force push）",
    "branch": "`git branch -D`",
    "no-verify": "`--no-verify`（hook の迂回）",
    "no-gpg": "`--no-gpg-sign`",
    # 子が許可を書くスクリプトを自分で呼ぶもの（決定 5）。子への理由に出るので、スクリプトの名前は書かない
    "permit-self": "許可を書くスクリプトの子からの呼び出し（許可を書くのは親の役目）",
    # 子が許可の置き場所を名指しするもの（STORE_NAMES）。子への理由に出るので、2 つの名前は書かない
    "permit-store": "許可の置き場所を名指しするコマンド（許可を書くのは親の役目）",
}
ORDER = list(LABELS)

ASSIGN = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*=")
SHORT = re.compile(r"^-[A-Za-z]+$")
WRAPPERS = {"command", "env", "sudo", "nohup", "time", "exec", "builtin"}
# env の値を取るオプション（GNU と BSD の和集合）。-S / --split-string は入れない: 後ろの字句が
# コマンドとして実行されるので、値として読み飛ばすと `env -S git reset --hard` が素通りになる。
ENV_SHORT_ARG = set("uCPa")
ENV_LONG_ARG = {"--unset", "--chdir", "--argv0"}
SHELLS = {"bash", "sh", "zsh"}
# 許可を書くスクリプトの名前。子の呼び出しのコマンド文字列のどこかにあれば permit-self とする。例外は、コマンドの
# すべての単純コマンドが読むか表示するだけのとき（reads_only。先頭の語が READ_ONLY のどれか、または引数を表と形で
# 読み分けた git・rg・sed -n）だけで、名前は引数・本文・リダイレクトの行き先にしか無い。
# 実行される書き方を数え上げて止めるのではなく、通す側を小さく数え上げる（シェルの書き方を 1 つずつ読み分けると、
# 塞ぐたびに別の書き方が出る。通す側に入らない書き方は、どんな新しい書き方でも止まる側に落ちる）
PERMIT_NAME = "git-guard-permit"
# 読むか表示するだけのコマンド。引数・オプション・設定からほかのプログラムを起動せず、シェルの変数も設定しないもの
# だけを入れる（awk・find・xargs・less・printf は入れない。sed・git・rg は引数しだいなので、下の表で読み分ける）。
# 字句読みのあとの語とちょうど一致するときだけ当たる
READ_ONLY = {"grep", "egrep", "fgrep", "cat", "head", "tail", "wc", "ls", "echo", "cut", "cd", "pwd", "true"}


def words(text):
    return frozenset(text.split())


# git と rg の、読むだけだと分かっている引数の表（#2330）。表に無いオプションは止める側に倒す（git grep -O<プログラム>・
# git diff --ext-diff・git log --output=<ファイル>・rg --pre のように、起動や書き込みをするものがあるため）。
# 並びは (値の無い短いオプション, 値を取る短いオプション, 短いオプションをまとめて書けるか, 値の無い長いオプション,
# = で値を付ける長いオプション)。log / show の -L は入れない（git は -L -- --output=<ファイル> の --output を
# オプションとして読む）
HISTORY_SHORT = words("p s u w b z")
HISTORY_LONG = words("""--oneline --stat --shortstat --numstat --name-only --name-status --summary --patch --no-patch
    --no-color --no-ext-diff --no-textconv --no-renames --ignore-all-space --pickaxe-all --pickaxe-regex""")
HISTORY_VALUE = words("--format --pretty --date --color --diff-filter --unified --stat --word-diff --abbrev")
LOG_LONG = HISTORY_LONG | words("""--graph --decorate --no-decorate --all --branches --tags --remotes --reverse
    --merges --no-merges --first-parent --follow --abbrev-commit --full-history""")
LOG_VALUE = HISTORY_VALUE | words("--since --until --after --before --author --grep --max-count --skip")
READ_ARGS = {
    "git grep": (words("n i I w v l L c h H o q E G P F a r p W z"), words("e f A B C m"), True,
                 words("""--line-number --ignore-case --word-regexp --invert-match --files-with-matches
                     --files-without-match --name-only --count --only-matching --extended-regexp --basic-regexp
                     --perl-regexp --fixed-strings --cached --untracked --no-index --heading --break --and --or --not
                     --all-match --color --no-color"""),
                 words("--color --max-count --max-depth --context --after-context --before-context")),
    "git diff": (HISTORY_SHORT, words("S G"), False, HISTORY_LONG | words("--cached --staged --merge-base"),
                 HISTORY_VALUE),
    "git log": (HISTORY_SHORT | words("i E F"), words("S G n"), False, LOG_LONG, LOG_VALUE),
    "git show": (HISTORY_SHORT, words("S G n"), False, LOG_LONG, LOG_VALUE),
    "rg": (words("n N i s S w x v l c o F H I u U P q a L 0"), words("e f g t T m A B C"), True,
           words("""--line-number --no-line-number --ignore-case --case-sensitive --smart-case --word-regexp
               --invert-match --files --files-with-matches --files-without-match --count --only-matching
               --fixed-strings --multiline --hidden --no-ignore --heading --no-heading --with-filename --no-filename
               --no-config --json"""),
           words("""--regexp --glob --iglob --type --type-not --max-count --max-depth --context --after-context
               --before-context --color --sort""")),
}
# シェルが別の語に広げうる語（置換・変数・波括弧）。字句読みのあとでは引用の有無が分からないので、引用の中でも当たる
READ_EXPANDS = re.compile(r"`|\$[A-Za-z0-9_({@*#?!$-]|^\{|^-.*\{", re.S)
# sed -n の、行を表示するだけのスクリプト（1,80p と 1p;3p と 10,$p の形）
SED_PRINT = re.compile(r"(?:[0-9]+|\$)(?:,(?:[0-9]+|\$))?p(?:;(?:[0-9]+|\$)(?:,(?:[0-9]+|\$))?p)*")
# 許可の置き場所（<base> の名前と、その下の許可のディレクトリ名）。子のコマンド文字列に両方があれば、書き方を読み分けずに
# permit-store とする（部分文字列・大文字小文字を区別する）。<base> の名前だけでは止めない（拒否の記録を読む用事がある）
STORE_NAMES = ("dev-workflow-git-guard", "permits")
# エピックの子のメインの拒否の記録に許可を書くときだけ、許可を書くスクリプトに付ける専用オプション（#2263）。
# エピックの子のメインのコマンド文字列にスクリプトの名前とこのオプションの両方があれば permit-self とする
EPIC_MAIN_OPTION = "--epic-child-main"
GIT_OPTS_WITH_ARG = {"-C", "-c", "--git-dir", "--work-tree", "--namespace",
                     "--super-prefix", "--config-env", "--exec-path"}
MAIN_REFS = {"main", "master", "refs/heads/main", "refs/heads/master"}


class Unclosed(Exception):
    """引用符が閉じていない。呼び出し側は空白で割った字句に同じ判定をかける。"""


class TooMuch(Exception):
    """判定の仕事量が上限を超えた。判定を打ち切り、止める側（ask / deny）に倒す。"""


# 読み済みの置換の控え。字句読みは $(...) を中の単純コマンドまで読んだうえで、その文字列を語にそのまま
# 写す。bash -c / eval の引数になった語を judge が読み直すとき、写した範囲の中の単純コマンドは外側の読みが
# もう判定に回しているので、読み直さずに終わりの位置まで飛ばす（bash -c "$(bash -c "$(...)")" を重ねた形で、
# 重ねた数だけ内側を読み直すと、1000 重で 30 秒を超えて hook の時間切れ＝素通しになる）。
# 飛ばしてよい根拠: (1) $( の中の読みは $( の位置から先の文字だけで決まる。語には同じ文字がそのまま
# 写っているので、読み直しが同じ位置を $( として読むなら、結果は外側の読みと同じになる。ただし
# ヒアドキュメントを含む置換は、本文の終わりを行の単位で探して置換の外の文字まで見るので、控えに入れない。
# (2) 外側の読みは、読み直しより浅い深さ（judge の depth）で同じ単純コマンドを判定している。判定は深さが
# 浅いほど多くを拾い、結果は和集合でしか上に渡らないので、読み直しで拾えるものは外側がすべて拾っている。
# 外側の読みが引用符の不一致で捨てられるときは、その中で呼ばれた読み直しの結果も一緒に捨てられる。
class Word(str):
    """読み済みの置換の範囲（始まりの位置 → 終わりの位置）を持つ語。閉じずに終わった置換は語の末尾まで。
    holes は語の中のすべての置換（$(...) とバッククォート。控えに入れないものも含む）の範囲の並び。"""
    spans = None
    holes = None


def join_words(words):
    """語を空白でつなぐ（eval の引数）。読み済みの置換の範囲を、つないだ後の位置に直して引き継ぐ。"""
    spans, pos = {}, 0
    for w in words:
        for a, b in (getattr(w, "spans", None) or {}).items():
            spans[pos + a] = pos + b
        pos += len(w) + 1
    out = " ".join(words)
    if spans:
        out = Word(out)
        out.spans = spans
    return out


# 判定の仕事量（字句読みにかけた文字数の合計）と上限。読み済みの置換を飛ばしても、ヒアドキュメントを含む
# 置換を bash -c / eval の引数に何重にも重ねた形などは読み直しが残る。hook の時間切れは何も止めないのと
# 同じ結果になるので、上限を超えたら判定を打ち切って止める側に倒す（TooMuch）。素通しの側には倒さない。
# 上限の根拠: 読み直しは bash -c / eval の引数とバッククォートの中身にしか起きず、judge の深さは 0〜8 の
# 9 段。読み直しが重ならないコマンドでは 1 段あたりの合計がコマンドの長さを超えないので、仕事量は長さの
# 9 倍（バッククォートを引数の中に書いた分を二重に数えても 18 倍）に収まる。ヒアドキュメントの本文の
# 終わりを探す分は、本文の $(...) の中に入れ子にしない限り、合計でコマンドの長さを超えない。上限は
# その上の 32 倍に置き、短いコマンドには 200 万文字の下限を置く（字句読みは 1 秒に約 300 万文字。
# 200 万文字は 1 秒弱）。
WORK = [0]
WORK_LIMIT = max(2000000, 32 * len(command))
# $'...' の \' を引用の終わりとみなさないか。False は \ を飛ばさずに次の ' で閉じる以前の読み方で、
# 引用が閉じずに読めなかったときの読み直しに使う（judge_uncached）
DOLLAR_QUOTE_ESCAPES = [True]
# $$' の読み方。真なら bash と同じ $$ とただの引用、偽なら zsh と同じ $'...' と同じ閉じ方（どちらでも判定して合わせる）
PID_QUOTE = [True]
HEREDOCS = [0]  # 読んだヒアドキュメントの数（置換の中にヒアドキュメントがあったかを前後の差で見る）


def charge(count):
    # 加算の直後に上限を見る（入れ子の複写のように 1 回の加算が大きい形で、次の加算まで気づかずに進まない）
    WORK[0] += count
    if WORK[0] > WORK_LIMIT:
        raise TooMuch()


# 文字列の複写の分の仕事量。複写は字句読みの 1 文字あたりの仕事より 2 桁以上軽い（字句読みは 1 秒に約 300 万
# 文字、複写は 1 秒に数 GB）ので、1/1024 で数える。入れ子の段ごとに外側の置換の全体を語へ複写する形（$( を
# 10 万重）は、複写の合計が長さの 2 乗に比例する。数えないと 10 秒かかっても上限に届かない（#872）。
# 数えても、数千重までの入れ子の判定は上限に届かない。
def charge_copy(count):
    charge(count >> 10)


# 字句読み（spec destructive-git-hook「コマンド文字列をシェルと同じ単位で読む」）。
# 引用状態と「演算子か語か」を保ったまま 1 回で読み、単純コマンド（語の並び）の並び（$(...) の中の
# ものを含む）と、読み直して判定するバッククォートの中身の並びを返す。扱うのは演算子・行継続・
# コメント・リダイレクト・ヒアドキュメント（区切り語の全体、<<-、引用された区切り語）・here-string・
# 置換の中の引用。算術式・${...}・プロセス置換の中身・case の ) は扱わない（守備範囲の外）。
#
# 入れ子（$(...) の中、二重引用符の中の $(...)、ヒアドキュメントの本文の $(...)）を読む関数は
# ジェネレータで書き、内側の読みを `yield` で頼む。run がそれを明示的なスタックで順に進めるので、
# 入れ子の深さが Python の再帰の深さにならない（再帰で読むと数百〜数千重で再帰が尽き、上限を上げると
# 古い Python が異常終了して無出力＝素通しになる）。字句読みは run(lex(...)) で呼ぶ。
#
# 読み終えた単純コマンドは cmds.append で渡す。judge はここに Judged を渡して、渡されたその場で判定し、
# 単純コマンドをためない（$(...) を含む語は中身の文字列を丸ごと持つので、入れ子の全段の単純コマンドを
# 並びにためると、深さの 2 乗のメモリを使う。20000 重の二重引用符つきの入れ子で 2GB を超えた）。
def run(gen):
    """ジェネレータ gen を最後まで進めて戻り値を返す。gen が yield したジェネレータは、その戻り値を
    yield の値として返す。中で上がった例外は、呼び出した側のジェネレータへ順に伝える。"""
    stack, value, error = [gen], None, None
    while True:
        try:
            if error is not None:
                pending_error, error = error, None
                child = stack[-1].throw(pending_error)
            else:
                child = stack[-1].send(value)
        except StopIteration as stop:
            stack.pop()
            if not stack:
                return stop.value
            value = stop.value
            continue
        except Exception as e:
            stack.pop()
            if not stack:
                raise
            error = e
            continue
        stack.append(child)
        value = None


def backquote(s, i):
    """s[i] の ` から、エスケープされていない次の ` までを読む。(中身, 次の位置)。閉じていなければ末尾まで。"""
    out, j, n = [], i + 1, len(s)
    while j < n:
        if s[j] == "\\" and j + 1 < n:
            out.append(s[j + 1] if s[j + 1] in "`\\$" else s[j:j + 2])
            j += 2
            continue
        if s[j] == "`":
            return "".join(out), j + 1
        out.append(s[j])
        j += 1
    return "".join(out), n


def subst(s, i, subs, cmds, memo=None):
    """s[i:i+2] の $( を、対応する ) まで読む（中の引用・入れ子・コメント・ヒアドキュメントを追う）。
    中で読んだ単純コマンドを cmds に、バッククォートの中身を subs に足し、次の位置を返す。閉じていなければ
    末尾まで。中身を文字列で返して読み直させないのは、入れ子の深さが judge の再帰の上限に数えられて、
    深い入れ子の中の git を見失うため。返すのは (次の位置, 読み済みの置換の控えに入れてよいか)。
    s が読み済みの置換の範囲を持ち、i がその始まりなら、読まずに終わりの位置を返す。
    ジェネレータ（run で進める）。"""
    known = getattr(s, "spans", None)
    if known and i in known:
        WORK[0] -= known[i] - i  # 読まなかった分は仕事量に数えない
        return known[i], True
    before = HEREDOCS[0]
    _, _, end, _ = yield lex(s, i + 2, True, cmds, subs, memo)
    return end, HEREDOCS[0] == before


def double_quoted(s, i, subs, cmds, term='"', memo=None):
    """二重引用符の中（term=None ならヒアドキュメントの引用されていない本文）を読む。
    (文字列, 次の位置, 読み済みの置換の範囲の並び, すべての置換の範囲の並び)。ジェネレータ（run で進める）。"""
    out, n, pos, spans, holes = [], len(s), 0, [], []
    while i < n:
        ch = s[i]
        if term is not None and ch == term:
            return "".join(out), i + 1, spans, holes
        if ch == "\\" and i + 1 < n:
            nxt = s[i + 1]
            if nxt == "\n":  # 行継続
                i += 2
                continue
            if nxt in '$`"\\':
                out.append(nxt)
                pos += 1
                i += 2
                continue
        if ch == "$" and s.startswith("$(", i):
            end, plain = yield subst(s, i, subs, cmds, memo)
            if plain:
                spans.append((pos, pos + end - i))
            holes.append((pos, pos + end - i))
            charge_copy(end - i)  # 二重引用符の中の置換を文字列に複写する分
            out.append(s[i:end])
            pos += end - i
            i = end
            continue
        if ch == "`":
            inner, end = backquote(s, i)
            subs.append(inner)
            holes.append((pos, pos + end - i))
            out.append(s[i:end])
            pos += end - i
            i = end
            continue
        out.append(ch)
        pos += 1
        i += 1
    if term is not None:
        raise Unclosed()
    return "".join(out), n, spans, holes


def read_heredocs(s, i, pending, subs, cmds, in_subst):
    """改行の次の位置 i から、読み残しのヒアドキュメントの本文を読み飛ばす。本文の後ろの位置を返す。
    ジェネレータ（run で進める）。"""
    n = len(s)
    for delim, strip_tabs, quoted in pending:
        start, body_end = i, n
        found = False
        while i < n:
            j = s.find("\n", i)
            line = s[i:] if j < 0 else s[i:j]
            nxt = n if j < 0 else j + 1
            cmp = line.lstrip("\t") if strip_tabs else line
            if cmp == delim:
                body_end, i = i, nxt
                found = True
                break
            # $(cat <<'EOF' ... EOF) のように、置換の中で区切り語の直後に ) が来る形
            if in_subst and cmp.startswith(delim) and cmp[len(delim):].lstrip().startswith(")"):
                body_end, i = i, i + (len(line) - len(cmp)) + len(delim)
                found = True
                break
            i = nxt
        if not found:
            # 区切り語の行が無い。算術の << などをヒアドキュメントと読み違えた可能性があるので、末尾まで
            # 本文として捨てず、本文の開始位置に戻して後ろの行を通常のコマンドとして読む
            charge(n - start)
            if not quoted:
                # 本物の終端なしヒアドキュメントなら bash は末尾までを本文として置換を実行するので、
                # 本文の置換の判定は残す（# の後ろの $(...) を通常のコマンドの読みで落とさない）。
                # 本文が閉じていなくても、ここまでに読めた置換は cmds / subs に入っているのでそのまま使い、
                # 例外で通常の読み全体を止めない（止めると粗い読みに落ちて # をコメントと読めない）
                try:
                    yield double_quoted(s[start:n], 0, subs, cmds, term=None)
                except Unclosed:
                    # 読めなかった本文の残りは判定されていないので、judge に粗い読みも走らせて結果を合わせる
                    # （精度の高い読みの結果だけを残すと、本文に隠れた破壊的操作を見逃す）
                    if isinstance(cmds, Judged):
                        cmds.needs_fallback = True
            pending.clear()
            return start
        # 本文の終わりを探した分も仕事量に数える（本文の $(...) の中にヒアドキュメントを何重にも入れると、
        # 内側の本文を重ねた数だけ探し直す）
        charge(i - start)
        if not quoted:
            yield double_quoted(s[start:body_end], 0, subs, cmds, term=None)
    pending.clear()
    return i


def lex(s, i=0, in_subst=False, cmds=None, subs=None, memo=None):
    """(単純コマンドの並び, バッククォートの中身の並び, 終わりの位置, 閉じたか)。
    $(...) の中の単純コマンドは、同じ並びに足して返す（バッククォートの中身だけ、呼び出し側が読み直す）。
    cmds / subs を渡すと、その並びに足す（入れ子の読みは外側の並びをそのまま使う。cmds は append を持つ
    ものなら並びでなくてよい）。
    in_subst は $( の中で、対応する ) で止まる（閉じたかは in_subst のときだけ意味を持つ）。
    memo（辞書）を渡すと、閉じずに終わった $( の読みを「始まりの位置 → 末尾まで読めたか」で記録する
    （引用符が閉じていなくて読めなかったものは False）。split_fallback が同じ位置を読み直さないために使う。
    ジェネレータなので run(lex(...)) で呼ぶ。"""
    start = i
    try:
        result = yield lex_body(s, i, in_subst, [] if cmds is None else cmds,
                                [] if subs is None else subs, memo)
    except Unclosed:
        if memo is not None:
            memo[start] = False
        raise
    if memo is not None and not result[3]:
        memo[start] = True
    return result


def lex_body(s, i, in_subst, cmds, subs, memo):
    cur, pending = [], []
    word, st = [], {"has": False, "quoted": False, "redirect": False, "delim": None, "len": 0}
    spans = []  # 読んでいる語の中の、読み済みの置換の範囲
    holes = []  # 読んでいる語の中の、すべての置換の範囲（judge_simple が置換を除いた語でも判定する）
    paren, n = 0, len(s)

    def end_word():
        if not st["has"]:
            return
        w = "".join(word)
        charge_copy(len(w))  # 語を 1 つの文字列につなぐ分の複写
        word.clear()
        if spans or holes:
            w = Word(w)
            if spans:
                w.spans = dict(spans)
            if holes:
                w.holes = list(holes)
            spans.clear()
            holes.clear()
        st["len"] = 0
        if st["delim"] is not None:
            pending.append((w, st["delim"], st["quoted"]))
            st["delim"] = None
        elif st["redirect"]:
            st["redirect"] = False  # リダイレクトの対象は引数にしない
        else:
            cur.append(w)
        st["has"] = st["quoted"] = False

    def end_cmd():
        end_word()
        if cur:
            cmds.append(list(cur))
        cur.clear()
        st["redirect"] = False

    def add(text, quoted=False):
        word.append(text)
        st["len"] += len(text)
        st["has"] = True
        st["quoted"] = st["quoted"] or quoted

    while i < n:
        ch = s[i]
        if ch == "\\":
            if i + 1 < n and s[i + 1] == "\n":  # 行継続
                i += 2
                continue
            add(s[i + 1] if i + 1 < n else "\\", quoted=True)
            i += 2
            continue
        if PID_QUOTE[0] and s.startswith("$$'", i):  # $$（プロセス番号）の直後の引用。2 つ目の $ を $'...' の始まりと読まない
            add("$$")
            i += 2
            continue
        if ch == "'" or (ch == "$" and s.startswith("$'", i)):
            j = i + 1 if ch == "'" else i + 2
            if ch == "'" or not DOLLAR_QUOTE_ESCAPES[0]:
                k = s.find("'", j)
            else:
                # $'...' は \ とその次の 1 文字を飛ばして次の ' を探す（\' は引用の終わりではない）
                k = j
                while k < n and s[k] != "'":
                    k += 2 if s[k] == "\\" else 1
                if k >= n:
                    k = -1
            if k < 0:
                raise Unclosed()
            add(s[j:k], quoted=True)
            i = k + 1
            continue
        if ch == '"':
            text, i, inner, inner_holes = yield double_quoted(s, i + 1, subs, cmds, memo=memo)
            spans.extend((st["len"] + a, st["len"] + b) for a, b in inner)
            holes.extend((st["len"] + a, st["len"] + b) for a, b in inner_holes)
            add(text, quoted=True)
            continue
        if ch == "$" and s.startswith("$(", i):
            end, plain = yield subst(s, i, subs, cmds, memo)
            if plain:
                spans.append((st["len"], st["len"] + end - i))
            holes.append((st["len"], st["len"] + end - i))
            charge_copy(end - i)  # 置換の文字列を語に複写する分（入れ子の段ごとに外側の長さ分の複写が起きる）
            add(s[i:end])
            i = end
            continue
        if ch == "`":
            inner, end = backquote(s, i)
            subs.append(inner)
            holes.append((st["len"], st["len"] + end - i))
            add(s[i:end])
            i = end
            continue
        if ch == "#" and not st["has"]:  # コメント（改行は残す）
            j = s.find("\n", i)
            i = n if j < 0 else j
            continue
        if ch in " \t":
            end_word()
            i += 1
            continue
        if ch == "\n":
            end_cmd()
            i = (yield read_heredocs(s, i + 1, pending, subs, cmds, in_subst)) if pending else i + 1
            continue
        if ch in "<>" or (ch == "&" and s.startswith("&>", i)):
            # 直前に接した数字だけの語は fd（2>、2>&1）
            if st["has"] and not st["quoted"] and "".join(word).isdigit():
                word.clear()
                st["has"], st["len"] = False, 0
            else:
                end_word()
            if s.startswith("<<<", i):
                st["redirect"], i = True, i + 3
            elif s.startswith("<<", i):
                strip = s.startswith("<<-", i)
                HEREDOCS[0] += 1
                st["delim"], i = strip, i + (3 if strip else 2)
            else:
                m = re.match(r"&>>|&>|>>|>\||>&|<&|<>|<|>", s[i:])
                st["redirect"], i = True, i + len(m.group(0))
            continue
        if ch in ";&|":
            end_cmd()
            i += 2 if s[i:i + 2] in ("&&", "||", ";;", "|&") else 1
            continue
        if ch == "(":
            end_cmd()
            paren += 1
            i += 1
            continue
        if ch == ")":
            end_cmd()
            i += 1
            if in_subst and paren == 0:
                return cmds, subs, i, True
            paren = max(0, paren - 1)
            continue
        add(ch)
        i += 1
    end_cmd()
    return cmds, subs, n, False


def split_fallback(s, depth):
    """字句読みで読めないとき（引用符が閉じていない）: (当たった種類の集合, 置換の中身の並び)。
    空白で割った字句を、演算子だけの字句と引用符の外の改行で単純コマンドに分ける。引用符は開閉を数えるだけで、
    閉じていない引用符の中の改行より後ろは読まない。置換は単一引用符の外のものを読む。閉じた $(...) は
    字句読みで読み、閉じていない $( はその位置で単純コマンドを区切る。閉じていない $( でも、中の引用符が
    閉じていて末尾まで字句読みで読めたら、読めた単純コマンドも判定に足す（bash -c / eval に渡した
    引用つきの引数を、空白で割って失わないため）。一度読んで閉じなかった $( の入れ子は読み直さない
    （seen。読み直すと、入れ子の数の 2 乗の時間がかかる）。"""
    s = str(s)  # 読み済みの置換の控えは使わない（粗い読みは、置換を自分で読んだ結果だけを使う）
    out, subs, kinds, quote, i, n = [], [], set(), None, 0, len(s)
    seen = set()
    while i < n:
        ch = s[i]
        if quote == "'":
            if ch == "'":
                quote = None
        elif ch == "\\" and i + 1 < n:
            out.append(s[i:i + 2])
            i += 2
            continue
        elif ch == "$" and s.startswith("$(", i):
            if i + 2 not in seen:
                memo, inner = {}, Judged(depth)
                try:
                    _, inner_subs, end, closed = run(lex(s, i + 2, True, inner, memo=memo))
                except Unclosed:
                    charge(n - i)
                    seen.update(p for p, read in memo.items() if not read)
                else:
                    charge(end - i)
                    kinds |= inner.kinds
                    subs.extend(inner_subs)
                    if closed:
                        out.append(s[i:end])
                        i = end
                        continue
                    seen.update(memo)
            out.append(" ; ")
            i += 2
            continue
        elif ch == "`":
            inner, end = backquote(s, i)
            subs.append(inner)
            out.append(s[i:end])
            i = end
            continue
        elif ch in "'\"" and quote is None:
            quote = ch
        elif ch == '"' and quote == '"':
            quote = None
        elif ch == "\n" and quote is None:
            ch = " ; "
        out.append(ch)
        i += 1
    cur = []
    for t in re.split(r"\s+", "".join(out)):
        if not t:
            continue
        if set(t) <= set("();|&"):
            if cur:
                kinds |= judge_simple(cur, depth)
            cur = []
            continue
        cur.append(t)
    if cur:
        kinds |= judge_simple(cur, depth)
    return kinds, subs


def shorts(args):
    return [a for a in args if SHORT.match(a)]


def has_short(args, letter):
    return any(letter in a[1:] for a in shorts(args))


class Judged:
    """字句読みが読み終えた単純コマンドを、ためずにその場で判定して、当たった種類だけを持つ。"""

    def __init__(self, depth):
        self.kinds, self.depth = set(), depth
        self.needs_fallback = False  # 本文が閉じていないヒアドキュメントがあり、粗い読みの結果も要る

    def append(self, cmd):
        self.kinds |= judge_simple(cmd, self.depth)


# judge の結果の控え（(深さ, 文字列) → 当たった種類の集合）。字句読みは bash -c / eval の引数の中の
# $(...) も同じ深さで読むので、bash -c "$(bash -c "$(...)")" のように重ねると、内側の引数ほど何度も
# 判定に回る（控えが無いと、重ねた数の 8 乗に比例する回数になり、24 重で 20 秒かかった）。
JUDGE_MEMO = {}


def judge(s, depth=0):
    if depth > 8:
        return set()
    spans = getattr(s, "spans", None) or {}
    if spans.get(0) == len(s):
        # 全体が読み済みの置換 1 つ（bash -c "$(...)" の引数）。中の単純コマンドは外側の読みが判定済みで、
        # 語そのものは $( で始まるので git でも bash -c でも eval でもない。
        return set()
    # 控えの鍵に範囲を入れる（同じ文字列でも、範囲が付いていない呼び出しは置換の中を自分で読む）
    # 読み直しの間の $'...' の読み方も鍵に入れる（読み方の違う結果を使い回さない）
    key = (depth, s, tuple(sorted(spans.items())), DOLLAR_QUOTE_ESCAPES[0])
    if key not in JUDGE_MEMO:
        JUDGE_MEMO[key] = judge_uncached(s, depth)
    return JUDGE_MEMO[key]


def judge_uncached(s, depth):
    charge(len(s))
    read, read_subs = Judged(depth), []
    try:
        run(lex(s, cmds=read, subs=read_subs))
        kinds, subs = read.kinds, read_subs
        if read.needs_fallback:
            more_kinds, more_subs = split_fallback(s, depth)
            kinds = kinds | more_kinds
            subs = list(subs) + list(more_subs)
    except Unclosed:
        # 粗い読みの結果に、途中まで読めた分の判定も合わせる（止める側にしか倒れない）。終端のない
        # ヒアドキュメントの本文は、置換を判定したあと通常のコマンドとしても読み直すので、本文の ' で
        # 読み直しが止まったとき、本文の中で見つけた破壊的操作を捨てると見逃す（cat <<EOF の次の行が
        # ' ; x $(git reset --hard のとき）
        more_kinds, more_subs = split_fallback(s, depth)
        kinds = read.kinds | more_kinds
        subs = list(read_subs) + list(more_subs)
        if "$'" in s and DOLLAR_QUOTE_ESCAPES[0]:
            # $'...' の \' を飛ばす読み方のせいで閉じの ' がずれて読めなかったのかもしれない。粗い読みは
            # $'...' を知らずに見逃すことがあるので、以前の読み方（\ を飛ばさない）でも読んで結果を合わせる
            # （$'it\'s' と ' の数が合わない入力は bash では構文エラーで、どちらの読み方でも実行されない）
            again, again_subs = Judged(depth), []
            DOLLAR_QUOTE_ESCAPES[0] = False
            try:
                run(lex(s, cmds=again, subs=again_subs))
            except Unclosed:
                pass  # 読めた分は again に入っている
            finally:
                DOLLAR_QUOTE_ESCAPES[0] = True
            kinds |= again.kinds
            subs += again_subs
    for inner in subs:
        kinds |= judge(inner, depth + 1)
    return kinds


def env_opt_takes_next(opt):
    """env のオプションの字句が、次の字句を値として取るか。`--unset=FOO` と `-uFOO` は 1 字句で完結する。"""
    if opt.startswith("--"):
        return opt in ENV_LONG_ARG
    body = opt[1:]
    for j, ch in enumerate(body):
        if ch in ENV_SHORT_ARG:
            return j == len(body) - 1  # 途中なら同じ字句の残りが値
    return False


def strip_holes(w):
    """語から置換の範囲を取り除いた文字列（置換が空を出力したときに bash が渡す語）。"""
    out, pos = [], 0
    for a, b in sorted(w.holes):
        if a >= pos:
            out.append(w[pos:a])
            pos = b
    out.append(w[pos:])
    return "".join(out)


def bare_words(cmd):
    """置換が空を出力した場合の語の並び（git reset --hard$(true) は --hard）。丸ごと置換の語は、コマンド名の位置
    （残った語がまだ無いとき）では bash と同じに落とし、引数の位置では元の語のまま残す（落とすと
    git push -o "$(x)" -n の -n が -o の値に化ける）。短いオプションに付いた値（-o"$(x)"）も同じ理由で残す。
    空白が残る語は bash -c / eval の文字列かメッセージで、読み直しが中の置換を自分で扱うので元のまま残す。"""
    out = []
    for w in cmd:
        if getattr(w, "holes", None):
            bare = strip_holes(w)
            if not bare and not out:
                continue
            if bare and not re.match(r"-[A-Za-z]+\Z", bare) and not re.search(r"\s", bare):
                w = bare
        out.append(w)
    return out


def judge_simple(cmd, depth):
    # 置換を含む語があれば、置換を除いた語でも判定して結果を合わせる（止める側にしか倒れない）
    kinds = judge_simple_words(cmd, depth)
    if any(getattr(w, "holes", None) for w in cmd):
        bare = bare_words(cmd)
        if bare != cmd:
            kinds = kinds | judge_simple_words(bare, depth)
    return kinds


def judge_simple_words(cmd, depth):
    i = 0
    while i < len(cmd):
        t = cmd[i]
        if ASSIGN.match(t):
            i += 1
            continue
        if t in WRAPPERS:
            i += 1
            while i < len(cmd) and cmd[i].startswith("-"):
                if t == "env" and env_opt_takes_next(cmd[i]):
                    i += 1  # 次の字句はこのオプションの値で、コマンド名ではない
                i += 1
            continue
        break
    if i >= len(cmd):
        return set()
    head, rest = cmd[i], cmd[i + 1:]
    base = os.path.basename(head)
    if base in SHELLS:
        for k, a in enumerate(rest):
            if a.startswith("-") and not a.startswith("--") and "c" in a[1:]:
                if k + 1 < len(rest):
                    return judge(rest[k + 1], depth + 1)
        return set()
    if head == "eval":
        return judge(join_words(rest), depth + 1)
    if base == "git":
        return judge_git(rest)
    return set()


# 引数を取るオプション（サブコマンドごと）。ここに無いオプションは値を取らないものとして読む。
# 値を取るオプションの次の字句（短いオプションは同じ字句の残り）はその値として読み飛ばし、判定に使わない。
ARG_OPTS = {
    "commit": (set("mFcCt"),
               {"--message", "--file", "--reuse-message", "--reedit-message", "--template",
                "--author", "--date", "--fixup", "--squash", "--cleanup", "--trailer"}),
    "push": (set("o"), {"--push-option", "--repo", "--receive-pack", "--exec"}),
    "clean": (set("e"), {"--exclude"}),
}
# 短い -n が --dry-run を意味するサブコマンド。--no-dry-run はここに限って -n も打ち消す
# （commit の -n は --no-verify なので打ち消さない）。
DRY_RUN_SHORT_N = {"push", "clean"}


def parse_opts(sub, rest):
    """サブコマンドの引数を構文解析し、(長いオプション名の集合, 短いオプションの文字の集合, 位置引数) を返す。
    オプションの値と `--` / `--end-of-options` より後ろの字句は位置引数としてだけ扱い、オプションとして判定しない。
    dry-run は左から読んだ最後の状態で残す: `--no-dry-run`（とその省略形）は、それまでの `--dry-run` と
    push / clean の `-n` を集合から外す。"""
    short_arg, long_arg = ARG_OPTS.get(sub, (set(), set()))
    longs, short_set, positional = set(), set(), []
    k = 0
    while k < len(rest):
        a = rest[k]
        k += 1
        if a in ("--", "--end-of-options"):
            positional.extend(rest[k:])
            break
        if a.startswith("--"):
            name = a.split("=", 1)[0]
            if "=" not in a and name not in long_arg:
                # git は一意な省略形を受け付ける（--push-opt は --push-option）。一覧の中で一意なら同じに読む
                full = [o for o in long_arg if o.startswith(name)]
                if len(full) == 1:
                    name = full[0]
            longs.add(name)
            if len(name) >= len("--no-d") and "--no-dry-run".startswith(name):
                longs.discard("--dry-run")
                if sub in DRY_RUN_SHORT_N:
                    short_set.discard("n")
            if name in long_arg and "=" not in a:
                k += 1  # 次の字句がこのオプションの値
            continue
        if a.startswith("-") and len(a) > 1:
            body = a[1:]
            for j, ch in enumerate(body):
                short_set.add(ch)
                if ch in short_arg:
                    if j == len(body) - 1:
                        k += 1  # 次の字句がこのオプションの値
                    break  # 同じ字句の残りはこのオプションの値
            continue
        positional.append(a)
    return longs, short_set, positional


def judge_git(args):
    i = 0
    while i < len(args) and args[i].startswith("-"):
        i += 2 if args[i] in GIT_OPTS_WITH_ARG else 1
    if i >= len(args):
        return set()
    sub, rest = args[i], args[i + 1:]
    longs, short_set, positional = parse_opts(sub, rest)
    kinds = set()
    if "--no-verify" in longs:
        kinds.add("no-verify")
    if "--no-gpg-sign" in longs:
        kinds.add("no-gpg")

    if sub == "checkout":
        if "--" in rest and rest.index("--") < len(rest) - 1:
            kinds.add("checkout")
        elif rest == ["."]:
            kinds.add("checkout")
    elif sub == "restore":
        staged = "--staged" in rest or has_short(rest, "S")
        worktree = "--worktree" in rest or has_short(rest, "W")
        if not (staged and not worktree):
            kinds.add("restore")
    elif sub == "reset":
        if "--hard" in rest:
            kinds.add("reset")
    elif sub == "clean":
        force = "--force" in longs or "f" in short_set
        dry = "--dry-run" in longs or "n" in short_set
        if force and not dry:
            kinds.add("clean")
    elif sub == "push":
        kinds |= judge_push(longs, short_set, positional)
    elif sub == "branch":
        delete = "--delete" in rest or has_short(rest, "d")
        force = "--force" in rest or has_short(rest, "f")
        if has_short(rest, "D") or (delete and force):
            kinds.add("branch")
    elif sub == "commit":
        if "n" in short_set:
            kinds.add("no-verify")
    return kinds


def judge_push(longs, short_set, positional):
    if "--dry-run" in longs or "n" in short_set:
        return set()
    kinds = set()
    if "--force" in longs or "--force-with-lease" in longs or "f" in short_set:
        kinds.add("push-force")
    for ref in positional[1:]:
        if ref.startswith("+"):
            kinds.add("push-force")
            ref = ref[1:]
        dst = ref.rsplit(":", 1)[-1] if ":" in ref else ref
        if dst in MAIN_REFS:
            kinds.add("push-main")
    return kinds


try:
    kinds = judge(command)
    if "$$'" in command:
        PID_QUOTE[0] = False
        JUDGE_MEMO.clear()
        kinds = kinds | judge(command)
except TooMuch:
    kinds = None  # 判定しきれなかった。破壊的操作を含むものとして止める
# 親は子の確認画面に応答できず、子が止まっていることも分からないので、子には ask を返さない。
# is_child は FORCE より先に見る: FORCE=ask が残ったセッションで子が起きても確認画面で止めないため。
# エピックの子のメイン（#2263）: epic-dispatch.sh が起こした別セッションの主の呼び出し。NO_ASK の印と
# EPIC_DISPATCH_PARENT_EPIC の両方があり、マーカー付き役でないもの。NO_ASK だけの主（flatmate の burn の子など）は含めない。
# 親がこのセッションの拒否の記録に専用オプションで許可を書けるようにし、自分で書く分かりやすい経路と置き場所の名指しは子と同じく止める
_no_ask_env = (os.environ.get("DEV_WORKFLOW_GIT_GUARD_NO_ASK") or "").strip()
parent_epic = (os.environ.get("EPIC_DISPATCH_PARENT_EPIC") or "").strip()
is_epic_main = not is_child and not is_role and _no_ask_env not in ("", "0") and parent_epic != ""
# 拒否の記録・許可・key に使う agent_id。エピックの子のメインは空文字（payload に agent_id が無い・null でも空にそろえる）
rec_agent_id = agent_id if is_child else ""
def reads_only(cmd):
    """単純コマンドが読むか表示するだけか。sed・git・rg は、読むだけだと分かっている引数だけのときに限る。"""
    head, args = cmd[0], cmd[1:]
    if head in READ_ONLY:
        return True
    if head == "sed":
        return (len(args) >= 2 and args[0] == "-n" and SED_PRINT.fullmatch(args[1]) is not None
                and not any(a.startswith("-") or READ_EXPANDS.search(a) for a in args[2:]))
    if head == "git":
        i = 0
        while i < len(args) and args[i] in ("-C", "--no-pager", "-P"):
            if args[i] == "-C":
                i += 1
                if i >= len(args) or READ_EXPANDS.search(args[i]):
                    return False
            i += 1
        if i >= len(args):
            return False
        head, args = "git " + args[i], args[i + 1:]
    return head in READ_ARGS and known_args(args, *READ_ARGS[head])


def known_args(args, flags, valued, cluster, longs, long_valued):
    """args のオプションがすべて表にあるか。-- の後ろは調べない（パスか検索語。中の置換は字句読みが別に渡す）。"""
    i = 0
    while i < len(args):
        a = args[i]
        i += 1
        if READ_EXPANDS.search(a):
            return False
        if a == "--":
            return True
        if not a.startswith("-") or a == "-":
            continue
        if a.startswith("--"):
            name, eq, _ = a.partition("=")
            if name not in (long_valued if eq else longs):
                return False
            continue
        body = a[1:]
        if re.fullmatch("[0-9]+", body) or body in flags:
            continue
        j = 0
        while cluster and j < len(body) and body[j] in flags:
            j += 1
        if j == len(body):
            continue
        if body[j] not in valued:
            return False
        if j == len(body) - 1:  # 値は次の語。- で始まっていてもオプションではない（git grep -e -O…）
            if i >= len(args) or READ_EXPANDS.search(args[i]):
                return False
            i += 1
    return True


class Heads:
    """字句読みが読み終えた単純コマンドが、すべて読むか表示するだけ（reads_only）かだけを持つ。"""

    def __init__(self):
        self.ok = True

    def append(self, cmd):
        if not reads_only(cmd):
            self.ok = False


def read_only(s, depth=0):
    """s のすべての単純コマンド（$(...) の中・ヒアドキュメントの引用されていない本文の中の $(...) を含む。
    バッククォートの中身は読み直す）が読むか表示するだけ（reads_only）か。読み切れない（引用符が閉じていない・
    入れ子が深すぎる）なら偽。仕事量は judge と共有し、上限を超えたら TooMuch が上がる。"""
    if depth > 8:
        return False
    s = str(s)  # 読み済みの置換の控えは使わない（控えで飛ばすと、中の単純コマンドを見ない）
    charge(len(s))
    heads = Heads()
    try:
        _, subs, _, _ = run(lex(s, cmds=heads))
    except Unclosed:
        return False
    return heads.ok and all(read_only(inner, depth + 1) for inner in subs)


# 子のコマンド文字列に許可を書くスクリプトの名前があれば、書き方（シェル経由・-c の中・BASH_ENV の設定など）を
# 問わず permit-self として止め、許可も使わない。ただしコマンドが読むか表示するだけのコマンドだけでできていれば
# 止めない（読み切れなければ止める側）。主の呼び出しは止めない
# 字句読みが bash と違う読み方をする構文（$'..' の中の \' ・算術 $((..)) / ((..)) / for ((..)) / $[..] の中の << ・
# ${..} の中の引用と置換）を含むコマンドには例外をかけない。読み違えると、実行される位置の名前を引用符の中や本文と読み、
# 例外で通してしまう（字句読みの関数は変えない）。(( は $(( を含む。ここに並べるのは、食い違うと分かっていて、ふつうの
# 作業でも出やすい構文だけ（extglob・case・[[ などは並べない。この判定はセキュリティの境界ではなく、差を突く子は今の規則
# でも名前を引用符で割れば届く）
LEX_DIFFERS = ("$'", "((", "$[", "${")
# エピックの子のメインは専用オプションも含むときだけ（オプションの無い呼び出しは自分のサブエージェントへの許可なので止めない）
self_permit = PERMIT_NAME in command and (is_child or is_role or (is_epic_main and EPIC_MAIN_OPTION in command))
if self_permit and kinds is not None and not any(t in command for t in LEX_DIFFERS):
    try:
        self_permit = not read_only(command)
    except TooMuch:
        pass  # 判定しきれなかった。止める側に倒す
if self_permit and kinds is not None:
    kinds.add("permit-self")
# 子のコマンド文字列に許可の置き場所の 2 つの名前が両方あれば permit-store として止める。kinds が None（判定しきれなかった）
# でも当たったことを覚えておき、拒否の記録を書かず許可も使わない。主の呼び出しは止めない
permit_store = (is_child or is_role or is_epic_main) and all(n in command for n in STORE_NAMES)
if permit_store and kinds is not None:
    kinds.add("permit-store")
# permit-store のほかに当たった種類（破壊的 git 操作・判定しきれなかったもの・permit-self）があるか。無ければ回数を数えない
other_kinds = kinds is None or bool(kinds - {"permit-store"})
if kinds is not None and not kinds:
    sys.exit(0)


def count_child_deny(common, base, agent_id):
    """この子（session_id と agent_id の組）への拒否の回数を 1 足して返す。数えられなければ、知らせて 1。
    base は確かめを満たした <base>。回数のファイルは共通ファイルの関数で symlink を辿らずに読み、一時ファイルからの
    rename で置く（symlink なら読めないものとして 1 回目に扱い、先を書き換えない）。<base> は作らない。"""
    session_id = payload.get("session_id")
    if not isinstance(session_id, str):
        session_id = ""
    f = os.path.join(base, hashlib.sha256((session_id + "\0" + agent_id).encode("utf-8", "surrogatepass")).hexdigest())
    try:
        n = common["read_int_nofollow"](f)
        if n < 0:
            raise ValueError("%s の回数が負（%d）" % (f, n))
    except FileNotFoundError:
        n = 0  # 1 回目
    except Exception as e:
        failed("子への拒否の回数。読めないので 1 回目として数え直す", e)
        n = 0
    n += 1
    try:
        common["write_text_atomic"](f, str(n))
    except Exception as e:
        failed("子への拒否の回数。書けないので 1 回目として扱う", e)
        return 1
    return n


def str_field(name):
    v = payload.get(name)
    return v if isinstance(v, str) else ""


def load_common():
    """共通ファイル（git-guard-scratchpad.py）を取り込む。読めない・取り込めないときは、知らせて None（判定を満たさない側）。"""
    path = sys.argv[1] if len(sys.argv) > 1 else ""
    what = "許可の確かめと拒否の記録。git-guard-scratchpad.py を使えない"
    try:
        with open(path, encoding="utf-8") as fh:
            src = fh.read()
        ns = {"__name__": "git_guard_scratchpad"}
        exec(compile(src, path, "exec"), ns)
        for name in ("key_of", "check", "append_log", "write_json_atomic", "check_base", "read_json_nofollow",
                     "read_int_nofollow", "write_text_atomic"):
            if not callable(ns.get(name)):
                failed(what, "%s が無い" % name)
                return None
        return ns
    except Exception as e:
        failed(what, e)
        return None


def log_event(common, base, entry):
    try:
        common["append_log"](base, entry)
    except Exception as e:
        failed("許可の使用や期限切れの記録。permit-log.jsonl に書けない", e)  # 記録の失敗で判定を変えない


def use_permit(common, base, key):
    """一致する許可があり、使う時点の一時領域の判定も満たせば "allow"。行き先を確かめられずに捨てたら
    "unverified"。許可が無い・一致しない・期限切れなら None。取った許可は必ず消す。許可のファイルがあるのに
    取り出せない・中身が許可の形でないときは、知らせて None（無いことと期限切れは知らせない）。"""
    what = "親の許可の確かめ。許可のファイルを使えないので、許可が無いものとして扱う"
    path = os.path.join(base, "permits", key + ".json")
    taken = "%s.taken.%d" % (path, os.getpid())
    try:
        os.rename(path, taken)  # rename に成功した 1 つの呼び出しだけが使える（並列で 2 回使われない）
    except FileNotFoundError:
        return None  # 親が許可を書いていない
    except OSError as e:
        failed(what, e)
        return None
    try:
        p = common["read_json_nofollow"](taken)  # symlink なら読めないものとして消す（先は読まない）
        if not isinstance(p, dict):
            raise ValueError("JSON のオブジェクトでない")
    except Exception as e:
        failed(what, e)
        p = None
    finally:
        try:
            os.unlink(taken)
        except OSError:
            pass
    if p is None:
        return None
    vals = {"session_id": session_id, "agent_id": rec_agent_id, "cwd": cwd, "command": command}
    differ = [k for k, v in vals.items() if p.get(k) != v]
    if differ:  # ファイル名はこの 4 つの値から決まるので、違えば中身が壊れている
        failed(what, "中身がこの操作の値と違う: " + "・".join(differ))
        return None
    exp = p.get("expires_at")
    entry = dict(vals, key=key)
    if not isinstance(exp, (int, float)) or isinstance(exp, bool):
        failed(what, "期限（expires_at）が数でない")
    if not isinstance(exp, (int, float)) or isinstance(exp, bool) or exp <= time.time():
        log_event(common, base, dict(entry, event="expired", expires_at=exp))
        return None
    try:
        err, sp, repos = common["check"](session_id, cwd, command)
    except Exception as e:
        failed("許可の確かめ。一時領域の判定が失敗した", e)
        err, sp, repos = "一時領域の判定が失敗した: %s" % e, None, None
    if err:
        log_event(common, base, dict(entry, event="rejected", error=err))
        return ("unverified", err)
    log_event(common, base, dict(entry, event="use", scratchpad=sp, repos=repos, reason=p.get("reason")))
    return ("allow", None)


def write_record(common, base, key):
    """拒否の記録を <base>/denied/<key>.json に書き、パスを返す。書けなければ、知らせて None。"""
    path = os.path.join(base, "denied", key + ".json")
    rec = {"session_id": session_id, "agent_id": rec_agent_id, "cwd": cwd, "command": command,
           "kinds": sorted(kinds) if kinds is not None else ["undecidable"], "time": int(time.time())}
    if is_epic_main:
        # 許可を書くスクリプトが専用オプションで受け付ける印（#2263）
        rec["epic_child_main"] = True
        rec["parent_epic"] = parent_epic
    try:
        common["write_json_atomic"](path, rec)
    except Exception as e:
        failed("拒否の記録。書けないので親は許可を書けない", e)
        return None
    return path


session_id, cwd = str_field("session_id"), str_field("cwd")
guard_base = os.path.join(os.environ.get("TMPDIR") or "/tmp", "dev-workflow-git-guard")

# --- ジョブに渡したリポジトリへの操作を通す（#2015。flatmate の job-run.sh start-child と共有する取り決め） ---
# DEV_WORKFLOW_GIT_GUARD_GRANTED_REPOS（空白 1 つ区切りの owner/name）と _GRANTED_WORKDIR（絶対パス 1 つ）が
# 両方あり、見つかった破壊的操作がすべて GRANT_KINDS に入り、操作ごとに作業ツリーの根と共通の git ディレクトリの
# realpath が置き場より下にあり、origin（push は行き先の全 URL）を正規化した名前が一覧にあるときだけ、何も出さずに
# 通す（allow は返さず、ふつうの権限判定に任せる）。1 つでも決められなければ通さず、今までの判定に進む。
# マーカー付き役には効かせない。NO_ASK・UNATTENDED・FORCE・子の拒否（許可の使用・回数・記録）より先に決める。
GRANT_KINDS = {"checkout", "restore", "reset", "clean", "push-main", "push-force", "branch"}
# 行き先のブランチを refspec から決められない push の旗（#2056）
GRANT_PUSH_WHOLE = {"--all", "--mirror", "--branches"}
# 同じコマンドにあると、判定の時点と実行の時点で行き先や作業ツリーがずれうる git のサブコマンド
GRANT_REWRITE_SUBS = {"remote", "config", "clone", "init", "worktree", "submodule"}
# 入れ子（置換・バッククォート・プロセス置換）の中の操作は決められないものとして扱う。
# $'…' は字句読みがエスケープを解かないので、字面とシェルの展開がずれる（$'\x2e\x2e/v' は ../v）
GRANT_NESTED = ("$(", "`", "<(", ">(", "$'")
# 作業ディレクトリを変える語（chdir は zsh の cd と同じ組み込み）。単純コマンドのどこにあっても止める
# （zsh の repeat 1 cd /x・noglob cd /x・{ true } always { cd /x }・if [[ … ]] cd /x のように先頭以外に来る）
GRANT_CWD_CMDS = {"cd", "pushd", "popd", "chdir"}
# 単純コマンドのどこにあっても止める語（中身を読めない eval・trap と、後ろの語を数で読み分けられない zsh の構文）
GRANT_STOP_WORDS = {"eval", "trap", "repeat", "always", "function"}
# 同じコマンド行でシェルの環境を書き換えるもの（export GIT_DIR=… のあとの git は、判定した作業ツリーと違う所で動く）
# 変数に値を読み込む組み込み（read HOME・printf -v HOME・zsh の integer HOME=1 など）も同じ扱いにする
GRANT_ENV_CMDS = {"export", "declare", "typeset", "set", "source", ".", "readonly", "local", "unset",
                  "read", "mapfile", "readarray", "getopts", "let", "vared", "zparseopts", "integer", "float",
                  # 後の git の解決や挙動を変える組み込み（alias git=…・hash -p /x git・setopt autocd など）
                  "alias", "unalias", "hash", "setopt", "unsetopt", "shopt", "emulate", "enable", "disable",
                  "functions", "autoload", "zmodload"}
# -v で変数に書き込む出力の組み込み（bash の printf -v、zsh の print -v / printf -v）
GRANT_PRINT_CMDS = {"printf", "print"}
# hook 自身の環境にあっても行き先・設定を変えない git の変数。これ以外の GIT_* があれば決められないとして止める
# （外して判定すると、同じ環境で動く実行の時点の行き先とずれる）
GRANT_SAFE_GIT_ENV = {"GIT_EDITOR", "GIT_SEQUENCE_EDITOR", "GIT_PAGER", "GIT_TERMINAL_PROMPT"}
# -C の値と push の行き先の語に、実行の時点でシェルが展開しうる文字があれば、字面で判定した行き先とずれる
GRANT_EXPAND_CHARS = set("$*?[{`")
# 出力のリダイレクト。記述子の複製（2>&1）と /dev/null への捨ては除いて数える
# 複製は行き先の語全体が数字か - のときだけ（>&1x や 2>&1.git はファイルへの書き込みになる。>>& は bash の文法に無い）
GRANT_REDIRECT_OK = re.compile(r"[0-9]*>&(?:[0-9]+|-)(?=$|[\s;&|)])|[0-9]*>>?\s*/dev/null(?=$|[\s;&|)])")
# 単純コマンドの先頭に来る予約語。読み飛ばしてから先頭の語を見る（{ cd /x; } や then cd /x の cd を見落とさない）
GRANT_RESERVED = {"{", "}", "!", "if", "then", "elif", "else", "fi", "do", "done", "while", "until", "case", "esac",
                  "for", "select", "in",
                  # zsh の予約語と前置きの修飾子
                  "repeat", "always", "foreach", "end", "coproc", "noglob", "nocorrect"}
# 許可の経路で、破壊的操作の前に置いてよいコマンド（#2330）。同じ行のほかのコマンドは、hook が判定したあとで symlink・
# .git・作業ディレクトリを変えうる（ln -sfn /x link; git -C link …）。変えるものを数え上げずに、変えないものだけを並べる。
# パス付きの語・代入が前に付いたコマンド・この一覧と git のほかは「一覧に無いコマンド」
GRANT_QUIET = {"true", "false", ":", "echo", "printf", "print", "pwd", "test", "sleep", "date", "ls", "cat", "head",
               "tail", "wc", "grep", "egrep", "fgrep", "cut"}
# grant_runner_ok が真のときだけ一覧に入るもの（package.json のスクリプトの中身がする書き換えは守らない）
GRANT_RUNNERS = {"npm", "pnpm", "yarn"}
# 予約語のうち、続く語を変数に代入するもの（for HOME in /x・coproc HOME { … }）。読み飛ばさずに止める
GRANT_LOOP_WORDS = {"for", "select", "foreach", "coproc"}
# 許可の経路だけの代入の判定。+= も代入にする（HOME+=/x）。判定本体の ASSIGN は変えない
GRANT_ASSIGN = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*\+?=")
# 引用の外に書いてよい文字。これ以外（$ ` \ ( ) [ ] * ? < > ' " と単独でない { } !）が 1 つでもあれば止める。
# 危ない書き方を数え上げずに通す側を小さく数え上げる（zsh の {cd /x}・&!cd・*(e:…:)・$[…] などを個別に追わない）
GRANT_SAFE_CHARS = set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789 \t\n_./:@%+,-=~^#;&|")
# { } ! は単独の語（予約語）のときと、git の @{…}（HEAD@{1}・@{-1}・@{upstream}）のときだけ通す
# （, と .. は波括弧の展開になるので入れない）
GRANT_REFLOG = re.compile(r"@\{(?:[A-Za-z0-9_:+-]|\.(?!\.))*\}")
GRANT_WORD_SPLIT = re.compile(r"[ \t\n;&|]+")
REPO_NAME = re.compile(r"^[a-z0-9-]+/[a-z0-9._-]+$")
GITHUB_PREFIXES = ("https://github.com/", "git@github.com:", "ssh://git@github.com/")


class Undecided(Exception):
    """通すかを決められない。今までの判定に進む。"""


def normalize_repo(url):
    """github.com の URL を owner/name にする。当たらなければ None。"""
    u = url.strip().lower()
    for prefix in GITHUB_PREFIXES:
        if u.startswith(prefix):
            rest = u[len(prefix):]
            break
    else:
        return None
    if rest.endswith("/"):
        rest = rest[:-1]
    if rest.endswith(".git"):
        rest = rest[:-4]
    return rest if REPO_NAME.match(rest) else None


def grant_git(d, *args):
    """git の行き先と設定を変える環境変数を外して git -C d を呼ぶ。(終了コード, 行の並び)。起動できなければ Undecided。"""
    import subprocess
    env = {k: v for k, v in os.environ.items() if not k.startswith("GIT_")}
    try:
        p = subprocess.run(["git", "-C", d] + list(args), stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                           stderr=subprocess.DEVNULL, env=env, timeout=10, universal_newlines=True)
    except Exception:
        raise Undecided()
    return p.returncode, [line for line in p.stdout.splitlines() if line]


def grant_runner_ok(args):
    """npm・pnpm・yarn の引数が、タスク名の決まる test [語…] か run <タスク名> [語…] か。run env は package.json に無い
    コマンドを走らせ、npm はオプションをどこに書いても読む（--script-shell=<パス>）ので、-- より前のオプションも外す。"""
    if args[:1] == ["run"]:
        args = args[1:]
        if not args or args[0] == "env":
            return False
    elif args[:1] != ["test"]:
        return False
    # args の先頭はタスク名。-- はタスク名の後ろでだけ区切りと読む（run -- env はタスク名が - で始まる形）
    end = args.index("--", 1) if "--" in args[1:] else len(args)
    return not any(w.startswith("-") or READ_EXPANDS.search(w) for w in args[:end])


class GrantOps:
    """字句読みが読み終えた単純コマンドから、破壊的 git 操作を (種類, -C の並び, サブコマンド, 残りの引数) で集める。"""

    def __init__(self):
        self.ops = []
        # 読んだ単純コマンドごとの git のサブコマンド（git 以外のコマンドとサブコマンドの無い git は None）。
        # force の付く push は、行の単純コマンドがすべて git push のときだけ通す（#2056）
        self.subs = []
        self.reserved = False  # 予約語か関数定義があったか（繰り返しでは、後ろのコマンドが先に走りうる）
        self.unlisted = False  # 一覧に無いコマンドがあったか
        self.unlisted_before_op = False  # 最後の破壊的操作までに、一覧に無いコマンドがあったか

    def append(self, cmd):
        # cd 系・eval・trap は単純コマンドのどこにあっても止める（zsh の構文では先頭以外に来る）。
        # zsh の repeat・always・function も語があれば止める。後ろの語のどれが先頭の語かを読み分けない
        # （repeat N の回数・function -T f のオプションと名前・function f g の 2 つ目以降の名前・} のあとの always）
        if any(w in GRANT_CWD_CMDS or w in GRANT_STOP_WORDS for w in cmd):
            raise Undecided()
        i = 0
        while i < len(cmd) and GRANT_ASSIGN.match(cmd[i]):
            i += 1
        if i >= len(cmd):
            if i > 0:
                raise Undecided()  # 代入だけの単純コマンド（GIT_DIR=/x; git …）
            return
        assigned = i
        while i < len(cmd) and (cmd[i] in GRANT_RESERVED or cmd[i].endswith("()")):
            if cmd[i] in GRANT_LOOP_WORDS:
                raise Undecided()  # ループの変数・coproc の名前への代入（for HOME in /x）
            i += 1
        if i < len(cmd) and cmd[i] == "()":
            i += 1
        if i > assigned:
            self.reserved = True
        if i >= len(cmd):
            return
        if all(GRANT_ASSIGN.match(w) for w in cmd[i:]):
            raise Undecided()  # 予約語や関数定義のあとの代入だけの単純コマンド（{ HOME=/x; }）
        # 判定する語の後ろに波括弧があれば止める。zsh の if { true } git …・while { true } { export … } のように、
        # 波括弧の後ろに別のコマンドが続く（語にくっついた {true} や true} は grant_safe_chars が先に止める）
        if any(w in ("{", "}") for w in cmd[i + 1:]):
            raise Undecided()
        head = cmd[i]
        base = os.path.basename(head)
        # trap は今のシェルで後からコードを走らせる（trap 'cd /x' DEBUG）。eval と同じく中身を読めない
        if (head in WRAPPERS or base in SHELLS or head in ("eval", "trap") or head in GRANT_CWD_CMDS
                or head in GRANT_ENV_CMDS
                or (base in GRANT_PRINT_CMDS and any(w.startswith("-") and not w.startswith("--") and "v" in w
                                                     for w in cmd[i + 1:]))):
            raise Undecided()
        if assigned or not (head == "git" or head in GRANT_QUIET
                            or (head in GRANT_RUNNERS and grant_runner_ok(cmd[i + 1:]))):
            self.unlisted = True
        if base != "git":
            self.subs.append(None)
            return
        if i > 0:
            raise Undecided()  # GIT_DIR= などの代入を前に置いた git
        args = cmd[i + 1:]
        dirs, j = [], 0
        while j < len(args) and args[j].startswith("-"):
            if args[j] == "-C" and j + 1 < len(args):
                if grant_expands(args[j + 1]):
                    raise Undecided()
                dirs.append(args[j + 1])
                j += 2
                continue
            raise Undecided()  # -C 以外の大域オプション
        if j >= len(args):
            self.subs.append(None)
            return
        sub = args[j]
        self.subs.append(sub)
        if sub in GRANT_REWRITE_SUBS:
            raise Undecided()
        k = judge_git(args)
        if not k:
            return
        if not k <= GRANT_KINDS:
            raise Undecided()
        self.unlisted_before_op = self.unlisted
        self.ops.append((k, dirs, sub, args[j + 1:]))


def grant_expands(word):
    """実行の時点でシェルが展開しうる語か（$・先頭の ~・* ? [ {・バッククォート）。"""
    return word.startswith("~") or any(ch in GRANT_EXPAND_CHARS for ch in word)


def grant_under(wd, p):
    return p != wd and os.path.commonpath([wd, p]) == wd


def grant_urls(root, sub, rest):
    """操作の行き先の URL の並び。手元の操作は origin、push は書いた remote 名か URL。"""
    if sub != "push":
        rc, out = grant_git(root, "remote", "get-url", "origin")
        if rc != 0:
            raise Undecided()
        return out
    longs, _, positional = parse_opts("push", rest)
    if "--repo" in longs or not positional:
        raise Undecided()
    target = positional[0]
    if grant_expands(target):
        raise Undecided()
    rc, remotes = grant_git(root, "remote")
    if rc != 0:
        raise Undecided()
    if target in remotes:
        # mirror の remote への push は、force の旗や + の有無によらず全部の ref を強制で揃える（#2056）
        rc, mirror = grant_git(root, "config", "--get", "--type=bool", "remote." + target + ".mirror")
        if rc not in (0, 1) or (mirror and mirror[-1] != "false"):
            raise Undecided()
        rc, out = grant_git(root, "remote", "get-url", "--push", "--all", target)
        if rc != 0:
            raise Undecided()
        return out
    # URL を直接書いた push。insteadOf で書き換わるなら行き先を決められない
    rc, out = grant_git(root, "config", "--get-regexp", r"^url\..*\.(push)?insteadof$")
    if rc != 1:
        raise Undecided()
    return [target]


def grant_force_ok(root, rest):
    """force の付く push を通してよいか（#2056）。force の付く refspec の行き先が main・master・既定のブランチなら偽、
    行き先を決められなければ Undecided。既定のブランチは手元の refs/remotes/<remote>/HEAD だけで決める。"""
    longs, short_set, positional = parse_opts("push", rest)
    if longs & GRANT_PUSH_WHOLE or len(positional) < 2:
        raise Undecided()  # --all / --mirror / --branches、refspec を書かない push（引数なしの --tags を含む）
    remote, refs = positional[0], positional[1:]
    rc, remotes = grant_git(root, "remote")
    if rc != 0 or remote not in remotes:
        raise Undecided()  # URL への push
    # サブモジュールの push（行き先がこのコマンドの語から見えない）。コマンドは最後の指定が効く
    opt_end = rest.index("--") if "--" in rest else len(rest)
    recurse = None
    for a in rest[:opt_end]:
        name = a.split("=", 1)[0]
        if name == "--no-recurse-submodules":
            recurse = "no"
        elif len(name) >= len("--recu") and "--recurse-submodules".startswith(name):
            recurse = a.split("=", 1)[1].lower() if "=" in a else ""
    if recurse is not None and recurse != "no":
        raise Undecided()
    for key in ("push.recurseSubmodules", "push.default"):
        rc, out = grant_git(root, "config", "--get", key)
        if rc not in (0, 1):
            raise Undecided()
        value = out[-1].lower() if out else ""
        if key == "push.recurseSubmodules" and value not in ("", "no"):
            raise Undecided()
        if key == "push.default" and value in ("upstream", "tracking"):
            raise Undecided()  # 元だけで書いたブランチ名の行き先が upstream に読み替わりうる
    rc, out = grant_git(root, "config", "--get", "--type=bool", "submodule.recurse")
    if rc not in (0, 1) or (out and out[-1] == "true"):
        raise Undecided()
    rc, _ = grant_git(root, "config", "--get-all", "remote." + remote + ".push")
    if rc != 1:
        raise Undecided()  # remote.<名前>.push は元だけの refspec の行き先を読み替える
    # push 用の URL の全部が、fetch 用の URL（remote の 1 つ目の url）と同じリポジトリを指すこと
    rc, fetch = grant_git(root, "remote", "get-url", remote)
    rc2, pushes = grant_git(root, "remote", "get-url", "--push", "--all", remote)
    if rc != 0 or rc2 != 0 or not fetch or not pushes:
        raise Undecided()
    name = normalize_repo(fetch[0])
    if name is None or any(normalize_repo(u) != name for u in pushes):
        raise Undecided()
    rc, out = grant_git(root, "symbolic-ref", "refs/remotes/" + remote + "/HEAD")
    prefix = "refs/remotes/" + remote + "/"
    if rc != 0 or len(out) != 1 or not out[0].startswith(prefix) or out[0] == prefix:
        raise Undecided()
    protected = {"main", "master", out[0][len(prefix):]}
    all_force = "--force" in longs or "--force-with-lease" in longs or "f" in short_set
    for ref in refs:
        plus = ref.startswith("+")
        if not (all_force or plus):
            continue
        if plus:
            ref = ref[1:]
        resolved = None
        if "*" in ref:
            raise Undecided()
        if ":" in ref:
            src, dst = ref.split(":", 1)
            if not dst or dst == "HEAD" or ":" in dst:
                raise Undecided()
        elif ref == "HEAD":
            rc, out = grant_git(root, "symbolic-ref", "--short", "HEAD")
            if rc != 0 or len(out) != 1:
                raise Undecided()  # detached HEAD
            dst = out[0]
        elif not ref or ref == "@" or any(c in ref for c in "@~^{}"):
            raise Undecided()  # 元が式で、行き先の名前を決められない
        else:
            dst = ref
            # 元だけの名前が symbolic ref なら git は読み替えた先を行き先にする（refs/heads/alias -> main、
            # refs/remotes/foo/HEAD、大小を区別しない FS の head）。読み替えた先の名前でも比べる
            rc, out = grant_git(root, "rev-parse", "--symbolic-full-name", ref)
            if rc == 0 and len(out) == 1 and out[0].startswith("refs/"):
                resolved = out[0]
        names = {dst}
        if resolved:
            names.add(resolved)
        for strip in ("refs/heads/", "heads/"):
            names |= {n[len(strip):] for n in names if n.startswith(strip)}
        if names & protected:
            return False
    return True


def grant_safe_chars(s):
    """引用の外に安全な文字しか無いか。単一引用は除き、二重引用は中に $ ` \\ が無いときだけ除く（除いた所は英字 1 文字に
    する。{"cd" を {q にして、波括弧が語にくっついていることを失わない）。リダイレクトの複製と /dev/null への捨ては除いて見る。"""
    out, i = [], 0
    while i < len(s):
        ch = s[i]
        if ch in "'\"":
            j = s.find(ch, i + 1)
            if j < 0:
                return False
            if ch == '"' and any(c in s[i + 1:j] for c in "$`\\"):
                return False
            out.append("q")
            i = j + 1
            continue
        out.append(ch)
        i += 1
    rest = GRANT_REDIRECT_OK.sub(" ", "".join(out))
    for word in GRANT_WORD_SPLIT.split(rest):
        if word in ("{", "}", "!"):
            continue
        if any(c not in GRANT_SAFE_CHARS for c in GRANT_REFLOG.sub("@", word)):
            return False
    return True


def grant_unordered(command):
    """パイプか背景実行の字面があるか。&& と || と、記述子の複製の & は除く（引用の中の | と & も当たる）。
    取り除いた跡は空白にする（詰めると、& 2>&1 & の 2 つの & が && に見える）。"""
    rest = GRANT_REDIRECT_OK.sub(" ", command).replace("&&", " ").replace("||", " ")
    return "|" in rest or "&" in rest


def granted():
    raw_repos = os.environ.get("DEV_WORKFLOW_GIT_GUARD_GRANTED_REPOS") or ""
    raw_wd = os.environ.get("DEV_WORKFLOW_GIT_GUARD_GRANTED_WORKDIR") or ""
    if not raw_repos or not raw_wd:
        return False
    if is_role or kinds is None or not kinds or not kinds <= GRANT_KINDS:
        return False
    repos = {e for e in raw_repos.split(" ") if REPO_NAME.match(e)}
    if not repos or not os.path.isabs(raw_wd) or not os.path.isdir(raw_wd):
        return False
    if not cwd or not os.path.isabs(cwd) or any(t in command for t in GRANT_NESTED):
        return False
    if any(k.startswith("GIT_") and k not in GRANT_SAFE_GIT_ENV for k in os.environ):
        return False
    if ">" in GRANT_REDIRECT_OK.sub("", command):
        return False  # 出力のリダイレクト（.git/config などを同じ行で書き換えうる）。引用の中の > でも止める側に倒す
    if not grant_safe_chars(command):
        return False
    wd = os.path.realpath(raw_wd)
    try:
        collector = GrantOps()
        run(lex(command, cmds=collector))
        # 一覧に無いコマンドは、書いた順に走る行の最後の破壊的操作より後ろにだけ置ける
        if collector.unlisted_before_op or (collector.unlisted and (collector.reserved or grant_unordered(command))):
            return False
        found = set()
        for k, _, _, _ in collector.ops:
            found |= k
        if found != kinds:
            return False  # 読んだ操作と判定した種類が食い違う
        if "push-force" in found and any(x != "push" for x in collector.subs):
            # git push 以外のコマンドが同じ行にあれば、HEAD・ブランチ・ref や .git の下を判定の後に書き換えうるので、
            # force の行き先を決められない（git の他のサブコマンド・git 以外のコマンド・git- で始まるものを数え上げない）
            return False
        for k, dirs, sub, rest in collector.ops:
            d = cwd
            for x in dirs:
                d = os.path.join(d, x)
            rc, out = grant_git(d, "rev-parse", "--path-format=absolute", "--show-toplevel", "--git-common-dir")
            if rc != 0 or len(out) != 2:
                return False
            root, common_dir = os.path.realpath(out[0]), os.path.realpath(out[1])
            if not grant_under(wd, root) or not grant_under(wd, common_dir):
                return False
            urls = grant_urls(root, sub, rest)
            if not urls or any(normalize_repo(u) not in repos for u in urls):
                return False
            if sub == "push" and "push-force" in k and not grant_force_ok(root, rest):
                return False
    except (Undecided, Unclosed, TooMuch):
        return False
    return True


if granted():
    sys.exit(0)

# 画面を見ている人のいないセッションの印（spec「確認画面が出るモードでだけ ask を返す」）。子の判定のあと、
# NO_ASK を UNATTENDED より先に、両方とも FORCE より先に見る: FORCE=ask が残った住人のセッションで確認画面を出して止まらないため。
# 空か 0 以外はすべて印ありにする（付け損ねた値で確認画面に戻らず、止めすぎる向きにだけ外れる）。
no_ask_mark = (os.environ.get("DEV_WORKFLOW_GIT_GUARD_NO_ASK") or "").strip()
is_no_ask = not is_child and no_ask_mark not in ("", "0")
unattended_mark = (os.environ.get("DEV_WORKFLOW_UNATTENDED") or "").strip()
is_unattended = not is_child and unattended_mark not in ("", "0")

deny_count = 0
record_path = None
unverified = None
base_err = None
if is_role:
    decision = "deny"
elif (is_child or is_epic_main) and permit_store and not other_kinds:
    # 許可の置き場所を名指ししただけの拒否は、共通ファイルを読まず、<base> を作りも確かめもせず、回数も記録も触らない
    # （ルールを読み飛ばした子を 1 回で打ち切らない。記録があると親がこのコマンドの許可を書けてしまう）
    decision = "deny"
elif is_child or is_epic_main:
    # エピックの子のメイン（#2263）も、許可の使用と拒否の記録は子と同じ。agent_id は空、回数は数えない（continue: false も返さない）
    decision = "deny"
    # 共通ファイルは子の破壊的操作を見つけたときだけ読む（主の呼び出しと、破壊的操作の無い呼び出しでは読まない）。
    # 読めなければ key を出せず <base> も確かめられないので、許可を探さず、拒否の記録も書かず、回数も数えずに deny だけを返す
    common = load_common()
    key = common["key_of"](session_id, rec_agent_id, cwd, command) if common else None
    # <base> は許可を使う前に確かめる。満たさなければ許可を探さず、記録も回数も書かない（spec「<base> を確かめられない
    # 子の呼び出しには deny だけを返す」）。主の呼び出しはここを通らないので <base> を作りも確かめもしない
    if common:
        try:
            base_err = common["check_base"](guard_base)
        except Exception as e:
            base_err = "確かめが失敗した（%s）" % e
    usable = bool(common) and not base_err
    used = None
    if key and usable and not self_permit and not permit_store:
        used = use_permit(common, guard_base, key)
    if used and used[0] == "allow":
        emit({"hookSpecificOutput": {
            "hookEventName": "PreToolUse", "permissionDecision": "allow",
            "permissionDecisionReason": ("[dev-workflow git-destructive-guard] 親が書いた許可に一致したので、"
                                         "このコマンドをこの 1 回だけ通す。")}})
        sys.exit(0)
    if used:
        unverified = used[1]
    if usable:
        if is_child:
            deny_count = count_child_deny(common, guard_base, agent_id)
        if key and not permit_store:
            record_path = write_record(common, guard_base, key)
elif is_no_ask or is_unattended:
    decision = "deny"
else:
    forced = (os.environ.get("DEV_WORKFLOW_GIT_GUARD_FORCE") or "").strip()
    if forced in ("ask", "deny"):
        decision = forced
    else:
        decision = "ask" if payload.get("permission_mode") in ("default", "acceptEdits", "plan", "bypassPermissions") else "deny"

if kinds is None:
    head = ("[dev-workflow git-destructive-guard] git を含むコマンドの入れ子（bash -c / eval / $(...) の重なり）が"
            "深すぎて、破壊的 git 操作を含むかどうかを判定しきれなかった。含むものとして扱う。"
            "規範の正本は rules/destructive-git-guard.md（破壊的操作は例外なく事前承認）。")
else:
    found = "、".join(LABELS[k] for k in ORDER if k in kinds)
    head = ("[dev-workflow git-destructive-guard] 破壊的 git 操作を検出した: " + found + "。"
            "規範の正本は rules/destructive-git-guard.md（破壊的操作は例外なく事前承認）。")
if is_role:
    body = ("このコマンドは実行されない。打ち直さず、別の書き方も試さないこと。"
            "コマンド全文・対象のパス・必要な理由を本体に返す。承認後は主が実行する。"
            "この役に許可を渡して再実行させない。")
elif is_child or is_epic_main:
    if is_child:
        # 子には主向けの案内（確認画面・! を付けて打つ）を書かない。主に上げるのは親の役目
        body = ("このコマンドは実行されない。打ち直さず、別の書き方も試さないこと。scratchpad の検証用 repo を"
                "戻したいだけなら、git で戻さず作り直す。それ以外は作業を止め、報告に、打ちたかったコマンドの全文・"
                "対象のパス・その対象を自分で作ったか（作ったなら、作ったコマンド）・なぜ要るか、を書いて親に返す。"
                "親の許可を受けられる打ち方の例は、変数を使わず実パスで単独のコマンドとして打つこと（変数や置換を含む形は親が許可を書けない）。")
    else:
        # エピックの子のメイン（#2263）。確認画面は親の見張りに見えないので出さず、承認を求めてターンを終えさせる。
        # 最終行の「状態: 主の返事待ち」を Stop hook（epic-child-state.sh）が記録し、親の wait --watch-stopped が拾う
        body = ("このコマンドは実行していない。このセッションはエピック " + parent_epic + " の子で、確認画面は出さない。"
                "scratchpad の検証用 repo を戻したいだけなら、git で戻さず作り直す。それ以外は、コマンドの全文・対象のパス・"
                "なぜ要るか・止まった理由（とこの下の拒否の記録のパス）を書いて承認を求め、最後の行に"
                "「状態: 主の返事待ち — <理由>」を書いてターンを終えること。親が許可を書いたと返したら、同じ場所で同じコマンドを"
                "そのまま 1 回だけ打ち直す。それ以外ではこのセッションで実行しない。"
                "親の許可を受けられる打ち方の例は、変数を使わず実パスで単独のコマンドとして打つこと（変数や置換を含む形は親が許可を書けない）。")
    if unverified:
        body = ("親が書いた許可はあるが行き先を確かめられないので、許可を使わずに捨てた（" + unverified + "）。"
                + body)
    if permit_store:
        # 2 つの名前を並べない（子が理由文を報告用のコマンドに写したとき、そのコマンドが止まらないようにする）
        body += ("このコマンドは許可の置き場所を名指しするコマンドなので、拒否の記録を作らない（親もこのコマンドの許可を"
                 "書けない）。親に返す報告にコマンドの全文を書く。")
    if record_path:
        body += "拒否の記録: " + record_path + " 。親に返す報告にこのパスを書く。"
    elif base_err:
        if permit_store:
            # 許可のフォルダのパスには 2 つの名前が並ぶので、言い換えてから理由文に入れる
            store_dir = os.path.join(guard_base, STORE_NAMES[1])
            for p in sorted({store_dir, os.path.realpath(store_dir)}, key=len, reverse=True):
                base_err = base_err.replace(p, "置き場所の下の許可のフォルダ")
        failed("許可の確かめと拒否の記録。置き場所 " + guard_base + " を確かめられない", base_err)
        body += ("拒否の記録を作れなかった（拒否の記録の置き場所 " + guard_base + " を確かめられない: " + base_err
                 + "）。親に返す報告にコマンドの全文を書き、この置き場所の問題も書く。")
    elif not permit_store:
        body += "拒否の記録を作れなかった。親に返す報告にコマンドの全文を書く。"
    if deny_count >= 2:
        body += "この子への拒否は 2 回目以降なので、直ちに作業を終えて親に返す。"
elif is_no_ask:
    body = ("このコマンドは実行していない。コマンドの全文・対象のパス・なぜ要るか・止まった理由を書いて"
            "オーナーに承認を求め、ターンを終えること。承認されたらオーナーが自分で実行する"
            "（承認後もこのセッションでは実行しない）。")
elif is_unattended:
    # 画面を見ている人がいないので、画面の操作や入力欄の ! の話を書かない。オーナーに届く経路はチャンネルだけ
    body = ("このコマンドは実行していない。このセッションの画面を見ている人はいないので、何を・なぜ・いつ実行するかを"
            "チャンネル（Discord など）でオーナーに伝えて承認を求め、承認されたらオーナーが自分で実行する"
            "（このセッションでは実行しない）。")
elif decision == "deny":
    body = ("このコマンドは実行していない。何を・なぜ・いつ実行するかを示して主に承認を求め、承認されたら"
            "主が自分で実行する（Claude Code の入力欄で ! を付けて打つか、自分の端末で）。")
else:
    body = ("主の確認画面を出している。承認されなければ実行せず、何を・なぜ実行するかを示して主に承認を求めること。"
            "確認画面が出ないセッション（claude -p など）ではこのコマンドは実行されないので、主に承認を求め、"
            "承認されたら主が自分で実行する（Claude Code の入力欄で ! を付けて打つか、自分の端末で）。")
tail = "言い換えたコマンドや別の書き方で再実行して、この確認を避けてはならない。"
if is_child:
    tail = ""
out = {"hookSpecificOutput": {"hookEventName": "PreToolUse",
                              "permissionDecision": decision,
                              "permissionDecisionReason": head + body + tail}}
if is_child and deny_count >= 2:
    # 子の中で continue: false を返すと子だけが終わり、親は続ける（実機で確認済み。
    # openspec/changes/archive/2026-10-19-subagent-git-guard-deny/design.md「実機確認の結果」）
    out["continue"] = False
    out["stopReason"] = ("[dev-workflow git-destructive-guard] 同じサブエージェントが破壊的 git 操作で 2 回以上"
                         "拒否されたので、この子の作業を打ち切った。")
emit(out)
PY
if [ -z "$PY_SRC" ]; then
  # 本体を読めなかった（ヒアドキュメントの一時ファイルを作れない等）。空の本体を python3 に渡すと
  # rc=0・無出力で終わって黙って通すので、渡さずに stderr で知らせる。
  echo "git-destructive-guard: 判定の本体を読めなかったため、判定していない" >&2
  exit 1
fi
# 共通の判定ファイル（git-guard-scratchpad.py）のパスを引数で渡す。-I なので本体からは自分の場所が分からない
# 終了コード 2 はコマンドを止めるので、失敗はどれも 1 にする
printf '%s' "$payload" | python3 -I -c "$PY_SRC" "$(dirname "$0")/git-guard-scratchpad.py" || exit 1
exit 0

#!/usr/bin/env bash
# 配っている法務の雛形を、引き渡し先のリポジトリの下書き置き場に写した状態を作る。
set -euo pipefail
src="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../templates/legal" && pwd)"
mkdir -p docs/legal-drafts app/legal
cp "$src"/*.md docs/legal-drafts/
echo '公開ページの置き場' > app/legal/README.txt

"""scratch repo が実行者のグローバル git 設定（commit の署名の強制・グローバルの hook）を継承して
落ちないように固定する（issue #147）。tests/lib/git-isolate.bash の Python 版。

commit する scratch repo を作るテストのモジュールが `from git_isolate import setUpModule` で使う。
unittest discover は全モジュールを 1 プロセスで走らせるので、固定はそのモジュールの実行中だけにする。
"""
import os
import tempfile
import unittest
from unittest.mock import patch


def setUpModule():
    hooks = tempfile.TemporaryDirectory(prefix='git-no-hooks-')
    unittest.addModuleCleanup(hooks.cleanup)
    n = int(os.environ.get('GIT_CONFIG_COUNT') or 0)
    env = patch.dict(os.environ, {
        f'GIT_CONFIG_KEY_{n}': 'commit.gpgsign', f'GIT_CONFIG_VALUE_{n}': 'false',
        f'GIT_CONFIG_KEY_{n + 1}': 'core.hooksPath', f'GIT_CONFIG_VALUE_{n + 1}': hooks.name,
        'GIT_CONFIG_COUNT': str(n + 2),
    })
    env.start()
    unittest.addModuleCleanup(env.stop)

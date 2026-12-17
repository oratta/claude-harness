#!/usr/bin/env python3
"""Compare the procedures actually loaded with freshly fetched main content."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
from urllib.parse import urlsplit, urlunsplit

SKILL = 'skills/develop/SKILL.md'
PREFIX = 'plugins/dev-workflow/'
LEGACY_MARK = 'develop-procedure-preview.json'
MARKS = 'develop-procedure-previews'


def run(*args, **kwargs):
    return subprocess.run(args, check=True, stdout=subprocess.PIPE,
                          stderr=subprocess.PIPE, **kwargs).stdout


def git(repo, *args, **kwargs):
    return run('git', '-C', str(repo), *args, **kwargs)


def target(name):
    return name == SKILL or (name.endswith('.md') and name.startswith(
        ('skills/develop/references/', 'references/')))


def digest(files):
    raw = b'develop-procedure-v1\0'
    for name, content in sorted(files, key=lambda item: item[0].encode('utf-8')):
        raw += name.encode('utf-8') + b'\0' + hashlib.sha256(content).hexdigest().encode() + b'\n'
    return 'sha256:' + hashlib.sha256(raw).hexdigest()


def readable(path):
    # Also detect unreadable fixtures when run by a privileged account.
    if not path.stat().st_mode & 0o444:
        raise ValueError(f'読取不能: {path}')
    return path.read_bytes()


def fingerprint(root):
    root = Path(root)
    files = {SKILL: readable(root / SKILL)}
    for folder in ['skills/develop/references', 'references']:
        for path in (root / folder).rglob('*.md'):
            files[path.relative_to(root).as_posix()] = readable(path)
    return digest(files.items())


def tree_fingerprint(repo, oid):
    files = []
    names = git(repo, 'ls-tree', '-r', '--name-only', '-z', oid, '--', PREFIX).split(b'\0')
    for raw in names:
        name = raw.decode('utf-8')
        if name.startswith(PREFIX) and target(name[len(PREFIX):]):
            files.append((name[len(PREFIX):], git(repo, 'show', f'{oid}:{name}')))
    if not any(name == SKILL for name, _ in files):
        # A valid loaded tree always has SKILL; this historical tree cannot match.
        return None
    return digest(files)


def record_url(value):
    url = urlsplit(value)
    path = url.path.rstrip('/')
    if (url.scheme not in ('https', 'http') or not url.netloc
            or not re.fullmatch(r'/[^/]+/[^/]+/(issues|pull)/[1-9][0-9]*', path)):
        raise ValueError('記録先には完全な issue/PR URL が必要')
    return urlunsplit((url.scheme, url.netloc, path, '', ''))


def preview_location(worktree):
    actual = Path(git(worktree, 'rev-parse', '--show-toplevel').decode().strip()).resolve()
    if actual != worktree:
        raise ValueError('元 worktree root を指定してください')
    directory = Path(git(worktree, 'rev-parse', '--absolute-git-dir').decode().strip()).resolve()
    common = Path(git(worktree, 'rev-parse', '--git-common-dir').decode().strip())
    if directory == (worktree / common).resolve():
        raise ValueError('共有 git-common-dir には印を発行できません: linked worktree を指定してください')
    return directory


def preview_identity(args, loaded, worktree):
    head = git(worktree, 'rev-parse', 'HEAD').decode().strip()
    if loaded != fingerprint(worktree / PREFIX) or loaded != tree_fingerprint(worktree, head):
        raise ValueError('3者の指紋不一致: 対象内容を先に commit してください')
    return dict(schema_version=1, loaded_plugin_root=str(args.loaded_plugin_root),
                worktree_root=str(worktree), worktree_head=head,
                procedure_fingerprint=loaded, record_url=args.record)


def mark_path(directory, record):
    key = hashlib.sha256(record.encode('utf-8')).hexdigest()
    return directory / MARKS / f'{key}.json'


def write_mark(path, value):
    path.parent.mkdir(exist_ok=True)
    temporary = tempfile.NamedTemporaryFile(dir=path.parent, mode='w', encoding='utf-8',
                                            delete=False)
    staging = Path(temporary.name)
    try:
        with temporary:
            temporary.write(json.dumps(value, ensure_ascii=False) + '\n')
        staging.replace(path)
    finally:
        staging.unlink(missing_ok=True)


def present(path):
    try:
        path.lstat()
    except FileNotFoundError:
        return False
    return True


def preview_paths(directory, record):
    legacy = directory / LEGACY_MARK
    if record is not None:
        path = mark_path(directory, record)
        yield path if present(path) else legacy
    else:
        yield from (directory / MARKS).glob('*.json')
        if present(legacy):
            yield legacy


def matching_mark(path, directory, expected):
    actual = json.loads(readable(path))
    if not isinstance(actual, dict) or type(actual.get('schema_version')) is not int:
        raise ValueError('印の tuple 不一致')
    record = actual.get('record_url')
    if not isinstance(record, str):
        raise ValueError('印の記録先が不正')
    canonical = record_url(record)
    if actual != dict(expected, record_url=expected['record_url'] or canonical):
        raise ValueError('印の tuple 不一致')
    keyed = mark_path(directory, canonical)
    if path == directory / LEGACY_MARK:
        return not present(keyed)
    return path == keyed


def valid_preview(args, loaded):
    if not args.preview_worktree:
        return False
    try:
        worktree = Path(args.preview_worktree).resolve()
        directory = preview_location(worktree)
        expected = preview_identity(args, loaded, worktree)
        for path in preview_paths(directory, args.record):
            try:
                if matching_mark(path, directory, expected):
                    return True
                raise ValueError('印のキー不一致または旧印の置換済み')
            except (OSError, ValueError) as exc:
                print(f'警告: マージ前の印を無視します: {exc}', file=sys.stderr)
    except (OSError, ValueError, subprocess.CalledProcessError) as exc:
        if args.record is not None:
            print(f'警告: マージ前の印を無視します: {exc}', file=sys.stderr)
    return False


def emit(status, **fields):
    print(json.dumps(dict(status=status, **fields), ensure_ascii=False))


def record_continue(args, reason, fetched=False):
    detail = ('読込元と origin/main の新旧を証明できない' if fetched
              else 'origin/main を取得できなかった')
    body = (f'手順書の版を確かめられなかった。{detail}ため、develop を続けます。\n'
            f'読込元: {args.loaded_plugin_root}\n'
            f'比較元: {args.comparison_repo or "未設定"}\n理由: {reason}')
    kind = 'issue' if '/issues/' in urlsplit(args.record).path else 'pr'
    recording = 'posted'
    try:
        run('gh', kind, 'comment', args.record, '--body-file', '-', input=body.encode('utf-8'))
    except (OSError, subprocess.CalledProcessError) as exc:
        recording = 'failed'
        print(f'投稿失敗: {exc}', file=sys.stderr)
    emit('continue', reason=reason, body=body, recording=recording)
    return 0


def fetch_main(repo, timeout=None):
    git(repo, 'fetch', '--no-tags', 'origin',
        '+refs/heads/main:refs/remotes/origin/main', timeout=timeout)
    return git(repo, 'rev-parse', 'refs/remotes/origin/main').decode().strip()


def compare(args, loaded, tip, is_preview):
    try:
        if loaded == tree_fingerprint(args.comparison_repo, tip):
            return 'same', dict(main_tip=tip)
        if is_preview():
            return 'preview', dict(main_tip=tip)
        history = git(args.comparison_repo, 'rev-list', '--first-parent', tip).decode().splitlines()
        # SKILL equality is necessary, but references must still match in full.
        # hash-object uses the comparison repository's object format without filters.
        skill_blob = run('git', '-C', str(args.comparison_repo), 'hash-object',
                         '--no-filters', '--stdin',
                         input=readable(args.loaded_plugin_root / SKILL)).strip()
        queries = [f'{oid}:{PREFIX}{SKILL}'.encode() for oid in history[1:]]
        replies = run('git', '-C', str(args.comparison_repo), 'cat-file', '--batch-check',
                      input=b''.join(query + b'\n' for query in queries)).splitlines()
        if len(replies) != len(queries):
            raise ValueError('SKILL blob 照合の応答件数不一致')
        candidates = []
        for oid, query, reply in zip(history[1:], queries, replies):
            if reply == query + b' missing':
                continue
            fields = reply.split()
            if (len(fields) != 3 or fields[1] != b'blob' or not fields[2].isdigit()
                    or not re.fullmatch(b'[0-9a-f]{' + str(len(skill_blob)).encode() + b'}',
                                        fields[0])):
                raise ValueError('SKILL blob 照合の不正な応答')
            if fields[0] == skill_blob:
                candidates.append(oid)
        for oid in candidates:
            if loaded == tree_fingerprint(args.comparison_repo, oid):
                return 'old', dict(main_tip=tip, matched_commit=oid)
        incomplete = git(args.comparison_repo, 'rev-parse', '--is-shallow-repository').strip() == b'true'
    except (OSError, ValueError, subprocess.CalledProcessError) as exc:
        if args.record is not None:
            print(f'履歴の照合不能: {exc}', file=sys.stderr)
        incomplete = True
    return 'continue', dict(reason='history-incomplete' if incomplete
                            else 'fingerprint-not-in-main-history')


def check(args, loaded):
    # Validate an explicit preview even if main later proves identical/unavailable.
    preview = valid_preview(args, loaded)
    if not args.comparison_repo:
        return record_continue(args, 'comparison-repo-unavailable')
    try:
        git(args.comparison_repo, 'rev-parse', '--git-dir')
    except (OSError, subprocess.CalledProcessError):
        return record_continue(args, 'comparison-repo-unavailable')
    try:
        tip = fetch_main(args.comparison_repo)
    except (OSError, subprocess.CalledProcessError):
        return record_continue(args, 'origin-main-fetch-failed')
    status, fields = compare(args, loaded, tip, lambda: preview)
    if status == 'continue':
        return record_continue(args, fields['reason'], fetched=True)
    emit(status, procedure_fingerprint=loaded, **fields)
    return int(status == 'old')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest='command', required=True)
    for command in ['check', 'mark-preview']:
        p = sub.add_parser(command)
        p.add_argument('--loaded-plugin-root', required=True)
        p.add_argument('--record', required=True)
        p.add_argument('--preview-worktree', required=command == 'mark-preview')
        if command == 'check':
            p.add_argument('--comparison-repo', default=os.environ.get('CLAUDE_HARNESS_DEV_DIR'))
    args = parser.parse_args()
    try:
        args.record = record_url(args.record)
        args.loaded_plugin_root = Path(args.loaded_plugin_root).resolve()
        loaded = fingerprint(args.loaded_plugin_root)
        if args.command == 'mark-preview':
            worktree = Path(args.preview_worktree).resolve()
            directory = preview_location(worktree)
            value = preview_identity(args, loaded, worktree)
            write_mark(mark_path(directory, args.record), value)
            emit('preview-marked', **value)
            return 0
        if args.comparison_repo:
            args.comparison_repo = Path(args.comparison_repo).resolve()
        return check(args, loaded)
    except (OSError, ValueError, subprocess.CalledProcessError) as exc:
        print(f'検査入力不備: {exc}', file=sys.stderr)
        return 2


if __name__ == '__main__':
    sys.exit(main())

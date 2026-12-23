"""Render local platform refs from main without switching branches or touching files."""
import argparse
import os
from pathlib import Path
import subprocess
import tempfile

EXCLUSIONS = {
    'macos': ['windows/', 'tool/windows.iss', 'tool/WindowsBuild.ps1', 'tool/WindowsSmoke.ps1'],
    'windows': ['macos/', 'tool/darwin/', 'tool/dmg.sh', 'tool/verify_macos.sh',
                'tool/check_macos.py', 'tool/DeveloperID.xcconfig.example', 'tool/icons.swift',
                'tool/bookmark_probe.dart', 'tool/vault_volume.py'],
}


def git(*args, data=None, env=None):
    return subprocess.check_output(['git', *args], input=data, env=env)


def revision(ref):
    return git('rev-parse', '--verify', ref).strip().decode()


def render(commit, platform):
    with tempfile.TemporaryDirectory(prefix='echo-branch-') as temp:
        env = {**os.environ, 'GIT_INDEX_FILE': str(Path(temp) / 'index')}
        git('read-tree', commit, env=env)
        template = git('show', f'{commit}:docs/platform/{platform}.md')
        exclusions = ''.join(f'/{name.rstrip("/")}' + ('/**' if name.endswith('/') else '')
                             + ' export-ignore\n' for name in EXCLUSIONS[platform])
        attrs = git('show', f'{commit}:.gitattributes').rstrip() + b'\n' + exclusions.encode()
        for name, contents in [('README.md', template), ('.gitattributes', attrs)]:
            oid = git('hash-object', '-w', '--stdin', data=contents).strip().decode()
            git('update-index', '--add', '--cacheinfo', f'100644,{oid},{name}', env=env)
        return git('write-tree', env=env).strip().decode()


def sync(check):
    main = revision('refs/heads/main')
    checked_out = git('worktree', 'list', '--porcelain').decode().splitlines()
    branches = set(git('for-each-ref', '--format=%(refname)', 'refs/heads', 'refs/remotes').decode().splitlines())
    updates = []
    for platform in EXCLUSIONS:
        ref = 'refs/heads/' + platform
        tracking = 'refs/remotes/origin/' + platform
        current = revision(ref) if ref in branches else None
        previous = current or (revision(tracking) if tracking in branches else None)
        if current and tracking in branches:
            subprocess.run(['git', 'merge-base', '--is-ancestor', tracking, current], check=True)
        tree = render(main, platform)
        if current and revision(current + '^{tree}') == tree and git('merge-base', current, main).strip().decode() == main:
            print(platform, current[:12], 'matches main')
            continue
        if check:
            raise SystemExit(f'{platform} needs synchronization')
        if 'branch ' + ref in checked_out:
            raise SystemExit(f'{platform} is checked out. Switch that worktree to another branch first.')
        parents = ['-p', main]
        if previous:
            base = git('merge-base', previous, main).strip().decode()
            if previous != base and render(base, platform) != revision(previous + '^{tree}'):
                raise SystemExit(f'{platform} has independent changes. Review and integrate them on main first.')
            if previous != base:
                parents = ['-p', previous, '-p', main]
        new = git('commit-tree', tree, *parents, '-m', f'Sync {platform} distribution with main {main[:12]}').strip().decode()
        updates.append(f'update {ref} {new} {current or "0" * len(new)}\n')
        print(platform, new[:12], 'prepared')
    if updates:
        git('update-ref', '--stdin', data=(f'verify refs/heads/main {main}\n' + ''.join(updates)).encode())


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--check', action='store_true', help='check local branches without moving refs')
    sync(parser.parse_args().check)

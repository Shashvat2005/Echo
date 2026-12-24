"""Validate native Actions outputs against the checked-out source before release."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile

TARGETS = {
    'macos': ('Echo-macOS-Universal', 'macOS-Universal.dmg'),
    'windows': ('Echo-Windows-x64', 'Windows-x64-Setup.exe'),
}
BUILD_INPUTS = ['lib', 'native', 'hook', 'assets', 'test', 'macos', 'windows',
                'pubspec.yaml', 'pubspec.lock', '.metadata', '.github/actions',
                '.github/workflows/build-macos.yml', '.github/workflows/build-windows.yml',
                'tool/windows.iss', 'tool/WindowsBuild.ps1', 'tool/WindowsSmoke.ps1', 'tool/WindowsScan.ps1', 'tool/ScanFixture.cs',
                'tool/darwin', 'tool/dmg.sh', 'tool/verify_macos.sh', 'tool/check_macos.py',
                'tool/smoke.py']


def digest(path):
    hasher = hashlib.sha256()
    with path.open('rb') as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b''):
            hasher.update(chunk)
    return hasher.hexdigest()


def require(condition, reason):
    if not condition:
        raise ValueError(reason)


def verify_files(directory, name, source):
    expected = {name, 'SOURCE.txt', 'SHA256SUMS.txt'}
    require({p.name for p in directory.iterdir()} == expected, 'Unexpected artifact contents')
    require(all(p.is_file() and not p.is_symlink() for p in directory.iterdir()), 'Non-regular artifact')
    require((directory / 'SOURCE.txt').read_text().strip() == source, 'Source commit mismatch')
    payload = directory / name
    require(payload.stat().st_size > 512, 'Truncated installer')
    with payload.open('rb') as stream:
        if name.endswith('.dmg'):
            stream.seek(-512, 2)
            require(stream.read(4) == b'koly', 'Invalid disk image trailer')
        else:
            require(stream.read(2) == b'MZ', 'Missing Windows executable signature')
    checksum = f'{digest(payload)}  {name}'
    require((directory / 'SHA256SUMS.txt').read_text().rstrip() == checksum, 'Checksum mismatch')
    return checksum


def stage(platform, run_id, version, out):
    require(run_id.isdecimal(), 'Expected a numeric Actions run ID')
    cli = os.environ.get('ECHO_GH', 'gh')
    repo = os.environ.get('GITHUB_REPOSITORY', 'Shashvat2005/Echo')
    run = json.loads(subprocess.check_output(
        [cli, 'api', f'repos/{repo}/actions/runs/{run_id}']))
    require(run['conclusion'] == 'success' and run['event'] in ('push', 'workflow_dispatch')
            and run['head_repository']['full_name'] == repo and run['head_branch'] == platform
            and run['path'] == f'.github/workflows/build-{platform}.yml',
            f'Expected a successful trusted {platform} branch build')
    commit = run['head_sha']
    require(re.fullmatch('[0-9a-f]{40}', commit), 'Invalid source commit')
    subprocess.run(['git', 'merge-base', '--is-ancestor', commit, f'origin/{platform}'], check=True)
    subprocess.run(['git', 'diff', '--exit-code', '--quiet', 'HEAD', commit, '--', *BUILD_INPUTS],
                   check=True)
    artifact, suffix = TARGETS[platform]
    name = f'Echo-{version}-{suffix}'
    with tempfile.TemporaryDirectory() as work:
        subprocess.run([cli, 'run', 'download', run_id, '--repo', repo,
                        '--name', artifact, '--dir', work], check=True)
        checksum = verify_files(Path(work), name, commit)
        shutil.copyfile(Path(work) / name, out / name)
    url = f'https://github.com/{repo}'
    return checksum, f'- [{artifact}]({url}/commit/{commit}) · `{commit}` · [native checks]({url}/actions/runs/{run_id})'


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--macos', required=True)
    parser.add_argument('--windows')
    parser.add_argument('--output', required=True, type=Path)
    options = parser.parse_args()
    version = re.search(r'^version: (\d+\.\d+\.\d+\+\d+)$', Path('pubspec.yaml').read_text(), re.M)[1]
    out = options.output
    out.mkdir(parents=True, exist_ok=False)
    results = [stage('macos', options.macos, version, out)]
    if options.windows:
        results.append(stage('windows', options.windows, version, out))
    (out / 'SHA256SUMS.txt').write_text(''.join(row + '\n' for row, _ in results))
    notes = (Path('docs/notes') / (version + '.md')).read_text().rstrip()
    notes += '\n\n## Verified builds\n\n' + '\n'.join(line for _, line in results)
    if not options.windows:
        notes += '\n\nWindows remains pending. Only the macOS installer is included.'
    (out / 'NOTES.md').write_text(notes + '\n')
    print('Verified', len(results), 'packages from', version)


if __name__ == '__main__':
    main()

"""Exercise vault discovery, archive, verification and restore on generated data.

Usage: python3 tool/vault_roundtrip.py /absolute/path/to/libecho.dylib
"""
import shutil
import os
import subprocess
import sys
import tempfile
import venv
from pathlib import Path

from smoke import request
from vault_fixtures import generate


def files_under(path: Path) -> dict[str, bytes]:
    return {item.relative_to(path).as_posix(): item.read_bytes()
            for item in path.rglob('*') if item.is_file()}


def check_bundle(library: str) -> None:
    # smoke.request loads sys.argv[1] as the packaged library and owns the ABI.
    Path(library).resolve(strict=True)

    with tempfile.TemporaryDirectory(prefix='echo-vault-roundtrip-') as tmp:
        root = Path(tmp).resolve()
        projects_root = root / 'projects'
        projects_root.mkdir()
        expected = generate(projects_root)
        snapshots = {rel: files_under(projects_root / rel) for rel in expected}
        db = root / 'index.sqlite'
        discovered = request(db, 'vaultDiscover', roots=[str(projects_root)])['projects']
        discovered_paths = {str(Path(item['path']).resolve()): item
                            for item in discovered}
        nested = {'flutter-app/rust-plugin', 'nested-repositories/child'}
        topmost = [rel for rel in expected if rel not in nested]
        selected = [str((projects_root / rel).resolve()) for rel in topmost]
        assert all(path in discovered_paths for path in selected), (
            'missing top-level discoveries', set(selected) - set(discovered_paths))
        for rel in topmost:
            label = expected[rel]
            item = discovered_paths[str((projects_root / rel).resolve())]
            assert label in item['technologies'], (rel, label, item)
            assert not item['excluded'], (rel, item)
        # Child projects are deliberately discovered from their own roots so
        # overlapping paths never enter the same archive plan.
        child_roots = [str((projects_root / rel).resolve()) for rel in sorted(nested)]
        children = request(db, 'vaultDiscover', roots=child_roots)['projects']
        child_by_path = {str(Path(item['path']).resolve()): item for item in children}
        for rel in nested:
            path = str((projects_root / rel).resolve())
            assert path in child_by_path, ('missing child project', rel, children)
            item = child_by_path[path]
            assert expected[rel] in item['technologies'], (rel, item)
            assert item["parent"] is None
            assert discovered_paths[path]["parent"] == str((projects_root / rel).parent.resolve()), (rel, item)

        hint = discovered_paths.get(str((projects_root / 'false-positives').resolve()))
        assert hint and hint['confidence'] == 'Hint', hint
        assert 'Node.js' in hint['technologies'], hint
        for item in discovered:
            path = Path(item['path']).resolve()
            relative = path.relative_to(projects_root)
            assert 'vendor' not in relative.parts
            assert relative.name == 'node_modules' or 'node_modules' not in relative.parts, item

        destination = root / 'archives'
        destination.mkdir()
        plan = request(db, 'vaultPlan', projects=selected, destination=str(destination))
        assert plan['included'] and plan['token'], plan
        assert isinstance(plan['excluded'], (int, float)), plan
        run = request(db, 'vaultRun', confirmed=True, token=plan['token'])
        results = run['results']
        assert len(results) == len(selected), run
        archives = []
        for result in results:
            assert 'error' not in result, result
            archive = Path(result['path']).resolve(strict=True)
            assert request(db, 'vaultVerify', path=str(archive)), archive
            archives.append(archive)

        # Restore each project to its own empty generated directory and compare
        # every relative file byte-for-byte, including dotfiles and edited deps.
        extracted: dict[str, Path] = {}
        for archive in archives:
            restore_root = root / 'restored' / f'restore-{len(extracted)}'
            restore_root.mkdir(parents=True)
            restored = Path(request(db, 'vaultRestore', path=str(archive),
                                    destination=str(restore_root))['path'])
            content = files_under(restored)
            matches = [rel for rel in topmost if rel not in extracted
                       and snapshots[rel] == content]
            assert len(matches) == 1, (archive, matches, sorted(content))
            extracted[matches[0]] = restored

        # Nested child projects get isolated plans and restores as well.
        for rel in nested:
            child_dest = root / 'child-archives' / rel.replace('/', '__')
            child_dest.mkdir(parents=True)
            child_path = str((projects_root / rel).resolve())
            child_plan = request(db, 'vaultPlan', projects=[child_path],
                                 destination=str(child_dest))
            child_run = request(db, 'vaultRun', confirmed=True,
                                token=child_plan['token'])
            child_archive = Path(child_run['results'][0]['path']).resolve(strict=True)
            assert request(db, 'vaultVerify', path=str(child_archive))
            restore_root = root / 'restored-children' / rel.replace('/', '__')
            restore_root.mkdir(parents=True)
            restored = Path(request(db, 'vaultRestore', path=str(child_archive),
                                    destination=str(restore_root))['path'])
            assert files_under(restored) == snapshots[rel], rel

        # Run checks only against extracted generated projects, never source trees.
        cargo = shutil.which('cargo')
        if cargo:
            subprocess.run([cargo, 'build', '--offline', '--manifest-path',
                            str(extracted['rust-app'] / 'Cargo.toml'),
                            '--target-dir', str(root / 'cargo-target')], check=True)
        python = shutil.which('python3')
        if python:
            pyproject = extracted['python-venv']
            env_dir = pyproject / '.venv'
            venv.EnvBuilder(with_pip=True).create(env_dir)
            env_python = env_dir / 'bin/python'
            subprocess.run([str(env_python), '-m', 'pip', 'install', '--no-index',
                            '-r', str(pyproject / 'requirements.txt')], check=True)
            subprocess.run([str(env_python), '-c',
                            'import sys; sys.path.insert(0, "src"); '
                            'from echo_fixture import value; assert value() == "generated"'],
                           cwd=pyproject, check=True)
        go = shutil.which('go')
        if go:
            go_env = dict(os.environ, GOPROXY='off', GOTOOLCHAIN='local')
            subprocess.run([go, 'test', './...'], cwd=extracted['go-app'],
                           env=go_env, check=True)
        node = shutil.which('node')
        if node:
            subprocess.run([node, '--check', 'src/index.js'],
                           cwd=extracted['node-app'], check=True)
        print(f'Vault roundtrip passed for {len(topmost)} top-level and '
              f'{len(nested)} nested generated projects.')


if __name__ == '__main__':
    check_bundle(sys.argv[1])

"""macOS-only cross-volume checks. Creates a new sparse image, never uses physical media.

The default path has no recycling. --test-native-bin authorizes one generated
duplicate on the new disk image. --test-artifact-bin separately authorizes
one generated Python cache file on the image. Test evidence is kept in the
temporary directory, including any on-image Trash. Never empty a bin.
"""
import os
from pathlib import Path
import subprocess
import sys
import tempfile
from smoke import request


def check():
    if sys.platform != 'darwin' or not __debug__:
        raise RuntimeError('Requires macOS and enabled assertions')
    root = Path(tempfile.mkdtemp(prefix='echo-vault-volume-', dir='/private/tmp')).resolve()
    db = root / 'index.sqlite'
    image = root / 'Vault.sparseimage'
    mount = root / 'disk'
    mount.mkdir()
    print('Generated volume fixture', root, flush=True)
    subprocess.run(['/usr/bin/hdiutil', 'create', '-type', 'SPARSE', '-size', '128m',
                    '-fs', 'APFS', '-volname', root.name, str(image)], check=True)
    subprocess.run(['/usr/bin/hdiutil', 'attach', '-nobrowse', '-mountpoint',
                    str(mount), str(image)], check=True)
    try:
        assert mount.stat().st_dev != root.stat().st_dev
        project, out, restored = root/'Local', mount/'Archives', root/'Restored'
        for p in [project, out, restored]:
            p.mkdir()
        (project/'package.json').write_bytes(b'{"name":"local"}')
        (project/'index.js').write_bytes(b'// generated fixture')
        review = request(db, 'vaultPlan', projects=[str(project)], destination=str(out))
        result = request(db, 'vaultRun', token=review['token'], confirmed=True)['results'][0]
        assert result['verified']
        extracted = request(db, 'vaultRestore', path=result['path'], destination=str(restored))
        assert (Path(extracted['path'])/'index.js').read_bytes() == (project/'index.js').read_bytes()
        external = mount/'External'
        external.mkdir()
        (external/'go.mod').write_bytes(b'module example.invalid/generated')
        found = request(db, 'vaultDiscover', roots=[str(project), str(external)])
        assert len({p['drive'] for p in found['projects']}) == 2
        local_out = root/'LocalArchives'
        local_out.mkdir()
        free = request(db, 'vaultPlan', projects=[str(external)], mode='free',
                       destination=str(local_out))
        archive = request(db, 'vaultRun', token=free['token'], confirmed=True)['results'][0]
        assert archive['verified'] and request(db, 'vaultVerify', path=archive['path'])['verified']
        assert bool(archive.get('recycleToken')) == free['projects'][0]['canRecycle']
        assert (external/'go.mod').read_bytes() == b'module example.invalid/generated'
        print('Free mode kept original. Eligible for separate confirmation:',
              free['projects'][0]['canRecycle'], free['warnings'])
        huge = external/'sparse.dat'
        with huge.open('wb') as stream:
            stream.truncate(160 * 1024**2)
        try:
            request(db, 'vaultPlan', projects=[str(external)], destination=str(out))
        except RuntimeError as e:
            assert 'Not enough free space' in str(e), e
        else:
            raise AssertionError('Capacity check failed')
        print('Passed cross-volume archive, return restore, two-volume detection and low space.')
        if '--test-artifact-bin' in sys.argv:
            test_artifact(root, mount, db)
        if '--test-native-bin' in sys.argv:
            test_bin(root, mount, db)
        pending = request(db, 'vaultPlan', projects=[str(project)], destination=str(out))
    finally:
        subprocess.run(['/usr/bin/hdiutil', 'detach', str(mount)], check=True)
    failed = request(db, 'vaultRun', token=pending['token'], confirmed=True)['results'][0]
    library = {entry['path']: entry for entry in request(db, 'vaultLibrary')['archives']}
    assert 'error' in failed and not library[result['path']]['verified']
    assert library[archive['path']]['verified']
    left = request(db, 'vaultDiscover', roots=[str(external), str(project)])
    assert len(left['projects']) == 1 and left['skipped'] >= 1 and project.is_dir()
    print('Detached safely. Pending write refused, library invalidated and connected root still readable.')


def test_artifact(root, mount, db):
    import py_compile
    project = mount/'GeneratedPython'
    project.mkdir()
    (project/'pyproject.toml').write_text('[project]\nname="generated"\n')
    source = project/(root.name.replace('-', '_') + '.py')
    source.write_bytes(b'value = 42\n')
    artifact = Path(py_compile.compile(str(source), doraise=True))
    custom = artifact.parent/'preserve.py'
    custom.write_bytes(b'untracked = True\n')
    assert artifact.is_file() and artifact.stat().st_dev != root.stat().st_dev
    assert artifact.parent.parent == project
    plan = request(db, 'vaultPlan', projects=[str(project)], mode='clean')
    assert plan['excludedFiles'] == 1 and not plan['projects'][0]['canRecycle']
    omitted = request(db, 'vaultPage', token=plan['token'], filter='Excluded')
    assert omitted['count'] == 1 and omitted['rows'][0]['project'] == str(project)
    assert project/omitted['rows'][0]['path'] == artifact
    result = request(db, 'vaultRun', token=plan['token'], confirmed=True)['results'][0]
    assert result.get('cleaned') == 1 and not artifact.exists(), result
    journal = request(db, 'history')['rows'][0]
    assert journal['state'] == 'Complete' and journal['kind'] == 'Clean artifact'
    assert journal['path'] == str(artifact)
    assert source.read_bytes() == b'value = 42\n' and custom.read_bytes() == b'untracked = True\n'
    print('Verified Foundation handoff of one generated pyc. Source and untracked neighbor unchanged.')


def test_bin(root, mount, db):
    # Independent immutable fixture on a different volume from the single target.
    keeper, target = root/'Keep', mount/'Copies'
    keeper.mkdir()
    target.mkdir()
    name = root.name + '-duplicate.txt'
    data = os.urandom(2048)
    original, duplicate = keeper/name, target/name
    original.write_bytes(data)
    duplicate.write_bytes(data)
    scan = request(db, 'scan', options=dict(roots=[str(keeper), str(target)], scope='across'))
    groups = request(db, 'groups', id=scan['id'])['groups']
    assert len(groups) == 1
    selected = next(f['id'] for f in groups[0]['files'] if f['path'] == str(duplicate))
    plan = request(db, 'plan', id=scan['id'], selected=[selected])
    assert len(plan['rows']) == 1 and plan['rows'][0]['path'] == str(duplicate)
    assert plan['rows'][0]['other'] == str(original)
    assert duplicate.stat().st_dev != original.stat().st_dev
    assert original.read_bytes() == duplicate.read_bytes() == data
    result = request(db, 'confirm', token=plan['token'], confirmed=True)
    history = request(db, 'history')['rows'][0]
    assert result['completed'] == 1 and original.read_bytes() == data, history
    assert not duplicate.exists() and history['canRestore']
    restored = request(db, 'restoreCopy', id=history['id'], path=str(duplicate),
                       other=str(original), confirmed=True)
    assert restored['completed'] and duplicate.read_bytes() == original.read_bytes() == data
    print('One generated disk-image file recycled via Foundation and restored from its verified survivor.')


if __name__ == '__main__':
    check()

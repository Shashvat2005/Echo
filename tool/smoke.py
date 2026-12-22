"""Exercise the packaged library ABI using generated files only."""
import ctypes
import json
from pathlib import Path
import sys
import tempfile

library = ctypes.CDLL(str(Path(sys.argv[1]).resolve(strict=True)))
library.echo_call.argtypes = [ctypes.c_char_p]
library.echo_call.restype = ctypes.c_void_p
library.echo_free.argtypes = [ctypes.c_void_p]
library.echo_free.restype = None


def request(db, cmd, **params):
    raw = json.dumps(dict(params, cmd=cmd, db=str(db))).encode()
    result = library.echo_call(raw)
    try:
        data = json.loads(ctypes.string_at(result))
    finally:
        library.echo_free(result)
    if 'error' in data:
        raise RuntimeError(data['error'])
    return data


def check_bundle():
    with tempfile.TemporaryDirectory(prefix='echo-bundle-') as tmp:
        root = Path(tmp).resolve()
        db = root / 'index.sqlite'
        for name in ('First', 'Second'):
            folder = root / name
            folder.mkdir()
            (folder / f'{name}.txt').write_text('Echo fixture', encoding='utf-8')
        options = dict(roots=[str(root / 'First'), str(root / 'Second')], scope='across')
        scan = request(db, 'scan', options=options)
        groups = request(db, 'groups', id=scan['id'])['groups']
        assert len(groups) == 1 and len(groups[0]['files']) == 2, groups
        selected = groups[0]['files'][0]['id']
        plan = request(db, 'plan', id=scan['id'], selected=[selected])
        assert len(plan['rows']) == 1
        assert plan['rows'][0]['other'] != plan['rows'][0]['path']
        assert request(db, 'history')['rows'] == []
        assert request(db, 'scan', options=options)['stats']['hits'] == 2
        print('Packaged engine passed scan, review-only planning and rescan.')

        left, right = root / 'First', root / 'Second'
        assert request(db, 'compareFiles', left=str(left/'First.txt'),
                       right=str(right/'Second.txt'))['identical']
        (left/'note.txt').write_bytes(b'generated source')
        (right/'note.txt').write_bytes(b'generated destination')
        (left/'new.txt').write_bytes(b'new generated file')
        sides = dict(left=str(left), right=str(right))
        pair = request(db, 'compare', **sides)
        assert pair['shared'] == 1 and pair['counts']['Source only'] == 2
        preview = request(db, 'mergePlan', skipConflicts=True, **sides)
        assert preview['counts']['Skip conflict'] == 1
        assert preview['counts']['Skip identical'] == 1
        assert preview['counts']['Copy'] == 1
        result = request(db, 'merge', confirmed=True, token=preview['token'])
        assert result == {'completed': 1, 'remaining': 0}, result
        assert (right/'note.txt').read_bytes() == b'generated destination'
        assert (right/'new.txt').read_bytes() == (left/'new.txt').read_bytes()
        assert request(db, 'history')['rows'][0]['state'] == 'Complete'
        print('Packaged engine passed byte comparison, conflict skipping, merge and journal.')

        project = root / 'Unicode Ω'
        project.mkdir()
        (project / 'pubspec.yaml').write_text('name: echo_fixture')
        (project / '.env').write_bytes(b'generated only')
        (project / '.dart_tool').mkdir()
        config = project / '.dart_tool/package_config.json'
        config.write_text('{"generator":"pub","packages":[]}')
        found = request(db, 'vaultDiscover', roots=[str(project)])
        assert len(found['projects']) == 1 and found['excluded'] == config.stat().st_size
        review = request(db, 'vaultPlan', projects=[str(project)], destination=str(left))
        assert review['excludedFiles'] == 1 and review['sensitive'] == 1
        result = request(db, 'vaultRun', token=review['token'], confirmed=True)['results'][0]
        assert result.get('verified') and 'recycleToken' not in result, result
        assert request(db, 'vaultVerify', path=result['path'])['verified']
        restored = request(db, 'vaultRestore', path=result['path'], destination=str(right))
        copy = Path(restored['path'])
        assert (copy / '.env').read_bytes() == b'generated only'
        assert config.is_file() and not (copy / '.dart_tool/package_config.json').exists()
        print('Packaged Vault passed discovery, exclusions, archive, verification and restore.')


if __name__ == "__main__":
    check_bundle()

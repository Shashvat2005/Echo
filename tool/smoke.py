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

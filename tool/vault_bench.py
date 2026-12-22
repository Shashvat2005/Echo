"""Run with a release core path, optionally --zip64. Creates only generated data."""
from pathlib import Path
import json
import os
import py_compile
import shutil
import sys
import tempfile
from time import perf_counter
import zipfile
from smoke import request

MiB = 1024 * 1024


def benchmark(root, large):
    db = root / 'bench.sqlite'
    project = root / 'input' / 'Workshop'
    project.mkdir(parents=True)
    (project / 'pyproject.toml').write_text('[project]\nname="generated"\n')
    if large:
        assert shutil.disk_usage(root).free > 10 * 1024 * MiB
        with (project / 'sparse.dat').open('wb') as output:
            output.truncate(4096 * MiB + 1)
    else:
        for index in range(500):
            source = project / f'service{index}.py'
            source.write_text(''.join(
                f'def transform{j}(x):\n    return x + {index + j}\n'
                for j in range(240)))
            py_compile.compile(str(source), doraise=True)
        (project / 'package.json').write_text('{"name":"generated"}')
        for i in range(1000):
            module = project / 'node_modules' / f'library-{i}'
            module.mkdir(parents=True)
            (module / 'package.json').write_text(json.dumps({'name': module.name}))
            (module / 'index.js').write_text(''.join(
                f'export const key{j} = ({i} + {j}) * 1.5;\n' for j in range(500)))
        (project / 'sample.jpg').write_bytes(os.urandom(12 * MiB))
    stats = {}
    for d in ['archive', 'extracted']:
        (root / d).mkdir()

    def timed(label, cmd, **kw):
        start = perf_counter()
        value = request(db, cmd, **kw)
        stats[label] = round(perf_counter() - start, 4)
        print(label, stats[label], flush=True)
        return value

    found = timed('discover_and_measure_s', 'vaultDiscover', roots=[str(project.parent)])
    assert len(found['projects']) == 1
    files = [f for f in project.rglob('*') if f.is_file()]
    assert sum(f.stat().st_size for f in files) == found['size']
    plan = timed('plan_s', 'vaultPlan', destination=str(root / 'archive'),
                 projects=[str(project)])
    result = timed('create_verify_recheck_s', 'vaultRun', confirmed=True,
                   token=plan['token'])['results'][0]
    assert result.get('verified'), result
    archive = result['path']
    timed('verify_s', 'vaultVerify', path=archive)
    out = timed('verify_and_restore_s', 'vaultRestore', path=archive,
                destination=str(root / 'extracted'))
    if large:
        with zipfile.ZipFile(archive) as z:
            info = z.getinfo('Project/sparse.dat')
            assert info.extract_version >= 45 and info.file_size > 2**32
            assert (Path(out['path']) / 'sparse.dat').stat().st_size == info.file_size
    else:
        assert result['files'] == len(files) - 500
        assert (Path(out['path']) / 'sample.jpg').read_bytes() == (project / 'sample.jpg').read_bytes()
    stats.update(files=len(files), original=found['size'], excluded=plan['excluded'],
                 archive=result['size'], reduction=found['size']-result['size'],
                 retained_MiB_per_s=round(plan['included']/MiB/stats['create_verify_recheck_s'], 2))
    print(json.dumps(stats, indent=2))


if __name__ == '__main__':
    with tempfile.TemporaryDirectory(prefix='vault-bench-') as folder:
        benchmark(Path(folder).resolve(), '--zip64' in sys.argv)

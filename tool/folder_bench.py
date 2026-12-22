"""Time a recursive compare and preview. No confirmation or user input."""
from pathlib import Path
from tempfile import TemporaryDirectory
from time import perf_counter
import sys
from smoke import request


count = int(sys.argv[2]) if len(sys.argv) > 2 else 20000
assert count > 0 and count % 2 == 0
with TemporaryDirectory(prefix='echo-trees-') as temp:
    root = Path(temp).resolve()
    source, target = root / 'Source', root / 'Destination'
    source.mkdir()
    target.mkdir()
    for i in range(count):
        content = f'Echo generated data {i}'.encode()
        (source / f'file-{i}.txt').write_bytes(content)
        if i % 2 == 0:
            (target / f'other-{i}.txt').write_bytes(content)
    db = root / 'index.sqlite'
    args = dict(left=str(source), right=str(target))
    for command, shared, unique in [('compare', 'Shared', 'Source only'),
                                    ('mergePlan', 'Skip identical', 'Copy')]:
        start = perf_counter()
        result = request(db, command, **args)
        elapsed = perf_counter() - start
        assert result['count'] == count
        assert result['counts'][shared] == result['counts'][unique] == count // 2
        start = perf_counter()
        page = request(db, 'folderPage', preview=result['preview'],
                       filter=unique, offset=max(0, count // 2 - 200))
        assert len(page['rows']) == min(200, count // 2)
        print(f'{command} {count} rows in {elapsed:.3f}s, '
              f'last filtered page {(perf_counter()-start)*1000:.2f}ms')

"""Check exhaustive folder matching against generated small directory trees."""
from collections import Counter
from itertools import combinations
from pathlib import Path
import tempfile

from smoke import request


def put(folder, name, payload):
    folder.mkdir(parents=True, exist_ok=True)
    (folder / name).write_bytes(payload)


def pages(db, scan_id, recursive):
    rows = []
    offset = 0
    while True:
        page = request(db, 'folderMatches', id=scan_id, exhaustive=True,
                       recursive=recursive, offset=offset)
        batch = page['rows']
        rows.extend(batch)
        if len(batch) < 30:
            return rows
        offset += len(batch)


def folder_map(roots, recursive):
    """Map eligible folder paths to content counters and total file counts."""
    result = {}
    for root in roots:
        dirs = [root, *sorted(p for p in root.rglob('*') if p.is_dir())]
        for folder in dirs:
            files = folder.rglob('*') if recursive else folder.iterdir()
            files = [p for p in files if p.is_file()]
            counts = Counter(p.read_bytes() for p in files)
            result[str(folder.resolve())] = (counts, len(files))
    return result


def expected_pairs(roots, recursive, scope):
    folders = folder_map(roots, recursive)
    owners = {}
    for index, root in enumerate(roots):
        for path in folder_map([root], recursive):
            owners[path] = index

    expected = {}
    for left, right in combinations(sorted(folders), 2):
        # Folder suggestions deliberately omit a folder beside its own child.
        left_path, right_path = Path(left), Path(right)
        if recursive and (left_path in right_path.parents or right_path in left_path.parents):
            continue
        if scope == 'across' and owners[left] == owners[right]:
            continue
        if scope == 'within' and owners[left] != owners[right]:
            continue
        left_counts, left_total = folders[left]
        right_counts, right_total = folders[right]
        shared = sum((left_counts & right_counts).values())
        if shared:
            expected[(left, right)] = (shared, left_total, right_total)
    return expected


def check_case(db, roots, scope, recursive):
    scan = request(db, 'scan', options=dict(roots=[str(p) for p in roots], scope=scope))
    expected = expected_pairs(roots, recursive, scope)
    rows = pages(db, scan['id'], recursive)
    actual = {}
    for row in rows:
        left, right = str(Path(row['left']).resolve()), str(Path(row['right']).resolve())
        key = (left, right) if left < right else (right, left)
        assert key not in actual, f'duplicate folder pair: {key}'
        intersection = row['shared']
        union = row['leftCount'] + row['rightCount'] - intersection
        assert abs(row['percent'] - 100 * intersection / union) < 1e-6
        actual[key] = (row['shared'], row['leftCount'], row['rightCount'])
        if left > right:
            actual[key] = (row['shared'], row['rightCount'], row['leftCount'])
    print(scope, 'recursive' if recursive else 'direct', len(actual), 'pairs')
    assert actual == expected, {
        'scope': scope,
        'recursive': recursive,
        'missing': sorted(set(expected) - set(actual))[:8],
        'extra': sorted(set(actual) - set(expected))[:8],
        'expected_count': len(expected),
        'actual_count': len(actual),
    }


def check_exhaustive_folders(db):
    with tempfile.TemporaryDirectory(prefix='echo-folder-exhaustive-') as tmp:
        base = Path(tmp)
        roots = [base / f'Root-{i:02}' for i in range(12)]
        # One content shared broadly, with non-adjacent overlaps among the roots.
        for i, root in enumerate(roots):
            put(root, f'renamed-{i}.bin', b'common payload')
        for i in (0, 4, 9, 11):
            put(roots[i], f'unrelated-name-{i}.dat', b'non-neighbor payload')
        put(roots[1], 'only-here', b'left unmatched')
        put(roots[8], 'only-there', b'right unmatched')

        # Repeated names and repeated content in descendants exercise multiplicity.
        for i, root in enumerate(roots):
            branch = root / 'branch'
            put(branch, 'same-name.txt', b'child payload')
            put(branch / 'leaf', 'same-name.txt', b'child payload')
            if i in (2, 7, 10):
                put(branch / 'leaf', 'renamed-again.bin', b'child payload')

        for scope, selected in (('across', roots), ('within', roots), ('all', [base])):
            check_case(db, selected, scope, recursive=False)
            check_case(db, selected, scope, recursive=True)
        print('Exhaustive folder matching passed all generated scopes.')


def many_folders(home, db):
    from time import perf_counter
    base = home / 'many'
    for index in range(1000):
        put(base / str(index), f'common-{index}', b'shared')
    scan = request(db, 'scan', options=dict(roots=[str(base)]))
    times = []
    for offset in (0, 30, 0):
        start = perf_counter()
        rows = request(db, 'folderMatches', id=scan['id'], exhaustive=True,
                       recursive=True, offset=offset)['rows']
        times.append(round((perf_counter()-start)*1000, 3))
        assert len(rows) == 30 and all(row['percent'] == 100 for row in rows)
        if len(times) == 1:
            first = rows
        elif offset:
            assert all(row not in first for row in rows)
        else:
            assert first == rows
    print('1,000 folders with a shared payload, first, second and back in ms', times)


if __name__ == '__main__':
    with tempfile.TemporaryDirectory(prefix='echo-pair-index-') as tmp:
        check_exhaustive_folders(Path(tmp)/'index.sqlite')
        many_folders(Path(tmp), Path(tmp)/'index.sqlite')

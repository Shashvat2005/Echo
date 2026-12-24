"""Profile a release DLL in a separate process. Its only output is aggregate metrics."""
import ctypes
import json
import os
import sys
import tempfile
import threading
import time
from pathlib import Path
from smoke import request

root = Path(sys.argv[2]).resolve(strict=True)
count = int(sys.argv[3])
modern = sys.argv[4] == 'instrumented'
if not (root / 'flat/file0.bin').is_file():
    raise ValueError('expected the ScanFixture tree')


def run(db, mode, workers, cache):
    started = time.perf_counter()
    cpu = time.process_time()
    phases = {}
    last_progress = [None, started]
    finish = threading.Event()

    def poll():
        while not finish.wait(.05):
            p = request(db, 'status')
            phases.setdefault(p['phase'], p['elapsed'])
            state = (p['phase'], p['files'], p['done'], p['read'])
            if last_progress[0] != state:
                last_progress[:] = [state, time.perf_counter()]
            if time.perf_counter() - last_progress[1] > 90 or (
                    time.perf_counter() - started > 45 and p['phase'] == 'Reading folders' and p['files'] < 1000):
                print('Stalled scan', state, p.get('diagnostics'), flush=True)
                request(db, 'cancel')
                return

    opts = dict(roots=[str(root)], media=mode, images=mode, workers=workers)
    thread = threading.Thread(target=poll, daemon=True)
    thread.start()
    try:
        output = request(db, 'scan', options=opts)
    finally:
        finish.set()
        thread.join()
    ms = round((time.perf_counter() - started) * 1000)
    stats = output['stats']
    diag = stats.get('diagnostics', {})
    timing = diag.get('details', {}).get('stages_ms', {})
    discovery = timing.get('Reading folders', phases.get('Checking index', 0))
    result = dict(advanced=mode, cache=cache, workers=workers, files=stats['files'],
                  skipped=stats['skipped'], groups=output['groups'], redundant=output['redundant'],
                  duplicates=stats['duplicate_files'], hits=stats['hits'], read=stats['read'],
                  elapsed_ms=ms, cpu_ms=round((time.process_time() - cpu) * 1000),
                  discovery_ms=discovery, files_s=round(count*1000/max(discovery, 1)) if discovery else None,
                  stages=timing or phases)
    if modern:
        fields = ('metadata_us', 'open_us', 'enumeration_us', 'insertion_us', 'commit_us',
                  'max_commit_us', 'discovery_commits', 'hash_compute_us', 'hash_update_us',
                  'hash_commit_us', 'hash_commits')
        result.update({k:diag['details'][k] for k in fields})
    if os.name == 'nt':
        counters = (ctypes.c_size_t * 12)()
        if ctypes.windll.psapi.GetProcessMemoryInfo(ctypes.c_void_p(-1), ctypes.byref(counters), ctypes.sizeof(counters)):
            result['process_peak_bytes'] = counters[1]
    print(json.dumps(result), flush=True)
    assert output['state'] == 'Complete' and stats['files'] == count and output['groups'] >= 2
    return [result[k] for k in ('files', 'skipped', 'groups', 'duplicates', 'redundant')]


with tempfile.TemporaryDirectory(prefix='echo-profile-') as tmp:
    tmp = Path(tmp)
    results = []
    for advanced in (False, True):
        db = tmp / ('media.db' if advanced else 'exact.db')
        for cache in ('cold', 'warm'):
            results.append(run(db, advanced, 3, cache))
    if modern and count == 10000:
        for workers in (1, 6):
            results.append(run(tmp / f'workers{workers}.db', False, workers, 'cold'))
    assert all(v == results[0] for v in results)

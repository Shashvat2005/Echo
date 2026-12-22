"""Generated-only failure probes for the Echo core. No Trash or shell commands."""
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import json
import os
import tempfile
import time
import subprocess
import sys
import zipfile
from smoke import request


def crash_writer(root):
    # Exit this test child only, without unwinding the in-flight native writer.
    db = root/'probe.sqlite'
    preview = request(db, 'vaultPlan', projects=[str(root/'Large')], destination=str(root/'Archives'))
    with ThreadPoolExecutor(max_workers=1) as pool:
        job = pool.submit(request, db, 'vaultRun', token=preview['token'], confirmed=True)
        while not job.done():
            state = request(db, 'status')
            if state['phase'] == 'Writing ZIP' and state['path'] == 'large.dat':
                os._exit(23)
            time.sleep(0.001)
    raise AssertionError('Writer already finished')


def check():
    with tempfile.TemporaryDirectory(prefix='echo-failures-') as tmp:
        root = Path(tmp).resolve()
        db = root/'probe.sqlite'
        first, second, out, dest = [root/n for n in ('Small', 'Large', 'Archives', 'Restore')]
        for directory in (first, second, out, dest):
            directory.mkdir()
        for project in (first, second):
            (project/'package.json').write_bytes(b'{}')
            (project/'data.txt').write_bytes(b'unique source')
        with (second/'large.dat').open('wb') as stream:
            for _ in range(32):
                stream.write(os.urandom(1024*1024))

        def plan(paths):
            return request(db, 'vaultPlan', projects=list(map(str, paths)), destination=str(out))

        def run(plan):
            return request(db, 'vaultRun', token=plan['token'], confirmed=True)

        parent = root/'Workspace'
        child = parent/'Child'
        child.mkdir(parents=True)
        (child/'package.json').write_bytes(b'{}')
        preview = request(db, 'vaultPlan', projects=[str(child)], destination=str(out), mode='free')
        (parent/'.git').mkdir()
        changed = run(preview)['results'][0]
        assert 'changed' in changed['error'] and 'recycleToken' not in changed
        assert not any(out.iterdir()) and (child/'package.json').read_bytes() == b'{}'
        print('Refused stale preview after parent became a Git repository.')

        def interrupt(paths, action):
            preview = plan(paths)
            with ThreadPoolExecutor(max_workers=1) as pool:
                future = pool.submit(run, preview)
                deadline = time.monotonic() + 30
                while not future.done() and time.monotonic() < deadline:
                    state = request(db, 'status')
                    if (state['phase'] == 'Writing ZIP' and state['path'] == 'large.dat'
                            and state['queue_index'] == len(paths)):
                        action()
                        return future.result()
                    time.sleep(0.001)
            raise AssertionError('Expected in-flight write')

        batch = interrupt([first, second], lambda: request(db, 'cancel'))
        assert batch['cancelled'] and batch['results'][0]['verified'], batch
        assert 'error' in batch['results'][1]
        good = Path(batch['results'][0]['path'])
        assert request(db, 'vaultVerify', path=str(good))['verified']
        assert zipfile.ZipFile(good).testzip() is None
        changed = interrupt([second], lambda: (second/'data.txt').write_bytes(b'edited during write'))
        assert 'error' in changed['results'][0], changed
        assert (second/'data.txt').read_bytes() == b'edited during write'
        assert list(out.iterdir()) == [good]
        print('Passed cancellation, partial success, post-read source change and temporary cleanup.')

        for attack in ['crc', 'traversal', 'symlink', 'huge', 'guide']:
            forged = root / (attack + '.zip')
            with zipfile.ZipFile(good) as src, zipfile.ZipFile(forged, 'w') as new:
                for item in src.infolist():
                    data = src.read(item)
                    if item.filename == 'Project/data.txt':
                        if attack == 'crc':
                            data = b'edited source'
                        if attack == 'symlink':
                            item.external_attr = 0o120777 << 16
                        if attack == 'traversal':
                            item.filename = 'Project/../outside'
                    if item.filename == 'Echo/manifest.json' and attack in ('traversal', 'huge'):
                        m = json.loads(data)
                        if attack == 'traversal':
                            next(x for x in m['inventory'] if x['path'] == 'data.txt')['path'] = '../outside'
                        else:
                            m['original'] = 2**60
                        data = json.dumps(m).encode()
                    if item.filename == 'Echo/RESTORE.md' and attack == 'guide':
                        data += b'edited'
                    new.writestr(item, data)
            with zipfile.ZipFile(forged) as check_zip:
                assert check_zip.testzip() is None
            for cmd in ('vaultVerify', 'vaultRestore'):
                try:
                    request(db, cmd, path=str(forged), destination=str(dest))
                except RuntimeError as error:
                    if attack == 'crc':
                        assert 'checksum' in str(error), error
                else:
                    raise AssertionError(attack)
            assert not list(dest.iterdir()) and not (root/'outside').exists()
        print('Refused CRC-valid altered payload, traversal, symlink, oversized manifest and edited guide.')
        # Disconnect by replacing the destination folder after planning.
        queued = plan([first])
        out.rename(root/'Detached')
        out.mkdir()
        assert 'error' in run(queued)['results'][0]
        assert not list(out.iterdir())
        assert not request(db, 'vaultLibrary')['archives'][0]['verified']
        assert request(db, 'vaultVerify', path=str(root/'Detached'/good.name))['verified']
        print('Refused substituted destination and verified the moved ZIP at its new path.')
        child = subprocess.run([sys.executable, __file__, sys.argv[1], '--crash-writer', str(root)],
                               check=False, timeout=40)
        assert child.returncode == 23
        request(db, 'init')
        latest = request(db, 'history')['rows'][0]
        assert 'Interrupted' in latest['state'] and latest['kind'] == 'Archive project', latest
        assert not list(out.glob('*.zip')) and list(out.glob('*.partial'))
        assert (second/'data.txt').read_bytes() == b'edited during write'
        assert len(request(db, 'vaultLibrary')['archives']) == 2
        print('Terminated during compression. Restart flagged interruption and kept partial output unpublished.')

        new_archive = run(plan([second]))['results'][0]['path']
        with ThreadPoolExecutor(max_workers=1) as pool:
            job = pool.submit(request, db, 'vaultRestore', path=new_archive, destination=str(dest))
            deadline = time.monotonic() + 30
            while not job.done() and time.monotonic() < deadline:
                state = request(db, 'status')
                if state['phase'] == 'Restoring and verifying files' and state['path'] == 'large.dat':
                    request(db, 'cancel')
                    break
                time.sleep(0.001)
            try:
                job.result()
            except RuntimeError as error:
                assert 'Cancelled' in str(error), error
            else:
                raise AssertionError('No cancellation during extraction')
        assert not list(dest.iterdir())
        assert request(db, 'vaultVerify', path=new_archive)['verified']
        print('Cancelled extraction left no published or staged tree. ZIP verified again.')


if __name__ == '__main__':
    if len(sys.argv) == 4 and sys.argv[2] == '--crash-writer':
        crash_writer(Path(sys.argv[3]))
    else:
        check()

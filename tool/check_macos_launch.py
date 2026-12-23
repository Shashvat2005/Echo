"""Smoke-test a release DMG on a fresh hosted Mac. No UI scripting or file selection."""
from pathlib import Path
import os
import subprocess
import sys
import tempfile


def check(image):
    if sys.platform != 'darwin' or os.environ.get('ECHO_RUNNER_ENVIRONMENT') != 'github-hosted':
        raise SystemExit('Requires a disposable GitHub-hosted Mac')
    subprocess.run(['hdiutil', 'verify', image], check=True)
    with tempfile.TemporaryDirectory(prefix='Echo-launch-') as mount:
        subprocess.run(['hdiutil', 'attach', '-readonly', '-nobrowse', '-mountpoint', mount, image], check=True)
        try:
            app = Path(mount) / 'Echo.app'
            subprocess.run(['codesign', '--verify', '--deep', '--strict', app], check=True)
            with tempfile.TemporaryFile() as log:
                proc = subprocess.Popen([app / 'Contents/MacOS/Echo'], stdout=log, stderr=log)
                try:
                    if proc.wait(timeout=12) is not None:
                        raise RuntimeError(f'Echo exited at launch with code {proc.returncode}')
                except subprocess.TimeoutExpired:
                    proc.terminate()
                    proc.wait(timeout=15)
                finally:
                    if proc.poll() is None:
                        proc.kill()
                        proc.wait()
                    log.seek(0)
                    output = log.read().decode(errors='replace')
                    print(output[-2000:])
                if any(marker in output for marker in ('Unhandled Exception', 'Failed to start', 'Failed to load', 'FATAL:')):
                    raise RuntimeError('Launch produced a startup error')
                print('Signed app stayed running for 12 seconds on a clean hosted Mac.')
        finally:
            subprocess.run(['hdiutil', 'detach', mount], check=True)


if __name__ == '__main__':
    check(Path(sys.argv[1]).resolve(strict=True))

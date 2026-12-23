"""Offline regression checks for release staging and platform branch synchronization."""
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

from stage_release import digest, verify_files

SYNC = Path(__file__).with_name('sync_platforms.py').resolve()


class PublicationTests(unittest.TestCase):
    def test_stage_rejects_changed_files_and_mismatched_source(self):
        with tempfile.TemporaryDirectory() as directory:
            work = Path(directory)
            payload = work / 'fixture.dmg'
            payload.write_bytes(b'header' + b'koly' + bytes(508))
            origin = work / 'SOURCE.txt'
            origin.write_text('a' * 40 + '\n')
            line = digest(payload) + '  ' + payload.name
            (work / 'SHA256SUMS.txt').write_text(line + '\n')
            self.assertEqual(verify_files(work, payload.name, 'a' * 40), line)
            with self.assertRaisesRegex(ValueError, 'Source'):
                verify_files(work, payload.name, 'b' * 40)
            payload.write_bytes(b'altered' + b'koly' + bytes(508))
            with self.assertRaisesRegex(ValueError, 'Checksum'):
                verify_files(work, payload.name, 'a' * 40)
            (work / 'unexpected').write_text('extra')
            with self.assertRaisesRegex(ValueError, 'Unexpected'):
                verify_files(work, payload.name, 'a' * 40)

    def test_sync_preserves_both_histories_and_refuses_platform_edits(self):
        with tempfile.TemporaryDirectory() as directory:
            work = Path(directory)

            def git(*args):
                return subprocess.check_output(['git', *args], cwd=work, text=True).strip()

            def sync(*args, check=True):
                return subprocess.run([sys.executable, SYNC, *args], cwd=work, capture_output=True,
                                      text=True, check=check)

            git('init', '-b', 'main', '-q')
            git('config', 'user.name', 'Echo test')
            git('config', 'user.email', 'fixture@example.invalid')
            git('config', 'commit.gpgsign', 'false')
            templates = work / 'docs/platform'
            templates.mkdir(parents=True)
            for branch in ('macos', 'windows'):
                (templates / (branch + '.md')).write_text(branch)
            (work / 'README.md').write_text('main')
            (work / '.gitattributes').write_text('*.png binary\n')
            git('add', '.')
            git('commit', '-qm', 'seed')
            sync()
            initial = git('rev-parse', 'refs/heads/windows')
            (work / 'shared.dart').write_text('updated')
            git('add', 'shared.dart')
            git('commit', '-qm', 'advance shared source')
            sync()
            sync('--check')
            self.assertEqual(git('show', 'windows:README.md'), 'windows')
            self.assertEqual(git('show', 'macos:shared.dart'), 'updated')
            git('merge-base', '--is-ancestor', initial, 'refs/heads/windows')
            git('merge-base', '--is-ancestor', 'main', 'refs/heads/windows')
            git('switch', '-q', 'windows')
            (work / 'shared.dart').write_text('unmerged platform edit')
            git('commit', '-qam', 'independent change')
            git('switch', '-q', 'main')
            before = git('show-ref', '--heads')
            self.assertIn('independent changes', sync(check=False).stderr)
            self.assertEqual(git('show-ref', '--heads'), before)


if __name__ == '__main__':
    unittest.main()

import pathlib
import shutil
import subprocess
import tempfile
import unittest

class VersionCarryTests(unittest.TestCase):
    def test_patch_never_grows_beyond_nine(self):
        shell = shutil.which('pwsh') or shutil.which('powershell')
        self.assertIsNotNone(shell)
        script = pathlib.Path(__file__).with_name('bump_version.ps1')
        for current, expected in [('4.7.0', '4.7.1'), ('4.7.8', '4.7.9'),
                                  ('4.7.9', '4.8.0'), ('4.7.55', '4.8.0'),
                                  ('4.7.72', '4.8.0'), ('4.8.9', '4.9.0')]:
            with self.subTest(current=current), tempfile.TemporaryDirectory() as root:
                target = pathlib.Path(root) / 'pubspec.yaml'
                target.write_text('name: fixture' + chr(10) + 'version: ' + current + chr(10), encoding='utf-8')
                result = subprocess.run([shell, '-NoProfile', '-File', str(script),
                                         '-PubspecPath', str(target)], capture_output=True)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertIn('version: ' + expected, target.read_text(encoding='utf-8-sig'))
                print('VERSION_CARRY ' + current + ' -> ' + expected)

if __name__ == '__main__':
    unittest.main()

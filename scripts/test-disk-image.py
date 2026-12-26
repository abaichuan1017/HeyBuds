"""Exercise installer staging failures without creating or mounting a volume."""
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch
from disk_image import create


class DiskImageTests(unittest.TestCase):
    def exercise(self, create_codes, verify_code=0):
        with tempfile.TemporaryDirectory() as scratch:
            root = Path(scratch).resolve()
            app, output = root / 'Sample.app', root / 'Sample.dmg'
            app.mkdir()
            output.write_bytes(b'previous')
            attempts, verified = [], []

            def run(command, *, check):
                self.assertTrue(check)
                if command[0] == 'ditto':
                    return
                self.assertEqual(command[0], 'hdiutil')
                image = Path(command[-1])
                if command[1] == 'create':
                    self.assertNotIn('-quiet', command)
                    self.assertFalse(image.exists())
                    code = create_codes[len(attempts)]
                    attempts.append(image)
                    image.write_bytes(b'partial' if code else b'complete')
                else:
                    self.assertEqual(command[1], 'verify')
                    self.assertEqual(image.read_bytes(), b'complete')
                    verified.append(image)
                    code = verify_code
                if code:
                    raise subprocess.CalledProcessError(code, command)

            with patch('disk_image.subprocess.run', run), patch('disk_image.time.sleep') as delay:
                if create_codes[-1] or verify_code:
                    with self.assertRaises(subprocess.CalledProcessError):
                        create(app, output)
                    self.assertEqual(output.read_bytes(), b'previous')
                else:
                    create(app, output)
                    self.assertEqual(output.read_bytes(), b'complete')
            self.assertEqual(len(attempts), len(create_codes))
            self.assertEqual(delay.call_count, len(create_codes) - 1)
            self.assertEqual(verified, [] if create_codes[-1] else [attempts[-1]])
            self.assertEqual(set(root.iterdir()), {app, output})

    def test_only_verified_images_replace_the_destination(self):
        for codes, verify in [([0], 0), ([1, 0], 0), ([1, 1], 0), ([2], 0), ([0], 1), ([1, 0], 1)]:
            with self.subTest(create=codes, verify=verify):
                self.exercise(codes, verify)


if __name__ == '__main__':
    unittest.main()

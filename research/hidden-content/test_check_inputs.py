import tempfile
import unittest
from pathlib import Path
from check_inputs import inspect, REQUIRED


class InputChecks(unittest.TestCase):
    def test_empty(self):
        with tempfile.TemporaryDirectory() as tmp:
            self.assertEqual(inspect(tmp)['missing'], list(REQUIRED))

    def test_exports_are_not_binary(self):
        with tempfile.TemporaryDirectory() as tmp:
            p = Path(tmp) / 'generated_planet_data.json'
            p.write_text('{}')
            report = inspect(tmp)
            self.assertNotIn('generated_planet_data', report['missing'])
            self.assertIn('generated_planet_data', report['missingBinary'])
            self.assertFalse(report['buildVerified'])

    def test_binary_checksum_and_unrelated_file(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / 'generated_planet_data.dl_bin').write_bytes(b'abc')
            (root / 'token.json').write_text('ignored')
            report = inspect(root)
            row = report['tables']['generated_planet_data'][0]
            self.assertEqual(row['sha256'], 'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad')
            self.assertNotIn('generated_planet_data', report['missingBinary'])
            self.assertNotIn('token.json', str(report))


if __name__ == '__main__':
    unittest.main()

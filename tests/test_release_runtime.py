"""Check packaging without a copy of the proxy runtime."""
import ast
import unittest
from tools.proxy_runtime_policy import runtime_contents


class RuntimeFiles(unittest.TestCase):
    def test_omit_static_chain_and_preserve_module(self):
        path = 'Lib/site-packages/mitmproxy/certs.py'
        marker = b'"' * 3
        source = (b'before = 1\nEMUDHRA_CHAIN_PEM = b' + marker +
                  b'\nfixture\n' + marker + b'\nafter = 2\n')
        clean = runtime_contents(path, source)
        values = {line.targets[0].id: ast.literal_eval(line.value)
                  for line in ast.parse(clean).body}
        self.assertEqual(values['EMUDHRA_CHAIN_PEM'], b'')
        self.assertEqual((values['before'], values['after']), (1, 2))
        self.assertEqual(runtime_contents(path, clean), clean)

    def test_reject_other_embedded_signing_keys(self):
        for prefix in (b'', b'EC ', b'RSA ', b'ENCRYPTED '):
            with self.assertRaises(ValueError):
                runtime_contents('test.txt', b'-----BEGIN ' + prefix + b'PRIVATE KEY-----\n' + b'A'*24)
        header = b'-----BEGIN ' + b'PRIVATE KEY-----'
        self.assertEqual(runtime_contents('parser.py', header), header)

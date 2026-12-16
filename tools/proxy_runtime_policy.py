"""Files unused by the HTTP/Steam proxy distribution (keep package licenses)."""
import re
from pathlib import PurePosixPath


def include_proxy_file(name):
    path = PurePosixPath(name.replace('\\', '/'))
    base = path.name.lower()
    return not (path.suffix.lower() == '.sys'
                or path.suffix.lower() in {'.pyc', '.pyo', '.pdb', '.lib', '.a'}
                or any(part.lower() in {'__pycache__', 'tests', 'test'} for part in path.parts)
                or base in {'tcl86t.dll', 'tk86t.dll', '_tkinter.pyd'}
                or (base.startswith('windivert') and path.suffix.lower() in {'.dll', '.lib'})
                or base == 'windows-redirector.exe')


def runtime_contents(name, data):
    """Omit the optional static signing chain from the bundled proxy.

    CPV uses only a locally generated CA. Keep the upstream module importable
    and fail closed if a later version ships a different private key block.
    """
    if name.replace('\\', '/') == 'Lib/site-packages/mitmproxy/certs.py':
        data = re.sub(
            rb'(?ms)^EMUDHRA_CHAIN_PEM = b"""[^\r\n]*\r?\n.*?^"""',
            b'EMUDHRA_CHAIN_PEM = b""  # Static demo chain excluded from CPV.',
            data, count=1,
        )
    # Do not match parser constants containing only a PEM header.
    if re.search(rb'-----BEGIN (?:[A-Z0-9 ]+ )?PRIVATE KEY-----[ \t]*\r?\n[A-Za-z0-9+/]{16}', data):
        raise ValueError(f'Unexpected private signing material in {name}')
    return data

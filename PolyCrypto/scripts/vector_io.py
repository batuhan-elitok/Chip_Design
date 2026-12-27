"""Deterministic fixture generation: compare by default, write only on --generate."""
from contextlib import contextmanager
from io import StringIO
import sys

def check_or_write(path, content):
    expected = content.encode('utf-8')
    if '--generate' in sys.argv:
        path.write_bytes(expected)
    elif path.read_bytes() != expected:
        raise AssertionError(f'Fixture mismatch: {path}; review before using --generate')

@contextmanager
def vector_file(path):
    buf = StringIO(newline='\n')
    yield buf
    check_or_write(path, buf.getvalue())

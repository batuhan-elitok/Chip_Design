"""Independent OpenSSL ML-KEM-1024 smoke baseline, NOT a PolyCrypto KEM test."""
import shutil, subprocess, tempfile
from pathlib import Path

def find_openssl():
    for cand in (shutil.which('openssl'), r'C:\Program Files\Git\usr\bin\openssl.exe'):
        if cand and Path(cand).exists():
            return cand
    return None

OSSL = find_openssl()

def run(*args, check=True):
    return subprocess.run([OSSL, *map(str, args)], stdout=subprocess.PIPE, stderr=subprocess.PIPE, check=check)

def main():
    if not OSSL or b'ML-KEM-1024' not in run('list', '-kem-algorithms').stdout:
        print('SKIP independent baseline: OpenSSL ML-KEM-1024 unavailable')
        return
    print(run('version').stdout.decode().strip())
    with tempfile.TemporaryDirectory() as tmp:
        p = Path(tmp)
        sk = p / 'sk.pem'; pk = p / 'pk.pem'; ct = p / 'ct'
        a = p / 'a'; b = p / 'b'; bad = p / 'bad'; fallback = p / 'fallback'; again = p / 'again'
        for i in range(8):
            run('genpkey', '-algorithm', 'ML-KEM-1024', '-out', sk)
            run('pkey', '-in', sk, '-pubout', '-out', pk)
            run('pkeyutl', '-encap', '-pubin', '-inkey', pk, '-out', ct, '-secret', a)
            run('pkeyutl', '-decap', '-inkey', sk, '-in', ct, '-secret', b)
            assert len(ct.read_bytes()) == 1568 and len(a.read_bytes()) == 32 and a.read_bytes() == b.read_bytes()
            v = bytearray(ct.read_bytes()); v[(i * 137) % 1568] ^= 1; bad.write_bytes(v)
            run('pkeyutl', '-decap', '-inkey', sk, '-in', bad, '-secret', fallback)
            run('pkeyutl', '-decap', '-inkey', sk, '-in', bad, '-secret', again)
            assert len(fallback.read_bytes()) == 32 and fallback.read_bytes() != a.read_bytes() and fallback.read_bytes() == again.read_bytes()
            bad.write_bytes(v[:-1])
            assert run('pkeyutl', '-decap', '-inkey', sk, '-in', bad, '-secret', again, check=False).returncode != 0
    print('PASS independent OpenSSL ML-KEM-1024 baseline: 8 keygen/encap/decap, 8 modified ciphertext implicit rejection, 8 short ciphertext rejection.')

if __name__ == '__main__':
    main()

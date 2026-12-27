"""Independent OpenSSL 3.5+ ML-KEM-1024 vectors, mixed operations, fault and framing model tests."""
import sys, json, random, tempfile, subprocess, shutil, hashlib, re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / 'scripts'))
from vector_io import check_or_write
sys.path.insert(0, str(ROOT / 'model'))
from unified_schedule import UnifiedSchedule, load_roms
import mlkem1024 as ref

F = ROOT / 'tb/vectors/unified_oracle.json'
V = ROOT / 'tb/vectors/unified.txt'


def find_openssl():
    for cand in (shutil.which('openssl'), r'C:\Program Files\Git\usr\bin\openssl.exe'):
        if cand and Path(cand).exists():
            return cand
    return None


def _parse_hex_section(text, name):
    m = re.search(rf'^{name}:[ \t]*\n((?:[ \t]+[0-9a-fA-F:]+[ \t]*\n?)+)', text, re.MULTILINE)
    assert m, f'missing {name} in openssl pkey text'
    return bytes.fromhex(re.sub(r'[^0-9a-fA-F]', '', m.group(1)))


def live(count):
    ossl = find_openssl()
    assert ossl, 'OpenSSL 3.5+ CLI required'
    ver = subprocess.run([ossl, 'list', '-kem-algorithms'], stdout=subprocess.PIPE, stderr=subprocess.PIPE, check=True)
    assert b'ML-KEM-1024' in ver.stdout, 'OpenSSL lacks ML-KEM-1024'
    rng = random.Random(102401)
    with tempfile.TemporaryDirectory() as td:
        p = Path(td)
        sk = p / 'sk.pem'; pk = p / 'pk.pem'; ct = p / 'ct.bin'; ss = p / 'ss.bin'; bad = p / 'bad.bin'; dss = p / 'dss.bin'
        for _ in range(count):
            d, z, m = (rng.randbytes(32) for _ in range(3))
            subprocess.run([ossl, 'genpkey', '-algorithm', 'ML-KEM-1024', '-pkeyopt', f'hexseed:{(d + z).hex()}', '-out', str(sk)], check=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
            subprocess.run([ossl, 'pkey', '-in', str(sk), '-pubout', '-out', str(pk)], check=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
            txt = subprocess.run([ossl, 'pkey', '-in', str(sk), '-text', '-noout'], check=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE).stdout.decode('utf-8').replace('\r\n', '\n')
            dk_b = _parse_hex_section(txt, 'dk')
            ek_b = _parse_hex_section(txt, 'ek')
            assert len(ek_b) == 1568 and len(dk_b) == 3168 and dk_b[1536:3104] == ek_b
            subprocess.run([ossl, 'pkeyutl', '-encap', '-pubin', '-inkey', str(pk), '-pkeyopt', f'hexikme:{m.hex()}', '-out', str(ct), '-secret', str(ss)], check=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
            ct_b = ct.read_bytes(); ss_b = ss.read_bytes()
            assert len(ct_b) == 1568 and len(ss_b) == 32
            subprocess.run([ossl, 'pkeyutl', '-decap', '-inkey', str(sk), '-in', str(ct), '-secret', str(dss)], check=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
            assert dss.read_bytes() == ss_b
            c = bytearray(ct_b); c[0] ^= 1; bad.write_bytes(c)
            subprocess.run([ossl, 'pkeyutl', '-decap', '-inkey', str(sk), '-in', str(bad), '-secret', str(dss)], check=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
            bad_ss = dss.read_bytes()
            assert bad_ss == hashlib.shake_256(z + bytes(c)).digest(32)
            yield dict(d=d.hex(), z=z.hex(), m=m.hex(), ek=ek_b.hex(), dk=dk_b.hex(), ct=ct_b.hex(), ss=ss_b.hex(), bad_ss=bad_ss.hex())


def unpack(f):
    return tuple(bytes.fromhex(f[k]) for k in ('d', 'z', 'm', 'ek', 'dk', 'ct', 'ss'))


def rows(f):
    d, z, m, ek, dk, ct, ss = unpack(f)
    bad = bytes([ct[0] ^ 1]) + ct[1:]
    bad_ss = bytes.fromhex(f['bad_ss']) if 'bad_ss' in f else hashlib.shake_256(z + bad).digest(32)
    return [(0, d + z, ek + dk), (1, ek + m, ss + ct), (2, dk + ct, ss), (2, dk + bad, bad_ss)]


def vector_text(cases):
    jobs = [j for f in cases for j in rows(f)]
    return str(len(jobs)) + '\n' + ''.join(' '.join(map(str, [op, len(data), len(expected), *data, *expected])) + '\n' for op, data, expected in jobs)


def reject(e, op, data, **kw):
    before = e.wipes
    try:
        e.run(op, data, **kw)
    except ValueError:
        pass
    else:
        raise AssertionError('expected rejection')
    assert e.clean() and e.wipes == before + 1


def main():
    if '--generate-fixtures' in sys.argv:
        cases = list(live(4))
        F.write_bytes((json.dumps({'source': 'OpenSSL 3.5+ ML-KEM-1024 deterministic public test data; not ACVP', 'cases': cases}, indent=2) + '\n').encode('utf-8'))
        V.write_bytes(vector_text(cases).encode('utf-8'))
    cases = json.loads(F.read_text(encoding='utf-8'))['cases']
    check_or_write(V, vector_text(cases))

    # Cross-check Python mathematical reference against frozen OpenSSL fixtures.
    for f in cases:
        d, z, m, ek, dk, ct, ss = unpack(f)
        ek_r, dk_r = ref.keygen_internal(d, z)
        assert ek_r == ek and dk_r == dk
        ss_r, ct_r = ref.encaps_internal(ek, m)
        assert ss_r == ss and ct_r == ct
        assert ref.decaps(dk, ct) == ss
        bad = bytes([ct[0] ^ 1]) + ct[1:]
        assert ref.decaps(dk, bad) == bytes.fromhex(f['bad_ss'])
    print(f'PASS {len(cases)} ML-KEM-1024 mathematical reference vs OpenSSL fixtures')

    progs = load_roms()
    e = UnifiedSchedule()
    jobs = [j for f in cases for j in rows(f)]

    def check(op, d, o):
        actual, trace = e.run(op, d)
        assert actual == o and e.clean() and trace == progs[op]

    for j in jobs:
        check(*j)
    print(f'PASS {len(jobs)} frozen ML-KEM-1024 oracle jobs, consecutive mode changes without resetting model')

    if '--require-oracle' in sys.argv:
        count = 0
        for f in live(8):
            for j in rows(f):
                check(*j)
                count += 1
        print(f'PASS {count} live OpenSSL ML-KEM-1024 jobs: KeyGen/Encaps/valid Decaps/modified Decaps')

    r = random.Random(102477)
    for _ in range(5):
        r.shuffle(jobs)
        for j in jobs:
            check(*j)
    print(f'PASS {5 * len(jobs)} shuffled mixed-operation ML-KEM-1024 transactions with persistent scratch banks')

    first = rows(cases[0])
    rejections = 0
    for op, d, o in first[:3]:
        for kw in ({'last_at': 0}, {'last_at': len(d)}, {'last_at': -1}):
            reject(e, op, d, **kw); rejections += 1
        for invalid in (d[:-1], d + b'\0', bytearray(d)):
            reject(e, op, invalid); rejections += 1
        for pc in (0, len(progs[op]) // 2, len(progs[op]) - 1):
            reject(e, op, d, abort_pc=pc); rejections += 1
        for i in range(1, 17):
            reject(e, op, d, force_rejection_failure=i); rejections += 1
        check(op, d, o)
    reject(e, 3, b''); rejections += 1
    ek_bad = bytearray(first[1][1]); ek_bad[0:2] = b'\xff\xff'; reject(e, 1, bytes(ek_bad)); rejections += 1
    dk_bad = bytearray(first[2][1]); dk_bad[3104] ^= 1; reject(e, 2, bytes(dk_bad)); rejections += 1
    print(f'PASS {rejections} malformed frame/type/op, key validation, injected sampler failure and abort cases; model wipe + recovery')

    for f in cases:
        d, z, m, ek, dk, ct, ss = unpack(f)
        check(2, dk + ct, ss)
        for pos in (0, 1, 784, 1567):
            bad = bytearray(ct); bad[pos] ^= 128; bad = bytes(bad)
            check(2, dk + bad, hashlib.shake_256(z + bad).digest(32))
    print(f'PASS {4 * len(cases)} altered ML-KEM-1024 ciphertexts: exact rejection secret, identical ROM trace')
    print(f'PASS all {e.wipes} model transaction wipe paths; initialized scratch read checks')


if __name__ == '__main__':
    main()

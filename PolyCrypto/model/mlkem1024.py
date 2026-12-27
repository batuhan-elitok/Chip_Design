"""FIPS 203 ML-KEM-1024 research reference (K=4, du=11, dv=5, eta1=eta2=2).
Not constant-time, not production crypto. Deterministic internals accept test entropy only.
"""
import hashlib
import hmac
import secrets
from ntt import Q, N, transform, multiply_ntts
from mlkem_aux import encode, decode, compress, decompress, cbd2

K = 4
DU = 11
DV = 5
EK_BYTES = 384 * K + 32               # 1568
DK_BYTES = 384 * K + EK_BYTES + 64    # 3168
CT_BYTES = 32 * DU * K + 32 * DV      # 1568 (4*352 + 160)
SS_BYTES = 32

H = lambda b: hashlib.sha3_256(b).digest()
G = lambda b: hashlib.sha3_512(b).digest()
J = lambda b: hashlib.shake_256(b).digest(32)


def check_bytes(x, n, name):
    if not isinstance(x, bytes) or len(x) != n:
        raise ValueError(f'{name}: expected {n} bytes')


def sample_ntt(seed):
    """Unbounded XOF semantics via growing prefixes."""
    check_bytes(seed, 34, 'sample seed')
    xof = hashlib.shake_128(seed)
    out = []
    offset = 0
    size = 168
    while len(out) < N:
        b = xof.digest(size)
        for i in range(offset, size, 3):
            a, c, d = b[i:i + 3]
            for v in (a + 256 * (c & 15), (c >> 4) + 16 * d):
                if v < Q:
                    out.append(v)
                if len(out) == N:
                    return out
        offset = size
        size *= 2


def matrix(rho):
    return [[sample_ntt(rho + bytes((j, i))) for j in range(K)] for i in range(K)]


def noise(sigma, nonce):
    return cbd2(hashlib.shake_256(sigma + bytes((nonce,))).digest(128))


def add(a, b):
    return [(x + y) % Q for x, y in zip(a, b)]


def sub(a, b):
    return [(x - y) % Q for x, y in zip(a, b)]


def dot(a, b):
    out = [0] * N
    for x, y in zip(a, b):
        out = add(out, multiply_ntts(x, y))
    return out


def pack_vec(v, d):
    return b''.join(encode(p, d) for p in v)


def unpack_vec(b, d, count, strict=False):
    check_bytes(b, 32 * d * count, 'vector')
    out = []
    for i in range(count):
        p, bad = decode(b[i * 32 * d:(i + 1) * 32 * d], d)
        if strict and bad:
            raise ValueError('noncanonical coefficient')
        out.append(p)
    return out


def validate_ek(ek):
    check_bytes(ek, EK_BYTES, 'ek')
    unpack_vec(ek[:-32], 12, K, True)


def pke_keygen(d):
    check_bytes(d, 32, 'd')
    g = G(d + bytes((K,)))
    rho, sigma = g[:32], g[32:]
    a = matrix(rho)
    s = [transform(noise(sigma, i)) for i in range(K)]
    e = [transform(noise(sigma, K + i)) for i in range(K)]
    t = [add(dot(row, s), err) for row, err in zip(a, e)]
    return pack_vec(t, 12) + rho, pack_vec(s, 12)


def pke_encrypt(ek, m, r):
    validate_ek(ek)
    check_bytes(m, 32, 'm')
    check_bytes(r, 32, 'r')
    t = unpack_vec(ek[:-32], 12, K, True)
    a = matrix(ek[-32:])
    at = list(zip(*a))
    y = [transform(noise(r, i)) for i in range(K)]
    e1 = [noise(r, K + i) for i in range(K)]
    e2 = noise(r, 2 * K)
    u = [add(transform(dot(row, y), True), err) for row, err in zip(at, e1)]
    mu = [decompress(x, 1) for x in decode(m, 1)[0]]
    v = add(add(transform(dot(t, y), True), e2), mu)
    return (
        pack_vec([[compress(x, DU) for x in p] for p in u], DU)
        + encode([compress(x, DV) for x in v], DV)
    )


def pke_decrypt(sk, c):
    check_bytes(sk, 384 * K, 'pke sk')
    check_bytes(c, CT_BYTES, 'c')
    s = unpack_vec(sk, 12, K)
    u_bytes = 32 * DU * K
    u = [[decompress(x, DU) for x in p] for p in unpack_vec(c[:u_bytes], DU, K)]
    v = [decompress(x, DV) for x in decode(c[u_bytes:], DV)[0]]
    w = sub(v, transform(dot(s, [transform(p) for p in u]), True))
    return encode([compress(x, 1) for x in w], 1)


def keygen_internal(d, z):
    check_bytes(z, 32, 'z')
    ek, sk = pke_keygen(d)
    return ek, sk + ek + H(ek) + z


def encaps_internal(ek, m):
    validate_ek(ek)
    check_bytes(m, 32, 'm')
    g = G(m + H(ek))
    return g[:32], pke_encrypt(ek, m, g[32:])


def decaps(dk, c):
    check_bytes(dk, DK_BYTES, 'dk')
    check_bytes(c, CT_BYTES, 'c')
    s_end = 384 * K
    ek_end = s_end + EK_BYTES
    h_end = ek_end + 32
    sk, ek, h, z = dk[:s_end], dk[s_end:ek_end], dk[ek_end:h_end], dk[h_end:]
    if not hmac.compare_digest(H(ek), h):
        raise ValueError('dk hash mismatch')
    m = pke_decrypt(sk, c)
    g = G(m + h)
    fallback = J(z + c)
    c2 = pke_encrypt(ek, m, g[32:])
    return g[:32] if hmac.compare_digest(c, c2) else fallback


def keygen():
    return keygen_internal(secrets.token_bytes(32), secrets.token_bytes(32))


def encaps(ek):
    return encaps_internal(ek, secrets.token_bytes(32))

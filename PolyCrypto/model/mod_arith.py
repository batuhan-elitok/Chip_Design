"""Unsigned canonical arithmetic for ML-KEM q=3329 (Python standard library)."""
Q = 3329
K = 24
MU = (1 << K) // Q  # 5039
R = 1 << 16
Q_PRIME = (-pow(Q, -1, R)) % R  # 3327
R2 = R * R % Q  # 1353


def add(a, b):
    s = a + b
    return s - Q if s >= Q else s


def sub(a, b):
    return a - b if a >= b else a + Q - b


def barrett(x):
    """Domain: 0 <= x < 2**24; result: 0 <= r < Q."""
    if not 0 <= x < (1 << K):
        raise ValueError('Barrett input outside 24-bit unsigned domain')
    qhat = (x * MU) >> K
    r = x - qhat * Q
    return r - Q if r >= Q else r


def montgomery(x):
    """Domain: 0 <= x < Q*R; result: x*R**(-1) mod Q."""
    if not 0 <= x < Q * R:
        raise ValueError('Montgomery input outside valid domain')
    m = (x * Q_PRIME) & (R - 1)
    t = (x + m * Q) >> 16
    return t - Q if t >= Q else t


def montgomery_mul(a, b):
    """Normal-domain inputs/output, with explicit domain conversions."""
    am = montgomery(a * R2)
    bm = montgomery(b * R2)
    return montgomery(montgomery(am * bm))

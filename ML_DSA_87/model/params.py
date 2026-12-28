"""NIST FIPS 204 ML-DSA-87 parameter definitions."""

Q = 8380417                # 2^23 - 2^13 + 1 = 0x7FE001
N = 256                    # Polynomial degree
K = 8                      # Rows of matrix A
L = 7                      # Columns of matrix A
D = 13                     # Dropped bits in Power2Round
TAU = 60                   # Challenge weight (number of +/-1 entries)
LAMBDA = 256               # Collision strength in bits
C_TILDE_BYTES = LAMBDA // 4  # 64 bytes
GAMMA1 = 1 << 19           # 524288
GAMMA2 = (Q - 1) // 32     # 261888
ALPHA = 2 * GAMMA2         # 523776 = 2^19 - 2^9
ETA = 2                    # Secret coefficient bound [-2, 2]
BETA = TAU * ETA           # 120
OMEGA = 75                 # Max hint weight

ZETA = 1753                # Primitive 512th root of unity mod Q
N_INV = 8347681            # 256^(-1) mod Q

PK_BYTES = 2592            # 32 + 8 * 320
SK_BYTES = 4896            # 32 + 32 + 64 + 7*96 + 8*96 + 8*416
SIG_BYTES = 4627           # 64 + 7*640 + (75 + 8)
W1_POLY_BYTES = 128        # 256 * 4 / 8
W1_BYTES = K * W1_POLY_BYTES  # 1024

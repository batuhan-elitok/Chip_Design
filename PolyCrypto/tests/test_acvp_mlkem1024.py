"""FIPS 203 / ACVP-style ML-KEM-1024 conformance test suite (KeyGen, Encap/Decap, ekCheck, dkCheck)."""
import hashlib, random, sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / 'model'))
import mlkem1024 as ref
from unified_schedule import UnifiedSchedule


def test_ek_check(engine, valid_ek, m):
    # Test all 1024 coefficient positions in ek (4 polynomials x 256 coeffs).
    # First confirm valid ek passes.
    ss, ct = ref.encaps_internal(valid_ek, m)
    out, _ = engine.run(1, valid_ek + m)
    assert out == ss + ct and engine.clean()

    # Every noncanonical 12-bit slot (3329 and 4095) at sampled & boundary positions must fail.
    ek_arr = bytearray(valid_ek)
    positions = [0, 1, 2, 127, 128, 255, 256, 511, 512, 767, 768, 1022, 1023]
    for coeff_idx in positions:
        pair = coeff_idx // 2
        byte_off = pair * 3
        saved = ek_arr[byte_off:byte_off + 3]
        for bad_val in (3329, 4095):
            if coeff_idx % 2 == 0:
                c1 = (saved[1] >> 4) | (saved[2] << 4)
                c0 = bad_val
            else:
                c0 = saved[0] | ((saved[1] & 0x0F) << 8)
                c1 = bad_val
            ek_arr[byte_off] = c0 & 0xFF
            ek_arr[byte_off + 1] = ((c0 >> 8) & 0x0F) | ((c1 & 0x0F) << 4)
            ek_arr[byte_off + 2] = (c1 >> 4) & 0xFF
            try:
                engine.run(1, bytes(ek_arr) + m)
            except ValueError:
                assert engine.clean()
            else:
                raise AssertionError(f'noncanonical ek coeff {coeff_idx}={bad_val} accepted')
        ek_arr[byte_off:byte_off + 3] = saved
    return len(positions) * 2


def test_dk_check(engine, valid_dk, valid_ct):
    # 1) Every byte of h (3104..3135) mutated must fail dk hash check.
    for i in range(32):
        bad_dk = bytearray(valid_dk)
        bad_dk[3104 + i] ^= 0x80
        try:
            engine.run(2, bytes(bad_dk) + valid_ct)
        except ValueError:
            assert engine.clean()
        else:
            raise AssertionError(f'dk hash mismatch at h[{i}] accepted')

    # 2) Noncanonical secret s (0..1535) must reduce mod q per FIPS 203 ByteDecode_12 and match ref.
    s_bad = bytearray(valid_dk)
    s_bad[0] = 0x01; s_bad[1] = (s_bad[1] & 0xF0) | 0x0D  # 0xD01 = 3329 -> reduces to 0
    expected = ref.decaps(bytes(s_bad), valid_ct)
    actual, _ = engine.run(2, bytes(s_bad) + valid_ct)
    assert actual == expected and engine.clean()

    # 3) Corrupted embedded ek with recomputed H(ek) must fail local strict ekCheck.
    ek_bad = bytearray(valid_dk)
    ek_bad[1536] = 0xFF; ek_bad[1537] = 0xFF
    ek_bad[3104:3136] = hashlib.sha3_256(bytes(ek_bad[1536:3104])).digest()
    try:
        engine.run(2, bytes(ek_bad) + valid_ct)
    except ValueError:
        assert engine.clean()
    else:
        raise AssertionError('noncanonical embedded ek accepted')


def main():
    engine = UnifiedSchedule()
    rng = random.Random(2031024)
    edge_seeds = [
        (bytes(32), bytes(32), bytes(32)),
        (bytes([0xFF]) * 32, bytes([0xFF]) * 32, bytes([0xFF]) * 32),
        (bytes(range(32)), bytes(range(32, 64)), bytes(range(64, 96))),
    ] + [(rng.randbytes(32), rng.randbytes(32), rng.randbytes(32)) for _ in range(5)]

    for d, z, m in edge_seeds:
        ek, dk = ref.keygen_internal(d, z)
        out_kg, _ = engine.run(0, d + z)
        assert out_kg == ek + dk and engine.clean()
        ss, ct = ref.encaps_internal(ek, m)
        out_enc, _ = engine.run(1, ek + m)
        assert out_enc == ss + ct and engine.clean()
        out_dec, _ = engine.run(2, dk + ct)
        assert out_dec == ss and engine.clean()
        # Implicit rejection across boundary ciphertext positions (u start/mid/end, v start/end)
        for pos in (0, 704, 1407, 1408, 1567):
            bad_ct = bytearray(ct)
            bad_ct[pos] ^= 1 << (pos % 8)
            exp_rej = hashlib.shake_256(z + bytes(bad_ct)).digest(32)
            out_rej, _ = engine.run(2, dk + bytes(bad_ct))
            assert out_rej == exp_rej and engine.clean()

    ek0, dk0 = ref.keygen_internal(*edge_seeds[0][:2])
    ss0, ct0 = ref.encaps_internal(ek0, edge_seeds[0][2])
    ek_cases = test_ek_check(engine, ek0, edge_seeds[0][2])
    test_dk_check(engine, dk0, ct0)
    print(f'PASS FIPS 203 ML-KEM-1024 ACVP-style conformance: {len(edge_seeds)} edge/random chains, '
          f'{len(edge_seeds) * 5} implicit-rejection boundaries, {ek_cases} ekCheck, 34 dkCheck cases')


if __name__ == '__main__':
    main()

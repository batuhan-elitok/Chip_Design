"""Live PC <-> Digilent Basys 3 USB-UART Demo Client for NIST FIPS 204 ML-DSA-87.

Usage:
  pip install pyserial
  python scripts/demo_uart_client.py --port COM4 --mode demo
  python scripts/demo_uart_client.py --port COM4 --mode sign --message "Hello CNSA 2.0!"
"""

import argparse
import os
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
from model.params import PK_BYTES, SK_BYTES, SIG_BYTES
from model.mldsa87 import keygen_internal, sign, verify

SYNC = 0xA5
CMD_PING = 0x01
CMD_KEYGEN = 0x10
CMD_SIGN = 0x11
CMD_VERIFY = 0x12
CMD_ZEROIZE = 0x30


def read_exact(ser, n: int) -> bytes:
    buf = bytearray()
    while len(buf) < n:
        chunk = ser.read(n - len(buf))
        if not chunk:
            raise TimeoutError(f"UART timeout: got {len(buf)}/{n} bytes")
        buf.extend(chunk)
    return bytes(buf)


def fpga_ping(ser) -> int:
    ser.write(bytes([SYNC, CMD_PING]))
    resp = read_exact(ser, 4)
    assert resp[:3] == bytes([SYNC, CMD_PING, 0x00]), f"Bad PING resp: {resp.hex()}"
    return resp[3]


def fpga_keygen(ser, xi: bytes):
    assert len(xi) == 32
    ser.write(bytes([SYNC, CMD_KEYGEN]) + xi)
    hdr = read_exact(ser, 3)
    assert hdr == bytes([SYNC, CMD_KEYGEN, 0x00]), f"Bad KEYGEN hdr: {hdr.hex()}"
    pk = read_exact(ser, PK_BYTES)
    sk = read_exact(ser, SK_BYTES)
    return pk, sk


def fpga_sign(ser, sk: bytes, msg: bytes, ctx: bytes = b"", pure: bool = True, deterministic: bool = True, rnd: bytes = b"") -> bytes:
    assert len(sk) == SK_BYTES and len(ctx) <= 255 and len(msg) <= 5120
    flags = (1 if pure else 0) | (2 if deterministic else 0)
    hdr = bytes([SYNC, CMD_SIGN, flags, len(ctx), len(msg) & 0xFF, (len(msg) >> 8) & 0xFF])
    payload = hdr + (b"" if deterministic else rnd) + sk + ctx + msg
    ser.write(payload)
    rhdr = read_exact(ser, 3)
    assert rhdr == bytes([SYNC, CMD_SIGN, 0x00]), f"Bad SIGN hdr: {rhdr.hex()}"
    return read_exact(ser, SIG_BYTES)


def fpga_verify(ser, pk: bytes, sig: bytes, msg: bytes, ctx: bytes = b"", pure: bool = True) -> bool:
    assert len(pk) == PK_BYTES and len(sig) == SIG_BYTES
    flags = 1 if pure else 0
    hdr = bytes([SYNC, CMD_VERIFY, flags, len(ctx), len(msg) & 0xFF, (len(msg) >> 8) & 0xFF])
    ser.write(hdr + pk + sig + ctx + msg)
    rhdr = read_exact(ser, 3)
    assert rhdr[:2] == bytes([SYNC, CMD_VERIFY]), f"Bad VERIFY hdr: {rhdr.hex()}"
    return rhdr[2] == 0x00


def fpga_zeroize(ser) -> None:
    ser.write(bytes([SYNC, CMD_ZEROIZE]))
    rhdr = read_exact(ser, 3)
    assert rhdr == bytes([SYNC, CMD_ZEROIZE, 0x00]), f"Bad ZEROIZE hdr: {rhdr.hex()}"


def main():
    ap = argparse.ArgumentParser(description="Basys 3 ML-DSA-87 USB-UART Live Client")
    ap.add_argument("--port", required=True, help="Serial port (e.g. COM4 or /dev/ttyUSB1)")
    ap.add_argument("--baud", type=int, default=115200)
    ap.add_argument("--mode", choices=["demo", "sign"], default="demo")
    ap.add_argument("--message", default="CNSA 2.0 ML-DSA-87 Live Basys 3 FPGA Demo")
    ap.add_argument("--ctx", default="SUBU_ASIC")
    args = ap.parse_args()

    try:
        import serial
    except ImportError:
        print("Install pyserial first: pip install pyserial")
        raise SystemExit(1)

    with serial.Serial(args.port, args.baud, timeout=15.0) as ser:
        ser.reset_input_buffer()
        dev_id = fpga_ping(ser)
        print(f"[PING] Connected to Basys 3 ML-DSA-87 core (ID=0x{dev_id:02X})")

        xi = os.urandom(32)
        t0 = time.perf_counter()
        pk, sk = fpga_keygen(ser, xi)
        dt = (time.perf_counter() - t0) * 1000.0
        ref_pk, ref_sk = keygen_internal(xi)
        assert pk == ref_pk and sk == ref_sk, "FPGA KeyGen mismatch vs FIPS 204 reference!"
        print(f"[KEYGEN] Hardware pk={len(pk)}B, sk={len(sk)}B BYTE-EXACT match ({dt:.1f} ms incl. UART)")

        msg = args.message.encode("utf-8")
        ctx = args.ctx.encode("utf-8")
        t0 = time.perf_counter()
        sig = fpga_sign(ser, sk, msg, ctx=ctx, pure=True, deterministic=True)
        dt = (time.perf_counter() - t0) * 1000.0
        ref_sig = sign(sk, msg, ctx=ctx, deterministic=True)
        assert sig == ref_sig and verify(pk, msg, sig, ctx=ctx), "FPGA Sign mismatch!"
        print(f"[SIGN]   Hardware sig={len(sig)}B BYTE-EXACT match ({dt:.1f} ms incl. UART)")

        if args.mode == "demo":
            ok = fpga_verify(ser, pk, sig, msg, ctx=ctx, pure=True)
            assert ok, "FPGA Verify failed on valid signature!"
            bad_sig = bytearray(sig)
            bad_sig[0] ^= 0x01
            bad_ok = fpga_verify(ser, pk, bytes(bad_sig), msg, ctx=ctx, pure=True)
            assert not bad_ok, "FPGA Verify accepted tampered signature!"
            fpga_zeroize(ser)
            print("[VERIFY] Valid sig -> PASS (led[4]), Tampered sig -> REJECT (led[5]), Zeroize -> OK!")


if __name__ == "__main__":
    main()

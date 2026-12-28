#!/usr/bin/env python3
"""Interactive PC Host Client for the Basys 3 PQC Hybrid CNSA 2.0 UART Demo.

Connects over USB-UART (115200 8N1) to `pqc_hybrid_basys3_top` on a Digilent Basys 3
FPGA running NIST FIPS 203 ML-KEM-1024 + AES-256-GCM at 100 MHz.

Usage:
  pip install pyserial
  python scripts/demo_uart_client.py --port COM4 --mode demo
  python scripts/demo_uart_client.py --port COM4 --mode chat
  python scripts/demo_uart_client.py --port COM4 --ping
  python scripts/demo_uart_client.py --port COM4 --zeroize
"""
import argparse
import os
import struct
import sys
import time
from pathlib import Path

try:
    import serial
except ImportError:
    serial = None

ROOT = Path(__file__).resolve().parents[1]
CHIP_ROOT = ROOT.parent
sys.path.insert(0, str(CHIP_ROOT / 'AES-256-GCM' / 'model'))
sys.path.insert(0, str(CHIP_ROOT / 'PolyCrypto' / 'model'))

SOF_TX = 0xA5
SOF_RX = 0x5A

CMD_PING        = 0x01
CMD_KEM_KEYGEN  = 0x10
CMD_KEM_ENCAPS  = 0x11
CMD_KEM_DECAPS  = 0x12
CMD_GCM_ENCRYPT = 0x20
CMD_GCM_DECRYPT = 0x21
CMD_SYS_ZEROIZE = 0x30


class Basys3HybridClient:
    def __init__(self, port: str, baud: int = 115200, timeout: float = 5.0):
        if serial is None:
            raise RuntimeError('pyserial is required: pip install pyserial')
        self.ser = serial.Serial(port, baudrate=baud, bytesize=8, parity='N', stopbits=1, timeout=timeout)
        self.ser.reset_input_buffer()
        self.ser.reset_output_buffer()

    def close(self):
        self.ser.close()

    def _read_exact(self, n: int) -> bytes:
        buf = bytearray()
        while len(buf) < n:
            chunk = self.ser.read(n - len(buf))
            if not chunk:
                raise TimeoutError(f'UART timeout: received {len(buf)}/{n} bytes')
            buf.extend(chunk)
        return bytes(buf)

    def _read_hdr(self, expected_cmd: int) -> int:
        hdr = self._read_exact(3)
        if hdr[0] != SOF_RX or hdr[1] != expected_cmd:
            raise RuntimeError(f'Unexpected UART header: {hdr.hex()} (expected 5a{expected_cmd:02x}..)')
        return hdr[2]

    def ping(self) -> dict:
        self.ser.write(bytes([SOF_TX, CMD_PING]))
        st = self._read_hdr(CMD_PING)
        return {
            'raw': st,
            'kem_ready':      bool(st & 0x01),
            'gcm_ready':      bool(st & 0x02),
            'gcm_key_loaded': bool(st & 0x04),
            'last_auth_ok':   bool(st & 0x08),
            'last_auth_fail': bool(st & 0x10),
            'last_kem_err':   bool(st & 0x20),
            'gcm_key_err':    bool(st & 0x40),
            'rx_overflow':    bool(st & 0x80),
        }

    def zeroize(self) -> None:
        self.ser.write(bytes([SOF_TX, CMD_SYS_ZEROIZE]))
        st = self._read_hdr(CMD_SYS_ZEROIZE)
        if st != 0x00:
            raise RuntimeError(f'SYS_ZEROIZE failed with status 0x{st:02x}')

    def kem_keygen(self, seed64: bytes | None = None) -> tuple[bytes, bytes]:
        if seed64 is None:
            seed64 = os.urandom(64)
        assert len(seed64) == 64
        self.ser.write(bytes([SOF_TX, CMD_KEM_KEYGEN]) + seed64)
        st = self._read_hdr(CMD_KEM_KEYGEN)
        if st != 0x00:
            raise RuntimeError(f'KEM_KEYGEN failed with status 0x{st:02x}')
        ek = self._read_exact(1568)
        dk = self._read_exact(3168)
        fin = self._read_exact(1)[0]
        if fin != 0x00:
            raise RuntimeError(f'KEM_KEYGEN post-wipe status failed: 0x{fin:02x}')
        return ek, dk

    def kem_encaps(self, ek: bytes, m32: bytes | None = None) -> bytes:
        if m32 is None:
            m32 = os.urandom(32)
        assert len(ek) == 1568 and len(m32) == 32
        self.ser.write(bytes([SOF_TX, CMD_KEM_ENCAPS]) + ek + m32)
        st = self._read_hdr(CMD_KEM_ENCAPS)
        if st != 0x00:
            raise RuntimeError(f'KEM_ENCAPS failed with status 0x{st:02x}')
        ct = self._read_exact(1568)
        fin = self._read_exact(1)[0]
        if fin != 0x00:
            raise RuntimeError(f'KEM_ENCAPS post-wipe status failed: 0x{fin:02x}')
        return ct  # 32B shared secret ss stays strictly inside FPGA -> AES-256-GCM

    def kem_decaps(self, dk: bytes, ct: bytes) -> None:
        assert len(dk) == 3168 and len(ct) == 1568
        self.ser.write(bytes([SOF_TX, CMD_KEM_DECAPS]) + dk + ct)
        st = self._read_hdr(CMD_KEM_DECAPS)
        if st != 0x00:
            raise RuntimeError(f'KEM_DECAPS failed with status 0x{st:02x}')

    def gcm_encrypt(self, iv: bytes, aad: bytes, plaintext: bytes) -> tuple[bytes, bytes]:
        assert len(iv) == 12
        hdr = bytes([SOF_TX, CMD_GCM_ENCRYPT]) + iv + struct.pack('>HH', len(aad), len(plaintext))
        self.ser.write(hdr)
        st = self._read_hdr(CMD_GCM_ENCRYPT)
        if st == 0xFF:
            raise RuntimeError('FPGA has no active ML-KEM key loaded (run Encaps or Decaps first)')
        if st != 0x00:
            raise RuntimeError(f'GCM_ENCRYPT header failed: 0x{st:02x}')
        if aad:
            self.ser.write(aad)
        ct_out = bytearray()
        for off in range(0, len(plaintext), 16):
            chunk = plaintext[off:off + 16]
            self.ser.write(chunk)
            ct_out.extend(self._read_exact(len(chunk)))
        tag = self._read_exact(16)
        return bytes(ct_out), tag

    def gcm_decrypt(self, iv: bytes, aad: bytes, ciphertext: bytes, tag: bytes) -> tuple[bytes, bool]:
        assert len(iv) == 12 and len(tag) == 16
        hdr = bytes([SOF_TX, CMD_GCM_DECRYPT]) + iv + struct.pack('>HH', len(aad), len(ciphertext)) + tag
        self.ser.write(hdr)
        st = self._read_hdr(CMD_GCM_DECRYPT)
        if st == 0xFF:
            raise RuntimeError('FPGA has no active ML-KEM key loaded (run Encaps or Decaps first)')
        if st != 0x00:
            raise RuntimeError(f'GCM_DECRYPT header failed: 0x{st:02x}')
        if aad:
            self.ser.write(aad)
        pt_out = bytearray()
        for off in range(0, len(ciphertext), 16):
            chunk = ciphertext[off:off + 16]
            self.ser.write(chunk)
            pt_out.extend(self._read_exact(len(chunk)))
        auth_byte = self._read_exact(1)[0]
        return bytes(pt_out), (auth_byte == 0x01)


def run_demo(dev: Basys3HybridClient, message: str):
    from mlkem1024 import mlkem1024_keygen_internal, mlkem1024_encaps_internal
    from aes256_gcm_ref import aes256_gcm_encrypt

    print('=== Basys 3 Live CNSA 2.0 Hardware Demo (ML-KEM-1024 + AES-256-GCM @ 100 MHz) ===')
    print('[1/6] PING:', dev.ping())

    seed64 = os.urandom(64)
    t0 = time.perf_counter()
    ek, dk = dev.kem_keygen(seed64)
    t1 = time.perf_counter()
    ek_ref, dk_ref = mlkem1024_keygen_internal(seed64[:32], seed64[32:])
    assert ek == ek_ref and dk == dk_ref, 'Software reference KeyGen mismatch!'
    print(f'[2/6] Party A ML-KEM-1024 KeyGen PASS ({(t1-t0)*1e3:.1f} ms incl. UART) — ek=1568B, dk=3168B verified')

    m32 = os.urandom(32)
    ct = dev.kem_encaps(ek, m32)
    ss_ref, ct_ref = mlkem1024_encaps_internal(ek, m32)
    assert ct == ct_ref, 'Software reference Encaps ct mismatch!'
    print('[3/6] Party B ML-KEM-1024 Encaps PASS — ct=1568B verified; 256-bit ss loaded INTERNALLY (led[3]=ON)')

    iv = os.urandom(12)
    aad = b'SUBU-ASIC-BASYS3-CNSA2'
    pt = message.encode('utf-8')
    gcm_ct, tag = dev.gcm_encrypt(iv, aad, pt)
    gcm_ct_ref, tag_ref = aes256_gcm_encrypt(ss_ref, iv, aad, pt)
    assert gcm_ct == gcm_ct_ref and tag == tag_ref, 'AES-256-GCM Encrypt mismatch!'
    print(f'[4/6] Party B AES-256-GCM Encrypt PASS — CT={gcm_ct.hex()[:32]}... Tag={tag.hex()}')

    dev.zeroize()
    assert not dev.ping()['gcm_key_loaded']
    dev.kem_decaps(dk, ct)
    pt_out, ok = dev.gcm_decrypt(iv, aad, gcm_ct, tag)
    assert ok and pt_out == pt, 'AES-256-GCM Decrypt mismatch!'
    print(f'[5/6] Party A Zeroize -> Decaps -> GCM Decrypt PASS (led[5]=ON): "{pt_out.decode("utf-8")}"')

    # Tamper simulation: flip 1 bit in ciphertext
    bad_ct = bytes([gcm_ct[0] ^ 0x01]) + gcm_ct[1:] if gcm_ct else gcm_ct
    bad_tag = bytes([tag[0] ^ 0x01]) + tag[1:]
    _, bad_ok = dev.gcm_decrypt(iv, aad, bad_ct if gcm_ct else b'', tag if gcm_ct else bad_tag)
    assert not bad_ok, 'Tampered packet was NOT rejected!'
    print('[6/6] Tamper Attack Simulation PASS — 1-bit modification REJECTED (auth=FAIL, led[6]=ON)')
    dev.zeroize()
    print('ALL LIVE BASYS 3 CNSA 2.0 HARDWARE TESTS PASSED (board zeroized).')


def main():
    ap = argparse.ArgumentParser(description='Basys 3 PQC Hybrid CNSA 2.0 UART Demo Client')
    ap.add_argument('--port', required=True, help='Serial port (e.g. COM4 or /dev/ttyUSB1)')
    ap.add_argument('--baud', type=int, default=115200)
    ap.add_argument('--ping', action='store_true')
    ap.add_argument('--zeroize', action='store_true')
    ap.add_argument('--mode', choices=['demo', 'chat'], default='demo')
    ap.add_argument('--message', default='Merhaba Basys 3! Post-Quantum CNSA 2.0 (ML-KEM-1024 + AES-256-GCM)')
    args = ap.parse_args()

    dev = Basys3HybridClient(args.port, args.baud)
    try:
        if args.ping:
            print(dev.ping())
            return
        if args.zeroize:
            dev.zeroize()
            print('Hardware zeroize complete:', dev.ping())
            return
        if args.mode == 'demo':
            run_demo(dev, args.message)
        else:
            print('Setting up ML-KEM-1024 session on Basys 3...')
            ek, dk = dev.kem_keygen()
            ct = dev.kem_encaps(ek)
            dev.kem_decaps(dk, ct)
            print('Session established (256-bit ss isolated inside FPGA). Type messages (Ctrl+C to exit):')
            while True:
                msg = input('\nPlaintext > ').encode('utf-8')
                iv = os.urandom(12)
                c, t = dev.gcm_encrypt(iv, b'CHAT', msg)
                print(f'  FPGA Encrypted CT : {c.hex()}')
                print(f'  FPGA Auth Tag     : {t.hex()}')
                p, ok = dev.gcm_decrypt(iv, b'CHAT', c, t)
                print(f'  FPGA Decrypted    : {p.decode("utf-8", errors="replace")} [AUTH_OK={ok}]')
    finally:
        dev.close()


if __name__ == '__main__':
    main()

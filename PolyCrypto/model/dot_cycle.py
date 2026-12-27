"""Cycle-level transaction model of ntt_dot_core (K=4 for ML-KEM-1024)."""
from ntt import Q, G, mul


class DotCore:
    def __init__(self, impl=1, k=4):
        self.impl = impl
        self.k = k
        self.mem = [0] * 256
        self.reset()

    def reset(self):
        self.state = 'IDLE'
        self.step = 0
        self.vec = 0
        self.pair = 0
        self.idx = 0
        self.bad = False
        self.done = False
        self.error = False
        self.drain = 0

    def signals(self):
        return (
            self.state == 'IDLE',
            self.state == 'IN',
            self.state == 'OUT',
            self.drain if self.state == 'OUT' else 0,
        )

    def tick(self, start=False, valid=False, beat=(0, 0, 0, 0), ready=False, reset=False):
        if reset:
            self.reset()
            return
        self.done = self.error = False
        if self.state == 'IDLE' and start:
            self.state = 'IN'
            self.step = self.vec = self.pair = self.idx = 0
            self.bad = False
        elif self.state == 'IN' and valid:
            a0, a1, b0, b1 = beat
            bad = any(x >= Q for x in (a0, a1, b0, b1))
            self.bad |= bad
            self.ar0, self.ar1, self.br0, self.br1 = (0, 0, 0, 0) if bad else (a0, a1, b0, b1)
            self.acc0 = 0 if self.vec == 0 else self.mem[2 * self.pair]
            self.acc1 = 0 if self.vec == 0 else self.mem[2 * self.pair + 1]
            self.step = 0
            self.state = 'EX'
        elif self.state == 'EX':
            if self.step == 0:
                self.p00 = mul(self.ar0, self.br0, self.impl)
            elif self.step == 1:
                self.p11 = mul(self.ar1, self.br1, self.impl)
            elif self.step == 2:
                self.pg = mul(self.p11, G[self.pair], self.impl)
            elif self.step == 3:
                self.p01 = mul(self.ar0, self.br1, self.impl)
            else:
                p10 = mul(self.ar1, self.br0, self.impl)
                self.mem[2 * self.pair] = (self.acc0 + self.p00 + self.pg) % Q
                self.mem[2 * self.pair + 1] = (self.acc1 + self.p01 + p10) % Q
                self.step = 0
                self.state = 'IN'
                if self.pair == 127:
                    self.pair = 0
                    if self.vec == self.k - 1:
                        self.idx = 0
                        self.state = 'WIPE' if self.bad else 'OUT_RD'
                    else:
                        self.vec += 1
                else:
                    self.pair += 1
                return
            self.step += 1
        elif self.state == 'OUT_RD':
            self.drain = self.mem[self.idx]
            self.state = 'OUT'
        elif self.state == 'OUT' and ready:
            self.mem[self.idx] = 0
            if self.idx == 255:
                self.state = 'IDLE'
                self.done = True
            else:
                self.idx += 1
                self.state = 'OUT_RD'
        elif self.state == 'WIPE':
            self.mem[self.idx] = 0
            if self.idx == 255:
                self.state = 'IDLE'
                self.done = self.error = True
            else:
                self.idx += 1

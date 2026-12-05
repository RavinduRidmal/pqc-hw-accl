#!/usr/bin/env python3
"""
ntt_fpga.py - host driver for the Basys3 ML-KEM NTT/INTT accelerator.

Protocol (see ntt_uart_ctrl.vhd): command byte 0xA0 | flags
    LOAD=1  RUN=2  INVERSE=4  READ=8
reply: status 0x06 (ACK) / 0x15 (NAK), then 512 data bytes if READ.
Polynomials are 256 x 16-bit little-endian coefficients in 0..3328.
"""
import struct
import sys

Q = 3329
N = 256
ACK = 0x06
NAK = 0x15
CMD = 0xA0
LOAD, RUN, INVERSE, READ = 0x01, 0x02, 0x04, 0x08


# --------------------------------------------------------------------------
# Software reference of FIPS 203 (used for checking and for the offline model)
# --------------------------------------------------------------------------
def _bitrev7(i):
    return int(format(i, "07b")[::-1], 2)


ZETAS = [pow(17, _bitrev7(i), Q) for i in range(128)]


def ntt_ref(f):
    f = list(f)
    k, length = 1, 128
    while length >= 2:
        for start in range(0, N, 2 * length):
            z = ZETAS[k]
            k += 1
            for j in range(start, start + length):
                t = (z * f[j + length]) % Q
                f[j + length] = (f[j] - t) % Q
                f[j] = (f[j] + t) % Q
        length //= 2
    return f


def intt_ref(f):
    f = list(f)
    k, length = 127, 2
    while length <= 128:
        for start in range(0, N, 2 * length):
            z = ZETAS[k]
            k -= 1
            for j in range(start, start + length):
                t = f[j]
                f[j] = (t + f[j + length]) % Q
                f[j + length] = (z * (f[j + length] - t)) % Q
        length *= 2
    return [(x * 3303) % Q for x in f]


def multiply_ntts(f_hat, g_hat):
    """FIPS 203 Algorithm 11: product of two polynomials in the NTT domain."""
    h = [0] * N
    for i in range(128):
        gamma = pow(17, 2 * _bitrev7(i) + 1, Q)
        a0, a1 = f_hat[2 * i], f_hat[2 * i + 1]
        b0, b1 = g_hat[2 * i], g_hat[2 * i + 1]
        h[2 * i] = (a0 * b0 + a1 * b1 % Q * gamma) % Q
        h[2 * i + 1] = (a0 * b1 + a1 * b0) % Q
    return h


# --------------------------------------------------------------------------
# Driver
# --------------------------------------------------------------------------
class FpgaError(Exception):
    pass


class NttFpga:
    def __init__(self, port=None, baud=115200, timeout=2.0, ser=None):
        if ser is None:
            import serial  # pyserial
            ser = serial.Serial(port, baud, timeout=timeout)
        self.ser = ser
        self.resync()

    # -- low level ---------------------------------------------------------
    @staticmethod
    def _pack(poly):
        if len(poly) != N:
            raise ValueError("a polynomial needs exactly 256 coefficients")
        for c in poly:
            if not 0 <= c < Q:
                raise ValueError("coefficient %d is not reduced (0..%d)" % (c, Q - 1))
        return struct.pack("<256H", *poly)

    def _read(self, n):
        data = self.ser.read(n)
        if len(data) != n:
            raise FpgaError("timeout: expected %d bytes, got %d" % (n, len(data)))
        return data

    def _command(self, flags, poly=None, want_poly=False):
        payload = self._pack(poly) if flags & LOAD else b""
        self.ser.reset_input_buffer()
        self.ser.write(bytes([CMD | flags]) + payload)
        self.ser.flush()
        try:
            status = self._read(1)[0]
        except FpgaError:
            self.resync()
            raise
        if status != ACK:
            self.resync()
            raise FpgaError("FPGA answered NAK (0x%02X)" % status)
        if want_poly:
            return list(struct.unpack("<256H", self._read(512)))
        return None

    # -- public API --------------------------------------------------------
    def ping(self):
        self.ser.reset_input_buffer()
        self.ser.write(bytes([CMD]))
        self.ser.flush()
        return self.ser.read(1) == bytes([ACK])

    def resync(self, tries=3):
        """Drain stale bytes and make sure the link answers a ping."""
        import time
        for _ in range(tries):
            time.sleep(0.05)
            self.ser.reset_input_buffer()
            if self.ping():
                return
            time.sleep(0.6)         # let a pending FPGA-side timeout expire
        raise FpgaError("no answer from the FPGA (check port, baud rate, bitstream)")

    def ntt(self, poly):
        """Forward NTT (FIPS 203 Alg. 9), one round trip."""
        return self._command(LOAD | RUN | READ, poly, True)

    def intt(self, poly):
        """Inverse NTT (FIPS 203 Alg. 10, includes the 128^-1 scaling)."""
        return self._command(LOAD | RUN | INVERSE | READ, poly, True)

    # split operations, useful to keep data on the FPGA between steps
    def load(self, poly):
        self._command(LOAD, poly)

    def run(self, inverse=False):
        self._command(RUN | (INVERSE if inverse else 0))

    def read(self):
        return self._command(READ, None, True)

    def poly_mul(self, a, b):
        """a * b in Z_q[X]/(X^256+1): two NTTs and one INTT on the FPGA, the
        coefficient-wise product in software (FIPS 203 Alg. 11)."""
        return self.intt(multiply_ntts(self.ntt(a), self.ntt(b)))


# --------------------------------------------------------------------------
# Software model of the board (protocol-exact), for testing without hardware
# --------------------------------------------------------------------------
class SimulatedBoard:
    """Pretends to be the serial port of the FPGA; implements the same protocol."""

    def __init__(self):
        self.mem = [0] * N
        self.bad = False
        self.rx = bytearray()
        self.tx = bytearray()
        self.timeout = 0.1

    def reset_input_buffer(self):
        self.tx.clear()

    def flush(self):
        pass

    def write(self, data):
        self.rx += data
        self._process()

    def read(self, n):
        out = bytes(self.tx[:n])
        del self.tx[:n]
        return out

    def _process(self):
        while self.rx:
            cmd = self.rx[0]
            if cmd >> 4 != 0xA or (cmd & INVERSE and not cmd & RUN):
                del self.rx[0]
                self.tx.append(NAK)
                continue
            need = 1 + (512 if cmd & LOAD else 0)
            if len(self.rx) < need:
                return                      # wait for the rest (a real board times out)
            payload = bytes(self.rx[1:need])
            del self.rx[:need]
            ok = True
            if cmd & LOAD:
                vals = struct.unpack("<256H", payload)
                self.bad = any(v >= Q for v in vals)
                self.mem = [0 if v >= Q else v for v in vals]
            if (cmd & (RUN | READ)) and self.bad:
                ok = False
            if cmd & LOAD and self.bad:
                ok = False
            if ok and cmd & RUN:
                self.mem = intt_ref(self.mem) if cmd & INVERSE else ntt_ref(self.mem)
            self.tx.append(ACK if ok else NAK)
            if ok and cmd & READ:
                self.tx += struct.pack("<256H", *self.mem)


# --------------------------------------------------------------------------
# Self-test
# --------------------------------------------------------------------------
def schoolbook_mul(a, b):
    """Negacyclic convolution mod X^256 + 1 (reference for poly_mul)."""
    c = [0] * N
    for i in range(N):
        for j in range(N):
            k = i + j
            if k < N:
                c[k] = (c[k] + a[i] * b[j]) % Q
            else:
                c[k - N] = (c[k - N] - a[i] * b[j]) % Q
    return c


def selftest(fpga, rounds=5):
    import random
    rng = random.Random(1)
    assert fpga.ping(), "ping failed"
    for r in range(rounds):
        f = [rng.randrange(Q) for _ in range(N)]
        f[0], f[1] = 0, Q - 1
        f_hat = fpga.ntt(f)
        assert f_hat == ntt_ref(f), "NTT mismatch (round %d)" % r
        assert fpga.intt(f_hat) == f, "INTT round trip mismatch (round %d)" % r
        # data kept on the FPGA between steps
        fpga.load(f)
        fpga.run(False)
        fpga.run(True)
        assert fpga.read() == f, "split-command round trip mismatch (round %d)" % r
    a = [rng.randrange(Q) for _ in range(N)]
    b = [rng.randrange(Q) for _ in range(N)]
    assert fpga.poly_mul(a, b) == schoolbook_mul(a, b), "poly_mul mismatch"
    # error handling: an unreduced coefficient must be refused locally
    try:
        fpga.ntt([Q] + [0] * (N - 1))
        raise AssertionError("unreduced coefficient was accepted")
    except ValueError:
        pass
    print("all self-tests passed (%d rounds + poly_mul)" % rounds)


if __name__ == "__main__":
    args = sys.argv[1:]
    if not args or args[0] in ("-h", "--help"):
        print(__doc__)
        sys.exit(0)
    if args[0] == "--sim":
        selftest(NttFpga(ser=SimulatedBoard()))
    else:
        baud = int(args[1]) if len(args) > 1 else 115200
        selftest(NttFpga(args[0], baud))
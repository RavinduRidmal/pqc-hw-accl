import random

Q = 3329
N = 256
ZETA = 17
INV_128 = 3303


def bitrev7(x):
    """Reverse the lowest 7 bits of x."""
    result = 0
    for i in range(7):
        result = (result << 1) | ((x >> i) & 1)
    return result


def ntt(f):
    """
    Algorithm 9: NTT(f)

    Input:
        f: list of 256 coefficients in Z_q

    Output:
        NTT representation of f in Z_q
    """

    # Line 1: f_hat <- f
    f = f.copy()

    # Line 2
    i = 1

    # Line 3
    length = 128

    while length >= 2:

        # Line 4
        for start in range(0, 256, 2 * length):

            # zeta <- zeta^(BitRev7(i)) mod q
            zeta = pow(ZETA, bitrev7(i), Q)

            # Line 6
            i += 1

            # Lines 7-10
            for j in range(start, start + length):

                # Line 8
                t = (zeta * f[j + length]) % Q

                # Save old f[j] because it is needed twice
                old = f[j]

                # Line 9
                f[j + length] = (old - t) % Q

                # Line 10
                f[j] = (old + t) % Q

        # len <- len / 2
        length //= 2

    return f


def intt(f_hat):
    """
    Algorithm 10: NTT^(-1)(f_hat)

    Input:
        f_hat: list of 256 NTT coefficients in Z_q

    Output:
        Original polynomial representation in Z_q
    """

    # Line 1: f <- f_hat
    f = f_hat.copy()

    # Line 2
    i = 127

    # Line 3
    length = 2

    while length <= 128:

        # Line 4
        for start in range(0, 256, 2 * length):

            # zeta <- zeta^(BitRev7(i)) mod q
            zeta = pow(ZETA, bitrev7(i), Q)

            # Line 6
            i -= 1

            # Lines 7-10
            for j in range(start, start + length):

                # Line 8
                t = f[j]

                # Line 9
                f[j] = (t + f[j + length]) % Q

                # Line 10
                f[j + length] = (
                    zeta * (f[j + length] - t)
                ) % Q

        # len <- len * 2
        length *= 2

    # Line 14:
    # f <- f * 3303 mod q
    for j in range(256):
        f[j] = (f[j] * INV_128) % Q

    return f


# Generate random polynomial in Z_q
f = [random.randrange(Q) for _ in range(N)]

# Forward NTT
f_hat = ntt(f)

# Inverse NTT
f_recovered = intt(f_hat)

print("Original: ", f[:])
print("NTT:      ", f_hat[:])
print("Recovered:", f_recovered[:])

print("Correct:", f == f_recovered)

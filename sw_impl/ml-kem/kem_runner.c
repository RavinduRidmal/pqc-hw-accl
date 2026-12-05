#define _POSIX_C_SOURCE 199309L
#include <stdint.h>
#include <stddef.h>
#include <time.h>

/*
 * High-resolution C wrapper for PQClean ML-KEM implementations.
 * Measures operation execution time in nanoseconds without Python overhead.
 */

// Forward declarations for ML-KEM-512
int PQCLEAN_MLKEM512_CLEAN_crypto_kem_keypair_derand(uint8_t *pk, uint8_t *sk, const uint8_t *coins);
int PQCLEAN_MLKEM512_CLEAN_crypto_kem_enc_derand(uint8_t *ct, uint8_t *ss, const uint8_t *pk, const uint8_t *coins);
int PQCLEAN_MLKEM512_CLEAN_crypto_kem_dec(uint8_t *ss, const uint8_t *ct, const uint8_t *sk);

// Forward declarations for ML-KEM-768
int PQCLEAN_MLKEM768_CLEAN_crypto_kem_keypair_derand(uint8_t *pk, uint8_t *sk, const uint8_t *coins);
int PQCLEAN_MLKEM768_CLEAN_crypto_kem_enc_derand(uint8_t *ct, uint8_t *ss, const uint8_t *pk, const uint8_t *coins);
int PQCLEAN_MLKEM768_CLEAN_crypto_kem_dec(uint8_t *ss, const uint8_t *ct, const uint8_t *sk);

// Forward declarations for ML-KEM-1024
int PQCLEAN_MLKEM1024_CLEAN_crypto_kem_keypair_derand(uint8_t *pk, uint8_t *sk, const uint8_t *coins);
int PQCLEAN_MLKEM1024_CLEAN_crypto_kem_enc_derand(uint8_t *ct, uint8_t *ss, const uint8_t *pk, const uint8_t *coins);
int PQCLEAN_MLKEM1024_CLEAN_crypto_kem_dec(uint8_t *ss, const uint8_t *ct, const uint8_t *sk);

static inline uint64_t get_time_ns(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (uint64_t)ts.tv_sec * 1000000000ULL + (uint64_t)ts.tv_nsec;
}

/*
 * ML-KEM-512 Operations
 */
int run_mlkem512_keygen(uint8_t *pk, uint8_t *sk, const uint8_t *d, const uint8_t *z, uint64_t *time_ns) {
    uint8_t coins[64];
    for (int i = 0; i < 32; i++) coins[i] = d[i];
    for (int i = 0; i < 32; i++) coins[32 + i] = z[i];

    uint64_t t0 = get_time_ns();
    int ret = PQCLEAN_MLKEM512_CLEAN_crypto_kem_keypair_derand(pk, sk, coins);
    uint64_t t1 = get_time_ns();

    if (time_ns) *time_ns = t1 - t0;
    return ret;
}

int run_mlkem512_enc(uint8_t *ct, uint8_t *ss, const uint8_t *pk, const uint8_t *m, uint64_t *time_ns) {
    uint64_t t0 = get_time_ns();
    int ret = PQCLEAN_MLKEM512_CLEAN_crypto_kem_enc_derand(ct, ss, pk, m);
    uint64_t t1 = get_time_ns();

    if (time_ns) *time_ns = t1 - t0;
    return ret;
}

int run_mlkem512_dec(uint8_t *ss, const uint8_t *ct, const uint8_t *sk, uint64_t *time_ns) {
    uint64_t t0 = get_time_ns();
    int ret = PQCLEAN_MLKEM512_CLEAN_crypto_kem_dec(ss, ct, sk);
    uint64_t t1 = get_time_ns();

    if (time_ns) *time_ns = t1 - t0;
    return ret;
}

/*
 * ML-KEM-768 Operations
 */
int run_mlkem768_keygen(uint8_t *pk, uint8_t *sk, const uint8_t *d, const uint8_t *z, uint64_t *time_ns) {
    uint8_t coins[64];
    for (int i = 0; i < 32; i++) coins[i] = d[i];
    for (int i = 0; i < 32; i++) coins[32 + i] = z[i];

    uint64_t t0 = get_time_ns();
    int ret = PQCLEAN_MLKEM768_CLEAN_crypto_kem_keypair_derand(pk, sk, coins);
    uint64_t t1 = get_time_ns();

    if (time_ns) *time_ns = t1 - t0;
    return ret;
}

int run_mlkem768_enc(uint8_t *ct, uint8_t *ss, const uint8_t *pk, const uint8_t *m, uint64_t *time_ns) {
    uint64_t t0 = get_time_ns();
    int ret = PQCLEAN_MLKEM768_CLEAN_crypto_kem_enc_derand(ct, ss, pk, m);
    uint64_t t1 = get_time_ns();

    if (time_ns) *time_ns = t1 - t0;
    return ret;
}

int run_mlkem768_dec(uint8_t *ss, const uint8_t *ct, const uint8_t *sk, uint64_t *time_ns) {
    uint64_t t0 = get_time_ns();
    int ret = PQCLEAN_MLKEM768_CLEAN_crypto_kem_dec(ss, ct, sk);
    uint64_t t1 = get_time_ns();

    if (time_ns) *time_ns = t1 - t0;
    return ret;
}

/*
 * ML-KEM-1024 Operations
 */
int run_mlkem1024_keygen(uint8_t *pk, uint8_t *sk, const uint8_t *d, const uint8_t *z, uint64_t *time_ns) {
    uint8_t coins[64];
    for (int i = 0; i < 32; i++) coins[i] = d[i];
    for (int i = 0; i < 32; i++) coins[32 + i] = z[i];

    uint64_t t0 = get_time_ns();
    int ret = PQCLEAN_MLKEM1024_CLEAN_crypto_kem_keypair_derand(pk, sk, coins);
    uint64_t t1 = get_time_ns();

    if (time_ns) *time_ns = t1 - t0;
    return ret;
}

int run_mlkem1024_enc(uint8_t *ct, uint8_t *ss, const uint8_t *pk, const uint8_t *m, uint64_t *time_ns) {
    uint64_t t0 = get_time_ns();
    int ret = PQCLEAN_MLKEM1024_CLEAN_crypto_kem_enc_derand(ct, ss, pk, m);
    uint64_t t1 = get_time_ns();

    if (time_ns) *time_ns = t1 - t0;
    return ret;
}

int run_mlkem1024_dec(uint8_t *ss, const uint8_t *ct, const uint8_t *sk, uint64_t *time_ns) {
    uint64_t t0 = get_time_ns();
    int ret = PQCLEAN_MLKEM1024_CLEAN_crypto_kem_dec(ss, ct, sk);
    uint64_t t1 = get_time_ns();

    if (time_ns) *time_ns = t1 - t0;
    return ret;
}

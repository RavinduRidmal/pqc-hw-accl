#define _POSIX_C_SOURCE 199309L
#include "ntt_hook.h"

// Include original PQClean ntt.c with renamed entry points
#define PQCLEAN_MLKEM1024_CLEAN_ntt PQCLEAN_MLKEM1024_CLEAN_ntt_orig
#define PQCLEAN_MLKEM1024_CLEAN_invntt PQCLEAN_MLKEM1024_CLEAN_invntt_orig
#include "crypto_kem/ml-kem-1024/clean/ntt.c"
#undef PQCLEAN_MLKEM1024_CLEAN_ntt
#undef PQCLEAN_MLKEM1024_CLEAN_invntt

void PQCLEAN_MLKEM1024_CLEAN_ntt(int16_t r[256]) {
    if (g_ntt_hook) {
        g_ntt_hook(r, 0, 4);
    } else {
        PQCLEAN_MLKEM1024_CLEAN_ntt_orig(r);
    }
}

void PQCLEAN_MLKEM1024_CLEAN_invntt(int16_t r[256]) {
    if (g_ntt_hook) {
        g_ntt_hook(r, 1, 4);
    } else {
        PQCLEAN_MLKEM1024_CLEAN_invntt_orig(r);
    }
}

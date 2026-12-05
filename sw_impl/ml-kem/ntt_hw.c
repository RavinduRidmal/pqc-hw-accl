#define _POSIX_C_SOURCE 199309L
#include <stdint.h>
#include <stddef.h>

// Hook function pointer: (int16_t *r, int is_inv, int k)
// k is the parameter set dimension (2 for 512, 3 for 768, 4 for 1024)
typedef void (*ntt_hook_fn_t)(int16_t *r, int is_inv, int k);
static ntt_hook_fn_t g_ntt_hook = NULL;

void set_fpga_ntt_hook(ntt_hook_fn_t hook) {
    g_ntt_hook = hook;
}

// Wrap 512
#define PQCLEAN_MLKEM512_CLEAN_ntt PQCLEAN_MLKEM512_CLEAN_ntt_orig
#define PQCLEAN_MLKEM512_CLEAN_invntt PQCLEAN_MLKEM512_CLEAN_invntt_orig
#include "crypto_kem/ml-kem-512/clean/ntt.c"
#undef PQCLEAN_MLKEM512_CLEAN_ntt
#undef PQCLEAN_MLKEM512_CLEAN_invntt

void PQCLEAN_MLKEM512_CLEAN_ntt(int16_t r[256]) {
    if (g_ntt_hook) {
        g_ntt_hook(r, 0, 2);
    } else {
        PQCLEAN_MLKEM512_CLEAN_ntt_orig(r);
    }
}

void PQCLEAN_MLKEM512_CLEAN_invntt(int16_t r[256]) {
    if (g_ntt_hook) {
        g_ntt_hook(r, 1, 2);
    } else {
        PQCLEAN_MLKEM512_CLEAN_invntt_orig(r);
    }
}

// Wrap 768
#define PQCLEAN_MLKEM768_CLEAN_ntt PQCLEAN_MLKEM768_CLEAN_ntt_orig
#define PQCLEAN_MLKEM768_CLEAN_invntt PQCLEAN_MLKEM768_CLEAN_invntt_orig
#define PQCLEAN_MLKEM768_CLEAN_zetas PQCLEAN_MLKEM768_CLEAN_zetas_dup
#include "crypto_kem/ml-kem-768/clean/ntt.c"
#undef PQCLEAN_MLKEM768_CLEAN_ntt
#undef PQCLEAN_MLKEM768_CLEAN_invntt
#undef PQCLEAN_MLKEM768_CLEAN_zetas

void PQCLEAN_MLKEM768_CLEAN_ntt(int16_t r[256]) {
    if (g_ntt_hook) {
        g_ntt_hook(r, 0, 3);
    } else {
        PQCLEAN_MLKEM768_CLEAN_ntt_orig(r);
    }
}

void PQCLEAN_MLKEM768_CLEAN_invntt(int16_t r[256]) {
    if (g_ntt_hook) {
        g_ntt_hook(r, 1, 3);
    } else {
        PQCLEAN_MLKEM768_CLEAN_invntt_orig(r);
    }
}

// Wrap 1024
#define PQCLEAN_MLKEM1024_CLEAN_ntt PQCLEAN_MLKEM1024_CLEAN_ntt_orig
#define PQCLEAN_MLKEM1024_CLEAN_invntt PQCLEAN_MLKEM1024_CLEAN_invntt_orig
#define PQCLEAN_MLKEM1024_CLEAN_zetas PQCLEAN_MLKEM1024_CLEAN_zetas_dup
#include "crypto_kem/ml-kem-1024/clean/ntt.c"
#undef PQCLEAN_MLKEM1024_CLEAN_ntt
#undef PQCLEAN_MLKEM1024_CLEAN_invntt
#undef PQCLEAN_MLKEM1024_CLEAN_zetas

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

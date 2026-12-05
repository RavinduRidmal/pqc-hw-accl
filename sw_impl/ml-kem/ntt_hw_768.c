/* ntt_hw_768.c - ML-KEM-768 NTT/INTT interception (see ntt_hw_512.c for details) */
#define _POSIX_C_SOURCE 199309L
#include "ntt_hook.h"
#include <string.h>

#define PQCLEAN_MLKEM768_CLEAN_ntt PQCLEAN_MLKEM768_CLEAN_ntt_orig
#define PQCLEAN_MLKEM768_CLEAN_invntt PQCLEAN_MLKEM768_CLEAN_invntt_orig
#include "crypto_kem/ml-kem-768/clean/ntt.c"
#undef PQCLEAN_MLKEM768_CLEAN_ntt
#undef PQCLEAN_MLKEM768_CLEAN_invntt

void PQCLEAN_MLKEM768_CLEAN_ntt(int16_t r[256])
{
    if (g_ntt_hook)
    {
        g_ntt_hook(r, 0, 3);
    }
    else if (ntt_uart_is_open())
    {
        int16_t tmp[256];
        if (ntt_uart_ntt(r, tmp) == 0)
        {
            memcpy(r, tmp, sizeof(tmp));
            return;
        }
    }
    PQCLEAN_MLKEM768_CLEAN_ntt_orig(r);
}

void PQCLEAN_MLKEM768_CLEAN_invntt(int16_t r[256])
{
    if (g_ntt_hook)
    {
        g_ntt_hook(r, 1, 3);
    }
    else if (ntt_uart_is_open())
    {
        int16_t tmp[256];
        if (ntt_uart_intt(r, tmp) == 0)
        {
            memcpy(r, tmp, sizeof(tmp));
            return;
        }
    }
    PQCLEAN_MLKEM768_CLEAN_invntt_orig(r);
}

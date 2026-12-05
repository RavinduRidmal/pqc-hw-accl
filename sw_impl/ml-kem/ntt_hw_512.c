/*
 * ntt_hw_512.c - ML-KEM-512 NTT/INTT interception.
 *
 * Compiles the original PQClean ntt.c with renamed symbols (_orig suffix),
 * then provides new PQCLEAN_MLKEM512_CLEAN_ntt / _invntt that delegate to
 * either the FPGA UART accelerator (via ntt_uart.h) or the software fallback.
 * The g_ntt_hook pointer (from ntt_hook.h) is also honoured for the Python
 * ctypes binding path — when NULL the UART driver is called directly.
 */
#define _POSIX_C_SOURCE 199309L
#include "ntt_hook.h"
#include <string.h>

/* Rename PQClean symbols before pulling in the original source */
#define PQCLEAN_MLKEM512_CLEAN_ntt PQCLEAN_MLKEM512_CLEAN_ntt_orig
#define PQCLEAN_MLKEM512_CLEAN_invntt PQCLEAN_MLKEM512_CLEAN_invntt_orig
#include "crypto_kem/ml-kem-512/clean/ntt.c"
#undef PQCLEAN_MLKEM512_CLEAN_ntt
#undef PQCLEAN_MLKEM512_CLEAN_invntt

void PQCLEAN_MLKEM512_CLEAN_ntt(int16_t r[256])
{
    if (g_ntt_hook)
    {
        /* Python ctypes path (used when calling from notebook via ctypes) */
        g_ntt_hook(r, 0, 2);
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
    /* fallback: pure software NTT */
    PQCLEAN_MLKEM512_CLEAN_ntt_orig(r);
}

void PQCLEAN_MLKEM512_CLEAN_invntt(int16_t r[256])
{
    if (g_ntt_hook)
    {
        g_ntt_hook(r, 1, 2);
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
    PQCLEAN_MLKEM512_CLEAN_invntt_orig(r);
}

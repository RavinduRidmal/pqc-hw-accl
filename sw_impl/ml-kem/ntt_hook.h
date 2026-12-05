#ifndef NTT_HOOK_H
#define NTT_HOOK_H

#include <stdint.h>

/*
 * Callback signature for hardware-accelerated NTT:
 * r: array of 256 coefficients (in/out)
 * is_inv: 0 for forward NTT, 1 for inverse NTT
 * k: Kyber rank parameter (2 for 512, 3 for 768, 4 for 1024)
 */
typedef void (*ntt_hook_fn_t)(int16_t *r, int is_inv, int k);

void set_fpga_ntt_hook(ntt_hook_fn_t hook);
extern ntt_hook_fn_t g_ntt_hook;

#endif /* NTT_HOOK_H */

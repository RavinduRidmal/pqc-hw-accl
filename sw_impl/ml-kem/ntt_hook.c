#include "ntt_hook.h"
#include "ntt_uart.h"

ntt_hook_fn_t g_ntt_hook = NULL;

void set_fpga_ntt_hook(ntt_hook_fn_t hook) {
    g_ntt_hook = hook;
}

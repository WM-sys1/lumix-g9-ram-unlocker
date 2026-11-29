#include <stdint.h>

typedef void (*dcache_clean_fn)(void *addr, uint32_t size);
typedef void (*icache_inv_fn)(void);
typedef uint32_t (*payload_fn)(const void *api);

typedef struct {
    uint32_t version;
    uint32_t fs_get_volume;
    uint32_t fs_open;
    uint32_t fs_read;
    uint32_t fs_close;
    uint32_t dcache_clean;
    uint32_t icache_inv_all;
    uint32_t status_block;
} g9_api_t;

/* Zero-SD-Card RAM-exec entry stub @ 0x06A70000.
   Populates g9_api_t @ 0x06A70F40, flushes caches, invokes payload_main @ 0x06A71001,
   records status 0x69000007 at 0x06A70F00, and returns cleanly to Activation UI. */
__attribute__((section(".text.entry")))
uint32_t ram_exec_stub(uint32_t *out_flag) {
    if (out_flag) *out_flag = 0u;
    volatile uint32_t *st = (volatile uint32_t *)0x06a70f00u;
    volatile g9_api_t *api = (volatile g9_api_t *)0x06a70f40u;
    api->version        = 1u;
    api->fs_get_volume  = 0x063c7485u;
    api->fs_open        = 0x063c604fu;
    api->fs_read        = 0x063c6277u;
    api->fs_close       = 0x063c6185u;
    api->dcache_clean   = 0x064168a5u;
    api->icache_inv_all = 0x0641698fu;
    api->status_block   = 0x06a70f00u;

    dcache_clean_fn dc = (dcache_clean_fn)0x064168a5u;
    icache_inv_fn   ic = (icache_inv_fn)0x0641698fu;
    dc((void *)0x06a71000u, 0x00010000u);
    ic();

    payload_fn entry = (payload_fn)0x06a71001u;
    st[1] = entry((const void *)api);
    st[0] = 0x69000007u;
    return 0u;
}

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

/* 1-Shot Zero-Tap Auto-Run body (linked at 0x06A70020 behind the 32-byte trampoline @ 0x06A70000).
   Fires automatically on the very next AVIO_FB_PUBLISH (0x06418BB0) frame (~16ms after USB write),
   atomically restores 0x06418BB0 to 0x0004B570, runs payload_main from RAM (<0.2ms, zero SD I/O),
   and returns cleanly to the trampoline which resumes AVIO_FB_PUBLISH! */
__attribute__((section(".text.entry")))
void ram_auto_exec_c(void) {
    dcache_clean_fn dc = (dcache_clean_fn)0x064168a5u;
    icache_inv_fn   ic = (icache_inv_fn)0x0641698fu;

    /* 1. Atomically restore AVIO_FB_PUBLISH prologue so this 1-shot runs strictly once
          and payload_main's install_osd_hook() sees stock 0xB570 cleanly! */
    *(volatile uint32_t *)0x06418bb0u = 0x0004b570u;
    dc((void *)0x06418b80u, 64u);
    ic();

    /* 2. Populate g9_api_t @ 0x06A70F40 */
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

    /* 3. Flush caches for RAM-uploaded PAYLOAD.BIN body + SCRIPT.TXT */
    dc((void *)0x06a71000u, 0x00010000u);
    ic();

    /* 4. Execute payload_main(api) directly from RAM! */
    payload_fn entry = (payload_fn)0x06a71001u;
    st[1] = entry((const void *)api);
    st[0] = 0x69000007u;
}

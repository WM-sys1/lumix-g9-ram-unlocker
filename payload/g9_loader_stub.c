#include <stdint.h>

#define PAYLOAD_ADDR   0x06a71000u
#define PAYLOAD_MAX    0x00040000u /* 256 KB */
#define STATUS_ADDR    0x06a70f00u
#define API_ADDR       0x06a70f40u
#define PAYLOAD_MAGIC  0x444c3947u /* "G9LD" */
#define RET_CLEAN_EXIT 0x8000000bu /* activation_import clean abort code */

typedef int  (*fs_get_volume_fn)(uint32_t slot, uint32_t *out_vol);
typedef int  (*fs_open_fn)(uint32_t vol, uint32_t *out_fd, const char *path,
                           uint32_t flags, uint32_t mode, uint32_t reserved);
typedef int  (*fs_read_fn)(uint32_t fd, void *buf, uint32_t size,
                           uint32_t *out_read, uint32_t a4, uint32_t a5);
typedef int  (*fs_close_fn)(uint32_t fd, uint32_t a1);
typedef void (*dcache_clean_fn)(void *addr, uint32_t size);
typedef void (*icache_inv_fn)(void);

typedef struct {
    uint32_t magic;
    uint32_t version;
    uint32_t body_size;
    uint32_t crc32;
} g9_payload_hdr_t;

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

typedef uint32_t (*payload_entry_fn)(const g9_api_t *api);

static uint32_t calc_crc32(const uint8_t *data, uint32_t len) {
    uint32_t crc = 0xffffffffu;
    for (uint32_t i = 0; i < len; ++i) {
        crc ^= data[i];
        for (int b = 0; b < 8; ++b) {
            uint32_t mask = -(crc & 1u);
            crc = (crc >> 1) ^ (0xedb88320u & mask);
        }
    }
    return ~crc;
}

__attribute__((section(".text.entry")))
uint32_t g9_loader_entry(uint32_t *out_type) {
    volatile uint32_t *st = (volatile uint32_t *)STATUS_ADDR;
    if (out_type) *out_type = 0;
    st[0] = 0x69000001u;
    st[1] = 0;
    st[2] = 0;
    st[3] = 0;

    fs_get_volume_fn fs_get_vol = (fs_get_volume_fn)(0x063c7484u | 1u);
    fs_open_fn       fs_open    = (fs_open_fn)(0x063c604eu | 1u);
    fs_read_fn       fs_read    = (fs_read_fn)(0x063c6276u | 1u);
    fs_close_fn      fs_close   = (fs_close_fn)(0x063c6184u | 1u);
    dcache_clean_fn  dc_clean   = (dcache_clean_fn)(0x064168a4u | 1u);
    icache_inv_fn    ic_inv     = (icache_inv_fn)(0x0641698eu | 1u);

    /* Stack-built path avoids .rodata relocations completely */
    char path[28];
    path[0]='\\'; path[1]='P'; path[2]='R'; path[3]='I'; path[4]='V';
    path[5]='A';  path[6]='T'; path[7]='E'; path[8]='\\'; path[9]='G';
    path[10]='9'; path[11]='_'; path[12]='M'; path[13]='O'; path[14]='D';
    path[15]='\\'; path[16]='P'; path[17]='A'; path[18]='Y'; path[19]='L';
    path[20]='O'; path[21]='A'; path[22]='D'; path[23]='.'; path[24]='B';
    path[25]='I'; path[26]='N'; path[27]='\0';

    uint32_t vol = 0, fd = 0, nread = 0;
    int got_vol = 0, opened = 0, last_open_rc = 0;
    for (uint32_t slot = 0; slot < 3u; ++slot) {
        if (fs_get_vol(slot, &vol) == 0) {
            got_vol |= (1 << slot);
            last_open_rc = fs_open(vol, &fd, path, 0, 2, 0);
            if (last_open_rc == 0) {
                opened = 1;
                break;
            }
        }
    }
    if (!got_vol) {
        st[0] = 0x69000002u;
        return RET_CLEAN_EXIT;
    }
    if (!opened) {
        st[1] = (uint32_t)last_open_rc;
        st[2] = (uint32_t)got_vol;
        st[0] = 0x69000003u;
        return RET_CLEAN_EXIT;
    }

    g9_payload_hdr_t hdr;
    if (fs_read(fd, &hdr, sizeof(hdr), &nread, 0, 0) != 0 ||
        nread != sizeof(hdr) ||
        hdr.magic != PAYLOAD_MAGIC ||
        hdr.version != 1u ||
        hdr.body_size < 4u ||
        hdr.body_size > PAYLOAD_MAX) {
        fs_close(fd, 0);
        st[0] = 0x69000004u;
        return RET_CLEAN_EXIT;
    }

    uint8_t *dst = (uint8_t *)PAYLOAD_ADDR;
    if (fs_read(fd, dst, hdr.body_size, &nread, 0, 0) != 0 ||
        nread != hdr.body_size) {
        fs_close(fd, 0);
        st[0] = 0x69000005u;
        return RET_CLEAN_EXIT;
    }
    fs_close(fd, 0);

    st[3] = hdr.body_size;
    if (calc_crc32(dst, hdr.body_size) != hdr.crc32) {
        st[0] = 0x69000006u;
        return RET_CLEAN_EXIT;
    }

    dc_clean(dst, hdr.body_size);
    ic_inv();

    g9_api_t *api = (g9_api_t *)API_ADDR;
    api->version        = 1u;
    api->fs_get_volume  = 0x063c7484u | 1u;
    api->fs_open        = 0x063c604eu | 1u;
    api->fs_read        = 0x063c6276u | 1u;
    api->fs_close       = 0x063c6184u | 1u;
    api->dcache_clean   = 0x064168a4u | 1u;
    api->icache_inv_all = 0x0641698eu | 1u;
    api->status_block   = STATUS_ADDR;

    payload_entry_fn entry = (payload_entry_fn)(PAYLOAD_ADDR | 1u);
    st[1] = entry(api);
    st[0] = 0x69000007u;
    return RET_CLEAN_EXIT;
}

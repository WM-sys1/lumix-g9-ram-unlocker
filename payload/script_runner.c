#include <stdint.h>

#define SCRIPT_BUF_ADDR 0x06a80000u
#define SCRIPT_MAX_LEN  16384u
#define LOG_BUF_ADDR    0x06a84000u
#define TRAMP_ADDR      0x06a70800u
#define OSD_TRAMP_ADDR  0x06a70840u
#define WIFI_TRAMP_ADDR 0x06a70880u
#define HOOK_STATE_ADDR  0x06a70e00u
#define OSD_STATE_ADDR   0x06a70e40u
#define AUTO_STATE_ADDR  0x06a70ea0u
#define REMOTE_MBOX_ADDR 0x86a70ec0u /* uncached alias for instant USB writes! */
#define API_ADDR         0x06a70f40u
#define CLOCK_1HZ_ADDR   0x081ce308u /* live-verified 1 Hz wall clock */
#define FSM_DISPATCH     0x063f2482u /* leaf state-handler dispatcher (clean swallow!) */
#define FSM_DISPATCH_OLD 0x063f299cu
#define AVIO_FB_PUBLISH  0x06418bb0u
#define WIFI_ACCCTRL     0x077c5fbcu /* Netmw_set_wlv_accctrl in postboot5.bin */
#define WIFI_LV_43_A     0x073fa04cu /* 640x480 4:3 Wi-Fi Live View table */
#define WIFI_LV_43_B     0x073fa060u
#define WIFI_LV_169_A    0x073fa074u /* 640x360 16:9 Wi-Fi Live View table */
#define WIFI_LV_169_B    0x073fa088u
#define LUT_ALLMODE_ADDR 0x063f47f6u /* Photo Style View Assist guard: 0xe013 -> 0xe02f */
#define SET_VLOG_VA_FN   0x063f47a8u /* set_vlog_view_assist(lut_id 0..4, lcd_en, hdmi_en) */
#define AVIO_READ_LUT_FN 0x064caea0u /* AVIO_ReadLUTFile(slot 1..4, ram_addr, byte_size) */
#define AVIO_WFM_MUTE_FN 0x064bfe20u /* AVIO_WfmForceMute(1=hide WFM, 0=restore WFM) */
#define VA_STATE_LCD_EN  0x081c002du /* live LCD View Assist active byte (0/1) */
#define VA_STATE_LCD_ID  0x081c002eu /* live LCD View Assist LUT slot (0..4) */
#define VA_MENU_LUT_ID   0x084034e4u /* menu V-Log View Assist LUT slot (0..4) */
#define VA_MENU_LCD_EN   0x084034e5u /* menu V-Log View Assist LCD enable (0/1) */
#define VA_MENU_HDMI_EN  0x084034e6u /* menu V-Log View Assist HDMI enable (0/1) */
#define RAM_LUT_HDR_ADDR 0x06a88000u /* [0]="RLUT", [1]=slot(1..4), [2]=len, +0x10=VLT ASCII */
#define ACTIVE_SCREEN_ID 0x081b6218u
#define OSD_FB0_PHYS     0x0c9d9800u
#define OSD_FB1_PHYS     0x0ce89800u
#define OSD_STRIDE       1280u
#define OSD_W            720u
#define OSD_H            480u
#define UI_KEY_GRP       0x0f000002u
#define KEY_PRESS_GRP    0x0f000003u
#define KEY_SHUTTER_HALF 0x5fu /* live-verified G9 shutter half-press */
#define KEY_SHUTTER_FULL 0x60u /* live-verified G9 shutter full-press (take photo) */
#define MENU_X           80u
#define MENU_Y           14u
#define MENU_W           560u
#define MENU_H           382u /* ends at y=396, cleanly above the bottom L/R audio level meter! */
#define MENU_ITEMS       10u

typedef int  (*fs_get_volume_fn)(uint32_t slot, uint32_t *out_vol);
typedef int  (*fs_open_fn)(uint32_t vol, uint32_t *out_fd, const char *path,
                           uint32_t flags, uint32_t mode, uint32_t reserved);
typedef int  (*fs_read_fn)(uint32_t fd, void *buf, uint32_t size,
                           uint32_t *out_read, uint32_t a4, uint32_t a5);
typedef int  (*fs_write_fn)(uint32_t fd, const void *buf, uint32_t size,
                            uint32_t *out_written, uint32_t a4, uint32_t a5);
typedef int  (*fs_create_fn)(uint32_t vol, const char *path,
                             uint32_t a2, uint32_t a3, uint32_t a4);
typedef int  (*fs_close_fn)(uint32_t fd, uint32_t a1);
typedef void (*dcache_clean_fn)(void *addr, uint32_t size);
typedef void (*icache_inv_fn)(void);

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

typedef struct {
    uint32_t magic;        /* 0x42544e32 "BTN2" once initialized */
    uint32_t active;       /* 1 if FSM_EVENT_DISPATCH hook installed */
    uint32_t busy;         /* re-entrancy guard */
    uint32_t trigger_key;  /* default 0x0F (KEY_Q_MENU) */
    uint32_t consec_hits;  /* consecutive presses of trigger_key */
    uint32_t total_keys;   /* total KEY_PRESS_EVENT_GROUP presses */
    uint32_t ring_idx;
    uint32_t ring[8];      /* last 8 key codes pressed */
} g9_hook_state_t;

typedef struct {
    uint32_t magic;        /* 0x4f534435 "OSD5" once initialized */
    uint32_t active;       /* 1 if AVIO_FB_PUBLISH hook installed */
    uint32_t mode;         /* 0=off, 1=2.39, 2=2.00, 3=1.85, 4=9:16, 5=4:5, 6=1:1, 7=thirds, 8=cross */
    uint32_t color;        /* premultiplied RGBA8888, default 0xffffffe0 */
    uint32_t flips;        /* number of valid OSD frames drawn */
    uint32_t last_fb;      /* last physical FB seen */
    uint32_t menu_enabled; /* 1 if Magic Menu 2-button combo active */
    uint32_t menu_open;    /* 1 if Magic Menu overlay currently visible */
    uint32_t cursor;       /* 0..MENU_ITEMS-1 */
    uint32_t hide_in_menu; /* 1 = auto-hide frame guides outside Live View (0x1001) */
    uint32_t combo_k1;     /* default 0x08 (KEY_PLAY) */
    uint32_t combo_k2;     /* default 0x0f (KEY_Q_MENU) */
    uint32_t prev_key;     /* previous key pressed for 2-key sequence */
    uint32_t last_key;     /* last key seen (shown in Magic Menu header & live pill) */
    uint32_t color_idx;    /* 0=white, 1=gold, 2=cyan, 3=red */
    uint32_t open_flip;    /* os->flips snapshot when menu opened */
    uint32_t last_grp;     /* low byte of last event group */
    uint32_t hud_mode;     /* 0=OFF (clean), 1=CINEMA HUD, 2=KEY DEBUG (G:XX K:YY) */
    uint32_t trig_idx;     /* 0=WB(0x2D), 1=ISO(0x2C), 2=FN5(0x19), 3=FN2(0x0A) */
    uint32_t menu_page;    /* 0=Page 1 (Core/OSD), 1=Page 2 (Tier 3 Automation) */
    uint32_t wifi_hd;      /* 0=VGA (640x360), 1=540p (960x540), 2=720p (1280x720) */
    uint32_t wifi_active;  /* 1 if Netmw_set_wlv_accctrl Wi-Fi bridge hook installed */
    uint32_t lut_slot;     /* 0=OFF, 1=V-709(0), 2=LUT1, 3=LUT2, 4=LUT3, 5=LUT4 */
    uint32_t pass_next_wb; /* 1 = let next WB (0x2D) press pass through to native WB menu! */
} g9_osd_state_t;

typedef struct {
    uint32_t mode;         /* 0=OFF, 1=T-LAPSE, 2=BULB SEQ, 3=F-STACK, 4=F-PULL */
    uint32_t running;      /* 1 if automation sequence is currently active */
    uint32_t interval_idx; /* index into {2,5,10,30,60,120,180,300} seconds */
    uint32_t count_idx;    /* index into {5,10,20,30,60,120,300} shots/steps */
    uint32_t focus_dir;    /* 0=FAR (0x32), 1=NEAR (0x31) */
    uint32_t done;         /* shots or steps completed so far */
    uint32_t target;       /* total shots or steps */
    uint32_t next_tick;    /* target flip count for next action */
    uint32_t phase;        /* sub-phase for Bulb / F-Stack / T-Lapse */
    uint32_t enabled;      /* 0=disabled (default, opt-in via 'automations on') */
} g9_auto_state_t;

typedef struct {
    uint32_t pending;      /* write 1 from Mac via g9_ram_tool to inject a button press! */
    uint32_t group;        /* e.g. 0x0f000003 */
    uint32_t key;          /* e.g. 0x2d (WB), 0x05 (Up), 0x06 (Down), 0x07 (Set) */
    uint32_t arg;          /* usually 0 */
} g9_remote_mbox_t;

uint32_t payload_main(const g9_api_t *api);
static uint32_t btn_hook_c(uint32_t group, uint32_t key, uint32_t arg);
static int  install_btn_hook(int enable, dcache_clean_fn dc, icache_inv_fn ic);
static void osd_hook_c(const uint32_t *req);
static int  install_osd_hook(int enable, dcache_clean_fn dc, icache_inv_fn ic);
static int  apply_wifi_hd(uint32_t level, dcache_clean_fn dc);
static void wifi_accctrl_hook_c(void *req);
static int  install_wifi_hook(int enable, dcache_clean_fn dc, icache_inv_fn ic);
static void osd_hline(volatile uint32_t *pix, uint32_t y, uint32_t x0, uint32_t x1, uint32_t col);
static void osd_vline(volatile uint32_t *pix, uint32_t x, uint32_t y0, uint32_t y1, uint32_t col);
static void osd_fill_rect(volatile uint32_t *pix, uint32_t x, uint32_t y, uint32_t w, uint32_t h, uint32_t col);
static void osd_draw_char(volatile uint32_t *pix, uint32_t x, uint32_t y, char ch, uint32_t fg);
static void osd_draw_str(volatile uint32_t *pix, uint32_t x, uint32_t y, const char *s, uint32_t fg);
static void osd_draw_menu(volatile uint32_t *pix);
static void menu_redraw_both(int clear_only);
static void menu_toggle_item(int dir);
static int  write_log_txt(uint32_t vol, uint32_t ok_cnt, uint32_t err_cnt);
static int  next_tok(const char **pp, const char *end, const char **tok_s, uint32_t *tok_len);
static int  parse_hex(const char *s, uint32_t len, uint32_t *out);
static int  parse_dec(const char *s, uint32_t len, uint32_t *out);
static int  safe_w16(uint32_t addr, uint16_t exp, uint16_t nw, dcache_clean_fn dc, int *tc);
static int  safe_w32(uint32_t addr, uint32_t exp, uint32_t nw, dcache_clean_fn dc, int *tc);
static int  force_w32(uint32_t addr, uint32_t nw, dcache_clean_fn dc, int *tc);
static uint32_t fnv1a_ci(const char *s, uint32_t len);
static char *append_hex(char *p, uint32_t v, int digits);

/* Verified case-insensitive FNV-1a 32-bit hashes */
#define H_VLOG         0xfd31e435u /* "vlog" */
#define H_NOLIMIT      0x9b2bb9e9u /* "nolimit" */
#define H_ALLI_4K30    0x8a306b8eu /* "alli_4k30" */
#define H_ALLI_4K24    0x8c32ad4bu /* "alli_4k24" */
#define H_ALLI_FHD60   0x7fbde0f0u /* "alli_fhd60" */
#define H_ALLI_FHD30   0x1dca129du /* "alli_fhd30" */
#define H_ALLI_FHD24   0x13c7c448u /* "alli_fhd24" */
#define H_ANAMO_6K     0x1f512be9u /* "anamo_6k" */
#define H_HEVC_VLOG    0x2a44594eu /* "hevc_vlog" */
#define H_BR_4K60      0x5d83b631u /* "br_4k60" */
#define H_BR_4K30_10B  0xe95ce3deu /* "br_4k30_10b" */
#define H_BR_HEVC      0x2226f8feu /* "br_hevc" */
#define H_LOG          0x3f515151u /* "log" */
#define H_BTNHOOK      0x307482c0u /* "btnhook" */
#define H_TRIGGER_KEY  0xdeded973u /* "trigger_key" */
#define H_GUIDE        0xa1c9924bu /* "guide" */
#define H_GUIDE_COLOR  0xf91f8503u /* "guide_color" */
#define H_239          0x32ea44b1u /* "239" */
#define H_200          0xc3e7575du /* "200" */
#define H_185          0xf41f97dbu /* "185" */
#define H_916          0xddcd134bu /* "916" */
#define H_45           0x8ce38d62u /* "45" */
#define H_11           0x1ceb2bd7u /* "11" */
#define H_THIRDS       0x206e6437u /* "thirds" */
#define H_CROSS        0x29f5189bu /* "cross" */
#define H_MAGICMENU    0x6650c443u /* "magicmenu" */
#define H_MENU_COMBO   0x26f20ce7u /* "menu_combo" */
#define H_HIDE_IN_MENU 0x9cc00535u /* "hide_in_menu" */
#define H_W16          0xd31d7849u /* "w16" */
#define H_W32          0x67185117u /* "w32" */
#define H_FLUSH        0xb2f3fe9du /* "flush" */
#define H_ON           0x61342fd0u /* "on" */
#define H_OFF          0xab3a8a0au /* "off" */
#define H_ONE          0x340ca71cu /* "1" */
#define H_ZERO         0x350ca8afu /* "0" */
#define H_WIFI_HD      0x61ddeab9u /* "wifi_hd" */
#define H_540P         0x1ce29cacu /* "540p" */
#define H_720P         0xcac449ccu /* "720p" */
#define H_VGA          0x7d34ddd1u /* "vga" */
#define H_LUT_ALL      0x690409dau /* "lut_all" */
#define H_AUTOMATIONS  0xf7882f1bu /* "automations" */

/* ENTRY POINT: MUST BE FIRST FUNCTION IN .text.entry (offset 0x0 -> 0x06a71000) */
__attribute__((section(".text.entry")))
uint32_t payload_main(const g9_api_t *api) {
    volatile uint32_t *st = (volatile uint32_t *)api->status_block;
    fs_get_volume_fn fs_get_vol = (fs_get_volume_fn)api->fs_get_volume;
    fs_open_fn       fs_open    = (fs_open_fn)api->fs_open;
    fs_read_fn       fs_read    = (fs_read_fn)api->fs_read;
    fs_close_fn      fs_close   = (fs_close_fn)api->fs_close;
    dcache_clean_fn  dc_clean   = (dcache_clean_fn)api->dcache_clean;
    icache_inv_fn    ic_inv     = (icache_inv_fn)api->icache_inv_all;

    volatile g9_hook_state_t *hs = (volatile g9_hook_state_t *)HOOK_STATE_ADDR;
    if (hs->magic != 0x42544e32u) {
        hs->magic = 0x42544e32u;
        hs->active = 0;
        hs->busy = 0;
        hs->trigger_key = 0x0fu; /* KEY_Q_MENU default */
        hs->consec_hits = 0;
        hs->total_keys = 0;
        hs->ring_idx = 0;
        for (int i = 0; i < 8; ++i) hs->ring[i] = 0;
    }

    volatile g9_osd_state_t *os = (volatile g9_osd_state_t *)OSD_STATE_ADDR;
    if (os->magic != 0x4f534442u) {
        os->magic = 0x4f534442u;
        os->active = 0;
        os->mode = 0;
        os->color = 0xffffffe0u;
        os->flips = 0;
        os->last_fb = 0;
        os->menu_enabled = 0;
        os->menu_open = 0;
        os->cursor = 0;
        os->hide_in_menu = 1;
        os->combo_k1 = 0x2du; /* default trigger: WB (0x2D) */
        os->combo_k2 = 0x2du;
        os->prev_key = 0;
        os->last_key = 0;
        os->color_idx = 0;
        os->open_flip = 0;
        os->last_grp = 0;
        os->hud_mode = 1u;    /* default: CINEMA HUD */
        os->trig_idx = 0u;    /* default: WB (0x2D) */
        os->menu_page = 0u;   /* Page 1 */
        os->wifi_hd = 0u;     /* default: VGA 640x360 */
        os->wifi_active = 0u;
        os->lut_slot = 0u;    /* default: OFF */
        os->pass_next_wb = 0u;
        volatile g9_auto_state_t *au = (volatile g9_auto_state_t *)AUTO_STATE_ADDR;
        au->mode = 1u;        /* T-LAPSE ready */
        au->running = 0u;
        au->interval_idx = 1u;/* 5s */
        au->count_idx = 1u;   /* 10 shots */
        au->focus_dir = 0u;   /* FAR */
        au->done = 0u;
        au->target = 10u;
        au->next_tick = 0u;
        au->phase = 0u;
        au->enabled = 0u;     /* opt-in experimental automations default OFF */
        volatile g9_remote_mbox_t *mb = (volatile g9_remote_mbox_t *)REMOTE_MBOX_ADDR;
        mb->pending = 0;
        mb->group = 0;
        mb->key = 0;
        mb->arg = 0;
    }

    char *buf = (char *)SCRIPT_BUF_ADDR;
    uint32_t vol = 0, fd = 0, nread = 0;
    int from_ram = 0;
    volatile uint32_t *ram_hdr = (volatile uint32_t *)0x06a7ffe0u;
    if (ram_hdr[0] == 0x52414d53u && ram_hdr[1] > 0u && ram_hdr[1] < SCRIPT_MAX_LEN) {
        nread = ram_hdr[1];
        buf[nread] = '\0';
        from_ram = 1;
    } else {
        char path[27];
        path[0]='\\'; path[1]='P'; path[2]='R'; path[3]='I'; path[4]='V';
        path[5]='A';  path[6]='T'; path[7]='E'; path[8]='\\'; path[9]='G';
        path[10]='9'; path[11]='_'; path[12]='M'; path[13]='O'; path[14]='D';
        path[15]='\\'; path[16]='S'; path[17]='C'; path[18]='R'; path[19]='I';
        path[20]='P'; path[21]='T'; path[22]='.'; path[23]='T'; path[24]='X';
        path[25]='T'; path[26]='\0';

        int opened = 0;
        for (uint32_t slot = 0; slot < 3u; ++slot) {
            if (fs_get_vol(slot, &vol) == 0) {
                if (fs_open(vol, &fd, path, 0, 2, 0) == 0) {
                    opened = 1;
                    break;
                }
            }
        }
        if (!opened) {
            st[2] = 0x4e4f5343u; /* "NOSC" */
            return 0xffff0001u;
        }

        if (fs_read(fd, buf, SCRIPT_MAX_LEN - 1u, &nread, 0, 0) != 0) {
            fs_close(fd, 0);
            st[2] = 0x52455252u; /* "RERR" */
            return 0xffff0002u;
        }
        fs_close(fd, 0);
        if (nread >= SCRIPT_MAX_LEN) nread = SCRIPT_MAX_LEN - 1u;
        buf[nread] = '\0';
    }

    uint32_t ok_cnt = 0, err_cnt = 0;
    int touched_code = 0, want_log = 0;
    const char *p = buf;
    const char *end = buf + nread;

    while (p < end) {
        const char *line_end = p;
        while (line_end < end && *line_end != '\n') ++line_end;

        const char *cur = p;
        const char *cmd = 0, *a1 = 0, *a2 = 0, *a3 = 0;
        uint32_t cmd_l = 0, a1_l = 0, a2_l = 0, a3_l = 0;

        if (next_tok(&cur, line_end, &cmd, &cmd_l)) {
            int ok = 0;
            uint32_t ch = fnv1a_ci(cmd, cmd_l);
            if (ch == H_VLOG && next_tok(&cur, line_end, &a1, &a1_l)) {
                uint32_t ah = fnv1a_ci(a1, a1_l);
                if (ah == H_ON || ah == H_ONE)   ok = safe_w16(0x06140000u, 0x0000u, 0x0001u, dc_clean, &touched_code);
                if (ah == H_OFF || ah == H_ZERO) ok = safe_w16(0x06140000u, 0x0001u, 0x0000u, dc_clean, &touched_code);
            } else if (ch == H_NOLIMIT && next_tok(&cur, line_end, &a1, &a1_l)) {
                uint32_t ah = fnv1a_ci(a1, a1_l);
                if (ah == H_ON || ah == H_ONE)   ok = safe_w16(0x0702de8au, 0x4604u, 0xbf00u, dc_clean, &touched_code);
                if (ah == H_OFF || ah == H_ZERO) ok = safe_w16(0x0702de8au, 0xbf00u, 0x4604u, dc_clean, &touched_code);
            } else if (ch == H_HEVC_VLOG && next_tok(&cur, line_end, &a1, &a1_l)) {
                uint32_t ah = fnv1a_ci(a1, a1_l);
                if (ah == H_ON || ah == H_ONE)   ok = safe_w16(0x064e5bc2u, 0xd005u, 0xbf00u, dc_clean, &touched_code);
                if (ah == H_OFF || ah == H_ZERO) ok = safe_w16(0x064e5bc2u, 0xbf00u, 0xd005u, dc_clean, &touched_code);
            } else if (ch == H_ALLI_4K30 && next_tok(&cur, line_end, &a1, &a1_l)) {
                uint32_t ah = fnv1a_ci(a1, a1_l);
                if (ah == H_ON || ah == H_ONE) {
                    ok = 1;
                    ok &= safe_w16(0x068603c4u, 0x008cu, 0x008bu, dc_clean, &touched_code);
                    ok &= safe_w16(0x068603c6u, 0x808cu, 0x808bu, dc_clean, &touched_code);
                    ok &= safe_w16(0x06860432u, 0x008cu, 0x008bu, dc_clean, &touched_code);
                    ok &= safe_w16(0x06860434u, 0x808cu, 0x808bu, dc_clean, &touched_code);
                    ok &= safe_w16(0x081a1334u, 0x008cu, 0x008bu, dc_clean, &touched_code);
                    ok &= safe_w16(0x081a133cu, 0x808cu, 0x808bu, dc_clean, &touched_code);
                    ok &= safe_w16(0x06e48176u, 0x008cu, 0x008bu, dc_clean, &touched_code);
                    ok &= safe_w16(0x06e4824eu, 0x008cu, 0x008bu, dc_clean, &touched_code);
                    ok &= safe_w16(0x0637e76au, 0x208cu, 0x208bu, dc_clean, &touched_code);
                    ok &= safe_w16(0x0637e776u, 0x008cu, 0x008bu, dc_clean, &touched_code);
                    ok &= safe_w16(0x064b132au, 0x298cu, 0x298bu, dc_clean, &touched_code);
                }
            } else if (ch == H_ALLI_4K24 && next_tok(&cur, line_end, &a1, &a1_l)) {
                uint32_t ah = fnv1a_ci(a1, a1_l);
                if (ah == H_ON || ah == H_ONE) {
                    ok = 1;
                    ok &= safe_w16(0x068603ccu, 0x008du, 0x008fu, dc_clean, &touched_code);
                    ok &= safe_w16(0x068603ceu, 0x808du, 0x808fu, dc_clean, &touched_code);
                    ok &= safe_w16(0x06860442u, 0x008du, 0x008fu, dc_clean, &touched_code);
                    ok &= safe_w16(0x06860444u, 0x808du, 0x808fu, dc_clean, &touched_code);
                    ok &= safe_w16(0x081a1374u, 0x008du, 0x008fu, dc_clean, &touched_code);
                    ok &= safe_w16(0x081a137cu, 0x808du, 0x808fu, dc_clean, &touched_code);
                    ok &= safe_w16(0x06e48196u, 0x008du, 0x008fu, dc_clean, &touched_code);
                    ok &= safe_w16(0x06e4825eu, 0x008du, 0x008fu, dc_clean, &touched_code);
                    ok &= safe_w16(0x0637e7b8u, 0x208du, 0x208fu, dc_clean, &touched_code);
                    ok &= safe_w16(0x0637e7c4u, 0x008du, 0x008fu, dc_clean, &touched_code);
                    ok &= safe_w16(0x064b1324u, 0x298eu, 0x298fu, dc_clean, &touched_code);
                    ok &= safe_w16(0x064b132eu, 0x298du, 0x298eu, dc_clean, &touched_code);
                }
            } else if (ch == H_ALLI_FHD60 && next_tok(&cur, line_end, &a1, &a1_l)) {
                uint32_t ah = fnv1a_ci(a1, a1_l);
                if (ah == H_ON || ah == H_ONE) {
                    ok = 1;
                    ok &= safe_w16(0x068603d4u, 0x00a0u, 0x009eu, dc_clean, &touched_code);
                    ok &= safe_w16(0x068603d6u, 0x80a0u, 0x809eu, dc_clean, &touched_code);
                    ok &= safe_w16(0x0686044au, 0x00a0u, 0x009eu, dc_clean, &touched_code);
                    ok &= safe_w16(0x0686044cu, 0x80a0u, 0x809eu, dc_clean, &touched_code);
                    ok &= safe_w16(0x081a1394u, 0x00a0u, 0x009eu, dc_clean, &touched_code);
                    ok &= safe_w16(0x081a139cu, 0x80a0u, 0x809eu, dc_clean, &touched_code);
                    ok &= safe_w16(0x06e481a6u, 0x00a0u, 0x009eu, dc_clean, &touched_code);
                    ok &= safe_w16(0x06e4826eu, 0x00a0u, 0x009eu, dc_clean, &touched_code);
                    ok &= safe_w16(0x0637e80cu, 0x00a0u, 0x009eu, dc_clean, &touched_code);
                    ok &= safe_w16(0x064b1336u, 0x2990u, 0x299eu, dc_clean, &touched_code);
                }
            } else if (ch == H_ALLI_FHD30 && next_tok(&cur, line_end, &a1, &a1_l)) {
                uint32_t ah = fnv1a_ci(a1, a1_l);
                if (ah == H_ON || ah == H_ONE) {
                    ok = 1;
                    ok &= safe_w16(0x068603dcu, 0x00a3u, 0x00a1u, dc_clean, &touched_code);
                    ok &= safe_w16(0x068603deu, 0x80a3u, 0x80a1u, dc_clean, &touched_code);
                    ok &= safe_w16(0x0686045au, 0x00a3u, 0x00a1u, dc_clean, &touched_code);
                    ok &= safe_w16(0x0686045cu, 0x80a3u, 0x80a1u, dc_clean, &touched_code);
                    ok &= safe_w16(0x081a13d4u, 0x00a3u, 0x00a1u, dc_clean, &touched_code);
                    ok &= safe_w16(0x081a13dcu, 0x80a3u, 0x80a1u, dc_clean, &touched_code);
                    ok &= safe_w16(0x06e481c6u, 0x00a3u, 0x00a1u, dc_clean, &touched_code);
                    ok &= safe_w16(0x06e4827eu, 0x00a3u, 0x00a1u, dc_clean, &touched_code);
                    ok &= safe_w16(0x0637e812u, 0x20a3u, 0x20a1u, dc_clean, &touched_code);
                    ok &= safe_w16(0x0637e81eu, 0x20a3u, 0x20a1u, dc_clean, &touched_code);
                    ok &= safe_w16(0x0637e828u, 0x00a3u, 0x00a1u, dc_clean, &touched_code);
                    ok &= safe_w16(0x064b12dcu, 0x29a0u, 0x29a1u, dc_clean, &touched_code);
                }
            } else if (ch == H_ALLI_FHD24 && next_tok(&cur, line_end, &a1, &a1_l)) {
                uint32_t ah = fnv1a_ci(a1, a1_l);
                if (ah == H_ON || ah == H_ONE) {
                    ok = 1;
                    ok &= safe_w16(0x068603d8u, 0x00a2u, 0x00a4u, dc_clean, &touched_code);
                    ok &= safe_w16(0x068603dau, 0x80a2u, 0x80a4u, dc_clean, &touched_code);
                    ok &= safe_w16(0x06860456u, 0x00a2u, 0x00a4u, dc_clean, &touched_code);
                    ok &= safe_w16(0x06860458u, 0x80a2u, 0x80a4u, dc_clean, &touched_code);
                    ok &= safe_w16(0x081a13c4u, 0x00a2u, 0x00a4u, dc_clean, &touched_code);
                    ok &= safe_w16(0x081a13ccu, 0x80a2u, 0x80a4u, dc_clean, &touched_code);
                    ok &= safe_w16(0x06e481beu, 0x00a2u, 0x00a4u, dc_clean, &touched_code);
                    ok &= safe_w16(0x06e48276u, 0x00a2u, 0x00a4u, dc_clean, &touched_code);
                    ok &= safe_w16(0x0637e7ecu, 0x20a2u, 0x20a4u, dc_clean, &touched_code);
                    ok &= safe_w16(0x0637e7f8u, 0x00a2u, 0x00a4u, dc_clean, &touched_code);
                    ok &= safe_w16(0x064b134cu, 0x1616u, 0x1619u, dc_clean, &touched_code);
                }
            } else if (ch == H_ANAMO_6K && next_tok(&cur, line_end, &a1, &a1_l)) {
                uint32_t ah = fnv1a_ci(a1, a1_l);
                if (ah == H_ON || ah == H_ONE) {
                    ok = 1;
                    ok &= safe_w16(0x068603b4u, 0x00c1u, 0x00beu, dc_clean, &touched_code);
                    ok &= safe_w16(0x068603b6u, 0x80c1u, 0x80beu, dc_clean, &touched_code);
                    ok &= safe_w16(0x0686041au, 0x00c1u, 0x00beu, dc_clean, &touched_code);
                    ok &= safe_w16(0x0686041cu, 0x80c1u, 0x80beu, dc_clean, &touched_code);
                    ok &= safe_w16(0x081a12d4u, 0x00c1u, 0x00beu, dc_clean, &touched_code);
                    ok &= safe_w16(0x081a12dcu, 0x80c1u, 0x80beu, dc_clean, &touched_code);
                    ok &= safe_w16(0x06e48146u, 0x00c1u, 0x00beu, dc_clean, &touched_code);
                    ok &= safe_w16(0x06e4822eu, 0x00c1u, 0x00beu, dc_clean, &touched_code);
                    ok &= safe_w16(0x0637ebfeu, 0x00c1u, 0x00beu, dc_clean, &touched_code);
                    ok &= safe_w16(0x0637ec0cu, 0x00c1u, 0x00beu, dc_clean, &touched_code);
                    ok &= safe_w16(0x064b1366u, 0x1616u, 0x161bu, dc_clean, &touched_code);
                    ok &= safe_w16(0x063dbe6au, 0xb108u, 0xe001u, dc_clean, &touched_code);
                    ok &= safe_w16(0x063dbeaeu, 0xd00du, 0xbf00u, dc_clean, &touched_code);
                    ok &= safe_w16(0x063dc0aeu, 0xb108u, 0xe001u, dc_clean, &touched_code);
                    ok &= safe_w16(0x063dc370u, 0xb108u, 0xe001u, dc_clean, &touched_code);
                    ok &= safe_w16(0x063dc730u, 0xb108u, 0xe001u, dc_clean, &touched_code);
                    ok &= safe_w16(0x0649a278u, 0xd14eu, 0xbf00u, dc_clean, &touched_code);
                }
            } else if (ch == H_BR_4K60 && next_tok(&cur, line_end, &a1, &a1_l)) {
                uint32_t mbps = 0;
                if (parse_dec(a1, a1_l, &mbps) && mbps >= 50u && mbps <= 400u) {
                    uint32_t bps = mbps * 1000000u;
                    ok = force_w32(0x0674dc78u, bps, dc_clean, &touched_code) &
                         force_w32(0x0674d87cu, bps, dc_clean, &touched_code);
                }
            } else if (ch == H_BR_4K30_10B && next_tok(&cur, line_end, &a1, &a1_l)) {
                uint32_t mbps = 0;
                if (parse_dec(a1, a1_l, &mbps) && mbps >= 50u && mbps <= 400u) {
                    uint32_t bps = mbps * 1000000u;
                    ok = force_w32(0x0674dcf0u, bps, dc_clean, &touched_code) &
                         force_w32(0x0674dd68u, bps, dc_clean, &touched_code);
                }
            } else if (ch == H_BR_HEVC && next_tok(&cur, line_end, &a1, &a1_l)) {
                uint32_t mbps = 0;
                if (parse_dec(a1, a1_l, &mbps) && mbps >= 50u && mbps <= 250u) {
                    uint32_t bps = mbps * 1000000u;
                    ok = force_w32(0x0674d804u, bps, dc_clean, &touched_code);
                }
            } else if (ch == H_BTNHOOK && next_tok(&cur, line_end, &a1, &a1_l)) {
                uint32_t ah = fnv1a_ci(a1, a1_l);
                if (ah == H_ON || ah == H_ONE)   ok = install_btn_hook(1, dc_clean, ic_inv);
                if (ah == H_OFF || ah == H_ZERO) ok = install_btn_hook(0, dc_clean, ic_inv);
            } else if (ch == H_TRIGGER_KEY && next_tok(&cur, line_end, &a1, &a1_l)) {
                uint32_t k = 0;
                if (parse_hex(a1, a1_l, &k) && k <= 0xffu) {
                    hs->trigger_key = k;
                    hs->consec_hits = 0;
                    ok = 1;
                }
            } else if (ch == H_LOG && next_tok(&cur, line_end, &a1, &a1_l)) {
                uint32_t ah = fnv1a_ci(a1, a1_l);
                if (ah == H_ON || ah == H_ONE)   { want_log = 1; ok = 1; }
                if (ah == H_OFF || ah == H_ZERO) { want_log = 0; ok = 1; }
            } else if (ch == H_GUIDE && next_tok(&cur, line_end, &a1, &a1_l)) {
                uint32_t ah = fnv1a_ci(a1, a1_l);
                if (ah == H_OFF || ah == H_ZERO) {
                    os->mode = 0;
                    ok = os->menu_enabled ? 1 : install_osd_hook(0, dc_clean, ic_inv);
                } else {
                    uint32_t m = 0;
                    if (ah == H_239)         m = 1;
                    else if (ah == H_200)    m = 2;
                    else if (ah == H_185)    m = 3;
                    else if (ah == H_916)    m = 4;
                    else if (ah == H_45)     m = 5;
                    else if (ah == H_11)     m = 6;
                    else if (ah == H_THIRDS) m = 7;
                    else if (ah == H_CROSS)  m = 8;
                    if (m != 0u) {
                        os->mode = m;
                        ok = install_osd_hook(1, dc_clean, ic_inv);
                    }
                }
            } else if (ch == H_GUIDE_COLOR && next_tok(&cur, line_end, &a1, &a1_l)) {
                uint32_t col = 0;
                if (parse_hex(a1, a1_l, &col)) {
                    os->color = col;
                    ok = 1;
                }
            } else if (ch == H_MAGICMENU && next_tok(&cur, line_end, &a1, &a1_l)) {
                uint32_t ah = fnv1a_ci(a1, a1_l);
                if (ah == H_ON || ah == H_ONE) {
                    os->menu_enabled = 1u;
                    if (os->combo_k1 == 0u) os->combo_k1 = 0x2du;
                    os->prev_key = 0u;
                    ok = install_btn_hook(1, dc_clean, ic_inv) & install_osd_hook(1, dc_clean, ic_inv);
                    /* Best-effort: install iPhone -> G9 Magic Menu Wi-Fi bridge if postboot5 is resident */
                    install_wifi_hook(1, dc_clean, ic_inv);
                } else if (ah == H_OFF || ah == H_ZERO) {
                    os->menu_enabled = 0u;
                    os->menu_open = 0u;
                    ok = 1;
                    if (os->mode == 0u) ok &= install_osd_hook(0, dc_clean, ic_inv);
                    install_wifi_hook(0, dc_clean, ic_inv);
                }
            } else if (ch == H_WIFI_HD && next_tok(&cur, line_end, &a1, &a1_l)) {
                uint32_t ah = fnv1a_ci(a1, a1_l);
                if (ah == H_OFF || ah == H_ZERO || ah == H_VGA) {
                    ok = apply_wifi_hd(0u, dc_clean);
                } else if (ah == H_540P || ah == H_ONE) {
                    ok = apply_wifi_hd(1u, dc_clean);
                } else if (ah == H_720P) {
                    ok = apply_wifi_hd(2u, dc_clean);
                }
            } else if (ch == H_LUT_ALL && next_tok(&cur, line_end, &a1, &a1_l)) {
                uint32_t ah = fnv1a_ci(a1, a1_l);
                if (ah == H_ON || ah == H_ONE) {
                    ok = safe_w16(LUT_ALLMODE_ADDR, 0xe013u, 0xe02fu, dc_clean, &touched_code);
                } else if (ah == H_OFF || ah == H_ZERO) {
                    ok = safe_w16(LUT_ALLMODE_ADDR, 0xe02fu, 0xe013u, dc_clean, &touched_code);
                }
            } else if (ch == H_AUTOMATIONS && next_tok(&cur, line_end, &a1, &a1_l)) {
                uint32_t ah = fnv1a_ci(a1, a1_l);
                volatile g9_auto_state_t *au = (volatile g9_auto_state_t *)AUTO_STATE_ADDR;
                if (ah == H_ON || ah == H_ONE) {
                    au->enabled = 1u;
                    ok = 1;
                } else if (ah == H_OFF || ah == H_ZERO) {
                    au->enabled = 0u;
                    au->running = 0u;
                    ok = 1;
                }
            } else if (ch == H_MENU_COMBO &&
                       next_tok(&cur, line_end, &a1, &a1_l) &&
                       next_tok(&cur, line_end, &a2, &a2_l)) {
                uint32_t k1 = 0, k2 = 0;
                if (parse_hex(a1, a1_l, &k1) && parse_hex(a2, a2_l, &k2) && k1 <= 0xffu && k2 <= 0xffu) {
                    os->combo_k1 = k1;
                    os->combo_k2 = k2;
                    os->prev_key = 0;
                    ok = 1;
                }
            } else if (ch == H_HIDE_IN_MENU && next_tok(&cur, line_end, &a1, &a1_l)) {
                uint32_t ah = fnv1a_ci(a1, a1_l);
                if (ah == H_ON || ah == H_ONE)   { os->hide_in_menu = 1u; ok = 1; }
                if (ah == H_OFF || ah == H_ZERO) { os->hide_in_menu = 0u; ok = 1; }
            } else if (ch == H_W16 &&
                       next_tok(&cur, line_end, &a1, &a1_l) &&
                       next_tok(&cur, line_end, &a2, &a2_l) &&
                       next_tok(&cur, line_end, &a3, &a3_l)) {
                uint32_t addr, exp, nw;
                if (parse_hex(a1, a1_l, &addr) && parse_hex(a2, a2_l, &exp) && parse_hex(a3, a3_l, &nw)) {
                    ok = safe_w16(addr, (uint16_t)exp, (uint16_t)nw, dc_clean, &touched_code);
                }
            } else if (ch == H_W32 &&
                       next_tok(&cur, line_end, &a1, &a1_l) &&
                       next_tok(&cur, line_end, &a2, &a2_l) &&
                       next_tok(&cur, line_end, &a3, &a3_l)) {
                uint32_t addr, exp, nw;
                if (parse_hex(a1, a1_l, &addr) && parse_hex(a2, a2_l, &exp) && parse_hex(a3, a3_l, &nw)) {
                    ok = safe_w32(addr, exp, nw, dc_clean, &touched_code);
                }
            } else if (ch == H_FLUSH) {
                ic_inv();
                ok = 1;
            }
            if (ok) ++ok_cnt;
            else    ++err_cnt;
        }
        p = (line_end < end) ? (line_end + 1) : end;
    }

    if (touched_code) {
        ic_inv();
    }

    /* Direct-to-RAM Custom LUT Injection: if host uploaded a .VLT at 0x06A88000 ("RLUT"),
       call Panasonic's own AVIO_ReadLUTFile(slot, 0x06A88010, len), unlock All-Mode View Assist,
       and activate the LUT live on LCD/EVF + HDMI immediately! */
    volatile uint32_t *lut_hdr = (volatile uint32_t *)RAM_LUT_HDR_ADDR;
    if (lut_hdr[0] == 0x524c5554u) { /* "RLUT" */
        uint32_t slot = lut_hdr[1];
        uint32_t llen = lut_hdr[2];
        lut_hdr[0] = 0u; /* consume once */
        if (slot >= 1u && slot <= 4u && llen >= 64u && llen <= 131072u) {
            typedef int (*read_lut_fn)(uint32_t, const char *, uint32_t);
            typedef void (*set_va_fn)(uint32_t, uint32_t, uint32_t);
            read_lut_fn read_lut = (read_lut_fn)(AVIO_READ_LUT_FN | 1u);
            set_va_fn   set_va   = (set_va_fn)(SET_VLOG_VA_FN | 1u);
            const char *vlt_ptr  = (const char *)(RAM_LUT_HDR_ADDR + 0x10u);
            if (read_lut(slot, vlt_ptr, llen) != 0) {
                int ltc = 0;
                safe_w16(LUT_ALLMODE_ADDR, 0xe013u, 0xe02fu, dc_clean, &ltc);
                if (ltc) ic_inv();
                *(volatile uint8_t *)VA_MENU_LUT_ID  = (uint8_t)slot;
                *(volatile uint8_t *)VA_MENU_LCD_EN  = 1u;
                *(volatile uint8_t *)VA_MENU_HDMI_EN = 1u;
                set_va(slot, 1u, 1u);
                os->lut_slot = slot + 1u;
                ++ok_cnt;
            } else {
                ++err_cnt;
            }
        }
    }

    if (want_log && !from_ram) {
        write_log_txt(vol, ok_cnt, err_cnt);
    }

    st[2] = 0x53435250u; /* "SCRP" */
    return (ok_cnt << 16) | (err_cnt & 0xffffu);
}

/* Tier 2 + Tier 4: Called on every FSM_EVENT_DISPATCH(group, key, arg).
   Returns 0 to pass through to G9 firmware, or 1 to SWALLOW the event (when Magic Menu is open). */
__attribute__((section(".text.entry")))
static uint32_t btn_hook_c(uint32_t group, uint32_t key, uint32_t arg) {
    (void)arg;
    volatile g9_hook_state_t *hs = (volatile g9_hook_state_t *)HOOK_STATE_ADDR;
    volatile g9_osd_state_t  *os = (volatile g9_osd_state_t  *)OSD_STATE_ADDR;
    if ((group & 0xffffff00u) != 0x0f000000u || hs->busy) return 0u;
    uint32_t g_lo = group & 0xffu;
    os->last_grp = g_lo;
    os->last_key = key;

    /* 1. Single-press WB (0x2D, works right from Live View!) or Fn5 (0x19) opens/closes Magic Menu */
    if (os->menu_enabled && key != 0u && key != 0xffu) {
        typedef void (*clear_latch_fn)(void);
        typedef void (*wfm_mute_fn)(uint32_t);
        clear_latch_fn clear_latch = (clear_latch_fn)(0x064f7942u | 1u);
        wfm_mute_fn    wfm_mute    = (wfm_mute_fn)(AVIO_WFM_MUTE_FN | 1u);
        if (!os->menu_open && key == os->combo_k1) {
            if (os->pass_next_wb) {
                os->pass_next_wb = 0u;
                return 0u; /* pass through to Panasonic's native White Balance menu! */
            }
            os->menu_open = 1u;
            os->menu_page = 0u;
            os->cursor = 0u;
            wfm_mute(1u); /* hide hardware Waveform/Vectorscope plane while Magic Menu is open! */
            menu_redraw_both(0);
            clear_latch(); /* clears key + touch busy latches (0x081c2f60 / 0x08416238)! */
            return 1u;
        }

        /* 2. Interactive Magic Menu navigation (live-verified G9 hardware key-codes!) */
        if (os->menu_open) {
            if (key == 0x05u || key == 0x1eu) { /* Dial Up (0x05) / Front Dial Left (0x1E) */
                os->cursor = (os->cursor == 0u) ? (MENU_ITEMS - 1u) : (os->cursor - 1u);
                menu_redraw_both(0);
            } else if (key == 0x06u || key == 0x1fu) { /* Dial Down (0x06) / Front Dial Right (0x1F) */
                os->cursor = (os->cursor + 1u >= MENU_ITEMS) ? 0u : (os->cursor + 1u);
                menu_redraw_both(0);
            } else if (key == 0x03u) { /* Dial Left (0x03) */
                menu_toggle_item(-1);
                menu_redraw_both(os->menu_open == 0u ? 1 : 0);
                if (os->menu_open == 0u) wfm_mute(0u);
            } else if (key == 0x04u || key == 0x07u || key == 0x3au) { /* Dial Right (0x04) / Center (0x07) */
                menu_toggle_item(1);
                menu_redraw_both(os->menu_open == 0u ? 1 : 0);
                if (os->menu_open == 0u) {
                    wfm_mute(0u);
                    volatile g9_remote_mbox_t *mb = (volatile g9_remote_mbox_t *)REMOTE_MBOX_ADDR;
                    if (os->pass_next_wb) {
                        mb->group = KEY_PRESS_GRP; mb->key = 0x2du; mb->arg = 0u; mb->pending = 1u;
                    } else {
                        mb->group = KEY_PRESS_GRP; mb->key = 0x0bu; mb->arg = 0u; mb->pending = 1u;
                    }
                }
            } else if (key == os->combo_k1 || key == 0x2du || key == 0x24u || key == 0x0fu) { /* WB (0x2D/0x24) / Fn5 / Q.MENU closes */
                os->menu_open = 0u;
                wfm_mute(0u); /* restore Waveform/Vectorscope immediately on close! */
                menu_redraw_both(1);
                volatile g9_remote_mbox_t *mb = (volatile g9_remote_mbox_t *)REMOTE_MBOX_ADDR;
                mb->group = KEY_PRESS_GRP; mb->key = 0x0bu; mb->arg = 0u; mb->pending = 1u;
            } else {
                menu_redraw_both(0); /* refresh header KEY:XX readout */
            }
            clear_latch(); /* keeps physical buttons + touchscreen 100% responsive after close! */
            return 1u;
        }
    }

    if ((group != KEY_PRESS_GRP && group != UI_KEY_GRP) || key == 0u) return 0u;

    hs->ring[hs->ring_idx & 7u] = key;
    hs->ring_idx = (hs->ring_idx + 1u) & 7u;
    hs->total_keys++;

    /* 3. Tier 2 triple-press trigger_key auto-reload (only when Magic Menu is closed) */
    if (key == hs->trigger_key) {
        hs->consec_hits++;
        if (hs->consec_hits >= 3u) {
            hs->consec_hits = 0;
            hs->busy = 1;
            const g9_api_t *api = (const g9_api_t *)API_ADDR;
            volatile uint32_t *st = (volatile uint32_t *)api->status_block;
            st[1] = payload_main(api);
            hs->busy = 0;
        }
    } else {
        hs->consec_hits = 0;
    }
    return 0u;
}

__attribute__((section(".text.entry")))
static int install_btn_hook(int enable, dcache_clean_fn dc_clean, icache_inv_fn ic_inv) {
    volatile g9_hook_state_t *hs = (volatile g9_hook_state_t *)HOOK_STATE_ADDR;
    volatile uint16_t *fsm = (volatile uint16_t *)FSM_DISPATCH;
    volatile uint16_t *old_fsm = (volatile uint16_t *)FSM_DISPATCH_OLD;
    /* Cleanly restore legacy 0x063f299c hook if still present in RAM */
    if (old_fsm[0] == 0xf27du && old_fsm[1] == 0xb730u) {
        old_fsm[0] = 0xe92du;
        old_fsm[1] = 0x41f0u;
        dc_clean((void *)(FSM_DISPATCH_OLD & ~63u), 64u);
        ic_inv();
    }
    if (enable) {
        volatile uint16_t *t = (volatile uint16_t *)TRAMP_ADDR;
        /* Capstone-verified 40-byte clean leaf-swallow trampoline for 0x063f2482 */
        t[0]  = 0xe92du; t[1]  = 0x500fu; /* push.w {r0-r3, ip, lr} */
        t[2]  = 0xf8dfu; t[3]  = 0xc01cu; /* ldr.w ip, [pc, #28] -> 0x06a70824 */
        t[4]  = 0x47e0u;                  /* blx ip */
        t[5]  = 0x2800u;                  /* cmp r0, #0 */
        t[6]  = 0xe8bdu; t[7]  = 0x500fu; /* pop.w {r0-r3, ip, lr} (preserves flags!) */
        t[8]  = 0xd105u;                  /* bne #0x06a7081e (clean leaf return!) */
        t[9]  = 0xe92du; t[10] = 0x41f0u; /* push.w {r4-r8, lr} (orig @ 0x063f2482) */
        t[11] = 0xf581u; t[12] = 0xb636u; /* b.w #0x063f2486 */
        t[13] = 0xbf00u; t[14] = 0xbf00u; /* nop; nop */
        t[15] = 0x2000u;                  /* movs r0, #0 */
        t[16] = 0x4770u;                  /* bx lr (cleanly returns to 0x063f2a12 inside FSM_EVENT_DISPATCH!) */
        t[17] = 0xbf00u;                  /* nop (align 0x06a70824) */
        *(volatile uint32_t *)(TRAMP_ADDR + 0x24u) = ((uint32_t)(uintptr_t)&btn_hook_c) | 1u;
        dc_clean((void *)TRAMP_ADDR, 64u);

        if ((fsm[0] == 0xe92du && fsm[1] == 0x41f0u) || (fsm[0] == 0xf27eu && fsm[1] == 0xb1bdu)) {
            fsm[0] = 0xf27eu; /* b.w #0x06a70800 */
            fsm[1] = 0xb1bdu;
            dc_clean((void *)(FSM_DISPATCH & ~63u), 64u);
            ic_inv();
            hs->active = 1;
            return 1;
        }
        return 0;
    } else {
        if ((fsm[0] == 0xf27eu && fsm[1] == 0xb1bdu) || (fsm[0] == 0xe92du && fsm[1] == 0x41f0u)) {
            fsm[0] = 0xe92du;
            fsm[1] = 0x41f0u;
            dc_clean((void *)(FSM_DISPATCH & ~63u), 64u);
            ic_inv();
            hs->active = 0;
            return 1;
        }
        return 0;
    }
}

__attribute__((section(".text.entry")))
static int write_log_txt(uint32_t vol, uint32_t ok_cnt, uint32_t err_cnt) {
    fs_create_fn fs_create = (fs_create_fn)(0x063c665au | 1u);
    fs_open_fn   fs_open   = (fs_open_fn)(0x063c604eu | 1u);
    fs_write_fn  fs_write  = (fs_write_fn)(0x063c6338u | 1u);
    fs_close_fn  fs_close  = (fs_close_fn)(0x063c6184u | 1u);

    char lpath[24];
    lpath[0]='\\'; lpath[1]='P'; lpath[2]='R'; lpath[3]='I'; lpath[4]='V';
    lpath[5]='A';  lpath[6]='T'; lpath[7]='E'; lpath[8]='\\'; lpath[9]='G';
    lpath[10]='9'; lpath[11]='_'; lpath[12]='M'; lpath[13]='O'; lpath[14]='D';
    lpath[15]='\\'; lpath[16]='L'; lpath[17]='O'; lpath[18]='G'; lpath[19]='.';
    lpath[20]='T'; lpath[21]='X'; lpath[22]='T'; lpath[23]='\0';

    char *b = (char *)LOG_BUF_ADDR;
    char *p = b;
    /* Format: "G9_LOG OK=xxxx ERR=xxxx VLOG=xxxx NOLIM=xxxx BTN=x KEYS=xxxxxxxx R=xx xx xx xx\n" */
    *p++='G'; *p++='9'; *p++='_'; *p++='L'; *p++='O'; *p++='G'; *p++=' ';
    *p++='O'; *p++='K'; *p++='='; p = append_hex(p, ok_cnt, 4); *p++=' ';
    *p++='E'; *p++='R'; *p++='R'; *p++='='; p = append_hex(p, err_cnt, 4); *p++='\n';

    *p++='V'; *p++='L'; *p++='O'; *p++='G'; *p++='=';
    p = append_hex(p, *(volatile uint16_t *)0x06140000u, 4); *p++=' ';
    *p++='N'; *p++='L'; *p++='M'; *p++='=';
    p = append_hex(p, *(volatile uint16_t *)0x0702de8au, 4); *p++=' ';
    *p++='F'; *p++='S'; *p++='M'; *p++='=';
    p = append_hex(p, *(volatile uint32_t *)0x081b6254u, 4); *p++='\n';

    volatile g9_hook_state_t *hs = (volatile g9_hook_state_t *)HOOK_STATE_ADDR;
    *p++='B'; *p++='T'; *p++='N'; *p++='='; p = append_hex(p, hs->active, 1); *p++=' ';
    *p++='T'; *p++='R'; *p++='G'; *p++='='; p = append_hex(p, hs->trigger_key, 2); *p++=' ';
    *p++='N'; *p++='='; p = append_hex(p, hs->total_keys, 4); *p++=' ';
    *p++='K'; *p++='=';
    for (int i = 0; i < 8; ++i) {
        p = append_hex(p, hs->ring[i], 2);
        *p++ = (i == 7) ? '\n' : ' ';
    }
    volatile g9_osd_state_t *os = (volatile g9_osd_state_t *)OSD_STATE_ADDR;
    *p++='O'; *p++='S'; *p++='D'; *p++='='; p = append_hex(p, os->mode, 1); *p++=' ';
    *p++='A'; *p++='='; p = append_hex(p, os->active, 1); *p++=' ';
    *p++='F'; *p++='='; p = append_hex(p, os->flips, 4); *p++='\n';

    uint32_t len = (uint32_t)(p - b);
    uint32_t fd = 0, nwritten = 0;
    fs_create(vol, lpath, 1, 0, 0);
    if (fs_open(vol, &fd, lpath, 1, 1, 0) != 0) return 0;
    int rc = fs_write(fd, b, len, &nwritten, 0, 0);
    fs_close(fd, 0);
    return (rc == 0 && nwritten == len);
}

/* Tier 4: Install/remove transparent AVIO_FB_PUBLISH (0x06418bb0) hook for Live-View OSD guides */
__attribute__((section(".text.entry")))
static int install_osd_hook(int enable, dcache_clean_fn dc, icache_inv_fn ic) {
    volatile uint16_t *avio = (volatile uint16_t *)AVIO_FB_PUBLISH;
    volatile uint16_t *tr   = (volatile uint16_t *)OSD_TRAMP_ADDR;
    volatile uint32_t *fn_p = (volatile uint32_t *)(OSD_TRAMP_ADDR + 0x18u);
    volatile g9_osd_state_t *os = (volatile g9_osd_state_t *)OSD_STATE_ADDR;

    if (enable) {
        if (avio[0] != 0xb570u && avio[0] != 0xf257u) return 0;
        /* Build 28-byte Thumb-2 trampoline at 0x06a70840 (verified with Capstone) */
        tr[0]  = 0xe92du; tr[1]  = 0x500fu; /* push.w {r0-r3, r12, lr} */
        tr[2]  = 0xf8dfu; tr[3]  = 0xc010u; /* ldr.w r12, [pc, #16] -> 0x06a70858 */
        tr[4]  = 0x47e0u;                   /* blx r12 */
        tr[5]  = 0xe8bdu; tr[6]  = 0x500fu; /* pop.w {r0-r3, r12, lr} */
        tr[7]  = 0xb570u;                   /* push {r4, r5, r6, lr} (orig @ 0x06418bb0) */
        tr[8]  = 0x0004u;                   /* movs r4, r0           (orig @ 0x06418bb2) */
        tr[9]  = 0xf5a8u; tr[10] = 0xb1afu; /* b.w #0x06418bb4 */
        tr[11] = 0xbf00u;                   /* nop (4-byte align) */
        *fn_p  = ((uint32_t)(uintptr_t)&osd_hook_c) | 1u;
        dc((void *)(OSD_TRAMP_ADDR & ~63u), 64u);

        avio[0] = 0xf257u;
        avio[1] = 0xb646u; /* b.w #0x06a70840 */
        dc((void *)(AVIO_FB_PUBLISH & ~63u), 64u);
        ic();
        os->active = 1u;
        return 1;
    } else {
        if (avio[0] == 0xf257u && avio[1] == 0xb646u) {
            avio[0] = 0xb570u;
            avio[1] = 0x0004u;
            dc((void *)(AVIO_FB_PUBLISH & ~63u), 64u);
            ic();
        }
        os->active = 0u;
        return 1;
    }
}

__attribute__((section(".text.entry")))
static void osd_hline(volatile uint32_t *pix, uint32_t y, uint32_t x0, uint32_t x1, uint32_t col) {
    if (y >= OSD_H - 2u) return;
    if (x1 > OSD_W) x1 = OSD_W;
    volatile uint32_t *r0 = pix + y * OSD_STRIDE;
    volatile uint32_t *r1 = r0 + OSD_STRIDE;
    volatile uint32_t *rs = r1 + OSD_STRIDE;
    for (uint32_t x = x0; x < x1; ++x) {
        r0[x] = col;
        r1[x] = col;
        rs[x] = 0x00000090u; /* subtle 1px shadow for contrast on bright skies */
    }
}

__attribute__((section(".text.entry")))
static void osd_vline(volatile uint32_t *pix, uint32_t x, uint32_t y0, uint32_t y1, uint32_t col) {
    if (x >= OSD_W - 2u) return;
    if (y1 > OSD_H) y1 = OSD_H;
    for (uint32_t y = y0; y < y1; ++y) {
        volatile uint32_t *row = pix + y * OSD_STRIDE;
        row[x]     = col;
        row[x + 1] = col;
        row[x + 2] = 0x00000090u;
    }
}

__attribute__((section(".text.entry")))
static void osd_hook_c(const uint32_t *req) {
    volatile g9_osd_state_t *os = (volatile g9_osd_state_t *)OSD_STATE_ADDR;
    volatile g9_auto_state_t *au = (volatile g9_auto_state_t *)AUTO_STATE_ADDR;
    volatile g9_remote_mbox_t *mb = (volatile g9_remote_mbox_t *)REMOTE_MBOX_ADDR;
    typedef void (*fsm_disp_fn)(uint32_t, uint32_t, uint32_t);
    fsm_disp_fn fsm_send = (fsm_disp_fn)(FSM_DISPATCH_OLD | 1u);

    if (mb->pending == 1u) {
        mb->pending = 0u;
        fsm_send(mb->group, mb->key, mb->arg);
    }

    /* Self-healing: keep selected Custom LUT locked ON across V-Log L & all Photo Style switches! */
    if (os->lut_slot >= 1u && os->lut_slot <= 5u) {
        uint8_t want_id = (uint8_t)(os->lut_slot - 1u);
        if (*(volatile uint8_t *)VA_STATE_LCD_EN != 1u || *(volatile uint8_t *)VA_STATE_LCD_ID != want_id) {
            typedef void (*set_va_fn)(uint32_t, uint32_t, uint32_t);
            *(volatile uint8_t *)VA_MENU_LUT_ID  = want_id;
            *(volatile uint8_t *)VA_MENU_LCD_EN  = 1u;
            *(volatile uint8_t *)VA_MENU_HDMI_EN = 1u;
            ((set_va_fn)(SET_VLOG_VA_FN | 1u))(want_id, 1u, 1u);
        }
    }

    /* Self-healing: auto-install Wi-Fi Magic Menu bridge whenever postboot5.bin is loaded/reloaded! */
    if (os->menu_enabled) {
        volatile uint16_t *wfn = (volatile uint16_t *)WIFI_ACCCTRL;
        if (wfn[0] == 0xe92du && wfn[1] == 0x4ff0u) {
            const g9_api_t *api = (const g9_api_t *)API_ADDR;
            install_wifi_hook(1, (dcache_clean_fn)api->dcache_clean, (icache_inv_fn)api->icache_inv_all);
        }
    }

    /* Tier 3: Non-blocking Cinema & Photo Automation Engine (opt-in via 'automations on') */
    if (au->enabled && au->running && !os->menu_open) {
        static const uint32_t intervals[8] = { 2u, 5u, 10u, 30u, 60u, 120u, 180u, 300u };
        uint32_t iv_flips = intervals[au->interval_idx & 7u] * 30u;
        uint32_t now = os->flips;
        uint32_t fkey = au->focus_dir ? 0x31u : 0x32u; /* 0x31=NEAR, 0x32=FAR */

        if (au->mode == 4u) {
            /* 2-Point Cinema Focus Pull: 1 smooth focus motor step per OSD flip */
            if (au->done < au->target) {
                fsm_send(KEY_PRESS_GRP, fkey, 0u);
                au->done++;
                if (au->done >= au->target) au->running = 0u;
            } else {
                au->running = 0u;
            }
        } else if ((int32_t)(now - au->next_tick) >= 0) {
            if (au->mode == 1u) {
                /* Timelapse / Intervalometer (Half-Press 0x5F -> Full-Press 0x60) */
                if (au->phase == 0u) {
                    if (au->done < au->target) {
                        fsm_send(KEY_PRESS_GRP, KEY_SHUTTER_HALF, 0u);
                        au->phase = 1u;
                        au->next_tick = now + 4u;
                    } else {
                        au->running = 0u;
                    }
                } else {
                    fsm_send(KEY_PRESS_GRP, KEY_SHUTTER_FULL, 0u);
                    au->done++;
                    au->phase = 0u;
                    if (au->done >= au->target) au->running = 0u;
                    else au->next_tick = now + iv_flips;
                }
            } else if (au->mode == 2u) {
                /* Multi-Minute Astro Bulb Sequencer (phase 0=start bulb, phase 1=end bulb + 3s cool) */
                if (au->phase == 0u) {
                    if (au->done < au->target) {
                        fsm_send(KEY_PRESS_GRP, KEY_SHUTTER_HALF, 0u);
                        fsm_send(KEY_PRESS_GRP, KEY_SHUTTER_FULL, 0u);
                        au->phase = 1u;
                        au->next_tick = now + iv_flips;
                    } else {
                        au->running = 0u;
                    }
                } else {
                    fsm_send(KEY_PRESS_GRP, KEY_SHUTTER_FULL, 0u); /* stop bulb */
                    au->done++;
                    au->phase = 0u;
                    if (au->done >= au->target) au->running = 0u;
                    else au->next_tick = now + 90u; /* 3s sensor cooling gap */
                }
            } else if (au->mode == 3u) {
                /* RAW Focus Stacking with Hot-Shoe Flash support (Half 0x5F -> Full 0x60 -> Flash Recycle -> Step Focus) */
                if (au->phase == 0u) {
                    if (au->done < au->target) {
                        fsm_send(KEY_PRESS_GRP, KEY_SHUTTER_HALF, 0u);
                        au->phase = 1u;
                        au->next_tick = now + 4u;
                    } else {
                        au->running = 0u;
                    }
                } else if (au->phase == 1u) {
                    fsm_send(KEY_PRESS_GRP, KEY_SHUTTER_FULL, 0u);
                    au->done++;
                    if (au->done >= au->target) {
                        au->running = 0u;
                        au->phase = 0u;
                    } else {
                        au->phase = 2u;
                        au->next_tick = now + iv_flips; /* 2S/5S flash recycle or 10S for 80MP High-Res */
                    }
                } else {
                    fsm_send(KEY_PRESS_GRP, fkey, 0u); /* step focus */
                    au->phase = 0u;
                    au->next_tick = now + 15u; /* ~0.5s motor settle */
                }
            } else if (au->mode == 5u) {
                /* Native G9 1-Click Auto Focus Stacking (Post Focus 6K sweep -> Playback -> Fn1 -> Auto Merging -> Left(Yes) -> Set) */
                static const uint8_t astk_keys[7]  = { KEY_SHUTTER_FULL, 0x08u, 0x05u, 0x15u, 0x07u, 0x03u, 0x07u };
                static const uint8_t astk_waits[7] = { 150u, 60u, 60u, 30u, 30u, 30u, 0u };
                uint32_t ph = au->phase;
                if (ph < 7u) {
                    fsm_send(KEY_PRESS_GRP, astk_keys[ph], 0u);
                    au->done = ph + 1u;
                    if (ph == 6u) {
                        au->running = 0u;
                        au->phase = 0u;
                    } else {
                        au->phase = ph + 1u;
                        au->next_tick = now + astk_waits[ph];
                    }
                } else {
                    au->running = 0u;
                    au->phase = 0u;
                }
            } else {
                au->running = 0u;
            }
        }
    }

    if (!req || (os->mode == 0u && os->menu_open == 0u && os->menu_enabled == 0u && au->running == 0u)) return;
    uint32_t fb = req[2];
    /* Strict whitelist: ONLY draw into the two verified OSD double-buffers */
    if (fb != OSD_FB0_PHYS && fb != OSD_FB1_PHYS) return;

    volatile uint32_t *pix = (volatile uint32_t *)(fb | 0x80000000u);
    uint32_t col = os->color;
    os->flips++;
    os->last_fb = fb;

    /* Screen-reactive check: hide frame guides in Menus (0x5001) & Playback (0x3001) when hide_in_menu=1 */
    uint16_t sid = *(volatile uint16_t *)ACTIVE_SCREEN_ID;
    int show_guide = (os->mode != 0u) && (!os->hide_in_menu || sid == 0x1001u || sid == 0u);

    /* Live LCD OSD viewport is 720x480 (3:2) with 1280px (0x1400B) row stride.
       16:9 Live View sits centered vertically at y = 38..442 (720x405). */
    if (show_guide) {
        switch (os->mode) {
            case 1u: /* 2.39:1 CinemaScope (720x301 -> y=89 and y=390) */
                osd_hline(pix, 89u, 0u, OSD_W, col);
                osd_hline(pix, 390u, 0u, OSD_W, col);
                break;
            case 2u: /* 2.00:1 Univisium (720x360 -> y=60 and y=420) */
                osd_hline(pix, 60u, 0u, OSD_W, col);
                osd_hline(pix, 420u, 0u, OSD_W, col);
                break;
            case 3u: /* 1.85:1 Theatrical Flat (720x389 -> y=45 and y=434) */
                osd_hline(pix, 45u, 0u, OSD_W, col);
                osd_hline(pix, 434u, 0u, OSD_W, col);
                break;
            case 4u: /* 9:16 Vertical (Reels/TikTok inside 16:9 y=38..442: w=228 -> x=246..474) */
                osd_vline(pix, 246u, 38u, 442u, col);
                osd_vline(pix, 472u, 38u, 442u, col);
                osd_hline(pix, 38u, 246u, 474u, col);
                osd_hline(pix, 440u, 246u, 474u, col);
                break;
            case 5u: /* 4:5 Instagram Portrait (inside 16:9 y=38..442: w=324 -> x=198..522) */
                osd_vline(pix, 198u, 38u, 442u, col);
                osd_vline(pix, 520u, 38u, 442u, col);
                osd_hline(pix, 38u, 198u, 522u, col);
                osd_hline(pix, 440u, 198u, 522u, col);
                break;
            case 6u: /* 1:1 Square (inside 16:9 y=38..442: w=405 -> x=158..562) */
                osd_vline(pix, 158u, 38u, 442u, col);
                osd_vline(pix, 560u, 38u, 442u, col);
                osd_hline(pix, 38u, 158u, 562u, col);
                osd_hline(pix, 440u, 158u, 562u, col);
                break;
            case 7u: /* Rule of Thirds (inside 16:9 y=38..442) */
                osd_vline(pix, 240u, 38u, 442u, col);
                osd_vline(pix, 480u, 38u, 442u, col);
                osd_hline(pix, 173u, 0u, OSD_W, col);
                osd_hline(pix, 307u, 0u, OSD_W, col);
                break;
            case 8u: /* Center Crosshair */
                osd_hline(pix, 239u, 344u, 376u, col);
                osd_vline(pix, 359u, 224u, 256u, col);
                break;
            default:
                break;
        }
    }

    if (os->menu_open) {
        osd_draw_menu(pix);
    } else if (au->running) {
        /* Live Tier 3 Automation Progress Pill (top-center) */
        osd_fill_rect(pix, 210u, 4u, 300u, 22u, 0x201010e0u);
        char abuf[24];
        char *ap = abuf;
        static const char *const atags[6] = { "OFF ", "TL ", "BULB ", "FSTK ", "FPUL ", "ASTK " };
        const char *tg = atags[au->mode <= 5u ? au->mode : 0u];
        while (*tg) *ap++ = *tg++;
        uint32_t dn = au->done % 1000u, tg_n = au->target % 1000u;
        *ap++=(char)('0'+(dn/100u)%10u); *ap++=(char)('0'+(dn/10u)%10u); *ap++=(char)('0'+(dn%10u));
        *ap++='/';
        *ap++=(char)('0'+(tg_n/100u)%10u); *ap++=(char)('0'+(tg_n/10u)%10u); *ap++=(char)('0'+(tg_n%10u));
        *ap = '\0';
        osd_draw_str(pix, 236u, 8u, abuf, 0x40ff80f0u);
    } else if (os->menu_enabled && (!os->hide_in_menu || sid == 0x1001u || sid == 0u)) {
        if (os->hud_mode == 1u) {
            /* Sleek Cinema HUD pill (top-center): shows live V-Log + 4K60 Mbps + active Guide */
            osd_fill_rect(pix, 196u, 4u, 328u, 22u, 0x10141cd0u);
            char hbuf[28];
            char *p = hbuf;
            if (*(volatile uint16_t *)0x06140000u == 1u) {
                *p++='V'; *p++='L'; *p++='O'; *p++='G'; *p++=' ';
            }
            if (*(volatile uint16_t *)0x0702de8au == 0xbf00u) {
                *p++='N'; *p++='L'; *p++='M'; *p++=' ';
            }
            uint32_t m60 = (*(volatile uint32_t *)0x0674dc78u) / 1000000u;
            if (m60 > 999u) m60 = 150u;
            *p++='6'; *p++='0'; *p++=':';
            *p++=(char)('0' + (m60 / 100u) % 10u);
            *p++=(char)('0' + (m60 / 10u) % 10u);
            *p++=(char)('0' + (m60 % 10u));
            *p++='M';
            if (os->mode > 0u && os->mode <= 8u) {
                static const char *const gshort[9] = {
                    "", " 2.39", " 2.00", " 1.85", " 9:16", " 4:5", " 1:1", " 3X3", " +"
                };
                const char *gs = gshort[os->mode];
                while (*gs) *p++ = *gs++;
            }
            if (os->wifi_active > 0u) {
                *p++=' '; *p++='W';
                *p++=(char)('0' + (os->wifi_active <= 9u ? os->wifi_active : 9u));
            }
            *p = '\0';
            osd_draw_str(pix, 206u, 8u, hbuf, 0xffc000f0u);
        } else if (os->hud_mode == 2u && (os->last_grp != 0u || os->last_key != 0u)) {
            /* Key Debug pill (top-center): shows exact 0x0F0000XX group & key */
            osd_fill_rect(pix, 286u, 4u, 148u, 22u, 0x10141cd0u);
            char kbuf[11];
            kbuf[0] = 'G'; kbuf[1] = ':';
            append_hex(kbuf + 2, os->last_grp, 2);
            kbuf[4] = ' ';
            kbuf[5] = 'K'; kbuf[6] = ':';
            append_hex(kbuf + 7, os->last_key, 2);
            kbuf[9] = '\0';
            osd_draw_str(pix, 296u, 8u, kbuf, 0xffc000f0u);
        }
    }
}

/* Compact 5x7 uppercase + digits + symbols bitmap font (ASCII 0x20..0x5F, 5 columns per char, bit0=top) */
static const uint8_t g9_font5x7[64][5] = {
    {0x00,0x00,0x00,0x00,0x00}, /* ' ' */ {0x00,0x00,0x5f,0x00,0x00}, /* '!' */
    {0x00,0x07,0x00,0x07,0x00}, /* '"' */ {0x14,0x7f,0x14,0x7f,0x14}, /* '#' */
    {0x24,0x2a,0x7f,0x2a,0x12}, /* '$' */ {0x23,0x13,0x08,0x64,0x62}, /* '%' */
    {0x36,0x49,0x55,0x22,0x50}, /* '&' */ {0x00,0x05,0x03,0x00,0x00}, /* ''' */
    {0x00,0x1c,0x22,0x41,0x00}, /* '(' */ {0x00,0x41,0x22,0x1c,0x00}, /* ')' */
    {0x14,0x08,0x3e,0x08,0x14}, /* '*' */ {0x08,0x08,0x3e,0x08,0x08}, /* '+' */
    {0x00,0x50,0x30,0x00,0x00}, /* ',' */ {0x08,0x08,0x08,0x08,0x08}, /* '-' */
    {0x00,0x60,0x60,0x00,0x00}, /* '.' */ {0x20,0x10,0x08,0x04,0x02}, /* '/' */
    {0x3e,0x51,0x49,0x45,0x3e}, /* '0' */ {0x00,0x42,0x7f,0x40,0x00}, /* '1' */
    {0x42,0x61,0x51,0x49,0x46}, /* '2' */ {0x21,0x41,0x45,0x4b,0x31}, /* '3' */
    {0x18,0x14,0x12,0x7f,0x10}, /* '4' */ {0x27,0x45,0x45,0x45,0x39}, /* '5' */
    {0x3c,0x4a,0x49,0x49,0x30}, /* '6' */ {0x01,0x71,0x09,0x05,0x03}, /* '7' */
    {0x36,0x49,0x49,0x49,0x36}, /* '8' */ {0x06,0x49,0x49,0x29,0x1e}, /* '9' */
    {0x00,0x36,0x36,0x00,0x00}, /* ':' */ {0x00,0x56,0x36,0x00,0x00}, /* ';' */
    {0x08,0x14,0x22,0x41,0x00}, /* '<' */ {0x14,0x14,0x14,0x14,0x14}, /* '=' */
    {0x00,0x41,0x22,0x14,0x08}, /* '>' */ {0x02,0x01,0x51,0x09,0x06}, /* '?' */
    {0x32,0x49,0x79,0x41,0x3e}, /* '@' */ {0x7e,0x11,0x11,0x11,0x7e}, /* 'A' */
    {0x7f,0x49,0x49,0x49,0x36}, /* 'B' */ {0x3e,0x41,0x41,0x41,0x22}, /* 'C' */
    {0x7f,0x41,0x41,0x22,0x1c}, /* 'D' */ {0x7f,0x49,0x49,0x49,0x41}, /* 'E' */
    {0x7f,0x09,0x09,0x09,0x01}, /* 'F' */ {0x3e,0x41,0x49,0x49,0x7a}, /* 'G' */
    {0x7f,0x08,0x08,0x08,0x7f}, /* 'H' */ {0x00,0x41,0x7f,0x41,0x00}, /* 'I' */
    {0x20,0x40,0x41,0x3f,0x01}, /* 'J' */ {0x7f,0x08,0x14,0x22,0x41}, /* 'K' */
    {0x7f,0x40,0x40,0x40,0x40}, /* 'L' */ {0x7f,0x02,0x0c,0x02,0x7f}, /* 'M' */
    {0x7f,0x04,0x08,0x10,0x7f}, /* 'N' */ {0x3e,0x41,0x41,0x41,0x3e}, /* 'O' */
    {0x7f,0x09,0x09,0x09,0x06}, /* 'P' */ {0x3e,0x41,0x51,0x21,0x5e}, /* 'Q' */
    {0x7f,0x09,0x19,0x29,0x46}, /* 'R' */ {0x46,0x49,0x49,0x49,0x31}, /* 'S' */
    {0x01,0x01,0x7f,0x01,0x01}, /* 'T' */ {0x3f,0x40,0x40,0x40,0x3f}, /* 'U' */
    {0x1f,0x20,0x40,0x20,0x1f}, /* 'V' */ {0x3f,0x40,0x38,0x40,0x3f}, /* 'W' */
    {0x63,0x14,0x08,0x14,0x63}, /* 'X' */ {0x07,0x08,0x70,0x08,0x07}, /* 'Y' */
    {0x61,0x51,0x49,0x45,0x43}, /* 'Z' */ {0x00,0x7f,0x41,0x41,0x00}, /* '[' */
    {0x02,0x04,0x08,0x10,0x20}, /* '\\' */{0x00,0x41,0x41,0x7f,0x00}, /* ']' */
    {0x04,0x02,0x01,0x02,0x04}, /* '^' */ {0x40,0x40,0x40,0x40,0x40}  /* '_' */
};

__attribute__((section(".text.entry")))
static void osd_fill_rect(volatile uint32_t *pix, uint32_t x, uint32_t y, uint32_t w, uint32_t h, uint32_t col) {
    if (x >= OSD_W || y >= OSD_H) return;
    if (x + w > OSD_W) w = OSD_W - x;
    if (y + h > OSD_H) h = OSD_H - y;
    for (uint32_t j = 0; j < h; ++j) {
        volatile uint32_t *row = pix + (y + j) * OSD_STRIDE + x;
        for (uint32_t i = 0; i < w; ++i) row[i] = col;
    }
}

__attribute__((section(".text.entry")))
static void osd_draw_char(volatile uint32_t *pix, uint32_t x, uint32_t y, char ch, uint32_t fg) {
    if (ch >= 'a' && ch <= 'z') ch = (char)(ch - 32);
    if (ch < 0x20 || ch > 0x5f) ch = ' ';
    const uint8_t *cols = g9_font5x7[(uint32_t)(ch - 0x20)];
    for (uint32_t cx = 0; cx < 5u; ++cx) {
        uint8_t bits = cols[cx];
        for (uint32_t cy = 0; cy < 7u; ++cy) {
            if (bits & (1u << cy)) {
                uint32_t px = x + cx * 2u;
                uint32_t py = y + cy * 2u;
                if (px + 1u < OSD_W && py + 1u < OSD_H) {
                    volatile uint32_t *r0 = pix + py * OSD_STRIDE + px;
                    volatile uint32_t *r1 = r0 + OSD_STRIDE;
                    r0[0] = fg; r0[1] = fg;
                    r1[0] = fg; r1[1] = fg;
                }
            }
        }
    }
}

__attribute__((section(".text.entry")))
static void osd_draw_str(volatile uint32_t *pix, uint32_t x, uint32_t y, const char *s, uint32_t fg) {
    while (*s && x + 10u < OSD_W) {
        osd_draw_char(pix, x, y, *s++, fg);
        x += 12u;
    }
}

__attribute__((section(".text.entry")))
static void osd_draw_menu(volatile uint32_t *pix) {
    volatile g9_osd_state_t *os = (volatile g9_osd_state_t *)OSD_STATE_ADDR;
    const uint32_t C_BG     = 0x10141cd8u; /* dark slate backdrop */
    const uint32_t C_HDR    = 0x202838e8u; /* header bar */
    const uint32_t C_BORDER = 0xffc000f0u; /* gold border */
    const uint32_t C_SEL    = 0xe0b010e8u; /* active row highlight */
    const uint32_t C_WHITE  = 0xfffffff0u;
    const uint32_t C_BLACK  = 0x080808f8u;
    const uint32_t C_DIM    = 0xa0b0c0e0u;
    const uint32_t C_ON     = 0x40ff80f0u;

    /* Panel background + 2px gold border */
    osd_fill_rect(pix, MENU_X, MENU_Y, MENU_W, MENU_H, C_BG);
    osd_fill_rect(pix, MENU_X, MENU_Y, MENU_W, 38u, C_HDR);
    osd_fill_rect(pix, MENU_X, MENU_Y, MENU_W, 2u, C_BORDER);
    osd_fill_rect(pix, MENU_X, MENU_Y + MENU_H - 2u, MENU_W, 2u, C_BORDER);
    osd_fill_rect(pix, MENU_X, MENU_Y, 2u, MENU_H, C_BORDER);
    osd_fill_rect(pix, MENU_X + MENU_W - 2u, MENU_Y, 2u, MENU_H, C_BORDER);

    volatile g9_auto_state_t *au = (volatile g9_auto_state_t *)AUTO_STATE_ADDR;
    /* Header title + live SID / KEY telemetry */
    osd_draw_str(pix, MENU_X + 14u, MENU_Y + 11u,
                 os->menu_page ? (au->enabled ? "G9 AUTOMATION P2" : "G9 TOOLS / LUT P2") : "G9 MAGIC MENU P1", C_BORDER);
    char hdr[18];
    char *hp = hdr;
    *hp++='S'; *hp++=':'; hp = append_hex(hp, *(volatile uint16_t *)ACTIVE_SCREEN_ID, 4);
    *hp++=' '; *hp++='K'; *hp++=':'; hp = append_hex(hp, os->last_key, 2);
    *hp = '\0';
    osd_draw_str(pix, MENU_X + 386u, MENU_Y + 11u, hdr, C_DIM);

    static const char *const labels_p1[MENU_ITEMS] = {
        "V-LOG L",
        "UNLIMITED REC",
        "HEVC V-LOG",
        "4K60 BITRATE",
        "4K30 10B RATE",
        "FRAME GUIDE",
        "GUIDE COLOR",
        "LIVE HUD BAR",
        "TOOLS / LUT ->",
        "WHITE BALANCE"
    };
    static const char *const labels_p2[MENU_ITEMS] = {
        "AUTO MODE",
        "INTERVAL/DUR",
        "SHOTS/STEPS",
        "FOCUS DIR",
        "RUN SEQUENCE",
        "MENU TRIGGER",
        "LUT VIEW MODE",
        "<- BACK TO P1",
        "RELOAD SCRIPT",
        "CLOSE MENU"
    };
    static const char *const guide_names[9] = {
        "OFF", "2.39:1", "2.00:1", "1.85:1", "9:16", "4:5", "1:1", "THIRDS", "CROSS"
    };
    static const char *const color_names[4] = { "WHITE", "GOLD", "CYAN", "RED" };
    static const char *const hud_names[3]   = { "OFF", "CINEMA", "KEY DBG" };
    static const char *const trig_names[4]  = { "WB", "ISO", "FN5", "FN2" };
    static const char *const auto_names[6]  = { "OFF", "T-LAPSE", "BULB", "F-STACK", "F-PULL", "AUTO-STK" };
    static const char *const iv_names[8]    = { "2S", "5S", "10S", "30S", "60S", "120S", "180S", "300S" };
    static const char *const cnt_names[7]   = { "5", "10", "20", "30", "60", "120", "300" };

    char br_buf[8];
    for (uint32_t i = 0; i < MENU_ITEMS; ++i) {
        uint32_t ry = MENU_Y + 42u + i * 31u;
        int sel = (os->cursor == i);
        if (sel) {
            osd_fill_rect(pix, MENU_X + 10u, ry - 3u, MENU_W - 20u, 26u, C_SEL);
        }
        uint32_t fg = sel ? C_BLACK : C_WHITE;
        osd_draw_str(pix, MENU_X + 20u, ry + 3u, os->menu_page ? labels_p2[i] : labels_p1[i], fg);

        const char *val = "";
        uint32_t vcol = sel ? C_BLACK : C_DIM;
        if (os->menu_page == 0u) {
            if (i == 0u) {
                int on = (*(volatile uint16_t *)0x06140000u == 1u);
                val = on ? "ON" : "OFF"; if (!sel && on) vcol = C_ON;
            } else if (i == 1u) {
                int on = (*(volatile uint16_t *)0x0702de8au == 0xbf00u);
                val = on ? "ON" : "OFF"; if (!sel && on) vcol = C_ON;
            } else if (i == 2u) {
                int on = (*(volatile uint16_t *)0x064e5bc2u == 0xbf00u);
                val = on ? "ON" : "OFF"; if (!sel && on) vcol = C_ON;
            } else if (i == 3u || i == 4u) {
                uint32_t addr = (i == 3u) ? 0x0674dc78u : 0x0674dcf0u;
                uint32_t mbps = (*(volatile uint32_t *)addr) / 1000000u;
                if (mbps > 999u) mbps = 150u;
                br_buf[0] = (char)('0' + (mbps / 100u) % 10u);
                br_buf[1] = (char)('0' + (mbps / 10u) % 10u);
                br_buf[2] = (char)('0' + (mbps % 10u));
                br_buf[3] = 'M'; br_buf[4] = '\0';
                val = br_buf; if (!sel && mbps > 150u) vcol = C_ON;
            } else if (i == 5u) {
                uint32_t m = os->mode <= 8u ? os->mode : 0u;
                val = guide_names[m]; if (!sel && m != 0u) vcol = C_ON;
            } else if (i == 6u) {
                val = color_names[os->color_idx & 3u]; if (!sel) vcol = C_WHITE;
            } else if (i == 7u) {
                uint32_t hm = os->hud_mode <= 2u ? os->hud_mode : 0u;
                val = hud_names[hm]; if (!sel && hm != 0u) vcol = C_ON;
            } else if (i == 8u) {
                val = "PAGE 2"; if (!sel) vcol = C_BORDER;
            } else {
                val = "OPEN WB"; if (!sel) vcol = C_ON;
            }
        } else {
            if (i <= 4u && !au->enabled) {
                val = "DISABLED"; if (!sel) vcol = C_DIM;
            } else if (i == 0u) {
                val = auto_names[au->mode <= 5u ? au->mode : 0u]; if (!sel && au->mode) vcol = C_ON;
            } else if (i == 1u) {
                val = iv_names[au->interval_idx & 7u]; if (!sel) vcol = C_WHITE;
            } else if (i == 2u) {
                val = cnt_names[au->count_idx < 7u ? au->count_idx : 0u]; if (!sel) vcol = C_WHITE;
            } else if (i == 3u) {
                val = au->focus_dir ? "NEAR (-)" : "FAR (+)"; if (!sel) vcol = C_WHITE;
            } else if (i == 4u) {
                val = au->running ? "STOP" : "START"; if (!sel) vcol = au->running ? C_BORDER : C_ON;
            } else if (i == 5u) {
                val = trig_names[os->trig_idx & 3u]; if (!sel) vcol = C_WHITE;
            } else if (i == 6u) {
                static const char *const lut_names[6] = {
                    "OFF", "V-709", "LUT 1", "LUT 2", "LUT 3", "LUT 4"
                };
                uint32_t ls = os->lut_slot <= 5u ? os->lut_slot : 0u;
                val = lut_names[ls]; if (!sel && ls != 0u) vcol = C_ON;
            } else if (i == 7u) {
                val = "PAGE 1"; if (!sel) vcol = C_BORDER;
            } else if (i == 8u) {
                val = "RUN"; if (!sel) vcol = C_BORDER;
            } else {
                val = "EXIT"; if (!sel) vcol = C_BORDER;
            }
        }
        osd_draw_str(pix, MENU_X + 380u, ry + 3u, val, vcol);
    }

    /* Footer hint */
    osd_draw_str(pix, MENU_X + 20u, MENU_Y + MENU_H - 26u, "UP/DN:MOVE L/R/SET:ADJ WB:EXIT", C_DIM);
}

__attribute__((section(".text.entry")))
static void menu_redraw_both(int clear_only) {
    volatile g9_osd_state_t *os = (volatile g9_osd_state_t *)OSD_STATE_ADDR;
    /* Only touch OSD buffers after AVIO_FB_PUBLISH has confirmed they are live */
    if (os->last_fb != OSD_FB0_PHYS && os->last_fb != OSD_FB1_PHYS) return;
    volatile uint32_t *fb0 = (volatile uint32_t *)(OSD_FB0_PHYS | 0x80000000u);
    volatile uint32_t *fb1 = (volatile uint32_t *)(OSD_FB1_PHYS | 0x80000000u);
    if (clear_only) {
        osd_fill_rect(fb0, MENU_X, MENU_Y, MENU_W, MENU_H, 0x00000000u);
        osd_fill_rect(fb1, MENU_X, MENU_Y, MENU_W, MENU_H, 0x00000000u);
    } else {
        osd_draw_menu(fb0);
        osd_draw_menu(fb1);
    }
}

__attribute__((section(".text.entry")))
static void menu_toggle_item(int dir) {
    volatile g9_osd_state_t  *os = (volatile g9_osd_state_t  *)OSD_STATE_ADDR;
    volatile g9_hook_state_t *hs = (volatile g9_hook_state_t *)HOOK_STATE_ADDR;
    const g9_api_t *api = (const g9_api_t *)API_ADDR;
    dcache_clean_fn dc = (dcache_clean_fn)api->dcache_clean;
    icache_inv_fn   ic = (icache_inv_fn)api->icache_inv_all;
    int tc = 0;

    volatile g9_auto_state_t *au = (volatile g9_auto_state_t *)AUTO_STATE_ADDR;
    static const uint32_t preset_cols[4] = {
        0xffffffe0u, 0xffc000e0u, 0x00ffffe0u, 0xff3030e0u
    };
    static const uint32_t preset_trigs[4] = { 0x2du, 0x2cu, 0x19u, 0x0au };
    static const uint32_t preset_cnts[7]  = { 5u, 10u, 20u, 30u, 60u, 120u, 300u };

    if (os->menu_page == 0u) {
        switch (os->cursor) {
            case 0u: {
                uint16_t cur = *(volatile uint16_t *)0x06140000u;
                safe_w16(0x06140000u, cur, (cur == 1u) ? 0u : 1u, dc, &tc);
                break;
            }
            case 1u: {
                uint16_t cur = *(volatile uint16_t *)0x0702de8au;
                safe_w16(0x0702de8au, cur, (cur == 0xbf00u) ? 0x4604u : 0xbf00u, dc, &tc);
                if (tc) ic();
                break;
            }
            case 2u: {
                uint16_t cur = *(volatile uint16_t *)0x064e5bc2u;
                safe_w16(0x064e5bc2u, cur, (cur == 0xbf00u) ? 0xd005u : 0xbf00u, dc, &tc);
                if (tc) ic();
                break;
            }
            case 3u: {
                int cur = (int)((*(volatile uint32_t *)0x0674dc78u) / 1000000u);
                if (cur < 150 || cur > 300) cur = 150;
                cur += dir * 10;
                if (cur > 300) cur = 150;
                if (cur < 150) cur = 300;
                uint32_t bps = (uint32_t)cur * 1000000u;
                force_w32(0x0674dc78u, bps, dc, &tc);
                force_w32(0x0674d87cu, bps, dc, &tc);
                break;
            }
            case 4u: {
                int cur = (int)((*(volatile uint32_t *)0x0674dcf0u) / 1000000u);
                if (cur < 150 || cur > 300) cur = 150;
                cur += dir * 10;
                if (cur > 300) cur = 150;
                if (cur < 150) cur = 300;
                uint32_t bps = (uint32_t)cur * 1000000u;
                force_w32(0x0674dcf0u, bps, dc, &tc);
                force_w32(0x0674dd68u, bps, dc, &tc);
                break;
            }
            case 5u: {
                int m = (int)os->mode + dir;
                if (m < 0) m = 8; if (m > 8) m = 0;
                os->mode = (uint32_t)m;
                break;
            }
            case 6u: {
                int c = (int)(os->color_idx & 3u) + dir;
                if (c < 0) c = 3; if (c > 3) c = 0;
                os->color_idx = (uint32_t)c;
                os->color = preset_cols[os->color_idx];
                break;
            }
            case 7u: {
                int h = (int)os->hud_mode + dir;
                if (h < 0) h = 2; if (h > 2) h = 0;
                os->hud_mode = (uint32_t)h;
                break;
            }
            case 8u: /* Open Page 2 (Tools / LUT / Optional Automation) */
                os->menu_page = 1u;
                os->cursor = au->enabled ? 0u : 6u; /* land directly on LUT VIEW MODE when automations are off */
                break;
            case 9u: /* Open Panasonic's native White Balance menu! */
                os->pass_next_wb = 1u;
                os->menu_open = 0u;
                break;
            default: break;
        }
    } else {
        switch (os->cursor) {
            case 0u: { /* AUTO MODE */
                if (!au->enabled) break;
                int m = (int)au->mode + dir;
                if (m < 0) m = 5; if (m > 5) m = 0;
                au->mode = (uint32_t)m;
                break;
            }
            case 1u: { /* INTERVAL/DUR */
                if (!au->enabled) break;
                int iv = (int)(au->interval_idx & 7u) + dir;
                if (iv < 0) iv = 7; if (iv > 7) iv = 0;
                au->interval_idx = (uint32_t)iv;
                break;
            }
            case 2u: { /* SHOTS/STEPS */
                if (!au->enabled) break;
                int ci = (int)au->count_idx + dir;
                if (ci < 0) ci = 6; if (ci > 6) ci = 0;
                au->count_idx = (uint32_t)ci;
                break;
            }
            case 3u: /* FOCUS DIR */
                if (!au->enabled) break;
                au->focus_dir ^= 1u;
                break;
            case 4u: /* START / STOP */
                if (!au->enabled) break;
                if (au->running) {
                    au->running = 0u;
                } else if (au->mode != 0u) {
                    au->done = 0u;
                    au->phase = 0u;
                    au->target = (au->mode == 5u) ? 7u : preset_cnts[au->count_idx < 7u ? au->count_idx : 0u];
                    au->next_tick = os->flips + 20u;
                    au->running = 1u;
                    os->menu_open = 0u; /* close menu so user sees live progress pill! */
                }
                break;
            case 5u: { /* MENU TRIGGER */
                int t = (int)(os->trig_idx & 3u) + dir;
                if (t < 0) t = 3; if (t > 3) t = 0;
                os->trig_idx = (uint32_t)t;
                os->combo_k1 = preset_trigs[os->trig_idx];
                os->combo_k2 = os->combo_k1;
                break;
            }
            case 6u: { /* LUT VIEW MODE (All-Mode Hardware 3D LUT Switcher!) */
                typedef void (*set_va_fn)(uint32_t, uint32_t, uint32_t);
                set_va_fn set_va = (set_va_fn)(SET_VLOG_VA_FN | 1u);
                int ls = (int)os->lut_slot + dir;
                if (ls < 0) ls = 5; if (ls > 5) ls = 0;
                os->lut_slot = (uint32_t)ls;
                if (ls == 0) {
                    *(volatile uint8_t *)VA_MENU_LCD_EN  = 0u;
                    *(volatile uint8_t *)VA_MENU_HDMI_EN = 0u;
                    set_va(0u, 0u, 0u);
                } else {
                    /* Ensure All-Mode View Assist RAM patch + menu flags are active in every Photo Style (incl. V-Log L) */
                    uint32_t lid = (uint32_t)(ls - 1);
                    safe_w16(LUT_ALLMODE_ADDR, 0xe013u, 0xe02fu, dc, &tc);
                    if (tc) ic();
                    *(volatile uint8_t *)VA_MENU_LUT_ID  = (uint8_t)lid;
                    *(volatile uint8_t *)VA_MENU_LCD_EN  = 1u;
                    *(volatile uint8_t *)VA_MENU_HDMI_EN = 1u;
                    set_va(lid, 1u, 1u);
                }
                break;
            }
            case 7u: /* BACK TO P1 */
                os->menu_page = 0u;
                os->cursor = 8u;
                break;
            case 8u: { /* RELOAD SCRIPT */
                hs->busy = 1u;
                volatile uint32_t *st = (volatile uint32_t *)api->status_block;
                st[1] = payload_main(api);
                hs->busy = 0u;
                break;
            }
            case 9u:
                os->menu_open = 0u;
                break;
            default: break;
        }
    }
}

__attribute__((section(".text.entry")))
static char *append_hex(char *p, uint32_t v, int digits) {
    for (int i = digits - 1; i >= 0; --i) {
        uint32_t d = (v >> (i * 4)) & 0xfu;
        *p++ = (char)(d < 10u ? ('0' + d) : ('A' + d - 10u));
    }
    return p;
}

__attribute__((section(".text.entry")))
static uint32_t fnv1a_ci(const char *s, uint32_t len) {
    uint32_t h = 0x811c9dc5u;
    for (uint32_t i = 0; i < len; ++i) {
        char c = s[i];
        if (c >= 'A' && c <= 'Z') c = (char)(c + 32);
        h ^= (uint8_t)c;
        h *= 0x01000193u;
    }
    return h;
}

__attribute__((section(".text.entry")))
static int next_tok(const char **pp, const char *end, const char **tok_s, uint32_t *tok_len) {
    const char *p = *pp;
    while (p < end && (*p == ' ' || *p == '\t')) ++p;
    if (p >= end || *p == '#' || *p == '\r' || *p == '\n') return 0;
    *tok_s = p;
    while (p < end && *p != ' ' && *p != '\t' && *p != '\r' && *p != '\n' && *p != '#') ++p;
    *tok_len = (uint32_t)(p - *tok_s);
    *pp = p;
    return 1;
}

__attribute__((section(".text.entry")))
static int parse_hex(const char *s, uint32_t len, uint32_t *out) {
    if (len == 0) return 0;
    uint32_t i = 0;
    if (len >= 2 && s[0] == '0' && (s[1] == 'x' || s[1] == 'X')) i = 2;
    if (i >= len) return 0;
    uint32_t v = 0;
    for (; i < len; ++i) {
        char c = s[i];
        uint32_t d;
        if (c >= '0' && c <= '9') d = (uint32_t)(c - '0');
        else if (c >= 'a' && c <= 'f') d = (uint32_t)(c - 'a' + 10);
        else if (c >= 'A' && c <= 'F') d = (uint32_t)(c - 'A' + 10);
        else return 0;
        v = (v << 4) | d;
    }
    *out = v;
    return 1;
}

__attribute__((section(".text.entry")))
static int parse_dec(const char *s, uint32_t len, uint32_t *out) {
    if (len == 0 || len > 9) return 0;
    uint32_t v = 0;
    for (uint32_t i = 0; i < len; ++i) {
        if (s[i] < '0' || s[i] > '9') return 0;
        v = v * 10u + (uint32_t)(s[i] - '0');
    }
    *out = v;
    return 1;
}

__attribute__((section(".text.entry")))
static int safe_w16(uint32_t addr, uint16_t exp, uint16_t nw,
                    dcache_clean_fn dc_clean, int *touched_code) {
    volatile uint16_t *p = (volatile uint16_t *)addr;
    uint16_t cur = *p;
    if (cur != exp && cur != nw) return 0;
    if (cur != nw) {
        *p = nw;
        dc_clean((void *)(addr & ~63u), 64u);
        if (addr < 0x08000000u) *touched_code = 1;
    }
    return (*p == nw);
}

__attribute__((section(".text.entry")))
static int safe_w32(uint32_t addr, uint32_t exp, uint32_t nw,
                    dcache_clean_fn dc_clean, int *touched_code) {
    volatile uint32_t *p = (volatile uint32_t *)addr;
    uint32_t cur = *p;
    if (cur != exp && cur != nw) return 0;
    if (cur != nw) {
        *p = nw;
        dc_clean((void *)(addr & ~63u), 64u);
        if (addr < 0x08000000u) *touched_code = 1;
    }
    return (*p == nw);
}

__attribute__((section(".text.entry")))
static int force_w32(uint32_t addr, uint32_t nw,
                     dcache_clean_fn dc_clean, int *touched_code) {
    volatile uint32_t *p = (volatile uint32_t *)addr;
    if (*p != nw) {
        *p = nw;
        dc_clean((void *)(addr & ~63u), 64u);
    }
    (void)touched_code;
    return (*p == nw);
}

/* Wi-Fi Live View HD Resolution Boost (postboot2.bin MJPEG table @ 0x073FA04C..0x073FA08C)
   level 0 = VGA (640x360 / 640x480), 1 = 540p qHD (960x540 / 800x600), 2 = 720p HD (1280x720 / 960x720) */
__attribute__((section(".text.entry")))
static int apply_wifi_hd(uint32_t level, dcache_clean_fn dc) {
    volatile g9_osd_state_t *os = (volatile g9_osd_state_t *)OSD_STATE_ADDR;
    uint32_t cur_w = *(volatile uint32_t *)WIFI_LV_169_A;
    if (cur_w != 640u && cur_w != 960u && cur_w != 1280u) return 0;

    uint32_t w169 = 640u, h169 = 360u, w43 = 640u, h43 = 480u;
    if (level == 1u) {
        w169 = 960u;  h169 = 540u; w43 = 800u; h43 = 600u;
    } else if (level >= 2u) {
        level = 2u;
        w169 = 1280u; h169 = 720u; w43 = 960u; h43 = 720u;
    }
    int tc = 0;
    force_w32(WIFI_LV_169_A,      w169, dc, &tc);
    force_w32(WIFI_LV_169_A + 4u, h169, dc, &tc);
    force_w32(WIFI_LV_169_B,      w169, dc, &tc);
    force_w32(WIFI_LV_169_B + 4u, h169, dc, &tc);
    force_w32(WIFI_LV_43_A,       w43,  dc, &tc);
    force_w32(WIFI_LV_43_A + 4u,  h43,  dc, &tc);
    force_w32(WIFI_LV_43_B,       w43,  dc, &tc);
    force_w32(WIFI_LV_43_B + 4u,  h43,  dc, &tc);
    os->wifi_hd = level;
    return 1;
}

/* Helper: parse unsigned decimal up to ':' or '\0' */
__attribute__((section(".text.entry")))
static const char *parse_u32_colon(const char *s, uint32_t *out) {
    uint32_t v = 0u;
    int any = 0;
    while (*s >= '0' && *s <= '9') {
        v = v * 10u + (uint32_t)(*s - '0');
        ++s;
        any = 1;
    }
    if (!any) return (const char *)0;
    *out = v;
    return s;
}

/* iPhone -> G9 Magic Menu Wi-Fi Bridge (hooks Netmw_set_wlv_accctrl @ 0x077C5FBC)
   Inspects value2 (name at [req + 0x77]) for "G9M:<CMD>".
   Executes volatile Magic Menu / Tier 3 / Wi-Fi HD command, then rewrites name to "G9Monitor\0"
   so Panasonic's own accctrl handler returns a clean HTTP "ok,DC-G9,..." response. */
__attribute__((section(".text.entry")))
static void wifi_accctrl_hook_c(void *req) {
    if (!req) return;
    char *name = (char *)((uint8_t *)req + 0x77u);
    if (name[0] != 'G' || name[1] != '9' || name[2] != 'M' || name[3] != ':') return;

    const g9_api_t *api = (const g9_api_t *)API_ADDR;
    dcache_clean_fn dc  = (dcache_clean_fn)api->dcache_clean;
    icache_inv_fn   ic  = (icache_inv_fn)api->icache_inv_all;
    volatile g9_osd_state_t  *os = (volatile g9_osd_state_t  *)OSD_STATE_ADDR;
    volatile g9_auto_state_t *au = (volatile g9_auto_state_t *)AUTO_STATE_ADDR;
    static const uint32_t preset_cnts[7] = { 5u, 10u, 20u, 30u, 60u, 120u, 300u };
    int tc = 0;

    const char *c = name + 4;
    if (c[0] == 'V' && c[1] == 'L' && c[2] == 'O' && c[3] == 'G') {
        uint16_t cur = *(volatile uint16_t *)0x06140000u;
        safe_w16(0x06140000u, cur, (cur == 1u) ? 0u : 1u, dc, &tc);
    } else if (c[0] == 'N' && c[1] == 'L' && c[2] == 'M') {
        uint16_t cur = *(volatile uint16_t *)0x0702de8au;
        safe_w16(0x0702de8au, cur, (cur == 0xbf00u) ? 0x4604u : 0xbf00u, dc, &tc);
        if (tc) ic();
    } else if (c[0] == 'H' && c[1] == 'E' && c[2] == 'V' && c[3] == 'C') {
        uint16_t cur = *(volatile uint16_t *)0x064e5bc2u;
        safe_w16(0x064e5bc2u, cur, (cur == 0xbf00u) ? 0xd005u : 0xbf00u, dc, &tc);
        if (tc) ic();
    } else if (c[0] == 'B' && c[1] == 'R' && c[2] == '6' && c[3] == '0' && c[4] == ':') {
        uint32_t mbps = 0u;
        if (parse_u32_colon(c + 5, &mbps) && mbps >= 100u && mbps <= 400u) {
            uint32_t bps = mbps * 1000000u;
            force_w32(0x0674dc78u, bps, dc, &tc);
            force_w32(0x0674d87cu, bps, dc, &tc);
        }
    } else if (c[0] == 'B' && c[1] == 'R' && c[2] == '3' && c[3] == '0' && c[4] == ':') {
        uint32_t mbps = 0u;
        if (parse_u32_colon(c + 5, &mbps) && mbps >= 100u && mbps <= 400u) {
            uint32_t bps = mbps * 1000000u;
            force_w32(0x0674dcf0u, bps, dc, &tc);
            force_w32(0x0674dd68u, bps, dc, &tc);
        }
    } else if (c[0] == 'G' && c[1] == 'U' && c[2] == 'I' && c[3] == 'D' && c[4] == 'E' && c[5] == ':') {
        uint32_t m = 0u;
        if (parse_u32_colon(c + 6, &m) && m <= 8u) {
            os->mode = m;
            if (m != 0u && !os->active) install_osd_hook(1, dc, ic);
        }
    } else if (c[0] == 'H' && c[1] == 'U' && c[2] == 'D' && c[3] == ':') {
        uint32_t h = 0u;
        if (parse_u32_colon(c + 4, &h) && h <= 2u) {
            os->hud_mode = h;
        }
    } else if (c[0] == 'W' && c[1] == 'H' && c[2] == 'D' && c[3] == ':') {
        uint32_t lvl = 0u;
        if (parse_u32_colon(c + 4, &lvl) && lvl <= 2u) {
            apply_wifi_hd(lvl, dc);
        }
    } else if (c[0] == 'A' && c[1] == 'U' && c[2] == 'T' && c[3] == 'O' && c[4] == ':') {
        uint32_t mode = 0u, iv = 0u, cnt = 0u;
        const char *p = parse_u32_colon(c + 5, &mode);
        if (p && *p == ':') p = parse_u32_colon(p + 1, &iv);
        if (p && *p == ':') p = parse_u32_colon(p + 1, &cnt);
        if (p && mode >= 1u && mode <= 5u && iv <= 7u && cnt <= 6u) {
            au->mode = mode;
            au->interval_idx = iv;
            au->count_idx = cnt;
            au->done = 0u;
            au->phase = 0u;
            au->target = (mode == 5u) ? 7u : preset_cnts[cnt];
            au->next_tick = *(volatile uint32_t *)CLOCK_1HZ_ADDR + 1u;
            au->running = 1u;
            os->menu_open = 0u;
        }
    } else if (c[0] == 'S' && c[1] == 'T' && c[2] == 'O' && c[3] == 'P') {
        au->running = 0u;
    }

    /* Replace command with normal client name so Netmw_set_wlv_accctrl replies "ok" */
    if (os->wifi_active < 9u) os->wifi_active++;
    else os->wifi_active = 2u;
    name[0]='G'; name[1]='9'; name[2]='M'; name[3]='o'; name[4]='n';
    name[5]='i'; name[6]='t'; name[7]='o'; name[8]='r'; name[9]='\0';
}

__attribute__((section(".text.entry")))
static int install_wifi_hook(int enable, dcache_clean_fn dc, icache_inv_fn ic) {
    volatile uint16_t *fn   = (volatile uint16_t *)WIFI_ACCCTRL;
    volatile uint16_t *tr   = (volatile uint16_t *)WIFI_TRAMP_ADDR;
    volatile uint32_t *fn_p = (volatile uint32_t *)(WIFI_TRAMP_ADDR + 0x18u);
    volatile g9_osd_state_t *os = (volatile g9_osd_state_t *)OSD_STATE_ADDR;

    if (enable) {
        if (!((fn[0] == 0xe92du && fn[1] == 0x4ff0u) || (fn[0] == 0xf6aau && fn[1] == 0x9460u))) {
            return 0;
        }
        /* Capstone-verified 28-byte trampoline @ 0x06a70880 */
        tr[0]  = 0xe92du; tr[1]  = 0x500fu; /* push.w {r0-r3, ip, lr} */
        tr[2]  = 0xf8dfu; tr[3]  = 0xc010u; /* ldr.w ip, [pc, #16] -> 0x06a70898 */
        tr[4]  = 0x47e0u;                   /* blx ip */
        tr[5]  = 0xbf00u;                   /* nop */
        tr[6]  = 0xe8bdu; tr[7]  = 0x500fu; /* pop.w {r0-r3, ip, lr} */
        tr[8]  = 0xe92du; tr[9]  = 0x4ff0u; /* push.w {r4-r11, lr} (orig @ 0x077c5fbc) */
        tr[10] = 0xf155u; tr[11] = 0x9394u; /* b.w #0x077c5fc0 */
        *fn_p  = ((uint32_t)(uintptr_t)&wifi_accctrl_hook_c) | 1u;
        dc((void *)WIFI_TRAMP_ADDR, 64u);

        fn[0] = 0xf6aau; /* b.w #0x06a70880 */
        fn[1] = 0x9460u;
        dc((void *)(WIFI_ACCCTRL & ~63u), 64u);
        ic();
        os->wifi_active = 1u;
        return 1;
    } else {
        if ((fn[0] == 0xf6aau && fn[1] == 0x9460u) || (fn[0] == 0xe92du && fn[1] == 0x4ff0u)) {
            fn[0] = 0xe92du;
            fn[1] = 0x4ff0u;
            dc((void *)(WIFI_ACCCTRL & ~63u), 64u);
            ic();
            os->wifi_active = 0u;
            return 1;
        }
        return 0;
    }
}

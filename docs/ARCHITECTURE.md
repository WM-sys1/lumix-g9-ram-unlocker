# Lumix DC-G9 (Firmware v2.7) Technical Architecture & Reverse-Engineering Notes

This document summarizes the verified firmware addresses, RTOS hooks, zero-tap auto-run bootstrap, 4-slot 3D LUT pipeline, OSD framebuffer geometry, hardware key-codes, and safety invariants discovered on the **original Panasonic Lumix DC-G9 (firmware v2.7)**.  
*(Original firmware decryption credit: [flwrgirl/lumix-g9-firmware](https://github.com/flwrgirl/lumix-g9-firmware).)*

---

## 1. Zero-Brick-Risk Safety Invariants

1. **Volatile DRAM Only:** Every patch targets executable code or runtime state in DRAM (`0x060A0000`–`0x08500000`). No NAND flash, EEPROM, or NVRAM write routines are ever invoked.
2. **Expected-Value Guarding:** `safe_w16` / `safe_w32` compare the existing DRAM word against the expected v2.7 instruction/data before patching, preventing accidental corruption on wrong firmware versions.
3. **Cache Coherency:** Every runtime code patch flushes the data cache (`0x064168A4`) and invalidates the instruction cache (`0x0641698E`) before execution.
4. **Strict Framebuffer Whitelist:** The OSD drawing hook **only** writes into the two verified uncached OSD double-buffers (`0x8C9D9800` and `0x8CE89800`) and validates every pointer before dereferencing.
5. **Offline Cortex-A7 Verification:** Every payload build is validated in Unicorn Engine (`UC_CPU_ARM_CORTEX_A7`, Thumb-2) across all 7 test suites before live camera testing.

---

## 2. Volatile Memory Map (DC-G9 v2.7)

| Address | Size / Type | Purpose |
|---|---|---|
| `0x060A0000` | 11.5 MB | `program.bin` RTOS core image |
| `0x06BA0000` | 4.7 MB | `postboot1.bin` GUI / RAW-Dev / Playback layer |
| `0x07020000` | 7.6 MB | `postboot2.bin` Recording / Codec / Storage layer |
| `0x077A0000` | 768 KB | `postboot5.bin` Wi-Fi Live View / Control layer |
| `0x06A70000` | 160 B | 1-shot Zero-Tap Auto-Run stub (`g9_ram_exec_stub.bin`) |
| `0x06A70800` | 64 B | Button leaf-hook trampoline (`FSM_STATE_HANDLER_DISPATCH`) |
| `0x06A70840` | 64 B | OSD publish trampoline (`AVIO_FB_PUBLISH`) |
| `0x06A70E00` | 64 B | `g9_hook_state_t` (button ring buffer, trigger key, busy flag) |
| `0x06A70E40` | 96 B | `g9_osd_state_t` (guides, Magic Menu state, LUT slot, `pass_next_wb`) |
| `0x06A70EA0` | 40 B | `g9_auto_state_t` (opt-in Page 2 automation state, `enabled` defaults to 0) |
| `0x86A70EC0` | 16 B | Uncached `g9_remote_mbox_t` (USB remote key injection mailbox) |
| `0x06A70F00` | 64 B | Loader & script status block (`0x69000007`, `0x53435250`) |
| `0x06A71000` | ~21 KB | `PAYLOAD.BIN` runtime body (`script_runner.c`) |
| `0x06A7FFE0` | 32 B + text | RAM script header (`0x52414D53` `"RAMS"`, length) + script buffer @ `0x06A80000` |
| `0x06A88000` | 32 B + `.VLT` | Direct-to-RAM Custom LUT mailbox (`"RLUT"`, slot 1–4, size, `.VLT` ASCII payload) |
| `0x8C9D9800` | 4.9 MB | Uncached OSD Framebuffer 0 (phys `0x0C9D9800`) |
| `0x8CE89800` | 4.9 MB | Uncached OSD Framebuffer 1 (phys `0x0CE89800`) |

---

## 3. Verified Firmware Patch & Hook Addresses

### Zero-SD-Card + Zero-Tap Auto-Run Bootstrap
- **`g9_ram_exec_stub.bin` (160 bytes @ `0x06A70000`):** Uploaded over Service USB (`04DA:2370`) alongside the `PAYLOAD.BIN` body (`0x06A71000`) and RAM script (`0x06A7FFE0` / `0x06A80000`).
- **Atomic 32-bit Trigger on `AVIO_FB_PUBLISH` (`0x06418BB0`):** Stock `0x0004B570` (or permanent OSD hook `0xB646F257`) is atomically patched to `B.W 0x06A70000` (`0xB226F257`). On the very next 30 Hz display frame (<33 ms), the stub restores `0x06418BB0`, cleans/invalidates caches, executes `payload_main(api)` in RAM, and resumes normal `AVIO_FB_PUBLISH` cleanly.

### Tier 1 Feature, LUT & Bitrate Patches
- **V-Log L + View Assist + Waveform:** `0x06140000` (`uint16_t`: `0` → `1`)
- **Unlimited Recording (10-min 4K60 & 29m59s):** `0x0702DE8A` (`0x4604` → `0xBF00`)
- **HEVC V-Log L Unlock:** `0x064E5BC2` (`0xD005` → `0xBF00`)
- **All-Mode Hardware 3D LUT View Assist Unlock (`LUT_ALLMODE_ADDR`):** `0x063F47F6` (`0xE013` → `0xE02F`)
- **4-Slot Direct-to-RAM Custom LUT Pipeline:**
  - `AVIO_ReadLUTFile(slot 1..4, ram_addr, size)` @ `0x064CAEA0` — natively parses both `LUT_3D_SIZE 17` and `LUT_3D_SIZE 9` `.VLT` text directly from RAM into the hardware 3D LUT tables
  - `set_vlog_view_assist(lut_id 0..4, lcd_en, hdmi_en)` @ `0x063F47A8`
  - Persistent menu flags: `0x084034E4` (`lut_id`), `0x084034E5` (`lcd_en`), `0x084034E6` (`hdmi_en`); live state monitored by self-healing OSD check: `0x081C002D` (`lcd_en`), `0x081C002E` (`lut_id`)
- **Custom Bitrate Targets:**
  - 4K 60p: `0x0674DC78`, `0x0674D87C`
  - 4K 30p/24p 10-bit LongGOP: `0x0674DCF0`, `0x0674DD68`
  - 4K 30p HEVC: `0x0674D804`

### Tier 2 & 4 Runtime Hooks
- **Button Input Leaf Hook (`0x063F2482` — `FSM_STATE_HANDLER_DISPATCH`):**
  - Swallowing events at `0x063F299C` (`FSM_EVENT_DISPATCH`) bypasses Panasonic's post-dispatch cleanup and freezes Playback/Touchscreen.
  - Moving the hook to the leaf dispatcher **`0x063F2482`** (`0xE92D 0x41F0` ↔ `0xF27E 0xB1BD`) and calling Panasonic's native **`clear_key_and_touch_busy_latch` (`0x064F7942`)** on every swallowed key keeps physical buttons and touchscreen 100% responsive after closing the Magic Menu.
  - Selecting **Page 1 → `WHITE BALANCE → OPEN WB`** sets `os->pass_next_wb = 1`, closes the Magic Menu, and injects `0x2D` so Panasonic's native WB screen opens cleanly.
- **Zero-Flicker OSD Hook (`0x06418BB0` — `AVIO_FB_PUBLISH`):**
  - Prologue `push {r4-r6, lr}; movs r4, r0` (`0xB570 0x0004`) patched to `B.W 0x06A70840` (`0xF257 0xB646`).
  - Preserves `CPSR` Z-flag on `req == NULL` and draws directly into the uncached OSD buffer (`req[2] | 0x80000000`) right before display publish.
  - Calls **`AVIO_WfmForceMute` (`0x064BFE20`)** with `1` while Magic Menu is open and `0` on close so the hardware Waveform/Vectorscope plane never overlaps the menu.

---

## 4. OSD Geometry & Pixel Format

- **Visible LCD Viewport:** `720 × 480` (16:9 Live View sits at `y = 38..442`)
- **Magic Menu Panel:** `MENU_X = 60`, `MENU_Y = 14`, `MENU_W = 600`, `MENU_H = 382` (ends at `y = 396`, staying cleanly above the bottom L/R audio level meter)
- **DRAM Row Stride:** `1280` pixels (`0x1400` bytes per row)
- **Pixel Format:** Little-endian **`0xRRGGBBAA`** (e.g., Crisp White = `0xFFFFFFE0`, Cinema Gold = `0xFFC000E0`, Cyan = `0x00FFFFE0`, Red = `0xFF3030E0`)

---

## 5. Runtime State Globals & Verified Hardware Key-Codes

- **`ACTIVE_SCREEN_ID` (`0x081B6218`, `uint16_t`):** `0x1001` = Live View (Single Shot), `0x100C` = Focus Bracketing, `0x1030` = Q.Menu, `0x3001` = Playback, `0x5001` = Main Menu.
- **`FSM_STATE_ADDR` (`0x081B6254`, `uint32_t`):** `1` = Live View, `2` = Playback, `5` = Post Focus Playback.
- **`CLOCK_1HZ_ADDR` (`0x081CE308`, `uint32_t`):** Hardware 1 Hz wall-clock counter.

### Verified `0x0F000003` Key-Codes (Official Table `0x0685B568` & Live Hardware Capture)
| Key | Code | Key | Code |
|---|---|---|---|
| Dial Left | `0x03` | Shutter Half (live `KEY DBG`) | `0x5F` |
| Dial Right | `0x04` | Shutter Full (live `KEY DBG`) | `0x60` |
| Dial Up | `0x05` | Movie Rec | `0x0D` |
| Dial Down | `0x06` | Q.Menu | `0x0F` |
| Center / SET | `0x07` | Fn1 | `0x15` |
| Play | `0x08` | Fn4 / Fn5 | `0x18` / `0x19` |
| Display | `0x09` | Front Dial L/R | `0x1E` / `0x1F` |
| Fn2 | `0x0A` | ISO / WB | `0x2C` / `0x2D` |
| Focus Ring NEAR (`-`) | `0x31` | Focus Ring FAR (`+`) | `0x32` |

---

## 6. Focus Stacking & 80MP High-Res Notes

- Panasonic's native in-camera Focus Stacking (**Auto Merging** / **Range Merging**) operates exclusively on **Post Focus** (`CAM_FOCUS_SELECT_MP4`, 6K 18MP `4992×3744` or 4K 8MP) clips via the `0xF002005x` Playback Processing bus (`0x063B55B8` / `0x063B55EE`).
- For **20MP / 80MP High-Resolution (`10368×7776`) Focus Stacking**, the companion macOS (`macos-app/FocusStackMerger.swift`) and Windows (`windows-app/FocusStackMerger.cs`) apps decode `.RW2`/`.JPG` slices, align focus breathing, and blend sharpest pixels into 1 tack-sharp composite.

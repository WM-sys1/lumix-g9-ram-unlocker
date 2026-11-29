# Lumix DC-G9 RAM Unlocker & On-Camera Scripting Suite

A Magic-Lantern-style volatile scripting platform, live-view OSD frame guide overlay, interactive **2-page on-camera G9 Magic Menu**, automated **Cinema & Photo Sequencer**, and native macOS companion app (with a built-in **20MP / 80MP Focus Stack Merger**) for the **original Panasonic Lumix DC-G9 (firmware v2.7)**.

> **100% Volatile RAM-Only — Zero Permanent Brick Risk.**  
> Nothing is ever written to NAND flash, EEPROM, or NVRAM. Turning the camera **OFF** (or removing the battery) instantly restores 100% stock Panasonic DC-G9 firmware v2.7.

---

## Simple Setup Guide (Web Browser, Windows, & macOS)

**Requirements:** Original **Panasonic Lumix DC-G9** running **firmware v2.7** *(not G9 II)*, an SD card, and a USB cable.

### Step 1 — Choose Web Unlocker *(Easiest — Zero Install!)*, Desktop App, or Android Auto-Injector
- **Web Unlocker (Chrome / Edge / Brave on Mac, Windows, Linux, ChromeOS):** Open **[https://anthtogs.github.io/lumix-g9-ram-unlocker/](https://anthtogs.github.io/lumix-g9-ram-unlocker/)** — prepares your SD card AND injects into RAM right in your browser!
- **Android Pocket Auto-Injector *(Android 5.0+ with USB-OTG — works offline in the field!)*:** Download **`Lumix-G9-Auto-Injector-v2.0.0-Android.apk`** from the **[Latest Release](https://github.com/anthtogs/lumix-g9-ram-unlocker/releases/latest)**. Plug any old Android phone into your G9 in Service Mode via USB-OTG and it automatically wakes, injects the loader in ~3 seconds, and buzzes when done!
- **Desktop Apps *(includes built-in 20MP / 80MP Focus Stack Merger)*:**
  - **Windows (x64):** Download **`Lumix-G9-RAM-Unlocker-v2.0.0-Windows-x64.zip`** from the **[Latest Release](https://github.com/anthtogs/lumix-g9-ram-unlocker/releases/latest)**, unzip, and run **`LumixG9RAMUnlocker.exe`**.
  - **macOS (Apple Silicon):** Download **`Lumix-G9-RAM-Unlocker-v2.0.0-macOS-arm64.zip`** from the **[Latest Release](https://github.com/anthtogs/lumix-g9-ram-unlocker/releases/latest)**, unzip, and **Right-click → Open** (or run `xattr -dr com.apple.quarantine "Lumix G9 RAM Unlocker.app"`).

### Step 2 — Prepare Your SD Card *(One-Time)*
1. Insert your G9's SD card into your PC/Mac and click **Refresh** in **Section 1** of the app.
2. Check the features you want (V-Log L, Unlimited Rec, ALL-I modes, Frame Guides, Magic Menu) and click **Write Files to SD Card**.
3. Eject the SD card and put it in **Slot 1** of your DC-G9.

### Step 3 — Connect the G9 & Inject into RAM *(After Each Cold Boot)*
1. On the G9, turn the Mode Dial to **P** and Drive Dial to **Single**.
2. Hold **Playback (`▶`) + AF/AE LOCK** while switching the camera **ON** to enter Service Mode, then plug the USB cable into your PC/Mac.
3. **Windows Only *(One-Time USB Driver)*:** Download **[Zadig](https://zadig.akeo.ie)**, click **Options → List All Devices**, select **`DC-G9`** (`04DA 2370`), choose **`WinUSB`**, and click **Install / Replace Driver**.
4. In **Section 2** of the app, click **Inject Loader to G9**.

### Step 4 — Activate on the Camera
1. On your G9, open **Menu → Setup (Wrench) → Activate → Import Activation Code → Yes**.
2. An *"activation code error"* popup will appear — **that is completely normal!** It means the volatile payload has finished running.
3. Unplug USB if you like, switch to any shooting mode, and press **WB** in Live View to open the **G9 Magic Menu**!

*(Using Intel Mac or Linux? See [Building from Source & CLI Usage](#building-from-source--cli-usage-macos--linux) below.)*

---

## Features (All Live-Verified on DC-G9 v2.7 Hardware)

### Tier 1 — Video & Feature Unlocks
- **V-Log L + View Assist + Waveform Monitor** (volatile RAM unlock, no paid key required)
- **Unlimited Recording** — removes the 10-minute 4K 60p limit and 29m59s recording limit
- **V-Log L & all Photo Styles in 10-bit HEVC**
- **Full ALL-Intra 10-bit 4:2:2 Suite** (all 5 modes):
  - UHD 4K 30p 400 Mbps ALL-I
  - UHD 4K 24p 400 Mbps ALL-I *(note: G9 stripped 24p ALL-I icon bitmaps so the menu badge shows blank boxes, but the encoder underneath works cleanly)*
  - FHD 60p / 30p / 24p 200 Mbps ALL-I
- **Custom Bitrate Boosting** — live bitrate sliders (`150–300 Mbps` in Magic Menu, or up to `400 Mbps` via `SCRIPT.TXT`) for 4K 60p, 4K 30p 10-bit, and HEVC

### Tier 2 — SD Card Scripting & Button Hook
- **`\PRIVATE\G9_MOD\SCRIPT.TXT`** — declarative text configuration parsed directly on camera
- **`\PRIVATE\G9_MOD\LOG.TXT`** — live hardware status & key-ring diagnostic log written to SD
- **Live-View Button Hook** — transparent leaf hook (`0x063F2482`) with Panasonic's native key/touch busy-latch reset (`0x064F7942`)

### Tier 3 — Cinema & Photo Automation (Magic Menu Page 2)
All automation modes run non-blocking on the G9's 1 Hz wall clock (`0x081CE308`) and OSD flip hook — zero new RTOS threads, zero ISR risk:
- **`T-LAPSE` (Timelapse / Intervalometer):** Configurable intervals (`2s`–`300s`) and frame counts (`5`–`300`)
- **`BULB` (Multi-Minute Astro Bulb Sequencer):** Up to 5-minute (`300s`) exposures with automatic 3-second sensor cooling gaps
- **`F-STACK` (20MP RAW & 80MP High-Res Focus Stacking):** Captures full-res focus slices while stepping the lens focus motor (`FAR +` / `NEAR -`). Respects `INTERVAL/DUR` so setting **`2S`** shoots rapid 20MP RAW stacks and setting **`10S`** unlocks **automated 80MP High-Resolution Mode (`10368×7776`) Focus Stacking** (which Panasonic disables on stock firmware!)
- **`AUTO-STK` (1-Click Native G9 Focus Stacking):** Drives the G9's own Post Focus 6K 18MP capture → Playback → `Fn1` → **Auto Merging → Yes** to compact a stack into **1 single 18MP JPEG on-camera**
- **`F-PULL` (2-Point Cinema Focus Pull):** Smooth automated lens focus pulls (`FAR` / `NEAR`)

### Tier 4 — Live-View OSD Frame Guides & 2-Page G9 Magic Menu
- **Zero-Flicker Double-Buffered OSD Hook** (`AVIO_FB_PUBLISH` `0x06418BB0` → uncached `0x8C9D9800` / `0x8CE89800`)
- **8 Aspect-Ratio Frame Guides:** `2.39:1`, `2.00:1`, `1.85:1`, `9:16`, `4:5`, `1:1`, Rule of Thirds (`3×3`), Center Crosshair — in White, Cinema Gold, Electric Cyan, or Tally Red
- **Screen-Reactive Auto-Hide:** Automatically hides guides outside Live View (`ACTIVE_SCREEN_ID == 0x1001`)
- **Interactive 2-Page G9 Magic Menu:** Press **WB** (customizable to `WB` / `ISO` / `Fn5` / `Fn2`) in Live View to toggle V-Log L, Unlimited Rec, Bitrate Sliders, Frame Guides, Cinema HUD, and Tier 3 Automation on the fly

### Native macOS App (`Lumix G9 RAM Unlocker.app`)
- **1-Click SD Card Setup** — writes `PAYLOAD.BIN` + custom `SCRIPT.TXT` to your SD card
- **1-Click Volatile RAM Injection** — injects the 592-byte loader stub over Service USB (`04da:2370`)
- **Built-in 20MP / 80MP Focus Stack Merger** (`FocusStackMerger.swift`) — zero external dependencies; decodes Panasonic `.RW2` RAW & JPEG files natively via macOS `ImageIO`, aligns lens focus breathing via Apple `Vision` homography, and blends sharpest pixels via streaming `Accelerate` (`vImage`/`vDSP`) into **1 single 20MP or 80MP JPEG or lossless 16-bit TIFF**

---

## Building from Source & CLI Usage (macOS / Linux)

### Build the macOS App from Source (Apple Silicon or Intel)
Requires **Homebrew `libusb`** (`brew install libusb`) and **Xcode Command Line Tools** (`xcode-select --install`):
```bash
git clone https://github.com/anthtogs/lumix-g9-ram-unlocker.git
cd lumix-g9-ram-unlocker
./macos-app/build_app.sh
open "macos-app/Lumix G9 RAM Unlocker.app"
```

### CLI Usage (macOS / Linux)
```bash
# Build g9_ram_tool
make -C cli

# Copy payload/PAYLOAD.BIN and payload/SCRIPT.TXT.example to SD card as:
#   \PRIVATE\G9_MOD\PAYLOAD.BIN
#   \PRIVATE\G9_MOD\SCRIPT.TXT

# Inject 592-byte volatile loader stub into camera DRAM
./cli/inject_loader.sh
```

### Rebuilding `PAYLOAD.BIN` from Source
Requires LLVM `clang` with ARMv7-A Thumb-2 support:
```bash
python3 payload/build_payload.py
```

---

## Verified Hardware Limitations (Honest Notes)
- **C4K (`4096×2160`) & 6K Anamorphic (`4992×3744` 10-bit 200M HEVC):** Although menu gates can be bypassed in RAM, the G9's hardware video encoder (`VENC`) stalls Live View when starting continuous 10-bit recording in these modes. They are disabled by default.
- **Post Focus & HDMI:** Stock G9 firmware disables Post Focus shooting while an external HDMI monitor/capture card is connected. Unplug HDMI when using `AUTO-STK` (1-Click Native Focus Stacking).
- **80MP Focus Stacking:** Use a sturdy tripod, put the G9 in **High-Resolution Mode (80MP)**, select **`F-STACK`** with **`INTERVAL/DUR = 10S`**, then merge the captured 80MP `.RW2`/`.JPG` slices in **Section 3** of `Lumix G9 RAM Unlocker.app`.
- **Overlay Z-Order:** Native hardware overlays like the Waveform Monitor draw on a separate hardware plane above the OSD framebuffer.

---

## Technical Deep Dive & Offline Testing
- Full reverse-engineering documentation, memory map, OSD geometry, button table, and safety invariants: **[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md)**
- Offline Cortex-A7 Unicorn emulation test suite (all tiers verified before live hardware testing): **[tests/test_unicorn.py](tests/test_unicorn.py)**  
  *(No copyrighted Panasonic firmware binaries are included in this repository; provide your own extracted DC-G9 v2.7 dump via `G9_FIRMWARE_DIR` to run offline emulation tests.)*

---

## Credits & Acknowledgments
- **[flwrgirl/lumix-g9-firmware](https://github.com/flwrgirl/lumix-g9-firmware)** — original Panasonic Lumix DC-G9 firmware decryption research and tooling that made analyzing v2.7 possible.

---

## Disclaimer & License
This project is an independent, community reverse-engineering effort and is not affiliated with or endorsed by Panasonic Corporation. Although all patches are strictly volatile (DRAM-only) and extensively verified in Cortex-A7 emulation and on live hardware, you use this software at your own risk.

Released under the [MIT License](LICENSE).

# Lumix DC-G9 RAM Unlocker & On-Camera Cinema Suite

A Magic-Lantern-style **100% volatile (RAM-only)** unlocker, **4-slot custom 3D LUT loader**, live-view OSD frame guide overlay, interactive **2-page on-camera G9 Magic Menu**, and companion **WebUSB, macOS, Windows, Android, and iOS** apps for the **original Panasonic Lumix DC-G9 (firmware v2.7)**.

> **100% Volatile RAM-Only — Zero Permanent Brick Risk.**  
> Nothing is ever written to NAND flash, EEPROM, or NVRAM. Turning the camera **OFF** (or removing the battery) instantly restores 100% stock Panasonic DC-G9 firmware v2.7.

---

## 30-Second Setup Guide (Zero SD Card Prep · Zero Camera Menu Taps)

**Requirements:** Original **Panasonic Lumix DC-G9** running **firmware v2.7** *(not G9 II)* and a USB cable.

### Step 1 — Open the Web Unlocker or Download a Companion App
- **Web Unlocker *(Easiest — Zero Install! Works on Mac, Windows, Linux, ChromeOS, and Android phones via USB-OTG)*:**  
  Open **[https://anthtogs.github.io/lumix-g9-ram-unlocker/](https://anthtogs.github.io/lumix-g9-ram-unlocker/)** in **Chrome, Edge, or Brave**.
- **Desktop Apps *(unified dark hardware UI + built-in 20MP / 80MP Focus Stack Merger + cached recent LUTs)*:**
  - **macOS (Apple Silicon):** Download **`Lumix-G9-RAM-Unlocker-macOS.zip`** from the **[Latest Release](https://github.com/anthtogs/lumix-g9-ram-unlocker/releases/latest)**, unzip, and **Right-click → Open** (or run `xattr -dr com.apple.quarantine "Lumix G9 RAM Unlocker.app"`).
  - **Windows (x64):** Download **`Lumix-G9-RAM-Unlocker-Windows-x64.zip`** from the **[Latest Release](https://github.com/anthtogs/lumix-g9-ram-unlocker/releases/latest)**, unzip, and run **`LumixG9RAMUnlocker.exe`**.
    - *One-Time Windows USB Driver:* Download **[Zadig](https://zadig.akeo.ie)**, click **Options → List All Devices**, select **`DC-G9`** (`04DA 2370`), choose **`WinUSB`**, and click **Install / Replace Driver**.
- **Android Pocket Auto-Injector *(offline field use via USB-OTG)*:**  
  Download **`Lumix-G9-Auto-Injector-v2.0.0-Android.apk`** from the **[Latest Release](https://github.com/anthtogs/lumix-g9-ram-unlocker/releases/latest)** — or simply use the **Web Unlocker** directly in Chrome on Android with a USB-OTG cable!
- **iOS Wi-Fi Live-View Monitor (`ios-app/`):**  
  Landscape-only iPhone/iPad cinema monitor over G9 Wi-Fi with a real-time **Metal 3D LUT engine** (`.cube` & `.vlt`), 0–100% LUT intensity slider, Hold-Original bypass, and live resolution/size/latency HUD.

### Step 2 — Connect the DC-G9 in Service Mode *(After Each Cold Boot)*
1. Turn the G9 Mode Dial to **P** and Drive Dial to **Single**.
2. Hold **Playback (`▶`) + AF/AE LOCK** while switching the camera **ON** to enter Service Mode (`04DA:2370`).
3. Plug the USB cable into your computer or phone.

### Step 3 — Click **Unlock G9 Now (Auto-Run · ~12s)**
1. Click **Connect G9** *(WebUSB only — desktop apps auto-detect)*, optionally customize toggles or load custom `.cube`/`.VLT` LUTs, and click **Unlock G9 Now (Auto-Run)**.
2. The app uploads the payload directly into G9 DRAM (~12 seconds) and **auto-activates immediately** on the very next display frame — **no SD card setup and no "Import Activation Code" tap required**.
3. Unplug USB, switch to any Photo/Video mode, and press **WB** in Live View to open the **2-Page G9 Magic Menu**!

*(Using Intel Mac or Linux CLI? See [Building from Source & CLI Usage](#building-from-source--cli-usage-macos--linux) below.)*

---

## Features (Live-Verified on DC-G9 v2.7 Hardware)

### Tier 1 — Video, LUT & Feature Unlocks
- **V-Log L + View Assist + Waveform Monitor** (volatile RAM unlock, no paid key required)
- **All-Mode Hardware 3D LUT View Assist (`lut_all on`)** — unlocks the G9's hardware 3D LUT pipeline on LCD, EVF, and HDMI in **every Photo Style** (Standard, Natural, Cinelike D, V-Log L, etc.) with automatic persistence when switching Photo Styles
- **4-Slot Direct-to-RAM Custom 3D LUT Injection (`.cube` & `.VLT`)** — send up to **4 custom LUTs** straight into G9 RAM (`Fast 9³ ~5s` or `Full 17³ ~30s`) with zero SD card shuffling, switch between them live on-camera via **WB → Page 2 → `LUT VIEW MODE`** (`OFF / V-709 / LUT 1..4`), and reuse your **8 most recently loaded LUTs** from local cache across Web, macOS, and Windows
- **Unlimited Recording** — removes the 10-minute 4K 60p limit and 29m59s recording limit
- **V-Log L & All Photo Styles in 10-bit HEVC**
- **Full ALL-Intra 10-bit 4:2:2 Suite** (all 5 modes):
  - UHD 4K 30p 400 Mbps ALL-I
  - UHD 4K 24p 400 Mbps ALL-I *(note: G9 stripped 24p ALL-I icon bitmaps so the menu badge shows blank boxes, while the encoder underneath works cleanly)*
  - FHD 60p / 30p / 24p 200 Mbps ALL-I
- **Custom Bitrate Boosting** — live bitrate adjustments (`150–300 Mbps` in Magic Menu, or up to `400 Mbps` via script) for 4K 60p, 4K 30p 10-bit, and HEVC

### Tier 2 — Live-View OSD Frame Guides & 2-Page G9 Magic Menu
- **Zero-Flicker Double-Buffered OSD Hook** (`AVIO_FB_PUBLISH` `0x06418BB0` → uncached `0x8C9D9800` / `0x8CE89800`)
- **Clean Overlay Geometry:** Automatically mutes the hardware Waveform/Vectorscope plane (`AVIO_WfmForceMute`) while the Magic Menu is open, restores it on close, and stays cleanly above the bottom L/R audio level meter
- **8 Aspect-Ratio Frame Guides:** `2.39:1`, `2.00:1`, `1.85:1`, `9:16`, `4:5`, `1:1`, Rule of Thirds (`3×3`), Center Crosshair — in Crisp White, Cinema Gold, Electric Cyan, or Tally Red
- **Screen-Reactive Auto-Hide:** Automatically hides frame guides outside Live View (`ACTIVE_SCREEN_ID == 0x1001`)
- **Interactive 2-Page G9 Magic Menu:** Press **WB** (customizable to `WB` / `ISO` / `Fn5` / `Fn2` on Page 2) in Live View:
  - **Page 1:** Toggle V-Log L, Unlimited Rec, HEVC V-Log, 4K60 / 4K30 10-bit Bitrate, Frame Guides, Guide Color, Cinema HUD / Key Debug, jump to Page 2 (`TOOLS / LUT ->`), or open Panasonic's native **White Balance (`OPEN WB`)** screen directly
  - **Page 2 (`TOOLS / LUT P2`):** Switch **LUT View Mode** (`OFF / V-709 / LUT 1..4`), change **Menu Trigger**, reload script, or close menu

### Companion Tools (macOS & Windows)
- **Built-in 20MP / 80MP Focus Stack Merger** — decodes Panasonic `.RW2` RAW & JPEG files, aligns lens focus breathing, and blends the sharpest pixels into **1 single 20MP or 80MP JPEG or lossless 16-bit TIFF**
- **`.cube` → Panasonic `.VLT` Converter** — convert any standard 3D `.cube` LUT into a Panasonic `.VLT` file (save to disk, write to SD root, or inject directly to G9 RAM Slots 1–4)

### Experimental Opt-In Features *(Disabled by Default)*
- **Page 2 Automations (`automations on` — default OFF):** Check **Enable Page 2 Automations (Experimental)** in WebUSB, macOS, or Windows to unlock `T-LAPSE`, `BULB`, `F-STACK`, `F-PULL`, and `AUTO-STK` on Magic Menu Page 2. Disabled by default while OSD-thread shutter dispatch stability is being refined.
- **6K Open-Gate Anamorphic (`anamo_6k on` — default OFF):** Unlocks `4992×3744` 4:3 10-bit 200M HEVC in the Rec Quality menu, but the G9's hardware video encoder (`VENC`) currently stalls Live View on continuous 10-bit recording. *(Note: native **6K Photo → 6K Burst (S/S)** already records standard `4992×3744` 4:3 or `5184×3456` 3:2 30p `.MP4` open-gate video without audio.)*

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

### Build & Run the CLI Auto-Injector (`g9_ram_tool` — macOS / Linux)
```bash
make -C cli

# Upload PAYLOAD.BIN + SCRIPT.TXT directly into RAM and auto-activate (~12s, zero SD card prep):
./cli/inject_loader.sh
```

### Rebuilding `PAYLOAD.BIN` & `g9_ram_exec_stub.bin` from Source
Requires LLVM `clang` with ARMv7-A Thumb-2 support:
```bash
python3 payload/build_payload.py
```

---

## Technical Deep Dive & Offline Verification
- Full reverse-engineering documentation, memory map, OSD geometry, LUT pipeline, and safety invariants: **[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md)**
- Offline Cortex-A7 Unicorn emulation test suite (all 7 suites verified before every release): **[tests/test_unicorn.py](tests/test_unicorn.py)**  
  *(No copyrighted Panasonic firmware binaries are included in this repository; provide your own extracted DC-G9 v2.7 components via `G9_FIRMWARE_DIR` to run offline emulation tests.)*

---

## Credits & Acknowledgments
- **[flwrgirl/lumix-g9-firmware](https://github.com/flwrgirl/lumix-g9-firmware)** — original Panasonic Lumix DC-G9 firmware decryption research and tooling that made analyzing v2.7 possible.

---

## Disclaimer & License
This project is an independent, community reverse-engineering effort and is not affiliated with or endorsed by Panasonic Corporation. Although all patches are strictly volatile (DRAM-only) and extensively verified in Cortex-A7 emulation and on live hardware, you use this software at your own risk.

Released under the [MIT License](LICENSE).

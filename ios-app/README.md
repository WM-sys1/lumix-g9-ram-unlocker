# Lumix G9 Low-Latency iOS Wi-Fi Monitor (SwiftUI + Metal)

A lean, low-latency native iPhone Wi-Fi field monitor and camera controller for the **original Panasonic Lumix DC-G9 (v2.7)** — built to replace the sluggish official Lumix Image App with real-time GPU cinema monitoring tools and smooth exposure/focus controls.

## Features
- **Zero-Jitter-Buffer UDP MJPEG Stream (`LumixUDPStream.swift`):** Reads Panasonic's raw UDP port `49199` Live View packets directly, strips headers to JPEG SOI/EOI, decodes via hardware ImageIO, and drops stale frames instead of queuing (~50–80ms latency).
- **Real-Time Metal Cinema Shaders (`MonitorShaders.metal`):**
  - **V-Log L → Rec.709 View Assist (`709`)**
  - **3×3 Sobel Focus Peaking (`PEAK`)** in Red / Green / Cyan / Yellow with adjustable threshold
  - **Animated Overexposure Zebras (`ZEB`)** at 90% / 95% / 100%
  - **IRE False Color (`FC`)** exposure map
  - **Aspect-Ratio Frame Guides (`GUIDE`):** `2.39:1`, `2.00:1`, `1.85:1`, `9:16`, `4:5`, `1:1`, and `3×3` Rule of Thirds
- **Smooth Debounced Camera Controls (`LumixCameraClient.swift`):**
  - **ISO** (`Auto`, `100`–`25600`)
  - **Shutter Speed** (`1/16000`–`4"`)
  - **Aperture** (`f/1.2`–`f/22`)
  - **Exposure Compensation** (`-5.0` to `+5.0 EV` in 1/3 stops)
  - **White Balance** (`AWB`, `Day`, `Cloud`, `Shade`, `Tung`, plus smooth **Kelvin `2500K–10000K`** slider)
  - **Photo Style** (`Standard`, `V-Log L`, `CineD`, `CineV`, `Natural`, `Monochrome`)
  - **Touch-to-Focus** anywhere on the live Metal feed + **Manual Focus Pull (`<< NEAR`, `< FINE`, `AF`, `FINE >`, `FAR >>`)**
  - **Tactile Record & Photo Shutter buttons** + live FPS / frame-delta ms / battery HUD

## How to Build & Run on Your iPhone (Free with Xcode)
```bash
brew install xcodegen
cd ios-app
xcodegen generate
open LumixG9Monitor.xcodeproj
```
1. In Xcode, select the **LumixG9Monitor** target → **Signing & Capabilities** → pick your free Apple ID under **Team**.
2. Plug in your iPhone, select it at the top of Xcode, and press **Run (`⌘R`)**.
3. On the DC-G9, enable **Wi-Fi → New Connection → Remote Shooting & View**, join the G9's Wi-Fi in iPhone Settings, and tap **Connect G9**!

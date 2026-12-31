# R8 Control — 1.0 Beta 1 (Build 50)

> A tactile, cinema-grade monitor and remote control app for the **Canon EOS R8** on **iPhone and iPad (iOS 12+)**.

**[Download Beta 1 (`R8Control.ipa`)](https://github.com/omerbasarslan1-ops/R8Control/releases/tag/build-50)** · **[Showcase Page](https://omerbasarslan1-ops.github.io/R8Control/)** · **[Changelog](CHANGELOG.md)** · **[Handoff Notes](HANDOFF.md)**

## Why R8 Control?

Most camera companion apps rely on Wi-Fi pairing or basic remote buttons. **R8 Control** connects straight over **USB PTP (ImageCaptureCore)** with **no CCAPI activation required**, presenting a fast obsidian-and-amber field monitor built to feel like a physical control surface — even on older hardware like **iPad mini 2**.

| Highlight | Detail |
| --- | --- |
| **Live View** | ~29–30 fps over USB (measured on iPhone), Touch AF across the full `6000×3999` sensor |
| **Direct Control** | Main screen keys for **REC, PHOTO, RES, FPS, Shutter, Iris, ISO, LUT, Zoom** (`1x / 5x / 10x`) |
| **Video Format** | Live format control via verified `0xD20D` (returned OK on camera in build 49) |
| **Monitoring Assists** | Neutral C-Log3 → Rec.709 LUT, centered-gradient Focus Peaking, False Color, Histogram, Waveform, Vectorscope, and labeled **iPhone Mic** VU meter |
| **Unified Design** | `R8Theme` obsidian/amber design system, tactile Haptic Ruler Dial, draggable HUD layout, searchable 5-category **Settings** with pinned **Quick Access (★)** |
| **Card Browser** | Crash-safe SD card media browser tested with 441+ items |
| **Diagnostics** | In-app **Self Test**, duplicate-collapsing **Live Debug Log** with `ALL / ERR` filter, smart copy, and share/export |

## Verified Canon EOS R8 USB PTP Support

| Code | Name | Access | Purpose |
| --- | --- | --- | --- |
| `0xD106` | `DriveMode` | R/W | Drive mode control |
| `0xD107` | `MeteringMode` | R/W | Metering mode control |
| `0xD108` | `FocusMode` | R/W | AF operation (`One-Shot` / `Servo`) |
| `0xD110` | `PictureStyle` | R/W | In-camera picture style |
| `0xD111` | `BatteryLevel` | Read | Camera battery readout (`LOW`, `33%`, `66%`, …) |
| `0xD11B` | `AvailableShots` | Read-only | Remaining shots (never written to avoid `0x2019`) |
| `0xD1B8` | `EVFRecordStatus` | Read | Live recording tally state |
| `0xD1D8` | Lens ID | Read | Decodes lens name (e.g. `0x34324652 → RF24`) |
| `0xD20D` | Video Format | R/W | Resolution & frame rate selection |
| `0x9155` | `DriveLens` | Cmd | Focus pull steps |
| `0x915B` | Touch AF (`mode=3`) | Cmd | Full-frame Touch AF |

## Install & Quick Start

1. Download **`R8Control.ipa`** from the **[build-50 release](https://github.com/omerbasarslan1-ops/R8Control/releases/tag/build-50)**.
2. Install with **Sideloadly**.
3. Connect your **Canon EOS R8** via USB and switch to **movie mode** for resolution and frame rate options.

## Known Limits (1.0 Beta 1)

- **Wi-Fi** does not connect end-to-end yet (PTP/IP transport in active development).
- **Bluetooth remote** does not set ISO or shutter speed.
- **IS control** is not available via current verified USB PTP commands.
- **4K / FHD labels** are inferred from camera data — verify on the camera screen.
- Live view tops out around **30 fps** in testing.
- Untested in build 50: main screen **RES, FPS, PHOTO** keys and **Self Test**.

## Roadmap (1.01+)

- Shutter-style record button, mode dial, and tactile value dials
- iPad mini 2 performance tuning
- Complete Wi-Fi PTP/IP connectivity

## Development

Swift 5.0 and Objective-C, **XcodeGen**, `deploymentTarget: "12.0"`, built unsigned via GitHub Actions on `macos-15-intel`. See [`HANDOFF.md`](HANDOFF.md) and [`CHANGELOG.md`](CHANGELOG.md).

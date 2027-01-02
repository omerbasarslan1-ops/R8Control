<div align="center">
  <img src="assets/logo.svg" alt="R8 Control Logo" width="112" height="112" />

  <h1>R8 Control</h1>
  <p><strong>Canon EOS R8 monitor and remote control app for iOS &amp; iPadOS</strong></p>

  <p>
    <a href="https://github.com/omerbasarslan1-ops/R8Control/actions/workflows/build.yml">
      <img src="https://img.shields.io/badge/Build%20IPA-latest%20%23143-brightgreen?logo=githubactions&logoColor=white" alt="Latest Build IPA #143" />
    </a>
    <img src="https://img.shields.io/badge/iOS-12.0%2B%20(USB%2015.2%2B)-007AFF?logo=apple&logoColor=white" alt="iOS Compatibility" />
    <img src="https://img.shields.io/badge/Swift-5.0-F05138?logo=swift&logoColor=white" alt="Swift 5.0" />
    <img src="https://img.shields.io/badge/License-MIT-blue" alt="MIT License" />
  </p>
</div>

---

## Features

- **Live View** — Real-time camera preview over USB, Wi-Fi, or Bluetooth
- **Auto-Connect** — Automatically reconnects to your camera when available
- **Camera Controls** — ISO, shutter speed, aperture, white balance, Kelvin, and exposure compensation (EV)
- **Monitoring Assists** — Zebra, focus peaking, false color, monochrome, histogram, and waveform
- **Image Stabilization & Video System** — IS toggle and NTSC / PAL selection (USB & Wi-Fi)
- **Image Quality & Modes** — JPEG / RAW / CRAW selection and photo / movie mode switching
- **Capture & Recording** — Start/stop camera recording, capture photos, phone-side preview recording, frame grab, time-lapse, and 10s self-timer
- **Autofocus** — AF with near/far focus stepping
- **HUD Mode** — Tap the preview to hide all UI controls for a clean full-screen monitor
- **Demo Mode** — Explore every feature without a physical camera attached

## Connect

The app launches in **Demo Mode** and supports **auto-connect** once configured. Tap **CONNECT** to pair manually:

- **USB (recommended):** On the camera, go to *Menu* → *Choose USB connection app* → select **PC / Canon control on PC mode** (**not** *Canon app(s) for iPhone*). Close Canon Camera Connect and switch to Movie mode for recording. Requires **iOS 15.2+**.
  - If the camera does not connect over PTP, **unplug the USB cable from the camera and plug it back in**.
- **Wi-Fi:** Enable **CCAPI** on the camera with authentication turned off, then enter the camera's IP address.
- **Bluetooth:** Pair as a wireless remote (BR-E1 protocol; shutter and record only, no live view).

Tap the preview image to toggle full-screen mode, and drag to pan when zoomed in.

## Install IPA

1. Open the **[Actions](https://github.com/omerbasarslan1-ops/R8Control/actions/workflows/build.yml)** tab.
2. Select the latest green **Build IPA** run (**#143** on `hud-mode` is the most recent verified build).
3. Download the **`R8Control-ipa`** artifact, unzip it, and sideload `R8Control.ipa` with [Sideloadly](https://sideloadly.io/).

> Free Apple IDs require re-signing every 7 days.

## Build from Source

Requires **Xcode 15+** and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```bash
brew install xcodegen
xcodegen generate
xcodebuild -project R8Control.xcodeproj -scheme R8Control -configuration Debug \
  -destination 'platform=iOS,id=<device-udid>' build
```

## Project Structure

| File | Purpose |
| --- | --- |
| `Sources/MainViewController.swift` | Main UI, HUD, controls, and layout |
| `Sources/Camera.swift` | Camera protocol, settings model, and `DemoCamera` |
| `Sources/USBCamera.swift` | Canon EOS PTP over USB (iOS 15.2+) |
| `Sources/WiFiCamera.swift` | Canon CCAPI over Wi-Fi |
| `Sources/BluetoothCamera.swift` | Bluetooth BR-E1 remote support |
| `Sources/Imaging.swift` | Zebra, peaking, false color, histogram, and waveform |
| `Sources/Recorder.swift` | Preview recording to Photos |
| `Sources/Views.swift` | `ActionButton`, `ButtonStrip`, `OverlayView`, `HistogramView` |
| `Sources/USBTransport.h/.m` | Objective-C wrapper around `ImageCaptureCore` |
| `Support/Info.plist` | App configuration and privacy permissions |
| `project.yml` | XcodeGen project definition |

## Permissions

| Permission | Purpose |
| --- | --- |
| Camera | USB camera communication |
| Local Network | Wi-Fi connection to the camera |
| Bluetooth | Wireless remote control |
| Photo Library | Saving preview recordings and frame grabs |

## Troubleshooting

- **USB / PTP not connecting:** Make sure *Choose USB connection app* on the camera is set to **PC / Canon control on PC mode** (not the iPhone option), close Canon Camera Connect, and **unplug the USB cable from the camera and plug it back in**.
- **Wi-Fi connection fails:** Verify CCAPI is activated on the camera, authentication is disabled, and the IP address matches.
- **Recording refused:** Switch the camera to Movie mode first, then tap **MOVIE MODE** inside the app.
- **No live view over Bluetooth:** Expected — the BR-E1 protocol only supports shutter and record triggers.

## License

MIT

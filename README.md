# R8 Control

Canon EOS R8 monitor and remote control for iOS.

![R8 Control thumbnail](https://raw.githubusercontent.com/omerbasarslan1-ops/R8Control/main/Support/Assets.xcassets/AppIcon.appiconset/icon.svg)

## Features

- **Live view** — real-time camera preview over USB, Wi-Fi, or Bluetooth
- **Camera controls** — ISO, shutter, aperture, white balance, kelvin, EV
- **Assists** — zebra, peaking, false color, mono, histogram, waveform
- **Image stabilization** — toggle IS on/off (USB & Wi-Fi)
- **Video system** — NTSC / PAL selection (USB & Wi-Fi)
- **Image quality** — JPEG / RAW / CRAW (USB & Wi-Fi)
- **Movie mode** — switch between photo and movie mode
- **Record / photo** — start/stop video recording, capture photos
- **Autofocus** — AF with near/far focus stepping
- **Frame grab** — save the current preview frame to Photos
- **Phone recording** — record the preview on your device
- **Time lapse** — automatic photo capture at intervals
- **10s timer** — delayed photo capture
- **HUD mode** — tap the video to hide all UI for a clean full-screen view
- **Demo mode** — test all features without a camera

## Connect

The app starts in Demo mode. Tap **CONNECT**.

- **USB:** camera menu > Choose USB connection app > *Canon app(s) for iPhone*. Close Camera Connect. Movie mode for REC. (Requires iOS 15.2+)
- **Wi-Fi:** needs CCAPI activated on the camera. Leave CCAPI authentication off. Enter the camera's IP.
- **Bluetooth:** pair as a wireless remote. Shutter and record only; experimental.

Tap the picture for full screen. Drag it when zoomed.

## Install

Open the **Actions** tab, open the latest green **Build IPA** run, download **R8Control-ipa**, unzip it and install `R8Control.ipa` with [Sideloadly](https://sideloadly.io/). A free Apple ID lasts 7 days per install.

## Build from source

Requires Xcode 15+ and [xcodegen](https://github.com/yoonhyunjin/xcodegen).

```bash
brew install xcodegen
xcodegen generate
xcodebuild -project R8Control.xcodeproj -scheme R8Control -configuration Debug \
  -destination 'platform=iOS,id=<device-udid>' build
```

## Project structure

| File | Purpose |
|------|---------|
| `MainViewController.swift` | Main UI, HUD, buttons, layout |
| `Camera.swift` | Camera protocol, settings, DemoCamera |
| `WiFiCamera.swift` | Canon CCAPI over Wi-Fi |
| `USBCamera.swift` | Canon EOS PTP over USB (iOS 15.2+) |
| `BluetoothCamera.swift` | Bluetooth BR-E1 remote |
| `Imaging.swift` | Zebra, peaking, false color, histogram, waveform |
| `Recorder.swift` | Preview recording to Photos |
| `Views.swift` | ActionButton, ButtonStrip, OverlayView, HistogramView |
| `USBTransport.m/.h` | ObjC wrapper around ImageCaptureCore |
| `Info.plist` | App configuration & permissions |
| `project.yml` | XcodeGen project definition |

## Permissions

| Permission | Purpose |
|------------|---------|
| Camera | USB camera control |
| Local Network | Wi-Fi connection to camera |
| Bluetooth | Bluetooth remote |
| Photo Library | Save recordings & frame grabs |

## Troubleshooting

- **USB not detected:** Make sure the camera is in movie mode, "Choose USB connection app" is set to a Canon app, and Camera Connect is closed.
- **Wi-Fi fails:** Verify CCAPI is activated on the camera, authentication is off, and the IP address is correct.
- **Record refused:** Switch the camera to movie mode first, then tap MOVIE MODE in the app.
- **Bluetooth only does shutter/record:** This is expected — BR-E1 protocol has no live view.

## License

MIT
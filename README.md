# R8 Control v2

Canon EOS R8 monitor and remote control app for iOS (USB PTP, Wi-Fi CCAPI, Bluetooth BR-E1, and Demo mode).

## What's New in v2 (built on top of `v0.2` without modifying `main` or `v0.2`)
- **Camera Busy (`0x2019`) fix (`USBCamera.swift`, `WiFiCamera.swift`)**:
  - Added a priority PTP command queue so user actions (`REC`, `PHOTO`, `Touch AF`, settings) run ahead of queued live-view polls.
  - Added automatic exponential-backoff retries on `0x2019` (`DeviceBusy`) over USB and retry on HTTP `503` over Wi-Fi CCAPI.
  - Added a 4.5s USB watchdog timeout so a stalled command can never lock the queue permanently.
  - Added deduplication for queued `viewFinder` polls, smart backoff while busy, and human-readable PTP error descriptions.
- **Card Browser Media fix (`USBTransport.h/.m`, `USBCamera.swift`, `WiFiCamera.swift`, `CardBrowserViewController.swift`)**:
  - Implemented `deviceDidBecomeReadyWithCompleteContentCatalog:`, `didAddItems:`, `didRemoveItems:`, and `didRenameItems:` callbacks so USB media refreshes automatically as soon as the camera finishes scanning the SD card.
  - Added recursive folder traversal over `mediaFiles` / `contents` and preserved active file identifier mappings so thumbnails and downloads never cancel each other.
  - Fixed Wi-Fi CCAPI `/contents/sd` browsing to scan **all** SD card folders (not just the last folder) with deduplication.
  - Added a live activity indicator spinner while scanning.
- **Experimental: Person Auto-Capture (`Sources/PersonDetector.swift`)**:
  - On-device Apple `Vision` detection (`VNDetectHumanRectanglesRequest` on iOS 13+, `VNDetectFaceRectanglesRequest` fallback on iOS 12).
  - Toggle between `AUTO OFF`, `AUTO PHOTO`, and `AUTO VIDEO` in the toolbar, with `AUTO SET` for sensitivity (`HIGH`/`MED`/`LOW`), cooldown/grace timer (`2s`/`4s`/`8s`), and translucent corner-bracket detection boxes.
  - Photo mode triggers a shot after stable confirmation frames and respects cooldown; Video mode starts `REC` on entry and stops after the exit grace period.
- **Overall UX & Bug Fixes**:
  - Added pinch-to-zoom (`1x–4x`) on the live view stage.
  - Added subtle haptic feedback on `REC`, `PHOTO`, and auto-capture triggers.
  - Fixed `FocusPullBar` anchor positioning when the setting picker is open/closed.

## Build the `.ipa`
Push to `v2` (or trigger manually in **Actions → Build IPA**), download `R8Control-ipa`, unzip `R8Control.ipa`, and install with Sideloadly.

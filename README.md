# R8 Control — 1.0 Beta 1

Monitor and remote control for the **Canon EOS R8** on iPhone and iPad.

## Features
- Live view over USB at about 29–30 fps (measured on iPhone)
- Main screen keys: record, photo, resolution, frame rate, shutter, iris, ISO, LUT, zoom
- Touch AF, camera zoom (1x, 5x, 10x), card browser, C-Log3 preview LUT, monitoring assists
- Settings with search and Quick Access, Self Test, Live Debug Log

## Install
Download `R8Control.ipa` from **Releases** and install it with Sideloadly.

## Connect
1. Plug the camera into the phone with a USB cable.
2. Put the camera in movie mode for resolution and frame rate choices.

## Known limits
- Wi-Fi does not connect yet.
- The Bluetooth remote does not set ISO or shutter speed.
- IS control is not available.
- The 4K / FHD labels are inferred from the camera's data; check the camera screen.
- Live view tops out around 30 fps in our tests.

## Development
Swift 5 and Objective-C, XcodeGen, iOS 12 deployment target. See `HANDOFF.md` and `CHANGELOG.md`.

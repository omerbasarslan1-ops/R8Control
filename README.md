# R8 Control v0.2

Canon EOS R8 monitor and remote control app for iOS (USB PTP, Wi-Fi CCAPI, Bluetooth BR-E1, and Demo mode).

## What's New in v0.2
- **Fixed USB recording detection (`0xD1B8`)**: Only marks recording active when the camera reports `4` (active card recording), preventing false auto-REC indicators on standby.
- **Improved USB video recording**: Ensures SD card capture target (`0xD11C`) before starting recording and shows exact PTP error codes when refused.
- **iPhone 13 tally indicator**: Replaced the boxy screen-edge border with a rounded stage tally border and pulsing top-bar `REC 00:00:00` pill inside the safe area.
- **Framerate / Movie Size control**: Added `FPS` to the camera settings bar (`0xD1BB` over USB, `moviesize` over CCAPI).
- **Tap to Focus (Touch AF)**: Single tap anywhere on the image focuses at that point with an animated corner-bracket reticle (`0x915B` Touch AF over USB). Double tap or tap `HUD` to toggle full screen.
- **Smoother animations**: Spring press feedback, animated picker/HUD/focus-pull drawers, and smooth zoom/desqueeze transitions.
- **C-Log3 / 3D `.cube` LUT preview**: Built-in `C-Log3→709` preview LUT plus `.cube` file import (saved locally) and intensity control, processed on GPU via Core Image while keeping exposure scopes honest.
- **Card Browser**: Browse photos and video clips on USB (`ImageCaptureCore`) or Wi-Fi (CCAPI), filter by type, preview thumbnails, save to Photos, or share.
- **Focus Pull (A↔B)**: Save relative Focus Point A and B, choose speed (`SLOW`/`MED`/`FAST`), and smoothly rack focus between them with a live progress bar.
- **Saved Presets**: Built-in and custom presets for Video, Photo, and Anamorphic setups (saves camera settings, desqueeze, guides, scopes, and LUT).

## Build the `.ipa`
Push to `main` (or trigger manually in **Actions → Build IPA**), download `R8Control-ipa`, unzip `R8Control.ipa`, and install with Sideloadly.

# Changelog

## 1.01 (not yet tested on camera)
- New full screen HUD: notch side has only REC/PHOTO and SET; all other keys are on the opposite side
- HUD follows the camera's stills/movie switch (0xD1C2) with photo or video keys
- Shutter type key in stills: EFCS / electronic (0xD21A)
- WB and Kelvin keys, camera zoom on the HUD (replaces digital zoom), quality key
- PAL/NTSC switch in the app (experimental: writes a captured format to 0xD20D)
- 60 Hz live view test mode; Self Test covers formats, live view rate, PAL/NTSC and shutter type
- Full video format list in the debug log

## 1.0 Beta 1 (build 50)
- Resolution, frame rate and photo keys on the main screen
- Removed the 60 fps test: live view never went much above 30 fps in the logs
- New README, changelog and version numbering (next: 1.01)

## Build 49
- Video format control, camera zoom, Self Test

## Build 48
- Restored 30 fps live view

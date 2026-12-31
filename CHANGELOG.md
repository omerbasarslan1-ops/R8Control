# Changelog

## 1.02 (not yet tested on camera)
- Fixed swapped `afOperation` (0xD108) codes: 0x01 is AI Servo, 0x02 is AI Focus (verified against libgphoto2)
- Fixed swapped `driveMode` (0xD106) codes (0x04 High, 0x05 Low, 0x06 Silent single) and added Video, Cont Timer, Super HS (`High+`), and silent modes
- Replaced shutter (0xD102) formula with exact libgphoto2 lookup table (fixes Auto, Bulb, 30", 15", 10", 6", 3", 1.5", and half-stop values) with formula fallback
- Extended ISO (0xD103) range (6–409600 + 0xFFFF Default), metering modes (0xD107), picture styles (0xD110 User 1–3), white balance presets (0xD109 PC-1–PC-5 / Manual 2–5), and shooting modes (0xD105 incl. Creative Auto, SCN, HDR, Fv)
- Removed unnecessary iOS 15.2 gate on `ModeSwitching` and `isUSBOrPTPIPConnection()` so PTP/IP on iOS 12 (iPad mini 2) gets format, shutter type, PAL/NTSC probe, movie/stills, and Self Test controls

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

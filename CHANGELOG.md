## Unreleased: gyro, Wi-Fi, corner buttons
- Gyroflow log: drift-corrected motion, accelerometer for horizon lock, local-time names, no empty header keys.
- Wi-Fi: clear refusal messages, auto reconnect, faster small requests.
- REC and SET fill the notch-side corners; build number above SET.
- Fixed "Not / repor" in the RES and FPS keys.

## Unreleased (hud-mode)
- USB connects by itself at launch; waiting screen with Other and Demo.
- REC releases autofocus first; the EOS descriptor scan stops when the camera is busy.
- New iPhone HUD look, more motion and vibration, shutter flash.
# Changelog

## 1.02 (notch HUD and 45 Hz live view)
- iPhone landscape Movie Live Feed HUD: picture is the Clean Feed size and touches the notch side; REC above and SET below the notch; 2x6 keys opposite, with a new LIVE 45/30 key (hidden in Stills, iPad, and portrait layouts).
- 60 Hz poll replaced by 45 Hz, paced against a deadline; forced on for 50p and faster in both the HUD key and the Settings row (locked while active).
- Stills mode keeps its prior side-rail geometry and immediately relayouts when switching between Movie and Stills.
- Needs CI and iPhone 13 / EOS R8 verification.

## 1.02 (edge-to-edge Movie Live Feed canvas around the notch)
- Live Feed Movie uses the complete device display bounds for its stage canvas, including the iPhone 13 notch and rounded-corner area. The camera source remains aspect-fitted; no forced 20:9 crop or stretch is applied.
- Portrait mode uses the natural top/bottom letterbox bands for REC/SET and settings. Landscape uses natural side gutters when wide enough, otherwise dedicated side rails keep controls off the image. All controls remain inside the safe area.
- The optional HUD auto-hides the home indicator. The original interface and Photo/Stills geometry are unchanged.
- Requires CI and physical iPhone 13/EOS R8 verification.

## 1.02 (full-frame Live Feed and FX3-inspired recording cues)
- Movie Live Feed now aspect-fits the entire camera frame inside its preview stage; it no longer crops the left/right edges to fill a 16:9 rectangle. Any unused area remains black.
- Tightened the iPhone Movie-mode rails from 56/122 pt to 52/116 pt, nudging REC/time/SET and the opposite 2x6 settings group toward the outside edges. The layout continues to use the actual safe-area dimensions; Stills/Photo geometry is unchanged.
- Reworked the synthesized recording acknowledgement into a clearer rising start tone and descending stop tone. The existing Settings mute toggle remains; no Sony audio sample is embedded.
- Requires CI and real iPhone 13/EOS R8 verification.

# Changelog

## 1.02 (notch HUD and 45 Hz live view, branch hud-mode)
- iPhone landscape Live Feed HUD: picture is the Clean Feed size and touches the notch side; REC above and SET below the notch; 2x6 keys opposite, with a new LIVE 45/30 key.
- 60 Hz poll replaced by 45 Hz, paced against a deadline; forced on for 50p and faster.
- Needs CI and iPhone 13 / EOS R8 verification.

## 1.02 (HUD 2 Movie full-height feed and Clean Feed red REC pill)
- HUD 2 Movie mode fills the available safe-area height between the side rails instead of aspect-fitting the 16:9 image inside a narrower rectangle. The slimmer 56 pt iPhone notch-side rail holds REC/timecode/SET; the opposite 122 pt rail keeps the 2-column × 6-row adjustable controls.
- The Stills/Photo geometry path is unchanged.
- Clean Feed displays a rounded red recording pill with white dot/text while recording; standby returns to the neutral dark telemetry pill. The 10 pt corner radius is suited to iPhone 13 dimensions.

## 1.02 (single Live Feed HUD with notch-side REC/SET and opposite 2x6 controls)
- Removed the redundant HUD 1 mode. The original UI remains the default; the HUD toggle/double-tap cycles Original UI → Live Feed → Clean Feed.
- Live Feed keeps the wide Movie preview between two black side rails. On iPhone, narrowed the notch-side rail to 68 pt so the image starts closer to the notch's safe-area endpoint. REC stays at the top and SET at the bottom of that rail.
- Moved all changeable camera controls to the opposite black rail in a 2-column × 6-row grid. Rows now use the available rail height instead of leaving a large unused lower gap. Orientation automatically keeps the REC/SET rail on the notch side and the controls on the opposite side.
- Portrait keeps the adaptive top REC/SET and bottom settings tray. Camera transport and PTP command logic are unchanged.

## 1.02 (restore original interface; make HUD layouts optional)
- Restored the original MainViewController UI as the launch/default screen; removed the startup logic that hid the existing tools, actions, settings, status, time and REC controls.
- Kept HUD 1's full-screen aspect-fitted image and letterbox-band controls as an optional mode, and retained HUD 2's side-panel layout.
- The HUD button/double-tap now cycles Original UI → Live Feed → Clean Feed → Original UI. Restored the original preview corner treatment and REC pill in the default interface.
- Camera transport, PTP property handling and camera-control actions are unchanged.

## 1.02 (Build 115 refresh; no app-source changes)
- Refreshes the IPA build from the exact HUD 1 full-screen letterbox source already compiled successfully in Build 114.
- Build 114 completed both the unsigned iOS build and IPA packaging steps and uploaded the `R8Control-ipa` artifact. This confirms CI compilation/packaging only; real iPhone 13 and EOS R8 behavior still requires device testing.
- This commit updates documentation only and deliberately avoids speculative source changes without a reported compiler/runtime error.

## 1.02 (HUD 1 full-screen letterbox control layout; awaiting CI and device verification)
- Changed HUD 1 to use the full screen for an aspect-fitted camera preview, preserving the source image rather than cropping it to make room for controls.
- Moved REC/elapsed time, SET and camera controls into the actual black letterbox bands around the feed. Landscape uses compact single-column side-band controls when the gutters are narrow; portrait uses a top REC/SET row and bottom two-row control tray.
- Kept HUD 2 as a separate side-panel mode; HUD 1 is optional, while the original interface remains the default.
- Layout and touch geometry require a fresh iPhone 13 portrait/landscape check.

## 1.02 (ImageCaptureCore iOS stop behavior build fix; awaiting CI)
- Removed calls to `ICCameraDevice.cancelDownload`, which the iOS SDK marks unavailable at compile time.
- Export stop is now cooperative: the active file is allowed to finish, its temporary download is discarded, and the queue stops before starting the next file. The UI says “STOP AFTER FILE” and reports the resulting stopped state.
- This avoids calling an unavailable selector on iOS; CI verification is pending.

## 1.02 (iOS 12 build compatibility correction; awaiting CI)
- Replaced the iOS 13-only `UIFont.monospacedSystemFont` call in HUD 2 with an iOS 12-compatible Menlo Bold font and system-font fallback.
- Removed the unused HUD layout and FPS diagnostic locals reported as compiler warnings in Build 110.
- Build 110 failed during Swift compilation before packaging; this correction is not considered build-verified until the follow-up workflow passes.

## 1.02 (HUD 2 / USB card export / ERR70 mitigation; awaiting CI and R8 verification)
- Rebuilt HUD 2 with a notch-side REC + elapsed timer and SET rail, a two-column by six-row opposite-side control rail, rectangular keys and a rounded red tally pill at the top of the feed.
- Centred the Movie preview in a 16:9 stage between the two rails and cropped the R8's 3:2 live-view image to fill it edge-to-edge. Portrait mode reflows controls to six columns by two rows and keeps the 16:9 preview centred.
- Mapped touch-AF coordinates and iPhone Vision person boxes through the 16:9 crop, preserving sensor targeting after the preview reframing.
- Fixed the RAW/cRAW/JPEG ERR70-risk path: Canon EOS 0xD120 is a packed 16-bit RAW/JPEG pair, not an ordinal setting. Removed it from the generic 32-bit write map and disabled remote image-quality writes until its real supported packed values and UINT16 writer are implemented. Image quality remains camera-menu controlled.
- Added ImageCaptureCore byte-level transfer progress, cooperative stop-after-current-file behavior and an iOS Files export picker for selected card files. The Files picker can target a mounted external USB drive.
- Added a recording-aware export mode: it does not pause live view, lowers polling to 8 Hz, suppresses competing GetEvent/KeepDeviceOn commands, and refuses new app-side camera-setting, shutter, AF, focus, zoom and format commands during transfer. It warns that the active clip may not be available until recording ends. Concurrent recording and card download still requires real-R8 testing.
- USB disconnect now resolves pending export callbacks with an explicit error; progress state is cleared on completion, cancellation or disconnect.

## 1.02 (post-Build 65 source changes; awaiting CI and device verification)
- Corrected the full-screen HUD's left/right corner placement using the root view's explicit safe-area insets, clamped the four groups to the visible preview, and reserved the notch-side REC/PHOTO + SET rail from the same safe-area frame so the preview cannot overlap it.
- Removed the unverified extra Touch AF coordinate transform exposed by Build 65; tap points now go to the camera using the normalized displayed-image coordinate.
- Paused live-view scheduling during documented Canon EOS descriptor scans, added quiet spacing/retries, and resumed live view afterwards to reduce the Build 65 0x2019 Camera Busy storm.
- Added measured camera live-view FPS, unique-frame FPS and USB transfer time plus iPhone decode/image-processing time to the HUD/Settings diagnostics.
- Replaced the old open-ended Timelapse cycle with configurable app-side interval capture: start delay, interval, shot count and stop.
- Added Card Browser multi-select and sequential USB card downloads; this was later upgraded to byte-level progress, stop-after-current-file behavior and Files export in the HUD 2/USB export changes above.
- Grouped camera-reported AF Method, Continuous AF and Movie Servo AF under Focus & Zoom only when the camera returns choices; labelled phone-side Vision person tracking separately from Canon Eye Detection.
- Documented camera-side focus bracketing, Bulb timer and audio controls as unavailable remotely until their R8 PTP controls are verified.
- Corrected Color Space raw-value decoding (1=sRGB, 2=Adobe RGB) and Auto Power Off raw values (durations in seconds).

## 1.02 (build 59 changes; awaiting camera verification)
- Added a single-in-flight guard for PTP event polling so a slow or unanswered GetEvent request cannot accumulate redundant polls during long standby sessions. This hardens the queue but does not establish the root cause of camera Err70.

## 1.02 (build 61 changes; awaiting device verification)
- Arranged live-feed settings into adaptive preview-corner groups; REC/PHOTO and SET remain on the notch-side edge.
- Removed NEAR/FAR step keys and the A↔B focus-pull pill from the live-feed action strip.
- Added an original synthesized recording start/stop cue with a Settings mute switch.
- Added Settings-only EOS R8 controls from the libgphoto2 camera profile; a control appears only after a read-only descriptor request returns options.
- Enabled 60 Hz polling by default on capable devices with a 30 Hz low-memory fallback. Build 59 measured about 44 new fps at 4K 59.94p, not a full 60.
- Reduced the FX3-inspired tally to a smaller centered bar.

## 1.02 (build 56 changes; awaiting camera verification)
- Made the observed 0xD20D video-format list the source of truth for the quick FPS selector; quick selections now write the captured format entry instead of the separate experimental 0xD1xx mapping.
- Wired the existing unified 4K / FHD / FPS / Movie Digital IS / 180° shutter sheet into the main action strip and Settings; removed duplicate Movie Size / Video Format rows.
- Moved rarely used monitor overlays (monochrome, digital zoom, crosshair, grid, guides, vectorscope, histogram, waveform, de-squeeze) out of the main tool strip and into Settings, with direct Settings actions.
- Updated the full-screen HUD for iPhone notch safe areas, kept the REC/PHOTO key circular, and added a wide, prominent FX3-inspired red tally bar along the top edge while recording.
- Clarified near/far focus-step labels.
- 60 Hz polling remains opt-in until a camera test shows stable frame delivery after format changes; the build-55 test recorded zero new frames immediately after switching to 4K 59.94p.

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

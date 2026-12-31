# R8Control handoff

Goal: monitor and remote app for Canon EOS R8 that feels like a physical control surface. Work only on `v5`.
Rules: Swift 5 + Obj-C, xcodegen, iOS 12 target. Never guess PTP codes. Never write 0xD11B or 0xD1BC.
Update this file with every change; the build adds the build number and recent commits, and attaches it to the release.

## Where we are
- Version 1.02. Set the version in VERSION and Support/Info.plist. Add each release to CHANGELOG.md.
- Fixed libgphoto2-verified PTP decoding in `USBCamera.swift` (`0xD102`–`0xD110`) and removed the unnecessary iOS 15.2 gate on `ModeSwitching` / `isUSBOrPTPIPConnection()` so iOS 12 PTP/IP connections retain full controls.
- Nothing in 1.01–1.02 has run on a camera or been compiled outside CI yet.
- Do not throttle or drop frames in `cameraFrame`.

## Findings from the build 50 log
- In movie mode, live view rate follows the recording rate: about 24 fps at 23.98p, 25 at 25p, 29.5 at 29.97p/59.94p (our 31 Hz poll caps it).
- Video format list had 12 entries (NTSC) and 8 (PAL): likely sizes x rates x 2 qualities, with no 100-180p entries.
- 0xD1C2: 1 movie, 0 stills. 0xD21A: 0 EFCS, 3 electronic (both match libgphoto2).
- No property seen for the video system: only 0xD20D changed when it was switched on the camera.

## Build 59 changes
- PTP GetEvent polling is now limited to one in-flight request. The guard is cleared on completion, transport loss, disconnect, and reconnect to avoid building a queue of redundant idle polls.
- This is a transport-queue stability improvement, not a proven fix for Canon Err70. A dedicated long-standby trace is still required.

## Build 61 changes
- Full-screen camera setting keys are grouped into four adaptive preview corners; REC/PHOTO and SET stay on the notch-side edge.
- Removed the NEAR/FAR step keys and A↔B focus-pull pill from the live-feed action strip.
- Added an original synthesized two-tone recording start/stop cue with a Settings mute switch.
- Added Settings-only Canon EOS R8 controls documented by the libgphoto2 R8 profile; descriptors are requested read-only and settings appear only when the camera reports choices.
- 60 Hz polling defaults on capable devices and remains 30 Hz on low-memory hardware. Build 59 measured about 44 new fps at 4K 59.94p (not 60); 30 Hz measured about 29–30 fps.
- Reduced the tally to a small centered indicator.

## Build 56 changes
- The main quick FPS selector now uses the observed 0xD20D format list and writes a selected captured entry. The separately auto-mapped 0xD1xx property is no longer treated as the authoritative active format when 0xD20D formats are present.
- The unified 4K/FHD/FPS/Movie Digital IS/180° shutter sheet is now accessible from the main action strip and Settings.
- Rare monitoring tools moved to Settings; the home tool strip is shorter, and the Settings rows invoke their actions directly.
- HUD REC/PHOTO control remains circular and honors left/right safe-area insets for the iPhone notch. A separate prominent FX3-inspired red tally bar spans most of the top edge while recording.
- This is a source-level change only until a real R8/iPhone test confirms the UI and camera response.

## Known limits / next tests
1. Re-test format switching from the main quick FPS picker, the unified sheet, and HUD; verify that the active format label follows the camera's 0xD20D event.
2. Keep 60 Hz polling opt-in for now. Build 55 measured 0.0 new frames immediately after switching to 4K 59.94p; enabling faster polling by default before resolving that stall could make the camera appear frozen.
3. PAL/NTSC switching still depends on capturing a valid format list in each system. No independent video-system property is known, so do not invent a PTP command.
4. Capture a dedicated long-standby log if the R8 raises ERR70. Build 55's short log does not contain ERR70, so no safe recovery fix has been validated yet.
5. Next hardware work: verify live-view restart after format change; profile USB transfer + decode/display at 60 Hz; then focus on fully editable HUD placement, original record-start/stop audio cues, and expanding only libgphoto2-verified settings.
6. Do not guess PTP codes. Do not write 0xD11B or 0xD1BC.

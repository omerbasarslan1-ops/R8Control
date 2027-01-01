# R8Control handoff

Goal: monitor and remote app for Canon EOS R8 that feels like a physical control surface. Work only on `v5`.
Rules: Swift 5 + Obj-C, xcodegen, iOS 12 target. Never guess PTP codes. Never write 0xD11B or 0xD1BC.
Update this file with every change; the build adds the build number and recent commits, and attaches it to the release.

## Where we are
- Gyro log now uses CoreMotion device motion (bias-corrected) with accelerometer columns for horizon lock; orientation presets are still unverified on a mounted phone. Build 133 logs: iPad Wi-Fi got PTP/IP Init Fail (reason not logged then), iPhone Wi-Fi ran 9 fps then ~1.5 fps and the camera reset the link. Added: Init Fail reason text, TCP noDelay, up to 3 reconnects, corner REC/SET tabs. None of this is tested on hardware.
- `.github/workflows/ui-shots.yml` (hud-mode only) runs the app in the simulator (`-r8.uiDemo YES -r8.uiHUD 0|1|2`, plus one normal launch) and force-pushes screenshots, console logs and crash reports to the `ui-shots` branch. It found a launch crash: the simulator's ICDeviceBrowser has no `requestControlAuthorizationWithCompletion:`; now guarded. The iPhone 16e shots show the HUD layout; the iPad shots are iPadOS windowed and say nothing about the iPad mini 2.
- Logic with no UIKit/hardware lives in `Sources/Core` (live view rate, AF gate, PTP/IP packets) with tests in `Tests/CoreTests`; CI runs `swift test` before building. `MainViewController` is split into `MainViewController+*.swift` by section (move only; members lost `private`).
- User reports HUD and 45 Hz verified on the R8 (2027-01-01). Wi-Fi: a PTP/IP connection stuck in `.waiting` is now restarted every 2 s and cellular is excluded. Cause is not confirmed: need a Wi-Fi log from the phone.
- Build 124 log follow-up (branch `hud-mode`, not yet tested on a phone): USB PTP connects at launch (iOS 15.2+; older iOS still starts in Demo) with a waiting screen; a failed session open is retried 5 times. AF is released before a record command (log showed 0x9110 answering BUSY for ~1.3 s after Touch AF; cause inferred from timing, confirm on camera). The 0x9127 scan now stops at the first command that stays BUSY (build 124: all 13 BUSY, live view paused ~20 s). iPhone landscape keys are one segmented panel with round REC/SET. CI runner is `macos-26`.
- Still open: TEST SYSTEM PAL returns OK but the camera sends no 0xD20D change, so it is ignored; set PAL in the camera menu.
- Branch `hud-mode` (not yet merged to v5, not yet tested on a phone): on iPhone landscape the Live Feed HUD picture is the same size as Clean Feed and pushed against the notch. REC/timecode at the corner above the notch, SET below it, 2x6 keys opposite (12th key: LIVE 45/30). iPad and portrait are unchanged.
- Live view poll is 45 Hz or 30 Hz; the 60 Hz option is gone. 50p and faster movie formats force 45 Hz. Actual new frames per second still depend on the camera.
- Notch-side HUD (merged to v5, not yet tested on a phone): on iPhone landscape Movie mode the Live Feed HUD picture is the same size as Clean Feed and pushed against the notch. REC/timecode at the corner above the notch, SET below it, 2x6 keys opposite (12th key with Kelvin: LIVE 45/30). Stills, iPad, and portrait keep their prior layout and do not show the LIVE key.
- Live view poll is 45 Hz or 30 Hz; the 60 Hz option is gone. 50p and faster movie formats force 45 Hz (both the HUD LIVE key and Settings row show 45 Hz locked). Actual new frames per second still depend on the camera.
- Edge-to-edge Movie Live Feed canvas: the optional Live Feed Movie HUD now sizes its stage to the complete display bounds, including the notch area. The camera image remains aspect-fitted in a separate content rect; controls remain inside safe-area bounds and use the natural letterbox bands (or reserved side rails for wider landscape sources). The home indicator auto-hides in HUD modes. Original UI and Photo/Stills geometry are preserved.
- Recording acknowledgement: the camera recording-state callback plays a synthesized FX3-inspired rising two-tone start cue and a descending stop cue. The existing Settings on/off switch is retained. This is an original synthesized sound, not a Sony recording.
- Latest HUD refinement: Live Feed Movie now uses an edge-to-edge stage canvas sized from the actual display bounds (including the notch and rounded-corner area) while preserving the complete camera source with aspect-fit rendering. Controls stay within iOS safe-area bounds and use natural letterbox gutters when available; wider landscape sources keep dedicated side rails. The original UI and Photo/Stills layout are unchanged.
- Original MainViewController screen remains the default. The redundant HUD 1 mode has been removed. The only control HUD is Live Feed: REC at the top and SET at the bottom of the notch-side rail; adjustable controls are in a 2-column × 6-row grid on the opposite black rail. The feed fills the gap between both rails without controls over the image. Clean Feed remains a separate mode.
- Build #114 succeeded on GitHub Actions for commit 249bdb143b456aec4d26738a4a291412ebad9e53. The iOS build and IPA packaging steps both completed; artifact `R8Control-ipa` was uploaded. This verifies compilation/packaging only, not the HUD geometry or camera behavior on an iPhone/R8. This follow-up is a documentation-only build refresh to produce a fresh IPA from the same source.
- Version 1.02. Set the version in VERSION and Support/Info.plist. Add each release to CHANGELOG.md.
- Fixed libgphoto2-verified PTP decoding in `USBCamera.swift` (`0xD102`–`0xD110`) and removed the unnecessary iOS 15.2 gate on `ModeSwitching` / `isUSBOrPTPIPConnection()` so iOS 12 PTP/IP connections retain full controls.
- Build 65 is a user-supplied R8/iPhone 13 test log. It verifies the pre-Build-66 camera paths listed below; the new source changes in this handoff still require CI and a fresh device test.
- Build 110 failed on an iOS 13-only font API; Build 111 passed that source point but then failed because the iOS SDK marks `ICCameraDevice.cancelDownload` unavailable. The export queue no longer calls that selector. On iOS, Stop Export waits for the active file to finish, discards that just-downloaded file, and stops before starting another; this is cooperative stopping, not an immediate transport abort. The follow-up commit awaits CI.
- Do not throttle or drop frames in `cameraFrame`.

## Build 65 findings (user-supplied R8 log)
- The 12 NTSC 4K/FHD format entries passed the Self Test. The 4K/FHD 59.94p tests reached about 43–44 and 42 new frames/s respectively at a 60 Hz poll; 29.97p reached about 30 and 23.98p about 24. A 60 Hz poll is not a guarantee of 60 delivered frames/s.
- Self Test passed ISO, shutter, iris, white balance, and shutter type. This corrects the earlier Build 55 iris-fail observation.
- 0xD178 reported four options and changed between raw values 0 and 2 during the test. 0xD179 reported two options and changed 0/1; this supports exposing Movie Servo AF only when its camera options are available. 0xD13C had no reported option list in this log, so do not send an AF-area write based only on its current value.
- Touch AF used 0x915B mode 3. The log showed the tap's normalized image coordinate (0.789, 0.558) being changed to (0.85, 0.65) before transmission by the previous calibration transform. The new code sends the normalized point produced by the displayed-image hit test directly; confirm alignment with a grid/target before relying on it.
- The 13-request 0x9127 descriptor scan repeatedly received 0x2019 Camera Busy while live view was active. The new source pauses live-view scheduling during the scan, sends requests sequentially with a quiet gap and retries, then resumes the feed. Confirm that the next scan completes without a busy storm.
- 0xD10F changed between 1 and 2. The Canon EOS/libgphoto2 mapping is 1=sRGB and 2=Adobe RGB. 0xD114's reported list values are durations in seconds (15, 30, 60, 180, 300, 600, 1800, 0); unknown raw values are deliberately displayed as raw rather than guessed.
- Late in the session, the phone-side processing log reached 76 ms per frame. Camera/cable transfer was still around 14–16 ms at 30 fps, so processing/display cost on the phone is a separate performance limit to investigate.
- PAL probe still failed. There is still no verified independent video-system property; do not invent a PAL/NTSC PTP write.

## Post-Build 65 source changes (awaiting CI and device verification)
- The original camera interface remains the default and returns when leaving Live Feed. The redundant HUD 1 mode was removed. Live Feed uses a 16:9 Movie preview whose left edge meets the narrow notch-side REC/SET rail and whose right edge meets the opposite control rail. REC is at the top and SET at the bottom of the notch-side rail; adjustable settings occupy a 2-column × 6-row grid on the opposite black rail. Portrait keeps the adaptive top REC/SET row and bottom control tray. The HUD toggle/double-tap cycles Original UI → Live Feed → Clean Feed.
- HUD 2 is now a dedicated rail layout: REC + elapsed record timer at the notch-side top, SET at the bottom of that same rail, and all camera controls on the opposite rail. Landscape uses a 2-column × 6-row grid and a centred 16:9 Movie preview filled edge-to-edge by a crop of the R8 3:2 live-view image; portrait reflows to a 6-column × 2-row tray with a centred 16:9 preview. Controls are rectangular; the recording tally is a centred rounded red pill at the feed's top edge. Touch AF and phone-side Vision boxes are mapped through the visible crop. Confirm geometry on an iPhone 13 in both landscape orientations and portrait.
- Touch AF no longer applies the unexplained extra coordinate offset seen in Build 65. Verify on a known target in portrait and both landscape orientations.
- Extended EOS descriptor scanning pauses live-view scheduling and limits competing event/frame traffic, retries busy results, spaces descriptor requests, and restarts live view afterwards.
- Added measured camera live-view FPS/new-frame FPS and USB transfer time, plus iPhone decode/image-processing time, to the HUD/Settings diagnostics.
- Added configurable phone-scheduled interval capture (start delay, 2/5/10/30/60-second interval, 5/10/25/50/100/unlimited shots). This sends ordinary remote photo triggers; it does not configure the R8's internal interval timer.
- Card Browser now supports multi-select USB export, per-byte ImageCaptureCore progress, stop-after-current-file behavior on iOS and export through the iOS Files document picker (external USB drives appear as destinations when mounted). While recording, the browser leaves live view running, warns that only finalized card files are safe to export, reduces live-view polling to 8 Hz and suppresses competing app-side GetEvent/KeepDeviceOn commands during the file transfer. Simultaneous camera recording + card download remains experimental until tested on the R8; the active clip may not be available until recording stops.
- AF Operation stays available, and camera-reported AF Method / Continuous AF / Movie Servo AF choices are grouped under Focus & Zoom when options are actually returned. Phone Vision person tracking is explicitly labelled as phone-side tracking, not Canon Eye Detection.
- Camera audio input controls, remote focus bracketing, and a remote Bulb hold timer remain unavailable until their actual R8 properties/operations can be safely confirmed. AEB remains conditional on returned descriptor choices.
- Corrected Color Space labels to raw values 1=sRGB and 2=Adobe RGB; Auto Power Off labels now decode the seconds values returned by Build 65.
- Build 65 exposed a serious `0xD120` Image Format mismatch: Canon EOS ImageFormat is a packed 16-bit RAW/JPEG pair, not an ordinal menu index. The old generic writer sent a 32-bit value and the UI offered a flat list; this is a credible source of the RAW/cRAW/JPEG ERR70. The app now removes `0xD120` from the writable property map, removes the unsafe menu action and shows a camera-menu-only row. The malformed write path is blocked, but remote RAW/cRAW/JPEG control is not yet restored; it requires parsing the camera's actual supported packed values and a typed UINT16 writer. Never re-enable the old ordinal writer.
- The USB export queue uses ImageCaptureCore's documented byte-progress callback. Stop Export is cooperative on iOS: it waits for the active file to finish, discards that file, and stops before the next queued file because `ICCameraDevice.cancelDownload` is unavailable to the iOS target. It downloads one file at a time. During a transfer, new app-side PTP camera-setting, shutter, AF, focus, zoom and format commands are refused; GetEvent/KeepDeviceOn polling is suspended and live-view polling is reduced. The Files export picker allows the user to choose an attached USB drive or another Files destination on supported iOS versions; older versions fall back to the share sheet.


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
1. Verify Live Feed Movie's complete source frame is visible without left/right cropping on iPhone 13 in landscape-left and landscape-right; check the 52 pt REC/time/SET rail and 116 pt opposite 2x6 control rail. Verify Stills/Photo geometry remains unchanged, and check portrait control-tray clipping and legibility. Test the synthesized record-start and stop cues with Audio VU both off and on.
2. Re-test touch AF against a visible target. The sent normalized coordinates should match the displayed-image tap after the portrait/landscape and 16:9 preview paths are considered.
3. Re-run the EOS descriptor scan and confirm the 0x2019 Camera Busy storm no longer repeats across all requests; only camera-returned choices may become writable.
4. Test finite and unlimited interval capture in Stills mode, including stop, mode switch, and recording start. This is app-side scheduling, not the R8's internal interval timer.
5. Test multi-select export with mixed photos/videos, byte-level progress, stop-after-current-file behavior, and export to Files and a mounted external USB drive.
6. During an active R8 recording, test export of previously finalized files. Confirm the recording remains stable, the monitor recovers from 8 Hz polling after export, and the active clip is not offered as a safe export target until recording ends. Concurrent recording/download is experimental until this test passes.
7. Keep remote RAW/cRAW/JPEG writes disabled. D120 must be decoded from actual R8 packed UINT16 descriptor values and written with a correctly typed encoder before remote image-quality control is restored. Re-test ordinary camera-menu changes and confirm no new ERR70.
8. Re-test all 12 video format entries and poll behavior. Build 65 shows about 43–44 new fps for 4K 59.94p and about 42 for FHD 59.94p, not 60; also check the phone-processing warning at 76 ms/frame.
9. PAL/NTSC switching still depends on capturing a valid format list in each system. No independent video-system property is known, so do not invent a PTP command.
10. Capture a dedicated long-standby log if the R8 raises ERR70. Build 65's supplied log did not contain ERR70; the D120 change blocks one unsafe write path but does not prove a broader camera/transport ERR70 fix.
11. Do not guess PTP codes. Never write 0xD11B or 0xD1BC.


## Latest source update (awaiting CI and iPhone/R8 verification)
- Movie Live Feed now aspect-fits the full live-view frame instead of using a 16:9 aspect-fill crop. The iPhone Movie rails were tightened to 52 pt and 116 pt so controls sit slightly farther toward the outer edges; Stills/Photo geometry is preserved.
- Reworked the phone-side recording cue into a clearer rising start and descending stop tone, triggered by the camera recording-state callback. The Settings mute toggle remains.
- This source change has not been device-tested. Confirm the full camera frame, button spacing and audio output on the iPhone 13 with the EOS R8 connected.


## Latest source update (awaiting CI and iPhone 13/R8 verification)
- Live Feed Movie stage now extends to the complete display bounds (native device aspect, approximately 19.5:9 on iPhone 13), including the notch and rounded-corner area. The source image is still aspect-fitted; no forced 20:9 crop or stretch is used.
- Portrait Movie mode fits the complete frame into the safe-area canvas and puts REC/SET and settings in the natural top/bottom letterbox bands. Landscape uses natural side gutters when they are wide enough, otherwise the dedicated side rails remain so controls do not overlap the image.
- Controls remain within safe-area bounds. The home indicator auto-hides in HUD modes. The original screen and Photo/Stills geometry are unchanged. CI and physical iPhone 13/EOS R8 verification are required.

## Notch HUD REC label (2027-01, build 143)
- Red REC tab had a red label (attributed title ignored `setTitleColor`). `ActionButton.titleColorOverride` fixes it. Build green; not yet confirmed by screenshot or on device.
- `ui-shots` screenshots are unreliable on the Intel runner: some frames are black or the home screen (captured during relaunch; no crash reports).

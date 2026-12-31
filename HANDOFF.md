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

## Next
1. Set PAL once and NTSC once on the camera, run Self Test, read the FMT and TEST lines.
2. Turn High Frame Rate on in the camera and capture the log to find 100-180p.
3. Then: shutter-style record button, mode dial, value dials, iPad mini 2 speed, Wi-Fi.

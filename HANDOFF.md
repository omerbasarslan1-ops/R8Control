# R8Control handoff

Goal: monitor and remote app for Canon EOS R8 that feels like a physical control surface. Work only on `v5`.
Rules: Swift 5 + Obj-C, xcodegen, iOS 12 target. Never guess PTP codes. Never write 0xD11B or 0xD1BC.
Update this file with every change; the build adds the build number and recent commits, and attaches it to the release.

## Where we are
- Build 48 held about 29 fps on iPhone; dips happen around setting changes made on the camera.
- Build 49: Video Format (0xD20D, 40-byte entry from the camera's own list), camera zoom via 0x9158, 60 fps test toggle, Self Test. Untested on camera.
- Unconfirmed: D20D word 3 (5 = 4K, 0 = FHD); other words in the entry are unknown.
- Do not throttle or drop frames in `cameraFrame`.

## Next phases
1. Read `TEST` and `LV rate (new)` lines; fix failures; keep or drop 60 fps.
2. Redesign the shooting screen (shutter button, mode dial, value dials).
3. iPad mini 2 speed, then Wi-Fi.

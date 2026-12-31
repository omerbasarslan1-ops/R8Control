# R8Control handoff

Goal: monitor and remote app for Canon EOS R8 that feels like a physical control surface. Work only on `v5`.
Rules: Swift 5 + Obj-C, xcodegen, iOS 12 target. Never guess PTP codes. Never write 0xD11B or 0xD1BC.
Update this file with every change; the build adds the build number and recent commits, and attaches it to the release.

## Where we are
- Version 1.0 Beta 1 (build 50). Set the version in VERSION and Support/Info.plist; next is 1.01. Add each release to CHANGELOG.md.
- Video format set returned OK on camera in build 49. 4K/FHD labels still to be confirmed.
- Untested: main screen RES, FPS, PHOTO keys and Self Test.
- Do not throttle or drop frames in `cameraFrame`.

## Next phases
1. Test the new keys and run Self Test.
2. 1.01: shutter-style record button, mode dial, value dials.
3. iPad mini 2 speed, then Wi-Fi.

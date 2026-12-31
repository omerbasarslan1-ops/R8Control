# R8Control handoff

Goal: monitor and remote app for Canon EOS R8 that feels like a physical control surface. Work only on `v5`.
Rules: Swift 5 + Obj-C, xcodegen, iOS 12 target. Never guess PTP codes. Never write 0xD11B or 0xD1BC.
Update this file with every change; the build adds the build number and recent commits, and attaches it to the release.

## Where we are
- Build 39: live view paced for 30 fps and newest frame kept. Not yet tested on a camera.
- Test devices: iPhone and iPad mini 2 (iOS 12.5.8, lags, Wi-Fi does not connect).
- Works in logs (USB): live view, touch AF, card browser.
- Not working: movie size/FPS (camera never sent 0xD1BB), IS (no verified code), shooting mode list is empty in Manual, camera zoom 5x/10x, Wi-Fi.
- Unverified: Bluetooth remote, movie/stills switch, ASK/REC discovery log.

## Next phases
1. Measure fps (`LV rate`, `LV phone` log lines) on both devices, then reach 30: lighter processing on iPad mini 2.
2. Run discovery: change 4K/1080p, FPS, IS on the camera and collect `ASK`/`REC` lines. Remove FMT/IS/SYS controls if nothing usable appears.
3. Redesign the shooting screen: shutter button, mode dial, value dials with haptic ticks, fewer keys. Then Settings, Card Browser, Connect.
4. Wi-Fi: collect `PTP/IP:` lines.

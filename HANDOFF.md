# R8Control handoff

Goal: monitor and remote app for Canon EOS R8 that feels like a physical control surface. Work only on `v5`.
Rules: Swift 5 + Obj-C, xcodegen, iOS 12 target. Never guess PTP codes. Never write 0xD11B or 0xD1BC.
Update this file with every change; the build adds the build number and recent commits, and attaches it to the release.

## Where we are
- Build 39 ran at 29-30 fps. Build 47 fell to about 10-12 fps: a minimum frame interval (55 ms, 110 ms on low-memory devices) was dropping frames.
- Build 48: throttle and automatic preview downscaling removed; FMT, SYS and IS keys removed from the HUD. Not yet tested on a camera.
- Do not throttle or drop frames in `cameraFrame`. Check `LV rate` in the log after any live view change.
- Test devices: iPhone and iPad mini 2 (iOS 12.5.8).
- Not working: movie size/FPS, IS, Wi-Fi, camera zoom 5x/10x.

## Next phases
1. Confirm 29-30 fps on iPhone, measure iPad mini 2.
2. Redesign the shooting screen (shutter button, mode dial, value dials), then the other screens.
3. Movie settings discovery (`ASK`/`REC` log lines).
4. Wi-Fi (`PTP/IP:` log lines).

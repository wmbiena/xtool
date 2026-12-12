# Camera Remote

A Cascable-style remote control app for Canon EOS cameras, for iPhone, iPad and Mac, built with xtool.

## What it does

| Feature | Wi-Fi (CCAPI) | USB cable | Bluetooth |
| --- | :-: | :-: | :-: |
| Take pictures, autofocus (half-press) | ✓ | ✓ | ✓ |
| Live view with grid and live histogram | ✓ | ✓ | |
| Tap live view to move the AF point | ✓ | | |
| Shutter, aperture, ISO, exposure comp., WB, AF, drive, metering | ✓ | ✓ | |
| Battery level | ✓ | ✓ | |
| New pictures appear as they are taken; review full screen; save to Photos (Mac: ~/Pictures/Camera Remote) | ✓ | ✓ | |
| Movie record start/stop | ✓ | | ✓ |
| Intervalometer / time-lapse (with optional bulb exposures) | ✓ | ✓ | ✓ |
| Exposure bracketing (HDR) | ✓ | ✓ | |
| Bulb timer | ✓ | ✓ | ✓ |

## Build and run

### iPhone / iPad (with xtool)

```bash
cd Apps/CameraRemote
xtool setup          # once: sign in with your Apple ID and fetch the iOS SDK
xtool dev            # build, sign and install on the connected iPhone or iPad
```

`xtool dev build` builds without installing. The bundle ID is set in `xtool.yml`.

### Mac

```bash
cd Apps/CameraRemote
scripts/make-mac-app.sh            # builds build/Camera Remote.app
open "build/Camera Remote.app"
```

`swift run CameraRemoteMac` also works for quick iteration.

### Tests

```bash
swift test
```

## Connecting the camera

### Wi-Fi: Canon Camera Control API (CCAPI)

Full control over Wi-Fi uses CCAPI, which is built into most Wi-Fi EOS bodies from 2018 on
(EOS R series, R5, R6, R7, R8, R10, R50, R100, 90D, M6 Mark II, M50 Mark II, 850D, 250D and others).

1. Activate CCAPI once: register at Canon's developer site, download the CCAPI activation tool, and run it
   with the camera on USB. Canon lists supported bodies on the same page.
2. On the camera, connect to a Wi-Fi network (or to your phone's hotspot) and choose the
   "Remote control (EOS Utility)" / CCAPI connection. The camera shows its IP address.
3. In the app, enter the IP address (port 8080) and tap **Connect over Wi-Fi**.

### USB cable

Plug the camera in (USB-C cable, or Apple's Lightning to USB 3 Camera Adapter) and switch it on. The camera
appears under **USB cable**. Quit EOS Utility, Image Capture and Photos first if they grab the camera.
This uses Canon's PTP extensions through ImageCaptureCore, the same protocol EOS Utility uses.

### Bluetooth

On the camera: **Wireless settings › Bluetooth › Pairing › Remote**. In the app, tap **Search for cameras**,
then **Pair**. After that the camera shows as paired and reconnects with **Connect**. Bluetooth is a
low-power remote: shutter, autofocus and movie start/stop. Live view and settings need Wi-Fi or USB.

## Layout

- `Sources/CameraKit`: camera protocols. `CCAPICamera` (Wi-Fi), `CanonUSBCamera` + `PTP`/`EOSValues` (USB),
  `CanonBluetooth` (BLE remote), all behind the `RemoteCamera` protocol.
- `Sources/CameraRemoteUI`: SwiftUI interface and `SessionModel` (live view loop, shots, automation).
- `Sources/CameraRemote`: iOS app entry point (packaged by xtool).
- `Sources/CameraRemoteMac`: Mac app entry point.

## Not yet supported

- Older Wi-Fi bodies without CCAPI (they only speak Canon's PTP/IP pairing protocol).
- Automatic camera discovery on Wi-Fi (needs Apple's multicast entitlement); enter the IP address instead.
- Tap-to-focus over USB, focus stacking, geotagging and RAW processing.

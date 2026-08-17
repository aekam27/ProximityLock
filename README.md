# Proximity Lock for macOS

Proximity Lock is a native, local-only menu-bar app that locks your Mac after a selected Bluetooth device moves away. Version 1.1 adds device-specific calibration and a faster, more robust signal engine.

[Download the latest macOS release](https://github.com/aekam27/ProximityLock/releases/latest)

It supports:

- Paired Bluetooth devices: connection state, plus signal strength when the device exposes RSSI.
- Nearby Bluetooth Low Energy (BLE) advertisers: recent advertisements and smoothed RSSI.
- Guided two-point calibration for the device’s normal position and preferred lock boundary.
- Robust rolling-median + asymmetric smoothing that rejects one-off radio spikes while reacting quickly to sustained movement away.
- Adaptive BLE dropout timing learned from each device’s actual advertising cadence.
- Device-specific thresholds, calibration results, and 5–120 second confirmation times.
- Safe arming: the app must see the device nearby before it can lock.
- Automatic pausing while the Mac is asleep or already locked, a fresh wake/unlock safety cycle, and a one-lock-per-absence latch.
- Energy-aware scanning: high-frequency duplicate BLE scanning runs only while monitoring a selected BLE device or calibrating.
- Optional Launch at Login.

## Requirements

- macOS 13 Ventura or later.
- Bluetooth permission.
- Accessibility permission, used only to send macOS's standard Control–Command–Q lock shortcut.

## Install and use

1. Move **Proximity Lock.app** into `/Applications`.
2. Open it. Because this build is ad-hoc signed rather than notarized with a paid Apple Developer ID, another Mac may block the first launch. After trying once, open **System Settings → Privacy & Security** and choose **Open Anyway** for Proximity Lock.
3. Allow Bluetooth access when macOS asks.
4. In the app, select a paired device or a nearby BLE advertiser.
5. Click **Grant Permission** and allow Proximity Lock under **System Settings → Privacy & Security → Accessibility**.
6. Click **Calibrate…** and measure the device nearby and at your preferred lock boundary. If the device exposes connection state but not RSSI, use the default threshold and disconnection detection instead.
7. Keep the 20-second confirmation time initially, then click **Start Protection**.
8. Use **Test Lock…** before relying on automatic locking.

Apple's setup references:

- [Allow Accessibility apps on Mac](https://support.apple.com/guide/mac-help/allow-accessibility-apps-to-access-your-mac-mh43185/mac)
- [Open an app from an unknown developer](https://support.apple.com/guide/mac-help/open-a-mac-app-from-an-unknown-developer-mh40616/mac)

## Phone compatibility

Bluetooth presence is not the same as Apple's Find My network. macOS can only observe a phone when the phone is paired and maintains a live Bluetooth connection, or when it actively advertises BLE. iPhones normally do not expose themselves as a continuous generic BLE beacon. Many Android phones also stop or randomize advertisements unless a beacon/companion app is running.

For the most reliable setup, use a connected watch/headset, a BLE tracker that continuously advertises, or a phone running a BLE beacon app. Keep in mind that some BLE devices rotate their identity for privacy. Calibration should show at least 6 dB of separation; 11 dB or more is preferable.

## Build from source

Install Xcode or Xcode Command Line Tools, then run:

```sh
chmod +x build-app.sh
./build-app.sh
```

The universal Apple Silicon + Intel, ad-hoc-signed app is created under `.app-build/`. Run the 12 tests with `swift test`; use `swift test -c release` to verify the optimized build.

## Privacy

All scanning and decisions happen locally on the Mac. The app has no networking code, analytics, or cloud service.

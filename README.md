# Proximity Lock for macOS

A menu bar app that locks your Mac when a selected Bluetooth device goes away. Try **Practice** first to see when it would lock. Signal processing runs on the Mac. There are no accounts, analytics or network services.

[Download 1.2.0 for Mac](https://github.com/aekam27/ProximityLock/releases/download/v1.2.0/ProximityLock-macOS-1.2.0.zip) · [Release and SHA-256 checksum](https://github.com/aekam27/ProximityLock/releases/tag/v1.2.0) · [Offline experiment](#replay-a-signal-gap)

Requires macOS 13 or later on Apple silicon or Intel. The app is signed ad hoc and has no Apple notarization. macOS may block a downloaded build. Review the source and build it locally if you prefer.

## Try it at your desk

1. Unzip the download, move **Proximity Lock.app** to Applications and open it. Allow Bluetooth access. Use the menu bar icon to open the settings.
2. Select a connected paired device or click **Scan** to find a nearby Bluetooth Low Energy (BLE) advertiser.
3. With protection off, click **Start Practice**. Keep the device close until the app sees it. Walk away, wait for the countdown, then return. The menu counts one simulated lock per absence. Practice needs no Accessibility access and never sends a shortcut.
4. Choose **End Practice**. If your device reports signal strength, use **Calibrate…** to measure its usual position for eight seconds and the desired boundary for ten. Each position needs at least three updates. A usable boundary must be weaker by at least 6 dB and fall within the adjustable range. Repeat Practice after tuning.
5. For real locking, choose **Grant Permission** and allow Proximity Lock under **System Settings → Privacy & Security → Accessibility**. **Test Lock…** immediately sends Control–Command–Q. Save your work first.
6. Choose **Start Protection**. Begin with the 20-second confirmation time. The app must see the device nearby before a countdown can start. Changing devices or starting calibration stops protection. Start it again explicitly when ready.

<img src="docs/practice.png" width="520" alt="Practice shows a three-second countdown with no lock shortcut and a simulated Desk beacon.">
<img src="docs/menu.png" width="275" alt="The menu shows one simulated lock and offers End Practice.">

_Example views rendered with a fictional beacon and a five-second confirmation time._

## Choose a device

- A connected watch or headset can expose a signal or just a connection. When signal strength is unavailable, the app can detect only disconnection.
- A BLE tracker needs a stable identifier and regular advertisements. A silent phone, rotating identifier or radio interference can look like an absence. Walk your usual route in Practice and also leave the device on your desk for a few minutes.
- Signal strength varies with obstacles and orientation. The threshold is in dBm, not metres. A less negative threshold generally makes the lock trigger sooner. Profiles store the threshold, calibration and confirmation time (5–120 seconds) separately for each device.
- Protection is a convenience. Keep macOS’s own screen lock enabled and lock manually when needed. The app does not unlock your Mac.

## Replay a signal gap

From the folder containing the unpacked app, run the following command. It uses a simulated clock and does not start the app UI, access Bluetooth, change preferences or send a lock shortcut.

```sh
"./Proximity Lock.app/Contents/MacOS/ProximityLock" --replay
```

In 1.1, an old −50 dBm estimate could survive a gap even after the original sample left the rolling window. The next −90 dBm sample became −75 dBm, just above the −78 dBm threshold. A new monitoring session could then request a lock without ever seeing a nearby device.

Version 1.2 clears both the rolling median and its smoothed estimate when the signal expires. The BLE deadline adapts to the device’s cadence within 5–20 seconds. Starting protection, resuming an active session and waking the Mac require fresh readings.

| Simulated time | Expected result |
| --- | --- |
| 0 s, then 45 s | The old −50 expires. The new −90 stays −90. |
| 74 s | Still waiting for a nearby device. No lock request. |
| 75 s | A fresh −60 establishes proximity. |
| 84 s | The signal is missing. Confirmation starts. |
| 104 s | Exactly one simulated request. The replay prints `[104]` and `PASS`. |

See the [scenario](Sources/ProximityLock/SignalReplay.swift) and [filter tests](Tests/ProximityLockTests/FreshSignalTests.swift).

## Build and verify

Use a Mac with full Xcode selected and Swift 5.10 or later. No external dependencies are required.

```sh
xcrun swift test
xcrun swift test -c release
./build-app.sh
(cd .app-build && shasum -a 256 -c SHA256SUMS)
```

The script makes a universal app, checks both architectures and the ad hoc signature, runs the replay and writes the app, ZIP and SHA256SUMS to `.app-build/`. GitHub Actions also expands and tests the ZIP. The tests use simulated readings, isolated preferences and a substitute lock action.

### Hardware checks

Before relying on a specific device, check each of these on your own Mac.

- Leave the device nearby in Practice, walk away briefly and return before the countdown ends. Then repeat for a full absence and check for a single simulated lock.
- Sleep and wake the Mac with the device away. Confirm it waits for a nearby reading before another countdown. Interrupt calibration and check that a new measurement is required.
- After saving work, check the actual lock shortcut and a full protected walk-away. If you turn on Launch at Login, check it after signing in again.

The offline replay and automated tests cannot establish radio range, macOS permission behavior, login startup or actual screen locking on a specific Mac.

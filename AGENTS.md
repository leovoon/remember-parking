# Agent notes for remember-parking

## Wireless debugging

When pairing (or when a device drops), always restart the adb server first:
`adb kill-server; adb start-server`. mDNS discovery is stale otherwise, and
`adb devices` shows nothing even though the phone says it is paired. After
the restart, `adb mdns services` finds `_adb-tls-connect._tcp` and the device
connects itself.

Installs fail with `INSTALL_FAILED_ABORTED: User rejected permissions` when
the phone's screen is off or locked. Wake it (`adb shell input keyevent
KEYCODE_WAKEUP`) and unlock it before `adb install`.

Two transports can appear for one phone; pick one with `ANDROID_SERIAL`.

## Layout

- `src/main.zig`: nanoui app entry, window, one-second tick.
- `src/app.zig`: all state and views (park, history, settings).
- `src/draw.zig`: the seal, the compass, the ticket's tear line and barcode.
- `src/parking.zig`: the event log and its fold (pure Zig, tested on the Mac).
- `src/bridge.zig`: the C exports the Android receiver calls (primitive
  arguments only; Java passes file descriptors, so there is no JNI table).
- `src/platform.zig`: `activityString`/`activityBoolean`, quiet off Android.
- `src/clock.zig`: wall-clock milliseconds through libc.
- `java/dev/leovoon/rememberparking/MainActivity.java`: the activity's
  permission, Bluetooth, location and sensor calls.
- `java/dev/leovoon/rememberparking/ParkingReceiver.java`: the Bluetooth
  receiver, the notification and the calls into Zig.

## Vendored nanoui

`vendor/nanoui` is a checkout of nanoui pinned in `VENDORED.md`, with two
small patches:

1. `tools/android/apk.zig`: `Options.application_extra`, raw XML put inside
   `<application>` (our `<receiver>`), and `activity.sources`, more Java
   files compiled and dexed with the activity.
2. Nothing else. The app uses nanoui's public `activityString` and
   `activityBoolean`.

Keep the diff to those; note any new one in `VENDORED.md`.

## Build quirks

- `zig build -Dtarget=aarch64-linux-android` sometimes prints a
  `failed command: javac ...` line yet exits 0 and writes a fresh APK. Check
  the APK's timestamp and `zig build`'s exit code, not that line.
- The phone needs an unlocked screen for installs; see above.

## Testing hooks

- `DEBUG_PARK` broadcast with `--ef lat/--ef lon`: the whole receiver path
  with a made-up location.
- `CLEAR` broadcast: the clear event and notification cancel.
- Write `files/parking.jsonl` through `run-as` to stage any UI state.

# Remember Parking

An Android app that remembers where you parked, written in Zig with
[nanoui](https://nanoui.dev). When your car's Bluetooth goes away, it saves
the phone's location, asks for the garage level while you still remember it,
and keeps the spot on your lock screen until you (or the car) come back.

<p align="center">
  <img src="docs/screenshots/home.png" width="24%" alt="The parking ticket, compass and harp seal mascot">
  <img src="docs/screenshots/note.png" width="24%" alt="The B/L/P level grid">
  <img src="docs/screenshots/history.png" width="24%" alt="Every past spot">
  <img src="docs/screenshots/settings.png" width="24%" alt="Car, permissions and how it works">
</p>

## What it does

- Listens for the disconnect of one chosen Bluetooth device: your car.
- Saves the best location fix it has, with its accuracy, and a floor hint
  from the barometer where there is one.
- Posts a notification at that moment with an inline "Add level" reply.
- The level screen is a B/L/P tab over a 1..30 grid, so every garage level is
  one tap and the grid stays five rows tall. The text field still takes
  anything else: `P13 · section 44 · pillar D`.
  The notification stays until acknowledged, re-nudges once after ten
  minutes, and clears when the car reconnects or you tap "I'm back".
- Shows the current spot as a parking ticket, a compass that points back
  with a trail of footprints, and a shelf of past spots with colored garage
  stickers.
- The mascot is a harp seal. It sleeps when there is nothing parked, perks
  up when there is, and worries when the spot gets old.

Everything stays on the phone: no account, no network, no Play Services.

## Build

Zig 0.17 and the Android SDK with its NDK are needed. nanoui is vendored in
`vendor/nanoui` at a pinned commit (see `vendor/nanoui/VENDORED.md`).

```sh
zig build test                                  # the parking rules, on the Mac
zig build -Dtarget=aarch64-linux-android         # zig-out/android/RememberParking.apk
adb install -r zig-out/android/RememberParking.apk
```

The APK installs on Android 10 (API 29) and later. On the phone, the app
asks for location, background location ("Allow all the time"), Bluetooth
and notifications; then pick your car's Bluetooth in Settings.

## Testing without a car

The receiver takes a debug broadcast with a made-up location:

```sh
adb shell am broadcast -n dev.leovoon.rememberparking/.ParkingReceiver \
  -a dev.leovoon.rememberparking.DEBUG_PARK --ef lat 1.3012 --ef lon 103.7985
adb shell am broadcast -n dev.leovoon.rememberparking/.ParkingReceiver \
  -a dev.leovoon.rememberparking.CLEAR
```

The parking log is `files/parking.jsonl` in the app's data directory:
append-only events (`park`, `note`, `clear`) that the UI folds into the
current spot and its history.

## Limits

- Detecting the car needs Bluetooth; a car without it falls back to the
  manual "Save my parking here" button.
- The location is the phone's, not the car's: in a deep garage it is the
  last fix before the signal went away.
- Android's background location permission is required for the automatic
  capture; without it the app still works while it is open.

# Changelog

Format based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/). The project is pre-1.0: anything can change.

## [Unreleased]

### Added
- `tools/trackpad-scroll.swift`: makes trackpad scrolling work in the native emulator window. It forwards the trackpad (with macOS momentum) to Android as real mouse-wheel events over a persistent adb shell: no pull-to-refresh, sideways scrolling, natural deceleration, and it reconnects by itself if adb drops. Started by `start`/`view` with the native window, stopped by `stop`; speed adjustable with `TS_GAIN`. Verified with a real trackpad. (A first version that simulated a finger drag felt unnatural and was replaced.)

### Changed
- The native emulator window is the default (`VIEWER=emulator`): with `tools/trackpad-scroll` its trackpad
  scrolling works (verified with a real trackpad on both axes, and with simulated gestures in Chrome, Play Store and the
  Google Pixel Watch app), and
  it does not close when adb drops. `VIEWER=scrcpy` (or `auto`) still selects scrcpy; `install` only installs scrcpy
  when it is selected.
- When the emulator is already running, `start` and `view` use the viewer it was started with. Before, running them
  with a different `VIEWER` opened a second window of the same phone (scrcpy next to the native window) or tried to
  bring a native window that did not exist to the front.
- On every scrcpy drop the watchdog logs swap, load, emulator CPU and the last adb event to `/tmp/scrcpy.log`.

### Fixed
- Sideways trackpad scrolling was inverted in native apps (Play Store, RecyclerView, Compose). Native apps and Chrome
  read `AXIS_HSCROLL` with opposite signs, so `trackpad-scroll` now checks the foreground app every half second over a
  second adb shell and flips the sign outside Chrome. Measured in the emulator: Play Store chips and a scrollable panel
  in Chrome both follow the fingers in both directions. `TS_WEB_PACKAGES` lists the apps treated like Chrome.
- `trackpad-scroll` took the scroll of any Mac window placed over the emulator: it only checked the window rectangle.
  It now intercepts only when the emulator is the front window under the pointer.
- `trackpad-scroll` decided per event, so a gesture whose momentum left the window was split between Android and the
  native window (which turns it into finger drags). The decision is now made when the gesture starts and kept until its
  momentum ends.
- Mouse-wheel scrolling over the native window was passed through and turned into finger drags. It is now forwarded as
  wheel steps (one Mac wheel click = one Android wheel step, scaled by `TS_GAIN`).


## [0.1.0] - 2026-12-10

First public release.

### Added
- `android-emulator.sh`: Android emulator for Apple Silicon Macs (install, start, view, stop, reset, type, scroll).
- `watch-bridge/`: Bluetooth bridge that sets up a Pixel Watch 5 from the emulator without an Android phone
  (`fake_watch.py` with Bumble, Swift helpers for macOS, `run_all.sh`, `reset_state.sh`, `status.sh`).
- Kiro skill `pixel-watch-setup` and agent `pixel-watch`.
- MIT license, contribution guide, code of conduct, security policy, issue and PR templates, CI.

### Changed
- The watch's Bluetooth address is a required argument (or `WATCH_ADDR`); it is no longer hard-coded. The fake watch
  advertisement is built from it (`watch_adv.py`).
- The emulator window reopens by itself when adb drops the connection.

### Known issues
- scrcpy can close the window on its own; it reopens in about a second. Root cause of the adb drop not found (it does not reproduce with simulated gestures, only with a real trackpad).

# Changelog

Format based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/). The project is pre-1.0: anything can change.

## [Unreleased]

### Changed
- The emulator window is now the native one by default (`VIEWER=auto` means `emulator`). It does not depend on adb, so
  it does not close when adb drops its connection (killing the adb server three times did not close it). `VIEWER=scrcpy`
  keeps the previous behavior. `view` brings the native window to the front.
- `install` only installs scrcpy when `VIEWER=scrcpy`.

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
- With `VIEWER=scrcpy`, scrcpy can close the window on its own; it reopens in about a second. Root cause of the adb drop not found.

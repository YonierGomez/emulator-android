# Android emulator for macOS (Apple Silicon) + Pixel Watch setup bridge

![CI](https://img.shields.io/github/actions/workflow/status/YonierGomez/emulator-android/ci.yml?branch=main&style=flat-square)
![License](https://img.shields.io/github/license/YonierGomez/emulator-android?style=flat-square)
![Last commit](https://img.shields.io/github/last-commit/YonierGomez/emulator-android?style=flat-square)

Spanish version: [README.md](README.md).

Two tools in one repository:

1. **`android-emulator.sh`**: one script that installs and runs the official Android Emulator (ARM64 image with Google
   Play) on an Apple Silicon Mac, using native hardware acceleration. The window is the native emulator window: it never closes when adb drops, and `tools/trackpad-scroll` (started automatically) fixes its trackpad scrolling, which is otherwise unusable (reloads pages when scrolling up, jumps to the end when scrolling down, no sideways scrolling). It forwards trackpad scrolling to Android as real mouse-wheel events (including macOS momentum) over a persistent adb shell, so it reconnects by itself if adb drops and the window never closes. It needs `swiftc` and the Accessibility / Input Monitoring permission for your terminal app. Verified with a real trackpad on both axes, and with simulated gestures in Chrome, Play Store and the Google Pixel Watch app; tune the speed with `TS_GAIN`. It only takes the scroll when the emulator window is the front window under the pointer, keeps each gesture (and its momentum) on the window where it started, and also forwards mouse-wheel clicks. Sideways scrolling follows the fingers in every app: native apps and Chrome read the horizontal wheel axis with opposite signs, so the helper checks the foreground app every half second (`TS_WEB_PACKAGES` adds apps that behave like Chrome). `VIEWER=scrcpy` shows the window with [scrcpy](https://github.com/Genymobile/scrcpy) instead, under a watchdog that reopens it in about a second when adb drops. When the emulator is already running, `start` and `view` keep the viewer it was started with.
2. **`watch-bridge/`**: set up a factory-reset **Google Pixel Watch 5 without an Android phone**. The Pixel Watch app
   runs in the emulator, and a Bluetooth relay connects it to your real watch through your Mac.

## Emulator quick start

Requirements: Apple Silicon Mac, [Homebrew](https://brew.sh), 25 GB free disk, 8 GB RAM.

```bash
git clone https://github.com/YonierGomez/emulator-android.git && cd emulator-android
./android-emulator.sh install     # once
./android-emulator.sh start
```

`./android-emulator.sh help` lists every command (`view`, `stop`, `status`, `reset data|avd|full`, `type`, `scroll`).
Defaults: Android 16 (API 36), Pixel 9 profile, 3 GB RAM, 4 cores. See the [Spanish README](README.md) for all
variables (`API`, `RAM_MB`, `CORES`, `DATA_SIZE`, `GPU_MODE`, `VIEWER`, `BOOT_TIMEOUT`, ...) and the troubleshooting list.

## Pixel Watch setup

```
Pixel Watch app (emulator) <-> netsim <-> fake_watch.py (Bumble) <-> TCP 127.0.0.1 <-> watch-bridge (IOBluetooth) <-> real watch
```

To the watch, your Mac is the phone. `fake_watch.py` creates a virtual Pixel Watch inside the emulator's Bluetooth.
A Swift helper pairs the Mac with the real watch and relays the Wear OS RFCOMM channel byte for byte. The idea comes
from the public documentation of [loewenmaehne/pixelwatch-bridge](https://github.com/loewenmaehne/pixelwatch-bridge);
the code here is independent.

Requirements:
- the emulator above, signed in to a Google account, with **Google Pixel Watch** installed from Google Play
- Python 3 and Xcode Command Line Tools (`swiftc`), [`blueutil`](https://github.com/toy/blueutil) (`brew install blueutil`)
- a factory-reset Pixel Watch **connected to Wi-Fi** (it needs internet during setup) and waiting for a phone

```bash
cd watch-bridge
python3 -m venv .venv && .venv/bin/pip install -r requirements.txt
# build the Swift helpers: see watch-bridge/README.md ("Instalación")

mac/watch-scan --google                       # find your watch's Bluetooth address (bytes 10-15 of the long advertisement)
tools/reset_state.sh AA:BB:CC:DD:EE:FF        # clean state from earlier attempts
tools/run_all.sh     AA:BB:CC:DD:EE:FF        # click "Conectar"/"Connect" if macOS asks to pair
tools/status.sh                               # progress; "SETUP COMPLETADO" means it worked
```

The watch gives up a few minutes after pairing with the Mac and asks to be reset, so run `run_all.sh` as soon as the
watch shows it is waiting for a phone. Detailed guide, troubleshooting table and design notes:
[`watch-bridge/README.md`](watch-bridge/README.md) and [`watch-bridge/NOTES.md`](watch-bridge/NOTES.md) (Spanish).

### Works with Kiro

`.kiro/skills/pixel-watch-setup` and `.kiro/agents/pixel-watch.json` let [Kiro](https://kiro.dev) run the whole flow:
`kiro-cli chat --agent pixel-watch`.

## Known limitations

- Tested on one setup only: Apple Silicon Mac, macOS 27.2.1, emulator 37.3.10, Android 16, one Pixel Watch 5.
- With `VIEWER=scrcpy`, the window can close by itself when adb drops its connection (it reopens in about a second). The root cause is
  not known: it does not reproduce with simulated gestures or scroll bursts, only with a real trackpad. On every drop the
  watchdog logs swap, load, emulator CPU and the last adb event to `/tmp/scrcpy.log`; please attach those lines to an issue.
- `tools/drive_app.sh` taps by coordinates on a 1080x2424 screen.

## Contributing, security, license

[CONTRIBUTING.md](CONTRIBUTING.md) · [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md) · [SECURITY.md](SECURITY.md) ·
[CHANGELOG.md](CHANGELOG.md) · [MIT License](LICENSE)

Never share `keys.json`, `captures/` or unredacted logs in issues. They hold Bluetooth link keys and device identifiers.

## Disclaimer

Not affiliated with, endorsed or sponsored by Google. Pixel Watch, Wear OS, Android and Google Play are trademarks of
Google LLC. This repository contains no Google software; you install the Pixel Watch app from Google Play yourself.
Use it only with devices you own. Provided as is, without warranty.

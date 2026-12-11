---
name: pixel-watch-setup
description: Configure a factory-reset Google Pixel Watch 5 from a Mac without an Android phone, using the Android emulator in this repo plus the watch-bridge Bluetooth relay (fake watch in netsim via Bumble, IOBluetooth helper on the Mac). Use when the user wants to set up, pair, re-pair or troubleshoot a Pixel Watch with the emulator, when the emulator window closes, or when the Pixel Watch app, watch-bridge, fake_watch.py or run_all.sh fail.
license: Private, personal use
compatibility: macOS with Bluetooth, Homebrew, blueutil, Python 3 with watch-bridge/.venv (bumble), Xcode Command Line Tools (swiftc). Android emulator AVD Pixel_36 (Android 16) managed by android-emulator.sh. Run commands from the repository root.
metadata:
  author: YonierGomez
  version: "1.0"
---

# Pixel Watch 5 setup through the Android emulator

Architecture: Pixel Watch app (emulator) ⇄ netsim ⇄ `fake_watch.py` (Bumble) ⇄ TCP 127.0.0.1:7700 ⇄
`mac/watch-bridge` (IOBluetooth) ⇄ real watch. To the watch, the Mac is the phone. Details in `watch-bridge/README.md`.

All paths below are relative to the repository root. `ADB=/opt/homebrew/share/android-commandlinetools/platform-tools/adb`
(adb is not on PATH in non-login shells).

## Hard rules

- **The watch is time-critical.** After it pairs with the Mac it gives up after a few minutes and asks for "Reset watch".
  Have everything clean and ready *before* asking the user to reset the watch, and launch `run_all.sh` as soon as
  the user says the watch is waiting for a phone. Do not investigate while the watch waits.
- **Stop with SIGTERM, never `kill -9`.** `kill -9` on `watch-bridge` leaves RFCOMM channels open in `bluetoothd` that
  block later connections. Use `watch-bridge/tools/reset_state.sh`.
- **Never open the real RFCOMM channel early.** The watch closes it after ~0.5 s if nobody answers. The bridge opens
  it lazily when the fake watch connects over TCP. Do not change that.
- **Never type, ask for or store Google credentials.** Open the sign-in screen and let the user type in the emulator
  window ("Android 16"). Do not relaunch Play Store or any activity while the user is signing in: that cancels the
  sign-in ("No new account added: Assume the user canceled").
- **Wait for a real account** with `dumpsys account | sed -n 's/.*Accounts: \([0-9]*\).*/\1/p'` (> 0), not by grepping
  `type=com.google` (it matches authenticator entries even with zero accounts).
- **Do not run `reset_state.sh` while a working session is in progress**: it stops the bridge.
- `android-emulator.sh -y reset data` wipes the emulator (account, app). Ask the user before running it.
- In bash scripts with `set -o pipefail`, never use `cmd | grep -q`: grep exits early, the producer gets SIGPIPE and
  the pipeline reports failure. Use `grep -q pat <<<"$(cmd)"` or grep a file. Use `LC_ALL=C grep` on
  `/tmp/fake_watch.log` (the `-v` log contains non-UTF-8 bytes).

## Workflow

### 1. Preflight (do this before involving the watch)

```bash
./android-emulator.sh status            # start it if needed: ./android-emulator.sh start
./android-emulator.sh view              # bring the native window (and its trackpad scroll helper) to the front
watch-bridge/tools/status.sh            # processes, app, account, setup step, Mac link, Wear OS channel
```

Requirements to check in the `status.sh` output:
- App Pixel Watch installed. If not: `$ADB install watch-bridge/apk/base.apk` when the APK exists; otherwise the user
  signs in to Google in the emulator and installs "Google Pixel Watch" from Play Store
  (`$ADB shell am start -a android.intent.action.VIEW -d "market://details?id=com.google.android.apps.wear.companion"`).
  After installing, save the APK: `$ADB pull "$($ADB shell pm path com.google.android.apps.wear.companion | sed 's/package://' | tr -d '\r')" watch-bridge/apk/`.
- One Google account in the emulator (Accounts: 1).
- Binaries exist: `watch-bridge/mac/watch-bridge`, `watch-bridge/mac/watch-proxy`. Build with the commands in
  `watch-bridge/README.md` → "Instalación" if missing or if `WatchBridge.swift` changed.

### 2. Clean state

```bash
watch-bridge/tools/reset_state.sh AA:BB:CC:DD:EE:FF
```

Stops the bridge (SIGTERM), frees ports 7700-7702, unpairs the Mac from the watch and restarts the Mac's Bluetooth
if a stale link remains, deletes `keys.json`, and clears the data of the Pixel Watch app and Google Play Services.

### 3. Prepare the watch (user)

The watch's Bluetooth address is required by every script (argument or `WATCH_ADDR`); nothing is hard-coded. If you do
not know it, find it with `watch-bridge/mac/watch-scan --google` (below) and confirm it with the user. `AA:BB:CC:DD:EE:FF`
in this file is a placeholder.

Ask the user to: factory reset the watch, **connect it to Wi-Fi from the watch itself** (the Pixel Watch 5 does not use
the phone's Flow15 proxy; without Wi-Fi setup fails at "GMS check in error"), and tell you when it shows it is waiting
for a phone.

The watch's BR/EDR address is bytes 10-15 of its long Google advertisement (`watch-bridge/mac/watch-scan --google`):
`08 14 00 01 00 01 81 08 00 07 aa bb cc dd ee ff 00` → `AA:BB:CC:DD:EE:FF`.

### 4. Launch immediately

```bash
cd watch-bridge && tools/run_all.sh AA:BB:CC:DD:EE:FF
```

Tell the user: if macOS shows a pairing dialog, compare the code and click "Conectar" right away. The script takes
~1-2 min and ends with "listo". `drive_app.sh` taps the app buttons up to pairing.

### 5. Monitor (read-only)

```bash
watch-bridge/tools/status.sh
```

Success signals, in order:
1. `/tmp/bridge.log`: `emparejado=true`, then `★ el reloj publica Wear OS en RFCOMM canal N`, then
   `listo: esperando al reloj falso`.
2. `/tmp/fake_watch.log`: `EMPAREJADO`, `CANAL WEAR OS abierto`, `relé: conectado al ayudante del Mac`, then thousands
   of `relé:` lines.
3. logcat `WearSetup ... Updated current step to` advancing through WatchConnection, FactoryResetProtection,
   GoogleAccounts, TermsOfService. The user completes the screens in the emulator window.
4. Done: logcat `Exit setup status: Success` (status.sh prints `★ SETUP COMPLETADO`).

If any step stalls or errors, read `references/troubleshooting.md` and match the log signature. Fix, then go back to
step 2 (the watch usually needs a new reset after a failed attempt).

### 6. After setup

The watch works on its own over Wi-Fi. `watch-bridge` exits when the watch closes the channel
(`RFCOMM cerrado por el reloj`). Stop everything with `watch-bridge/tools/reset_state.sh` only when the user is done;
it also unpairs the Mac.

## Making changes to this repo

Follow the user's Git flow: branch from `main` (`feat/`, `fix/`, `docs/`…), commit, push, `gh pr create`, merge with
`--squash --delete-branch` when checks pass, return to `main`. Update `README.md`, `watch-bridge/README.md` and
`watch-bridge/NOTES.md` when behavior changes. Never commit `watch-bridge/keys.json*`, `watch-bridge/apk/`,
`watch-bridge/captures/` or compiled binaries (already in `.gitignore`).

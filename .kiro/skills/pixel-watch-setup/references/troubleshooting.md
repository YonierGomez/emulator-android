# Troubleshooting by log signature

Logs: `/tmp/bridge.log` (Mac helper), `/tmp/fake_watch.log` (fake watch, Bumble `-v`), `/tmp/proxy.log` (Flow15),
`/tmp/scrcpy.log` (emulator window), `/tmp/android-emulator.log` (emulator), `$ADB logcat -d` (Android).

| Signature | Cause | Fix |
|---|---|---|
| bridge: `ya conectado` / `emparejado=false`, then `SDP/L2CAP abierto → -536870212` in a loop | macOS keeps a baseband link to the watch without pairing, so it never asks to pair | `run_all.sh` and `reset_state.sh` restart the Mac's Bluetooth when they detect it. By hand: `blueutil -p 0; sleep 3; blueutil -p 1` |
| bridge: `ERROR: openConnection falló: 0xe00002d6` | Paging timeout: stale link, or the watch left pairing mode | Restart the Mac's Bluetooth. If the watch no longer advertises (`watch-scan --google` shows nothing from it), it needs a reset |
| bridge: `SDP: el reloj aún no publica el servicio Wear OS` for > 45 s, then `probaré canales candidatos` | The watch has not published Wear OS yet, or it gave up | Normal for the first seconds. If the user says the watch asks for reset, reset and retry |
| bridge: `RFCOMM cerrado por el reloj` right after `RFCOMM abierto` | Real channel opened before the phone talked | Keep lazy opening (default). Do not open RFCOMM before the fake watch connects over TCP |
| fake_watch: `EMPAREJADO` / `enlace cifrado` but never `CANAL WEAR OS abierto`; logcat `RFCOMM_CreateConnectionWithSecurity ... scn=1`, then `Socket connect stalled` every 10 s | Emulator Bluetooth stack stuck after many attempts (the L2CAP connection never reaches Bumble) | `pm clear`, emulator restart and Bluetooth toggling do NOT fix it. Ask the user, then `./android-emulator.sh -y reset data` + `./android-emulator.sh start`, user signs in again, `$ADB install watch-bridge/apk/base.apk` |
| logcat: several `WearableConn: Connecting to` threads to old addresses | Google Play Services keeps connection configs from earlier attempts | `$ADB shell pm clear com.google.android.gms` and the app (`reset_state.sh` does both) |
| fake_watch: `PAGE_TIMEOUT` on the phone side, or the phone waits ~35 s in `CST_ORIG_W4_SEC_COMP` | The link was not encrypted after pairing | Already fixed: `fake_watch.py` calls `encrypt_soon()` after bonding. Check that code is intact |
| App shows `GMS check in error` / abort setup | The watch has no internet | Connect the watch to Wi-Fi from the watch before pairing |
| proxy: `proxy listo` but no `el reloj abrió un canal Flow15` | Expected with Pixel Watch 5: it does not use Flow15 | Nothing to do; Wi-Fi on the watch covers internet |
| `OSError: [Errno 48] ... address already in use` (7700-7702) | Leftover fake_watch / watch-proxy | `watch-bridge/tools/reset_state.sh` |
| scrcpy.log (only with `VIEWER=scrcpy`): `WARN: Device disconnected`, `scrcpy terminó con código 2` | Brief adb transport drop (root cause unknown) | The `view` watchdog reopens the window in ~1 s and logs swap, load, CPU and the last adb event to `/tmp/scrcpy.log` |
| `Timeout esperando el arranque` | Cold boot after `reset data` | `start` now waits `BOOT_TIMEOUT` (600 s) and opens the window anyway |
| Play Store sign-in screen closes by itself | Something relaunches Play Store or an activity during sign-in | Stop any background loop touching the emulator; reopen `$ADB shell am start -a android.settings.ADD_ACCOUNT_SETTINGS --esa account_types com.google` |
| `drive_app.sh` does not tap "Pair" | It waits for `CÓDIGO` in `/tmp/fake_watch.log`; the screen layout may have changed | Screenshot (`$ADB exec-out screencap -p > /tmp/emu.png`), dump UI (`uiautomator dump`), adjust coordinates in `drive_app.sh` (screen 1080x2424) |
| Watch shows "Reset watch" | Too long between pairing with the Mac and the phone opening the channel | Reset the watch, `reset_state.sh`, relaunch `run_all.sh` immediately |

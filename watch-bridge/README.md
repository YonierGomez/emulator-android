# watch-bridge: configurar un Pixel Watch 5 con el emulador de Android en macOS

![CI](https://img.shields.io/github/actions/workflow/status/YonierGomez/emulator-android/ci.yml?branch=main&style=flat-square)
![License](https://img.shields.io/github/license/YonierGomez/emulator-android?style=flat-square)
![GitHub stars](https://img.shields.io/github/stars/YonierGomez/emulator-android?style=flat-square)
![GitHub forks](https://img.shields.io/github/forks/YonierGomez/emulator-android?style=flat-square)
![GitHub issues](https://img.shields.io/github/issues/YonierGomez/emulator-android?style=flat-square)
![Last commit](https://img.shields.io/github/last-commit/YonierGomez/emulator-android?style=flat-square)
![Python](https://img.shields.io/badge/python-3.15-blue?style=flat-square)
![Swift](https://img.shields.io/badge/swift-5-orange?style=flat-square)
![macOS](https://img.shields.io/badge/macOS-27-black?style=flat-square)

Configura un Google Pixel Watch 5 recién restablecido sin un teléfono Android real. La app
Google Pixel Watch corre en el emulador de Android del Mac y habla con el reloj real a través
de un puente Bluetooth.

La idea viene de la documentación pública de
[loewenmaehne/pixelwatch-bridge](https://github.com/loewenmaehne/pixelwatch-bridge). El código es propio.

## Cómo funciona

```
app Pixel Watch (emulador) ⇄ netsim ⇄ fake_watch.py (Bumble) ⇄ TCP 127.0.0.1:7700 ⇄ watch-bridge (IOBluetooth) ⇄ reloj real
```

1. `fake_watch.py` crea un "Pixel Watch 5" virtual dentro del Bluetooth simulado del emulador
   (netsim). Copia el anuncio BLE del reloj real, acepta el emparejamiento y publica el servicio
   RFCOMM de Wear OS (`5E8945B0-9525-11E3-A5E2-0800200C9A66`).
2. `mac/watch-bridge` empareja el Mac con el reloj real (macOS muestra su diálogo «Conectar»),
   pregunta al reloj por SDP en qué canal RFCOMM publica Wear OS y espera.
3. Cuando la app del emulador abre el canal Wear OS hacia el reloj falso, este se conecta por TCP
   al ayudante del Mac y solo entonces se abre el canal real. El reloj cierra el canal si nadie le
   responde en ~0,5 s, por eso se abre tarde y no antes.
4. Los bytes pasan tal cual en los dos sentidos. Para el reloj, el Mac es el teléfono.

El reloj necesita internet durante la configuración (GMS check-in). El Pixel Watch 5 no usa el
proxy RFCOMM "Flow15" del teléfono: hay que **conectar el reloj a Wi-Fi** desde su propia pantalla
antes de emparejar. `mac/watch-proxy` (Flow15) sigue en el flujo por compatibilidad, pero con el
Pixel Watch 5 no recibe conexiones.

## Requisitos

- Mac con Bluetooth (probado en macOS 27.2.1, Apple Silicon).
- El emulador de este repositorio (`../android-emulator.sh`), AVD `Pixel_36` (Android 16, API 36),
  emulador 37.3.10.
- Una cuenta de Google iniciada en el emulador y la app **Google Pixel Watch** instalada desde
  Play Store (probado con la versión 5.1.0).
- Python 3 y Xcode Command Line Tools (`swiftc`).
- [`blueutil`](https://github.com/toy/blueutil) (`brew install blueutil`).
- El reloj restablecido de fábrica, conectado a Wi-Fi y en la pantalla que espera un teléfono.

## Instalación

```bash
cd ~/emulator-android/watch-bridge
python3 -m venv .venv
.venv/bin/pip install -r requirements.txt

cd mac
swiftc -swift-version 5 -O -framework IOBluetooth WatchBridge.swift -o watch-bridge
cp watch-bridge watch-proxy        # el mismo binario; run_all.sh lo usa con el comando "proxy"
swiftc -swift-version 5 -O -framework CoreBluetooth WatchScan.swift -o watch-scan
```

La primera vez macOS pide permiso de Bluetooth para la Terminal.

## Uso

1. Arranca el emulador: `../android-emulator.sh start`.
2. Restablece el reloj, conéctalo a Wi-Fi y espera a que muestre que busca un teléfono.
3. Deja limpio el estado de intentos anteriores:

   ```bash
   tools/reset_state.sh AA:BB:CC:DD:EE:FF        # dirección BR/EDR de TU reloj
   ```

   Detiene el puente con SIGTERM, libera los puertos 7700-7702, quita el emparejamiento de la Mac con el reloj
   (y reinicia el Bluetooth de la Mac si queda un enlace viejo), borra `keys.json` y limpia los datos de la app
   Pixel Watch y de Google Play Services en el emulador.

4. Lanza todo:

   ```bash
   tools/run_all.sh AA:BB:CC:DD:EE:FF
   ```

   Si macOS muestra el diálogo de emparejamiento, compara el código con el del reloj y pulsa
   «Conectar» enseguida. `tools/drive_app.sh` pulsa solo los botones de la app hasta el
   emparejamiento. Después sigue tú en la ventana del emulador (inicio de sesión, términos, etc.).

5. Revisa el estado con `tools/status.sh` (procesos, app, cuenta, paso del setup, enlace de la Mac y canal Wear OS)
   o sigue los logs: `tail -f /tmp/bridge.log /tmp/fake_watch.log /tmp/proxy.log`.
   La configuración terminó cuando `status.sh` muestra `★ SETUP COMPLETADO`.
   Funciona cuando `/tmp/fake_watch.log` muestra `CANAL WEAR OS abierto` y miles de líneas
   `relé: teléfono → reloj` / `relé: reloj → teléfono`.

Para detenerlo usa `tools/reset_state.sh`, que envía SIGTERM. Nunca uses `kill -9`: quedan canales RFCOMM
abiertos en `bluetoothd` que bloquean las conexiones siguientes.

### Encontrar la dirección de tu reloj

`mac/watch-scan --google` lista los anuncios BLE de Google. En el anuncio largo
(`08 14 00 01 00 01 81 08 00 07 aa bb cc dd ee ff 00`) los bytes 10 a 15 son la dirección
BR/EDR del reloj, en el mismo orden: `AA:BB:CC:DD:EE:FF`.

## Configuración

| Dónde | Qué | Por defecto |
|---|---|---|
| `run_all.sh <dirección>` o variable `WATCH_ADDR` | Dirección BR/EDR de tu reloj real (obligatoria; la leen también `reset_state.sh` y `status.sh`) | ninguno |
| `run_all.sh` (`PORT`) | Puerto TCP del relé Wear OS; Flow15 usa `PORT+1` y Flow `PORT+2` | `7700` |
| `fake_watch.py --name` | Nombre que anuncia el reloj falso | `Pixel Watch 5 608X` |
| `fake_watch.py --watch-address` | Dirección BR/EDR del reloj real; se copia en el anuncio BLE del reloj falso (`run_all.sh` la pasa solo) | ninguno |
| `fake_watch.py --mfr` | Datos de fabricante del anuncio, si quieres fijarlos a mano (hex, sin company id) | calculado de `--watch-address` |
| `ADB` / `ANDROID_HOME` | Ruta de adb o del SDK; si no están, los scripts buscan `adb` en el PATH, en Homebrew y en Android Studio | autodetectado |
| `fake_watch.py -v` | Log detallado de Bumble (HCI, L2CAP, RFCOMM) | activado en `run_all.sh` |
| `mac/proxy_channels` | Último canal RFCOMM usado por Flow15 (cada ejecución usa uno nuevo) | se crea solo |

`keys.json` guarda las claves de enlace entre el emulador y el reloj falso. No se sube al repositorio.

## Problemas frecuentes

| Síntoma | Causa | Solución |
|---|---|---|
| `bridge.log` dice `ya conectado` / `emparejado=false` y el SDP falla con `-536870212` | macOS conserva un enlace viejo con el reloj sin emparejar y no pide emparejar sobre él | `run_all.sh` lo detecta y reinicia el Bluetooth del Mac antes de empezar. A mano: `blueutil -p 0; sleep 3; blueutil -p 1` |
| El emulador se empareja con el reloj falso pero `fake_watch.log` nunca muestra `CANAL WEAR OS abierto`; logcat muestra `Socket connect stalled` cada 10 s | El Bluetooth del emulador quedó en mal estado tras muchos intentos | `../android-emulator.sh -y reset data`, iniciar sesión de nuevo e instalar la app (`adb install apk/base.apk` si guardaste el APK) |
| Logcat muestra hilos `WearableConn` intentando conectar a direcciones viejas | GMS conserva configuraciones de intentos anteriores | `adb shell pm clear com.google.android.gms` (y la app) antes de cada intento |
| `GMS check in error` y "abort setup" | El reloj no tiene internet | Conecta el reloj a Wi-Fi antes de emparejar |
| El reloj pide "Reset watch" | Pasó demasiado tiempo entre el emparejamiento con el Mac y la apertura del canal | Restablece el reloj y repite. No abras el canal real antes de tiempo |
| `address already in use` en 7701 | Quedó un `watch-proxy` o `fake_watch.py` viejo | `lsof -ti:7700,7701,7702 \| xargs kill` |
| La ventana del emulador desaparece | Con la ventana nativa (la predeterminada): se cerró la ventana o se apagó el emulador. Con `VIEWER=scrcpy`: se cortó la conexión adb y scrcpy salió | Ventana nativa: `../android-emulator.sh status` y `start`. scrcpy: se reabre sola en ~1 s; mira `/tmp/scrcpy.log` |

Más detalle del proceso de depuración en [NOTES.md](NOTES.md).

## Con Kiro: skill y agente

El repositorio incluye todo lo necesario para que Kiro haga el proceso completo:

- **Skill** [`pixel-watch-setup`](../.kiro/skills/pixel-watch-setup/SKILL.md): el flujo paso a paso, las reglas que
  evitan los fallos de hoy (tiempos del reloj, SIGTERM, credenciales) y una
  [tabla de diagnóstico por firma de log](../.kiro/skills/pixel-watch-setup/references/troubleshooting.md).
  Kiro la carga sola al trabajar en este repositorio.
- **Agente** [`pixel-watch`](../.kiro/agents/pixel-watch.json) (prompt en
  [`.kiro/prompts/pixel-watch.md`](../.kiro/prompts/pixel-watch.md)): carga la skill y los README, puede ejecutar
  sin preguntar los comandos de lectura y del proyecto (`status`, `view`, `run_all.sh`, `reset_state.sh`, `adb logcat`…),
  pide confirmación antes de `android-emulator.sh reset`, `rm -rf` o `git push --force`, y bloquea `kill -9` y `sudo`.

```bash
cd ~/emulator-android
kiro-cli chat --agent pixel-watch
```

## Archivos

| Archivo | Qué hace |
|---|---|
| `fake_watch.py` | Reloj falso en netsim (Bumble): anuncio, emparejamiento, servicio Wear OS y relé TCP |
| `mac/WatchBridge.swift` | Ayudante del Mac: `probe`, `sdp`, `findchannel`, `bridge` (relé RFCOMM ⇄ TCP) y `proxy` (Flow15) |
| `mac/WatchScan.swift` | Escáner BLE para ver el anuncio del reloj real |
| `tools/run_all.sh` | Orquesta todo en el orden que necesita el reloj |
| `tools/drive_app.sh` | Pulsa los botones de la app en el emulador (pantalla 1080x2424) hasta el emparejamiento |
| `tools/reset_state.sh` | Deja limpio el estado antes de un intento (idempotente) |
| `tools/status.sh` | Resumen de solo lectura del puente y de la configuración |
| `classic_probe.py`, `enc_probe.py`, `rnr_probe.py` | Pruebas de diagnóstico usadas durante la depuración |

## Limitaciones conocidas

- Probado en una sola configuración: Mac con Apple Silicon, macOS 27.2.1, emulador 37.3.10 con Android 16 (API 36)
  y un Pixel Watch 5. Otros relojes, versiones del emulador o de la app pueden necesitar cambios.
- Con `VIEWER=scrcpy`, la ventana puede cerrarse sola cuando adb pierde la conexión con el emulador (la ventana nativa, la predeterminada, no). No se ha encontrado la
  causa (no se reproduce con eventos simulados, solo con un trackpad real). Se reabre sola y deja un informe en
  `/tmp/scrcpy.log`. Si encuentras la causa, abre un issue o un PR.
- `tools/drive_app.sh` pulsa botones por coordenadas de una pantalla de 1080x2424; con otra resolución hay que ajustarlo.
- El reloj tiene una ventana corta entre el emparejamiento con la Mac y la apertura del canal. Si se pasa, hay que restablecerlo.

## Pruebas

```bash
python3 -m unittest discover -s tests -v      # anuncio BLE (no necesita Bumble ni el emulador)
```

El CI (`.github/workflows/ci.yml`) comprueba la sintaxis de los scripts, `shellcheck`, la compilación de los
programas Swift y estas pruebas. El flujo completo necesita un reloj real, así que no se automatiza.

## Aviso

Este proyecto no está afiliado, respaldado ni patrocinado por Google. Pixel Watch, Wear OS, Android y Google Play son
marcas de Google LLC. No incluye ni redistribuye software de Google: la app Google Pixel Watch la instalas tú desde
Google Play. Úsalo solo con dispositivos que sean tuyos y bajo tu responsabilidad; se ofrece sin garantía.

## Contribuir y licencia

Ver [CONTRIBUTING.md](../CONTRIBUTING.md). Licencia [MIT](../LICENSE).

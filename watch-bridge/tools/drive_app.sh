#!/usr/bin/env bash
# Automatiza en el emulador (1080x2424) el flujo de la app Google Pixel Watch hasta confirmar el emparejamiento.
# Pasos: limpia estado residual (app, CDM, Bluetooth), "Set up watch", elige el reloj,
# acepta el diálogo de permisos si sale, y pulsa "Pair" en cuanto aparece el código.
# Requisitos: emulador corriendo y fake_watch.py corriendo (log en /tmp/fake_watch.log).
set -euo pipefail
source "$(dirname "$0")/lib.sh"
ADB_BIN="$(find_adb)"
ADB_DIR="$(dirname "$ADB_BIN")"
export PATH="$PATH:$ADB_DIR"
LOG=/tmp/fake_watch.log
PKG=com.google.android.apps.wear.companion

codes() { LC_ALL=C grep -c "CÓDIGO" "$LOG" 2>/dev/null || true; }   # bytes: el log -v trae binario
ui_has() { adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1; local x; x=$(adb shell cat /sdcard/ui.xml 2>/dev/null); grep -q "$1" <<<"$x"; }

echo "• limpiando estado residual…"
# Borrar los datos de la app evita que se acumulen configuraciones de conexión de intentos anteriores
# (varios hilos WearableConn a la vez se cancelan entre sí y el teléfono tarda minutos en abrir el canal).
adb shell am force-stop $PKG; adb shell am force-stop com.android.companiondevicemanager
adb shell pm clear $PKG >/dev/null 2>&1; adb shell am force-stop com.google.android.gms
adb shell cmd bluetooth_manager disable >/dev/null 2>&1; sleep 4
adb shell cmd bluetooth_manager enable  >/dev/null 2>&1; sleep 6
adb logcat -c

echo "• abriendo la app…"
adb shell monkey -p $PKG -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1; sleep 7
if ui_has "send you notifications"; then adb shell input tap 540 1332; sleep 3; fi   # permiso (primer arranque)
adb shell input tap 540 2120                      # "Set up watch"
for _ in $(seq 1 45); do ui_has "Choose a watch to set up" && break; sleep 1; done  # espera la lista de relojes

n0=$(codes)
echo "• eligiendo el reloj…"
sleep 1; adb shell input tap 600 1095            # primer elemento de la lista

# Hasta 50 s: aceptar el diálogo de permisos (si sale) y esperar el código de emparejamiento
for _ in $(seq 1 25); do
  [ "$(codes)" -gt "$n0" ] && break
  if ui_has "Allow the app"; then
    echo "• aceptando permisos del dispositivo asociado…"
    adb shell input tap 540 1754; sleep 1         # flecha ↓ (desplaza hasta el botón Allow)
    adb shell input tap 540 1757; sleep 2         # Allow
  fi
  sleep 1
done
[ "$(codes)" -gt "$n0" ] || { echo "no apareció el código de emparejamiento"; exit 1; }

sleep 2
echo "• pulsando Pair…"
adb shell input tap 893 1506
echo "listo; mira /tmp/fake_watch.log"

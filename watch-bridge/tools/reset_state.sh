#!/usr/bin/env bash
# Deja limpio el estado de intentos anteriores antes de un nuevo emparejamiento. Idempotente.
#   - detiene el puente con SIGTERM (nunca -9: dejaría canales RFCOMM abiertos en bluetoothd)
#   - libera los puertos 7700-7702
#   - quita el emparejamiento Mac ⇄ reloj y, si queda un enlace sin emparejar, reinicia el Bluetooth del Mac
#   - borra las claves de enlace del reloj falso
#   - borra los datos de la app Pixel Watch y de Google Play Services en el emulador
# Uso: tools/reset_state.sh [dirección-del-reloj]     (AA:BB:CC:DD:EE:FF o variable WATCH_ADDR; sin ella no toca el Bluetooth del Mac)
set -uo pipefail
source "$(dirname "$0")/lib.sh"
cd "$(dirname "$0")/.." || exit 1
WATCH=""; rc=0; WATCH="$(watch_addr "${1:-}")" || rc=$?
[ "$rc" = 2 ] && exit 2
BT_ID=""; [ -n "$WATCH" ] && BT_ID=$(bt_id "$WATCH")
ADB="$(find_adb)" || ADB=""

echo "• deteniendo el puente…"
pkill -TERM -f "tools/run_all.sh" 2>/dev/null
pkill -TERM -f "tools/drive_app.sh" 2>/dev/null
pkill -TERM -f "watch-bridge bridge" 2>/dev/null
pkill -TERM -f fake_watch.py 2>/dev/null
pkill -TERM -f "watch-proxy proxy" 2>/dev/null
for _ in 1 2 3 4 5; do pgrep -f "watch-bridge bridge|fake_watch.py|watch-proxy proxy" >/dev/null || break; sleep 1; done
PIDS=$(lsof -ti:7700,7701,7702 2>/dev/null || true)
[ -n "$PIDS" ] && { echo "• liberando puertos 7700-7702"; kill $PIDS 2>/dev/null; sleep 1; }

if [ -z "$WATCH" ]; then
  echo "• sin dirección del reloj: no toco el emparejamiento de la Mac (pásala o define WATCH_ADDR)"
elif command -v blueutil >/dev/null; then
  if grep -q ", paired" <<<"$(blueutil --info "$BT_ID" 2>/dev/null)"; then
    echo "• quitando el emparejamiento del Mac con $WATCH"; blueutil --unpair "$BT_ID"; sleep 2
  fi
  if grep -q "^address: .*, connected" <<<"$(blueutil --info "$BT_ID" 2>/dev/null)"; then
    echo "• el Mac sigue conectado al reloj: reinicio el Bluetooth del Mac"
    blueutil -p 0; sleep 3; blueutil -p 1; sleep 5
  fi
else
  echo "!! falta blueutil (brew install blueutil)" >&2
fi

rm -f keys.json

if [ -n "$ADB" ] && "$ADB" get-state >/dev/null 2>&1; then
  echo "• limpiando app Pixel Watch y Google Play Services en el emulador"
  "$ADB" shell pm clear com.google.android.apps.wear.companion >/dev/null 2>&1 || echo "  (la app Pixel Watch no está instalada)"
  "$ADB" shell pm clear com.google.android.gms >/dev/null 2>&1
else
  echo "!! el emulador no responde por adb; arráncalo con ../android-emulator.sh start" >&2
fi
echo "listo: reinicia el reloj y espera a que busque un teléfono."

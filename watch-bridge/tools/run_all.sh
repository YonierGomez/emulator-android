#!/usr/bin/env bash
# Ejecuta todo el puente en el orden que necesita el reloj (si tarda en llegar el "teléfono", el reloj pide reset):
#   1) reloj falso en el emulador (con relé TCP al Mac)
#   2) ayudante del Mac: empareja/conecta con el reloj REAL y abre su canal RFCOMM  (macOS pedirá «Conectar»)
#   3) flujo de la app Pixel Watch en el emulador (el teléfono abre el canal Wear OS → relé → reloj real)
# Uso: tools/run_all.sh <dirección-clásica-del-reloj>   (formato AA:BB:CC:DD:EE:FF; o variable WATCH_ADDR)
set -euo pipefail
source "$(dirname "$0")/lib.sh"
cd "$(dirname "$0")/.."
WATCH="$(require_watch_addr "${1:-}")"
PORT=7700

# SIGTERM (nunca -9): el ayudante del Mac cierra sus canales RFCOMM al recibirla
pkill -TERM -f fake_watch.py 2>/dev/null || true
pkill -TERM -f "watch-bridge bridge" 2>/dev/null || true
pkill -TERM -f "watch-proxy proxy" 2>/dev/null || true
sleep 3

# macOS puede quedar conectado al reloj sin emparejar (tras blueutil --unpair o un intento fallido). Sobre ese
# enlace no pide emparejar y openConnection expira (0xe00002d6). Reiniciar el Bluetooth del Mac lo suelta.
if command -v blueutil >/dev/null; then
  BT_ID=$(bt_id "$WATCH")
  if grep -q "^address: .*, connected.*not paired" <<<"$(blueutil --info "$BT_ID" 2>/dev/null)"; then
    echo "0) el Mac tiene un enlace viejo sin emparejar con el reloj: reinicio el Bluetooth del Mac…"
    blueutil -p 0; sleep 3; blueutil -p 1; sleep 5
  fi
fi
echo "1) reloj falso (relé al puerto $PORT)…"
python3 - "$PORT" "$WATCH" <<'EOF'
import subprocess, sys
subprocess.Popen([".venv/bin/python", "fake_watch.py", "--relay", sys.argv[1], "--watch-address", sys.argv[2], "-v"],
                 stdout=open("/tmp/fake_watch.log", "w"), stderr=subprocess.STDOUT,
                 stdin=subprocess.DEVNULL, start_new_session=True)
EOF
for _ in $(seq 1 20); do grep -q "Anunciando" /tmp/fake_watch.log 2>/dev/null && break; sleep 1; done
grep -q "Anunciando" /tmp/fake_watch.log || { echo "el reloj falso no arrancó"; exit 1; }

echo "2) ayudante del Mac → reloj real ($WATCH)…"
echo "   >>> SI macOS MUESTRA UN DIÁLOGO DE EMPAREJAMIENTO, COMPARA EL CÓDIGO CON EL DEL RELOJ Y PULSA «Conectar» <<<"
python3 - "$WATCH" "$PORT" <<'EOF'
import subprocess, sys
subprocess.Popen(["mac/watch-bridge", "bridge", sys.argv[1], "auto", sys.argv[2]],
                 stdout=open("/tmp/bridge.log", "w"), stderr=subprocess.STDOUT,
                 stdin=subprocess.DEVNULL, start_new_session=True)
EOF
for _ in $(seq 1 120); do
  grep -q "esperando al reloj falso" /tmp/bridge.log 2>/dev/null && break
  grep -q "ERROR" /tmp/bridge.log 2>/dev/null && { cat /tmp/bridge.log; exit 1; }
  sleep 1
done
grep -q "esperando al reloj falso" /tmp/bridge.log || { echo "el ayudante no abrió RFCOMM a tiempo:"; cat /tmp/bridge.log; exit 1; }
echo "   RFCOMM con el reloj real abierto."

echo "3) app Pixel Watch en el emulador…"
tools/drive_app.sh | tail -3
echo "4) proxy de internet del reloj (Flow15)…"
# bluetoothd conserva el canal de un RFCOMM entrante ya cerrado: cada ejecución usa un canal nuevo (12, 13, 14…)
CHFILE=mac/proxy_channels; [ -f "$CHFILE" ] || echo 11 > "$CHFILE"
PCH=$(( $(cat "$CHFILE") + 2 )); echo "$PCH" > "$CHFILE"   # 2 canales por ejecución: Flow15 (PCH) y Flow (PCH+1)
nohup mac/watch-proxy proxy 7701 "$PCH" > /tmp/proxy.log 2>&1 < /dev/null &
for _ in $(seq 1 15); do grep -qE "proxy listo|ERROR" /tmp/proxy.log 2>/dev/null && break; sleep 1; done
tail -3 /tmp/proxy.log
echo "listo. Sigue los logs con:  tail -f /tmp/bridge.log /tmp/fake_watch.log /tmp/proxy.log"

#!/usr/bin/env bash
# Resumen rápido del estado del puente y de la configuración del reloj. Solo lee; no cambia nada.
# Uso: tools/status.sh [dirección-del-reloj]     (AA:BB:CC:DD:EE:FF o variable WATCH_ADDR; opcional)
set -uo pipefail
source "$(dirname "$0")/lib.sh"
cd "$(dirname "$0")/.." || exit 1
WATCH=""; rc=0; WATCH="$(watch_addr "${1:-}")" || rc=$?
[ "$rc" = 2 ] && exit 2
BT_ID=""; [ -n "$WATCH" ] && BT_ID=$(bt_id "$WATCH")
ADB="$(find_adb)" || ADB=""

echo "== Procesos"
for p in "fake_watch.py" "watch-bridge bridge" "watch-proxy proxy" "__view_loop"; do
  pgrep -f "$p" >/dev/null && echo "  ✓ $p" || echo "  · $p (no corre)"
done

echo "== Emulador"
if [ -n "$ADB" ] && "$ADB" get-state >/dev/null 2>&1; then
  echo "  adb: conectado"
  LOGCAT=$("$ADB" logcat -d 2>/dev/null); PKGS=$("$ADB" shell pm list packages 2>/dev/null)
  grep -q com.google.android.apps.wear.companion <<<"$PKGS" \
    && echo "  app Pixel Watch: instalada" || echo "  app Pixel Watch: NO instalada (adb install apk/base.apk o Play Store)"
  N=$("$ADB" shell dumpsys account 2>/dev/null | sed -n 's/.*Accounts: \([0-9]*\).*/\1/p' | head -1)
  echo "  cuentas de Google: ${N:-?}"
  STEP=$(grep -E "WearSetup.*Updated current step to" <<<"$LOGCAT" | tail -1 | sed -E 's/.*Updated current step to ([A-Za-z]+).*/\1/')
  echo "  paso del setup: ${STEP:-(sin datos)}"
  grep -q "Exit setup status: Success" <<<"$LOGCAT" && echo "  ★ SETUP COMPLETADO (Exit setup status: Success)"
  STALL=$(grep -c "Socket connect stalled" <<<"$LOGCAT")
  [ "$STALL" -gt 0 ] && echo "  !! 'Socket connect stalled' x$STALL (ver troubleshooting)"
else
  echo "  adb: el emulador no responde"
fi

if [ -n "$WATCH" ]; then
  echo "== Mac ⇄ reloj ($WATCH)"
  command -v blueutil >/dev/null && blueutil --info "$BT_ID" 2>/dev/null | sed -E 's/, recent access.*//; s/^/  /'
else
  echo "== Mac ⇄ reloj: pasa la dirección o define WATCH_ADDR para verlo"
fi

echo "== Canal Wear OS"
if [ -f /tmp/fake_watch.log ]; then
  LC_ALL=C grep -q "CANAL WEAR OS abierto" /tmp/fake_watch.log && echo "  ✓ abierto en el reloj falso" || echo "  · aún no abierto"
  echo "  mensajes relé: $(LC_ALL=C grep -c 'relé: ' /tmp/fake_watch.log)"
fi
[ -f /tmp/bridge.log ] && { echo "  último del ayudante del Mac:"; tail -2 /tmp/bridge.log | cut -c1-110 | sed 's/^/    /'; }

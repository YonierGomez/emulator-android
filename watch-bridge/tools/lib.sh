# shellcheck shell=bash
# Funciones comunes de los scripts de tools/. Se carga con:  source "$(dirname "$0")/lib.sh"

# Devuelve la ruta de adb: $ADB, el del PATH, o el del SDK (ANDROID_HOME / Homebrew / Android Studio).
find_adb() {
  if [ -n "${ADB:-}" ] && [ -x "$ADB" ]; then echo "$ADB"; return 0; fi
  if command -v adb >/dev/null 2>&1; then command -v adb; return 0; fi
  local d
  for d in "${ANDROID_HOME:-}" "${ANDROID_SDK_ROOT:-}" /opt/homebrew/share/android-commandlinetools "$HOME/Library/Android/sdk"; do
    if [ -n "$d" ] && [ -x "$d/platform-tools/adb" ]; then echo "$d/platform-tools/adb"; return 0; fi
  done
  echo "No encuentro adb. Define ADB=/ruta/a/adb o ANDROID_HOME (ver README)." >&2
  return 1
}

# Valida una dirección Bluetooth AA:BB:CC:DD:EE:FF y la imprime en mayúsculas. Sin argumento usa $WATCH_ADDR.
# Código de salida: 0 válida, 1 vacía, 2 con formato incorrecto.
watch_addr() {
  local a="${1:-${WATCH_ADDR:-}}"
  [ -n "$a" ] || return 1
  if [[ "$a" =~ ^([0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}$ ]]; then
    echo "$a" | tr 'a-f' 'A-F'
  else
    echo "Dirección Bluetooth inválida: '$a' (formato AA:BB:CC:DD:EE:FF)" >&2
    return 2
  fi
}

# Igual que watch_addr, pero termina el script con instrucciones si falta o es inválida.
require_watch_addr() {
  local out rc=0
  out="$(watch_addr "${1:-}")" || rc=$?
  if [ "$rc" = 1 ]; then
    cat >&2 <<'MSG'
Falta la dirección Bluetooth clásica (BR/EDR) de tu reloj.
  Pásala como argumento o con la variable WATCH_ADDR:  tools/run_all.sh AA:BB:CC:DD:EE:FF
  Para averiguarla: mac/watch-scan --google   (bytes 10 a 15 del anuncio largo de Google; ver README)
MSG
    exit 2
  fi
  [ "$rc" = 0 ] || exit 2
  echo "$out"
}

# AA:BB:CC:DD:EE:FF -> aa-bb-cc-dd-ee-ff (formato de blueutil)
bt_id() { echo "$1" | tr 'A-F:' 'a-f-'; }

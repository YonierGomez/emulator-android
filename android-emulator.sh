#!/usr/bin/env bash
# Emulador de Android para macOS (Apple Silicon): instalación, arranque y reset.
# Uso: ./android-emulator.sh <comando> [opciones]   (ver ./android-emulator.sh help)
set -euo pipefail

# ---------- Configuración (se puede sobreescribir con variables de entorno) ----------
AVD_NAME="${AVD_NAME:-Pixel_36}"
DEVICE="${DEVICE:-pixel_9}"
RAM_MB="${RAM_MB:-3072}"
CORES="${CORES:-4}"
DATA_SIZE="${DATA_SIZE:-16G}"
API="${API:-36}"                     # 36 = Android 16 (recomendada). "latest" = la más reciente (37 = Android 17)
GPU_MODE="${GPU_MODE:-host}"
# Android 17 (API 37) exige OpenGL ES 3.1 y el modo 'host' de macOS solo da 3.0: WebView
# (Google Play, servicios de Google) se cierra. GuestAngle da GLES 3.1 (ANGLE sobre Vulkan)
# pero es más lento (~47 fps vs ~60 fps). Por defecto ("auto") solo se activa en API >= 37.
# OJO: 'angle_indirect' es más rápido pero CORROMPE el texto en Chrome.
GUEST_ANGLE="${GUEST_ANGLE:-auto}"
MIN_FREE_GB="${MIN_FREE_GB:-25}"
# Visor: "emulator" (por defecto: ventana nativa; no se cierra cuando adb se cae, y tools/trackpad-scroll le da un
# scroll de trackpad normal, también el lateral) o "scrcpy" (muestra el video por adb: se cierra cuando adb se cae y el
# vigilante la reabre en ~1 s). "auto" = scrcpy si está instalado.
# Si el emulador ya está corriendo, manda el modo con el que arrancó (con o sin ventana nativa), no esta variable.
VIEWER="${VIEWER:-emulator}"

ANDROID_HOME="${ANDROID_HOME:-/opt/homebrew/share/android-commandlinetools}"
AVD_DIR="$HOME/.android/avd/${AVD_NAME}.avd"
ZSHRC="$HOME/.zshrc"
MARK_BEGIN="# >>> android-emulator >>>"
MARK_END="# <<< android-emulator <<<"
LOG="/tmp/android-emulator.log"
BOOT_TIMEOUT="${BOOT_TIMEOUT:-600}"   # segundos de espera al arranque de Android
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
TS_SRC="$SCRIPT_DIR/tools/trackpad-scroll.swift"
TS_BIN="$SCRIPT_DIR/tools/.bin/trackpad-scroll"
TS_LOG="/tmp/trackpad-scroll.log"

export ANDROID_HOME ANDROID_SDK_ROOT="$ANDROID_HOME"
export PATH="$PATH:$ANDROID_HOME/cmdline-tools/latest/bin:$ANDROID_HOME/platform-tools:$ANDROID_HOME/emulator"

# ---------- Utilidades ----------
c_ok=$'\033[32m'; c_warn=$'\033[33m'; c_err=$'\033[31m'; c_off=$'\033[0m'
info() { echo "${c_ok}==>${c_off} $*"; }
warn() { echo "${c_warn}!!${c_off} $*" >&2; }
die()  { echo "${c_err}ERROR:${c_off} $*" >&2; exit 1; }

ASSUME_YES=0
confirm() {
  [ "$ASSUME_YES" = 1 ] && return 0
  read -r -p "$1 [s/N] " a; [[ "$a" =~ ^[sSyY]$ ]]
}

free_gb() { df -g "$HOME" | awk 'NR==2{print $4}'; }

set_cfg() { # set_cfg clave valor  -> edita config.ini del AVD sin duplicar claves
  local f="$AVD_DIR/config.ini"
  # El emulador reescribe el archivo como "clave = valor"; aceptamos ambos formatos.
  if grep -qE "^$1[[:space:]]*=" "$f"; then sed -i '' -E "s|^$1[[:space:]]*=.*|$1=$2|" "$f"; else echo "$1=$2" >> "$f"; fi
}

emu_running() { pgrep -f "qemu-system.*-avd $AVD_NAME" >/dev/null 2>&1; }

latest_api() {
  sdkmanager --list 2>/dev/null \
    | awk -F'|' '{gsub(/ /,"",$1); print $1}' \
    | grep -E '^system-images;android-[0-9]+(\.[0-9]+)?;google_apis_playstore;arm64-v8a$' \
    | sed -E 's/^system-images;android-([0-9.]+);.*/\1/' | sort -V | tail -1
}

current_api() { # API con la que se creó el AVD
  [ -f "$AVD_DIR/config.ini" ] && sed -nE 's/^target[[:space:]]*=[[:space:]]*android-//p' "$AVD_DIR/config.ini" || true
}

# ---------- Comandos ----------
cmd_install() {
  [ "$(uname -s)" = Darwin ] || die "Solo macOS."
  [ "$(uname -m)" = arm64 ]  || warn "No es Apple Silicon: las imágenes ARM64 serán lentas."
  command -v brew >/dev/null || die "Falta Homebrew: https://brew.sh"

  local free; free="$(free_gb)"
  [ "$free" -ge "$MIN_FREE_GB" ] || die "Espacio libre ${free} GB; se recomiendan al menos ${MIN_FREE_GB} GB (MIN_FREE_GB=... para forzar)."

  info "Instalando JDK y herramientas de línea de comandos (brew)…"
  /usr/libexec/java_home >/dev/null 2>&1 || brew install --cask temurin
  [ -x "$ANDROID_HOME/cmdline-tools/latest/bin/sdkmanager" ] || brew install --cask android-commandlinetools

  if [ "$VIEWER" != emulator ]; then
    command -v scrcpy >/dev/null || { info "Instalando scrcpy (VIEWER=$VIEWER)…"; brew install scrcpy || warn "No se pudo instalar scrcpy; se usará la ventana del emulador."; }
  fi

  info "Aceptando licencias…"
  yes | sdkmanager --licenses >/dev/null 2>&1 || true

  local api="$API"; [ "$api" = latest ] && api="$(latest_api)"
  [ -n "$api" ] || die "No se encontró ninguna imagen ARM64 con Google Play."
  info "Usando Android API $api"
  sdkmanager "platform-tools" "emulator" "platforms;android-$api" \
             "system-images;android-$api;google_apis_playstore;arm64-v8a"

  if [ -d "$AVD_DIR" ]; then
    info "El AVD '$AVD_NAME' ya existe (usa 'reset' para recrearlo)."
  else
    info "Creando AVD '$AVD_NAME' ($DEVICE)…"
    echo no | avdmanager create avd -n "$AVD_NAME" -d "$DEVICE" --force \
      -k "system-images;android-$api;google_apis_playstore;arm64-v8a" >/dev/null 2>&1 || true
    [ -f "$AVD_DIR/config.ini" ] || die "No se pudo crear el AVD."
    set_cfg PlayStore.enabled yes
    set_cfg hw.ramSize "$RAM_MB"
    set_cfg hw.cpu.ncore "$CORES"
    set_cfg hw.gpu.enabled yes
    set_cfg hw.gpu.mode "$GPU_MODE"
    set_cfg hw.keyboard yes
    set_cfg disk.dataPartition.size "$DATA_SIZE"
    set_cfg fastboot.forceColdBoot no
  fi

  if ! grep -qE "$MARK_BEGIN|ANDROID_HOME=" "$ZSHRC" 2>/dev/null; then
    info "Añadiendo el SDK al PATH en $ZSHRC"
    cat >> "$ZSHRC" <<EOF

$MARK_BEGIN
export ANDROID_HOME=$ANDROID_HOME
export PATH="\$PATH:\$ANDROID_HOME/platform-tools:\$ANDROID_HOME/emulator"
$MARK_END
EOF
  fi
  info "Listo. Arranca con: $0 start"
}

viewer() {
  # Con el emulador ya corriendo no se puede cambiar de visor: sin ventana nativa (-no-window) solo queda scrcpy, y
  # con ventana nativa abrir scrcpy daría dos ventanas del mismo teléfono.
  if emu_running; then
    if pgrep -f "qemu-system.*-avd $AVD_NAME .*-no-window" >/dev/null 2>&1; then echo scrcpy; else echo emulator; fi
  elif [ "$VIEWER" = emulator ]; then echo emulator
  elif command -v scrcpy >/dev/null; then echo scrcpy
  else echo emulator; fi
}

SCRCPY_LOG="/tmp/scrcpy.log"
view_running() { pgrep -f "android-emulator.sh __view_loop" >/dev/null 2>&1 || pgrep -f "scrcpy.*emulator-" >/dev/null 2>&1; }

# Ayudante de scroll para la ventana nativa: sin él, el trackpad recarga la página al subir, no para al bajar y no
# hace scroll lateral. Se compila una vez (hace falta swiftc: xcode-select --install) y se deja corriendo.
trackpad_helper_running() { pgrep -f "tools/.bin/trackpad-scroll" >/dev/null 2>&1; }

trackpad_helper_stop() { pkill -TERM -f "tools/.bin/trackpad-scroll" 2>/dev/null || true; }

trackpad_helper_start() {
  trackpad_helper_running && return 0
  command -v swiftc >/dev/null || { warn "Falta swiftc (xcode-select --install): sin el ayudante, el scroll del trackpad en la ventana nativa no funciona bien."; return 0; }
  if [ ! -x "$TS_BIN" ] || [ "$TS_SRC" -nt "$TS_BIN" ]; then
    info "Compilando el ayudante de scroll del trackpad…"
    mkdir -p "$(dirname "$TS_BIN")"
    swiftc -swift-version 5 -O "$TS_SRC" -o "$TS_BIN" 2>"$TS_LOG" || { warn "No se pudo compilar el ayudante (ver $TS_LOG)."; return 0; }
  fi
  python3 - "$TS_BIN" "$TS_LOG" <<'EOF'
import subprocess, sys
subprocess.Popen([sys.argv[1]], stdout=open(sys.argv[2], "w"), stderr=subprocess.STDOUT,
                 stdin=subprocess.DEVNULL, start_new_session=True)
EOF
  sleep 1.5
  if trackpad_helper_running; then info "Ayudante de scroll del trackpad activo."
  else warn "El ayudante de scroll no pudo arrancar: $(head -c 300 "$TS_LOG" | tr '\n' ' ')"; fi
}

cmd_view() { # Trae al frente la ventana nativa (y su ayudante de scroll) o, si el emulador corre sin ella, abre scrcpy
  emu_running || die "El emulador no está corriendo. Usa: $0 start"
  local v; v="$(viewer)"
  [ "$VIEWER" != auto ] && [ "$VIEWER" != "$v" ] && warn "El emulador ya corre con el visor '$v'; para usar '$VIEWER': $0 stop y VIEWER=$VIEWER $0 start"
  if [ "$v" = emulator ]; then
    trackpad_helper_start
    osascript -e 'tell application "System Events" to set frontmost of (first process whose name contains "qemu-system") to true' >/dev/null 2>&1 \
      && info "Ventana del emulador al frente." \
      || warn "No pude traer la ventana al frente. Si la cerraste, el emulador se apagó: $0 start"
    return 0
  fi
  command -v scrcpy >/dev/null || die "scrcpy no está instalado (brew install scrcpy)."
  view_running && { info "La ventana ya está abierta."; return 0; }
  : > "$SCRCPY_LOG"
  python3 - "$0" "$SCRCPY_LOG" <<'EOF'
import subprocess, sys
subprocess.Popen(["bash", sys.argv[1], "__view_loop"],
                 stdout=open(sys.argv[2], "a"), stderr=subprocess.STDOUT,
                 stdin=subprocess.DEVNULL, start_new_session=True)
EOF
  info "Ventana abierta (se reabre sola si se corta la conexión; log: $SCRCPY_LOG)."
}

# Vigilante de la ventana. scrcpy sale con 0 si cierras la ventana, 1 si no pudo conectar y 2 si el dispositivo se
# desconectó (ver "EXIT STATUS" en `man scrcpy`). Una caída breve del transporte adb del emulador cerraba la
# ventana; aquí se reabre sola mientras el emulador siga vivo. Si la cierras tú (código 0), se respeta.
view_loop() {
  local title fails=0 rc
  # scrcpy usa siempre el adb del SDK: dos versiones de adb a la vez se tiran el servidor mutuamente.
  export ADB="$ANDROID_HOME/platform-tools/adb"
  while emu_running; do
    timeout 60 adb -s emulator-5554 wait-for-device 2>/dev/null || { sleep 2; continue; }
    title="Android $(adb -s emulator-5554 shell getprop ro.build.version.release 2>/dev/null | tr -d '\r')"
    echo "[$(date +%T)] abriendo scrcpy"
    rc=0; scrcpy -s emulator-5554 --window-title "$title" --max-fps 60 || rc=$?
    echo "[$(date +%T)] scrcpy terminó con código $rc"
    # Informe para encontrar la causa de los cortes: estado del Mac y últimos cortes de adb en ese instante.
    [ "$rc" = 0 ] || echo "[$(date +%T)]   estado: swap usado=$(sysctl -n vm.swapusage | sed -E 's/.*used = ([0-9.]+M).*/\1/'), carga=$(sysctl -n vm.loadavg | tr -d '{}'), qemu CPU=$(ps -o %cpu= -p "$(pgrep -f "qemu-system.*-avd $AVD_NAME" | head -1)" 2>/dev/null | tr -d ' ')%, adb: $(tail -n 1 "${TMPDIR:-/tmp}/adb.$(id -u).log" 2>/dev/null | cut -c1-90)"
    [ "$rc" = 0 ] && break                       # el usuario cerró la ventana
    fails=$((fails + 1)); [ "$fails" -ge 30 ] && { echo "demasiados fallos seguidos; me detengo"; break; }
    sleep 1
  done
}

cmd_start() {
  [ -d "$AVD_DIR" ] || die "El AVD no existe. Ejecuta: $0 install"
  local v; v="$(viewer)"
  if emu_running; then
    info "El emulador ya está corriendo."
    cmd_view
    return 0
  fi
  info "Arrancando '$AVD_NAME' (log: $LOG)…"
  # Sesión independiente: el emulador sigue vivo aunque se cierre la terminal.
  local angle=() ga="$GUEST_ANGLE" api; api="$(current_api)"
  [ "$ga" = auto ] && { [ "${api%%.*}" -ge 37 ] 2>/dev/null && ga=1 || ga=0; }
  [ "$ga" = 1 ] && angle=(-feature GuestAngle)
  [ "$v" = scrcpy ] && angle+=(-no-window)
  python3 - "$AVD_NAME" "$GPU_MODE" "$LOG" ${angle[@]+"${angle[@]}"} "$@" <<'EOF'
import subprocess, sys
avd, gpu, log, *extra = sys.argv[1:]
subprocess.Popen(["emulator", "-avd", avd, "-gpu", gpu, "-no-boot-anim", *extra],
                 stdout=open(log, "w"), stderr=subprocess.STDOUT,
                 stdin=subprocess.DEVNULL, start_new_session=True)
EOF
  # Un arranque en frío (tras "reset data") tarda más de 4 min: si se pasa el tiempo, se abre la ventana igual.
  if ! timeout "$BOOT_TIMEOUT" adb -e wait-for-device shell \
    'while [ "$(getprop sys.boot_completed)" != "1" ]; do sleep 2; done'; then
    emu_running || die "El emulador se cerró durante el arranque (ver $LOG)."
    warn "Android aún no termina de arrancar tras ${BOOT_TIMEOUT}s; abro la ventana igualmente (ver $LOG)."
    if [ "$v" = scrcpy ]; then cmd_view; else trackpad_helper_start; fi
    return 0
  fi
  info "Emulador listo: Android $(adb -e shell getprop ro.build.version.release | tr -d '\r')"
  if [ "$v" = scrcpy ]; then cmd_view; else trackpad_helper_start; fi
  return 0
}

cmd_type() { # Escribe texto en el campo enfocado (útil para @ y símbolos)
  [ $# -gt 0 ] || die "Uso: $0 type 'texto'"
  emu_running || die "El emulador no está corriendo."
  local t="$*"; t="${t// /%s}"
  adb -e shell input text "$(printf '%q' "$t")"
}

cmd_scroll() { # scroll up|down [veces]: gesto de dedo limpio, sin la inercia doble del trackpad
  local dir="${1:-down}" n="${2:-1}" w h x y1 y2
  emu_running || die "El emulador no está corriendo."
  read -r w h < <(adb -e shell wm size | tr -d '\r' | sed -E 's/.*: ([0-9]+)x([0-9]+).*/\1 \2/')
  x=$((w/2))
  if [ "$dir" = down ]; then y1=$((h*65/100)); y2=$((h*35/100)); else y1=$((h*35/100)); y2=$((h*65/100)); fi
  for _ in $(seq 1 "$n"); do adb -e shell input swipe "$x" "$y1" "$x" "$y2" 300; done
}

cmd_stop() {
  trackpad_helper_stop
  pkill -f "android-emulator.sh __view_loop" 2>/dev/null || true
  pkill -f "scrcpy.*emulator-" 2>/dev/null || true
  if emu_running; then
    adb -e emu kill >/dev/null 2>&1 || true
    for _ in $(seq 1 30); do emu_running || break; sleep 1; done
    emu_running && pkill -f "qemu-system.*-avd $AVD_NAME" || true
    info "Emulador detenido."
  else info "No hay emulador corriendo."; fi
}

cmd_status() {
  echo "SDK:        $ANDROID_HOME $([ -d "$ANDROID_HOME/emulator" ] && echo '(ok)' || echo '(no instalado)')"
  echo "AVD:        $AVD_NAME $([ -d "$AVD_DIR" ] && echo "(Android API $(current_api))" || echo '(no existe)')"
  echo "Emulador:   $(emu_running && echo corriendo || echo detenido)"
  echo "Disco libre: $(free_gb) GB"
}

cmd_reset() {
  local mode="${1:-avd}"
  case "$mode" in
    avd)   # Borra datos y recrea el AVD con la configuración por defecto.
      confirm "Se borrarán TODOS los datos del emulador '$AVD_NAME' y se recreará. ¿Continuar?" || exit 0
      cmd_stop
      avdmanager delete avd -n "$AVD_NAME" >/dev/null 2>&1 || true
      rm -rf "$AVD_DIR" "$HOME/.android/avd/${AVD_NAME}.ini"
      cmd_install ;;
    data)  # Solo borra datos de usuario (como "factory reset"), conserva la configuración.
      confirm "Se borrarán los datos y snapshots de '$AVD_NAME'. ¿Continuar?" || exit 0
      cmd_stop
      rm -f "$AVD_DIR"/userdata-qemu.img* "$AVD_DIR"/sdcard.img* "$AVD_DIR"/cache.img*
      rm -rf "$AVD_DIR/snapshots"
      info "Datos borrados. El próximo 'start' será un arranque en frío." ;;
    full)  # Elimina todo: AVDs, SDK, ~/.android, PATH. (--brew desinstala también JDK y cmdline-tools)
      confirm "Se eliminará TODO (AVDs, SDK, ~/.android y PATH). ¿Continuar?" || exit 0
      cmd_stop
      pkill -f qemu-system 2>/dev/null || true
      adb kill-server 2>/dev/null || true
      rm -rf "$HOME/.android"
      for d in emulator platform-tools platforms system-images build-tools sources licenses .temp .downloadIntermediates; do
        rm -rf "${ANDROID_HOME:?}/$d"
      done
      if grep -qF "$MARK_BEGIN" "$ZSHRC" 2>/dev/null; then
        sed -i '' "/$MARK_BEGIN/,/$MARK_END/d" "$ZSHRC"
        info "PATH eliminado de $ZSHRC"
      fi
      if [ "${2:-}" = "--brew" ]; then
        brew uninstall --cask android-commandlinetools temurin || true
      fi
      info "Reset completo. Reinstala con: $0 install" ;;
    *) die "Uso: $0 reset [avd|data|full [--brew]]" ;;
  esac
}

cmd_help() {
  cat <<EOF
Uso: $0 [-y] <comando>

  install              Instala todo y crea el AVD '$AVD_NAME' (idempotente)
  start [args emulator] Arranca el emulador (desvinculado de la terminal)
  view                 Trae la ventana nativa al frente (si arrancó con VIEWER=scrcpy, abre/reabre scrcpy)
  stop                 Detiene el emulador
  type 'texto'         Escribe texto en el campo enfocado (para @ y símbolos)
  scroll up|down [n]   Hace scroll con un gesto limpio (sin la inercia doble del trackpad)
  status               Muestra el estado
  reset avd            Borra y recrea el AVD con la config por defecto (por defecto)
  reset data           Factory reset: borra datos/snapshots, conserva config
  reset full [--brew]  Elimina todo (AVDs, SDK, ~/.android, PATH); --brew desinstala JDK y cmdline-tools
  help                 Esta ayuda

Opciones: -y  no pedir confirmación
Variables: AVD_NAME DEVICE RAM_MB CORES DATA_SIZE API GPU_MODE GUEST_ANGLE VIEWER MIN_FREE_GB BOOT_TIMEOUT TS_GAIN
Ejemplo:   API=36 RAM_MB=4096 $0 install
EOF
}

# ---------- Main ----------
[ "${1:-}" = "-y" ] && { ASSUME_YES=1; shift; }
case "${1:-help}" in
  install) cmd_install ;;
  start)   shift; cmd_start "$@" ;;
  stop)    cmd_stop ;;
  view)    cmd_view ;;
  __view_loop) view_loop ;;   # interno: lo lanza cmd_view
  type)    shift; cmd_type "$@" ;;
  scroll)  shift; cmd_scroll "$@" ;;
  status)  cmd_status ;;
  reset)   shift; cmd_reset "$@" ;;
  help|-h|--help) cmd_help ;;
  *) cmd_help; exit 1 ;;
esac

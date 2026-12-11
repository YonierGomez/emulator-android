# Emulador de Android en macOS (Apple Silicon)

![CI](https://img.shields.io/github/actions/workflow/status/YonierGomez/emulator-android/ci.yml?branch=main&style=flat-square)
![License](https://img.shields.io/github/license/YonierGomez/emulator-android?style=flat-square)
![Last commit](https://img.shields.io/github/last-commit/YonierGomez/emulator-android?style=flat-square)

**English:** see [README.en.md](README.en.md).

Emulador oficial de Android (Android Emulator + imagen ARM64 con Google Play) usando
la aceleración nativa de macOS (Hypervisor.framework). Todo se gestiona con un único script:
`android-emulator.sh`.

## Requisitos

- Mac con Apple Silicon (M1 o superior). En Intel funciona, pero con imágenes lentas.
- [Homebrew](https://brew.sh)
- **25 GB libres** de disco como mínimo (la imagen ocupa ~4 GB y los datos del AVD 16 GB).
- 8 GB de RAM como mínimo. La configuración por defecto asigna 3 GB al invitado; el proceso del emulador llega a ocupar unos 6,5 GB en el Mac (RAM del invitado + memoria gráfica).

## Inicio rápido

```bash
cd ~/emulator-android
./android-emulator.sh install     # una sola vez
./android-emulator.sh start       # arranca el emulador
```

El primer arranque tarda unos minutos. Los siguientes son casi instantáneos (snapshot).
El emulador se lanza desvinculado de la terminal: sigue abierto aunque cierres la terminal. La ventana es la nativa del emulador, con `tools/trackpad-scroll` para que el scroll del trackpad funcione (ver más abajo). No se cierra cuando adb se cae. `./android-emulator.sh view` la trae al frente. Con `VIEWER=scrcpy` la ventana la muestra [scrcpy](https://github.com/Genymobile/scrcpy), vigilado: se cierra en cada caída de adb y se reabre sola en ~1 s. Si el emulador ya está corriendo, `start` y `view` usan el visor con el que arrancó; para cambiarlo, `stop` y arranca de nuevo con el otro `VIEWER`.

## Comandos

| Comando | Qué hace |
|---|---|
| `install` | Instala JDK, SDK, emulador y la imagen más reciente, y crea el AVD. Es idempotente. |
| `start [args]` | Arranca el emulador y espera a que Android termine de iniciar. |
| `view` | Trae la ventana nativa al frente y arranca el ayudante de scroll si no está corriendo. Si el emulador arrancó con `VIEWER=scrcpy`, abre scrcpy vigilado: si se corta la conexión adb, se reabre solo en ~1 s; si lo cierras tú, se queda cerrado y el emulador sigue vivo. |
| `stop` | Detiene el emulador. |
| `scroll up|down [n]` | Hace scroll con un gesto limpio, sin la inercia doble del trackpad. |
| `type 'texto'` | Escribe texto en el campo enfocado (útil para `@` y símbolos). |
| `status` | Muestra SDK, AVD, estado del emulador y disco libre. |
| `reset avd` | Borra el AVD y lo recrea con la configuración por defecto. |
| `reset data` | Factory reset: borra datos y snapshots, conserva la configuración. |
| `reset full [--brew]` | Elimina todo: AVDs, SDK, `~/.android` y el bloque de `PATH`. Con `--brew` desinstala también JDK y cmdline-tools. |
| `-y` | Antes del comando, para no pedir confirmación. Ejemplo: `./android-emulator.sh -y reset full` |

## Qué instala

- `temurin` (JDK) y `android-commandlinetools`, con Homebrew.
- `platform-tools` (adb), `emulator`, `platforms;android-<API>` y `system-images;android-<API>;google_apis_playstore;arm64-v8a`.
- Por defecto `<API>` es la 36 (**Android 16**), que es la más fluida en Mac (~60 fps). Con `API=latest` usa la más reciente (hoy 37, Android 17, ~47 fps y requiere GuestAngle).
- Un AVD llamado `Pixel_36` (Pixel 9) con 3 GB de RAM, 4 núcleos, GPU `host` y 16 GB de datos.
- Un bloque marcado en `~/.zshrc` que añade `adb` y `emulator` al `PATH`. Abre una terminal nueva o ejecuta `source ~/.zshrc`.

El SDK queda en `/opt/homebrew/share/android-commandlinetools` y los AVD en `~/.android/avd`.

## Personalizar

Se hace con variables de entorno al instalar:

```bash
API=36 RAM_MB=4096 CORES=4 DATA_SIZE=8G ./android-emulator.sh install
```

| Variable | Por defecto | Descripción |
|---|---|---|
| `AVD_NAME` | `Pixel_36` | Nombre del AVD |
| `DEVICE` | `pixel_9` | Perfil de dispositivo (`avdmanager list device`) |
| `API` | `36` | Versión de Android: `36` (Android 16), `latest` (la más reciente) u otra |
| `RAM_MB` | `3072` | RAM del emulador |
| `CORES` | `4` | Núcleos de CPU |
| `DATA_SIZE` | `16G` | Tamaño de la partición de datos |
| `GPU_MODE` | `host` | `host`, `swiftshader_indirect`, etc. (`angle_indirect` corrompe el texto en Chrome, no usar) |
| `VIEWER` | `emulator` | `emulator` usa la ventana nativa, que no se cierra sola, junto con `tools/trackpad-scroll` (arregla su scroll del trackpad; ver abajo); `scrcpy` usa scrcpy (lo instala `install`); `auto` usa scrcpy si está instalado. Solo cuenta al arrancar el emulador. `TS_GAIN` (por defecto `1.0`) ajusta la velocidad del scroll de ese ayudante |
| `GUEST_ANGLE` | `auto` | `auto` lo activa solo en API ≥ 37 (necesario en Android 17 para que Google Play y WebView funcionen; es más lento). `1` fuerza, `0` desactiva |
| `MIN_FREE_GB` | `25` | Espacio libre mínimo exigido |
| `BOOT_TIMEOUT` | `600` | Segundos que `start` espera a que Android arranque. Si se pasa, abre la ventana igual |

Para cambiar algo de un AVD que ya existe, ejecuta `reset avd` con las variables nuevas.

## Resetear

Elige el nivel que necesites, de menos a más destructivo:

1. **El emulador va raro o quieres dejarlo como nuevo (conserva la config):**
   `./android-emulator.sh reset data`
2. **Quieres recrear el AVD con otra configuración:**
   `API=36 ./android-emulator.sh reset avd`
3. **Quieres dejar el Mac como si nunca lo hubieras instalado:**
   `./android-emulator.sh reset full --brew`
   (sin `--brew` conserva JDK y cmdline-tools, y reinstalar es más rápido).

Si el emulador queda corrupto, `reset data` suele bastar. Como último recurso, `reset full`
seguido de `install`.

## Problemas frecuentes

- **`Not enough space to create userdata partition`**: falta espacio. Libera disco o baja
  `DATA_SIZE` (por ejemplo `DATA_SIZE=4G`) y haz `reset avd`.
- **El emulador no arranca o se cierra**: mira el log en `/tmp/android-emulator.log`.
- **La ventana de scrcpy se cierra sola**: scrcpy muestra el video por la conexión adb y se cierra (código 2, `Device disconnected`) cuando adb la pierde (`adb` registra `connection terminated: read failed`). **La causa no se ha encontrado**: con gestos y ráfagas de scroll simulados no se reproduce, pero sí con un trackpad real. El vigilante de `view` lo reabre en ~1 s y anota en `/tmp/scrcpy.log`, en cada corte, el swap usado, la carga del Mac, la CPU del emulador y el último evento de adb. Si lo sufres, abre un issue con esas líneas.
- **Ventana nativa (la predeterminada)**: no se cierra sola porque no muestra nada por adb, pero por sí sola convierte cada evento del trackpad en un gesto táctil: al subir en el navegador recarga la página, la inercia de macOS empuja hasta el final y no hay scroll lateral. `start` y `view` lanzan por eso `tools/trackpad-scroll`: intercepta el scroll del trackpad sobre esa ventana y se lo entrega a Android como una **rueda real** (`input mouse scroll`, la misma entrada que usa scrcpy), con la inercia de macOS incluida, por una shell de adb que se mantiene abierta. Una rueda no es un dedo: no recarga la página al pasar el inicio y tiene scroll lateral. Si adb se cae, solo se pausa el scroll unos instantes y se reconecta solo; la ventana no se cierra. Hace falta `swiftc` (`xcode-select --install`) y dar permiso a la app de terminal en *Privacidad y seguridad → Device Control and Data Access* (Accesibilidad / Monitoreo de entrada). Medido con scroll simulado sobre una página de prueba: 144 pts de dedos mueven 148 px; subir y pasar el inicio no recarga (0 recargas); un gesto de 1,5 s con inercia mueve ~900 px; el lateral mueve 148 px y 1195 px con inercia. Si la velocidad no te convence, ajusta `TS_GAIN` (por ejemplo `TS_GAIN=1.5`). Log: `/tmp/trackpad-scroll.log`. Solo intercepta el scroll si la ventana del emulador es la que está delante bajo el puntero (una ventana del Mac encima del emulador recibe su propio scroll), decide al empezar cada gesto y mantiene la decisión durante su inercia (aunque el puntero salga de la ventana), y también reenvía la rueda de un ratón (un clic de rueda = un paso de rueda de Android). El scroll lateral sigue a los dedos en todas las apps: las apps nativas y Chrome leen el eje horizontal de la rueda con signos opuestos, así que el ayudante consulta cada medio segundo qué app está delante y ajusta el signo (`TS_WEB_PACKAGES` añade otras apps que se comporten como Chrome). Verificado con un trackpad real en los dos ejes, y con gestos simulados en Chrome, Play Store y la app Google Pixel Watch.
- **`Timeout esperando el arranque` tras `reset data`**: el primer arranque en frío tarda más de 4 minutos. La espera ahora es de 10 minutos (`BOOT_TIMEOUT`) y, si se pasa, la ventana se abre igual.
- **`device offline` al principio del log**: es normal durante el arranque.
- **Google Play o los servicios de Google se cierran solos**: Android 17 exige OpenGL ES 3.1 y el modo `host` de macOS solo ofrece 3.0, así que WebView falla (`gl_version_info.cc ... VERSION =` en `adb logcat -b crash`). Solo pasa en Android 17 (API 37). El script lo resuelve arrancando con `-gpu host -feature GuestAngle`; con Android 16 (el valor por defecto) no hace falta.
- **Chrome muestra la página en blanco o con el texto roto**: es el modo `-gpu angle_indirect`. Parece más rápido (17 ms frente a 21 ms por fotograma), pero corrompe el renderizado en Chrome. No lo uses.
- **No puedo escribir `@`**: usa `./android-emulator.sh type 'usuario@gmail.com'` con el cursor en el campo de texto.
- **Todo el Mac va extremadamente lento**: el emulador usa en el Mac su RAM más ~3,5 GB de memoria gráfica. Con 6 GB de RAM llegó a ocupar 14 GB y dejó el Mac en swap (7+ GB). Usa `RAM_MB=3072` o menos y cierra navegadores con muchas pestañas. Comprueba con `top -l 1 -o mem -n 5` o el Monitor de Actividad.
- **Todo va a tirones (scroll incluido)**: mira la memoria del Mac. Con 18 GB, varios navegadores y Xcode abiertos se midieron 6 GB de swap y ~6 GB de la memoria del emulador comprimida por macOS (`top -l 1 -o mem -stats command,mem,cmprs`): cada vez que Android toca esa memoria macOS tiene que descomprimirla. En esas condiciones Chrome dentro del emulador dibuja ~48 fps al hacer scroll, con el dedo o con la rueda. Cierra apps del Mac antes de subir `RAM_MB`, porque más RAM para el emulador aumenta la presión.
- **El scroll con el trackpad va loco (muy rápido, sigue solo, rebota, recarga la página)**: la ventana nativa está recibiendo el trackpad sin el ayudante, y lo convierte en gestos táctiles. Comprueba que corre (`pgrep -fl trackpad-scroll`; `./android-emulator.sh view` lo arranca) y que la app de terminal tiene el permiso de Accesibilidad / Monitoreo de entrada (si no, `/tmp/trackpad-scroll.log` lo dice). Otra opción es `VIEWER=scrcpy`, que también envía una rueda real.
- **Va lento**: usa Android 16 (~17 ms por fotograma, ~60 fps). En Android 17 con GuestAngle son ~21 ms (~47 fps). Bajar la resolución no lo mejora, porque el límite es la latencia gráfica. Lo que sí influye es la carga del Mac: con poca RAM libre (swap alto) o procesos al 100 % de CPU (antivirus corporativo, navegadores con muchas pestañas) el emulador se ralentiza. Revisa el Monitor de Actividad.
- **Aviso de que `sdkmanager` está obsoleto**: es solo un aviso, funciona igual.

## Configurar un Pixel Watch sin teléfono Android

La carpeta [`watch-bridge/`](watch-bridge/README.md) contiene un puente Bluetooth que permite configurar un
Google Pixel Watch 5 usando la app Google Pixel Watch dentro de este emulador. Ver su README.

Con Kiro: `kiro-cli chat --agent pixel-watch` desde la raíz del repositorio hace el proceso completo (agente en
`.kiro/agents/`, skill `pixel-watch-setup` en `.kiro/skills/`).

## ¿Se puede correr en Docker?

**En macOS, en la práctica no.** No es recomendable por estos motivos:

- Docker en Mac corre dentro de una VM Linux. El emulador necesita aceleración por hardware
  (KVM en Linux), y en Docker Desktop no está disponible para contenedores, así que
  iría **muy lento** (emulación pura por software).
- No hay aceleración de GPU en los contenedores de Docker en Mac, así que la interfaz
  sería lenta.
- Las imágenes tipo `budtmo/docker-android` son x86 y se emularían sobre ARM, todavía más lento.
- Redroid (Android en contenedor) necesita módulos del kernel (`binder`, `ashmem`) que la VM de
  Docker Desktop no incluye.

**Cuándo sí tiene sentido Docker:** en un servidor **Linux con KVM** (x86 o ARM), por ejemplo
para CI, tests automatizados o varias instancias headless. Allí se usan imágenes como
`budtmo/docker-android` o `redroid`, con `--device /dev/kvm`.

Para correrlo en tu Mac y que vaya fluido, usa el emulador nativo con este script.

## Contribuir, seguridad y licencia

- Guía para contribuir: [CONTRIBUTING.md](CONTRIBUTING.md). Código de conducta: [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md).
- Vulnerabilidades: [SECURITY.md](SECURITY.md) (no abras un issue público).
- Cambios entre versiones: [CHANGELOG.md](CHANGELOG.md).
- Licencia [MIT](LICENSE).

Este proyecto no está afiliado a Google. Android, Google Play, Pixel Watch y Wear OS son marcas de Google LLC.

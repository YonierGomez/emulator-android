# Notas del puente Pixel Watch 5 (emulador ↔ reloj real)

Arquitectura (inspirada en la documentación pública de `loewenmaehne/pixelwatch-bridge`; el código es propio):
app Pixel Watch (emulador) ⇄ netsim ⇄ `fake_watch.py` (Bumble) ⇄ [puente TCP] ⇄ app Swift en el Mac ⇄ Bluetooth del Mac ⇄ reloj real.

## Anuncio BLE del reloj real (`mac/watch-scan --google`, 2026-12-09)
Nombre `Pixel Watch 5 608X`, conectable, TX -7.
- Corto: mfr company 0x00E0 `08 00` + service-data 0xFE2C `4b f0 56` (Fast Pair, modelo 0x4BF056 = Pixel Watch 5)
- Largo: mfr company 0x00E0 `08 14 00 01 00 01 81 08 00 07 aa bb cc dd ee ff 00`
  (bytes 10..15 = aa bb cc dd ee ff → posible dirección BR/EDR del reloj real; ver notas del proyecto de referencia)

## Filtro de escaneo de la app (CDM association, visto en logcat)
BluetoothLeScanFilter: manufacturerId=224 (0x00E0), data[1] ∈ {0x13,0x14}, data[6] ∈ {0x80,0x81}, resto enmascarado.
Además usa Fast Pair (service data 0xFE2C / 0xFFF6).

## Hitos conseguidos (emulador Pixel_36, Android 16, emulador 37.3.10)
1. [x] La app lista el reloj falso "Pixel Watch 5 608X" (anuncio dividido: flags+mfr en ADV, nombre+FE2C en scan response; ≤31 bytes cada uno).
2. [x] Emparejamiento CLÁSICO (BR/EDR) completo: la app hace `createBond(transport=1)` → RNR → SSP con comparación numérica
       (código 0000xx), `fake_watch.py` lo confirma solo; el teléfono pide pulsar "Pair" (tools/drive_app.sh lo hace).
3. [x] SDP: la app consulta el servicio Wear OS `5E8945B0-9525-11E3-A5E2-0800200C9A66` y el reloj falso lo devuelve (RFCOMM canal 1).
4. [x] (RESUELTO) BLOQUEO: después del SDP el teléfono NO abre RFCOMM (L2CAP PSM 3). Log del teléfono: `OnConnectFail: Connection failed
       classic ... PAGE_TIMEOUT`, `btm_acl_removed: Unable to find active acl`, RFC_MX_EVENT_TIMEOUT. El teléfono cree que ya no
       tiene ACL y vuelve a "paginar", pero el controlador virtual aún mantiene el enlace (el reloj falso nunca recibe
       DISCONNECTION_COMPLETE; el enlace sigue hasta ~4 min).  Posible causa: desajuste de estado ACL en netsim 37.3.10 /
       Android 16. El proyecto de referencia usó emulador 36.2.11 + imagen Android 15 (API 35).
   → Siguiente prueba: imagen API 35 (descargando en /tmp/sdk35.log) y comparar.

## Trucos aprendidos
- Dirección: anunciar con `OwnAddressType.PUBLIC` (BR/EDR y BLE deben usar la misma dirección). La dirección pública la
  asigna el controlador de netsim (05:00:00:00:00:00, 0C:00:...): Bumble `Address()` solo fija la aleatoria.
- Estado residual rompe intentos (BTM_BUSY): antes de cada intento, `am force-stop` de la app y de
  com.android.companiondevicemanager, y apagar/encender Bluetooth (`cmd bluetooth_manager disable/enable`).
- El diálogo "Pair" caduca a los ~35 s: pulsarlo enseguida (tools/drive_app.sh).
- RNR (remote name request) funciona en netsim, aunque `request_remote_name` de Bumble expire por su cuenta.
- Capturas de lo que envía el teléfono por el canal Wear OS: `captures/` (pendiente de conseguir).

## Pendiente
- [ ] Desbloquear RFCOMM (probar API 35).
- [ ] App Swift en el Mac (IOBluetooth): conectar/emparejar con el reloj real, abrir RFCOMM Wear OS y retransmitir bytes.
      OJO (según el proyecto de referencia): macOS pide su propio diálogo de emparejamiento y hay que pulsar "Conectar".
- [ ] Proxy Flow15 (RFCOMM `6a1eafb1-61c0-42a0-8bb0-a336fb1c3f00`) para dar internet al reloj durante la configuración.
- [ ] El reloj real debe tener la dirección BR/EDR de netsim en el anuncio (el reloj falso debe copiar la carga útil real).


## ACTUALIZACIÓN 2026-12-09 21:30 — RFCOMM desbloqueado
Causa del bloqueo: el teléfono se quedaba en `CST_ORIG_W4_SEC_COMP` esperando ~35 s a que el enlace se cifrara.
Solución: el reloj falso inicia el cifrado él mismo justo después de emparejarse (`encrypt_soon`), además de:
 - `DeviceConfiguration(classic_enabled, le_enabled, le_simultaneous_enabled)` (dual-mode)
 - `JsonKeyStore("keys.json")` (conserva la clave de enlace)
 - sin Fast Pair (FE2C) en el anuncio
Resultado: `CANAL WEAR OS abierto (dlci=2)` y el teléfono envía 102 bytes (4 bytes de longitud big-endian + protobuf:
node id, nombre del dispositivo "Pixel_36", API, ids). Captura en `captures/wear_*.bin`.
Android 15 YA NO hace falta (se canceló la descarga).

## Ayudante del Mac (mac/WatchBridge.swift → watch-bridge)
- `watch-bridge name|probe|sdp <dir>` y `watch-bridge bridge <dir> <canal> <puerto>` (RFCOMM ⇄ TCP 127.0.0.1:<puerto>)
- `fake_watch.py --relay <puerto>` conecta por TCP a ese puerto y retransmite el canal Wear OS.
- Pendiente de confirmar con el reloj real: dirección BR/EDR (candidatas desde bytes 10..15 del anuncio:
  AA:BB:CC:DD:EE:FF o FF:EE:DD:CC:BB:AA) y canal RFCOMM (el proyecto de referencia vio canal 5).
- `remoteNameRequest` NO responde con el reloj en modo configuración; hay que intentar `openConnection` (macOS mostrará su
  diálogo de emparejamiento con código: pulsar «Conectar»).


## 2026-12-09 21:50 — primer contacto con el reloj real
- Dirección BR/EDR del reloj = bytes 10..15 del anuncio largo, en el MISMO orden: AA:BB:CC:DD:EE:FF (confirmado: conecta y macOS lo lista).
- macOS: `openConnection` empareja solo con diálogo+código; el reloj muestra el mismo código.
- Tras emparejar, el reloj muestra "teléfono + bolita" = espera que el teléfono abra el canal Wear OS.
  Si tarda demasiado (aquí, por pruebas mías) aparece "asegúrate de que estén cerca" + "Reset watch" → hay que restablecer.
- macOS responde SDP desde su caché (Handsfree/A2DP), no del reloj. L2CAP PSM 1 a mano falla con -536870212 (igual que en el
  proyecto de referencia); `bridge ... auto` reintenta y, si no, prueba canales 5,4,6,3,7,8,2,9,10.
- RFCOMM canal 5 no completó la apertura (probablemente enlace ya agotado o canal distinto).
- Olvidar el reloj en el Mac: `blueutil --unpair aa-bb-cc-dd-ee-ff` (instalado con brew).
- Orquestación: `tools/run_all.sh AA:BB:CC:DD:EE:FF` (reloj falso → ayudante Mac → app).

## 2026-12-09 22:00 — segunda ronda (tras reset)
- Emparejado OK de nuevo, pero ningún canal RFCOMM (5,4,6,3,7,8,2,9,10) respondió: ni error ni éxito (sin callback).
- El SDP/L2CAP manual se abrió tarde y el reloj lo cerró al instante (había 4 aperturas pendientes duplicadas).
- Cambio: `bridge <dir> auto <puerto>` ahora espera `isPaired()` y abre [5,4,6,3,7,2,8] EN PARALELO nada más emparejar.
- Si vuelve a fallar: la ventana tras emparejar es muy corta; el proyecto de referencia mantenía un canal SDP abierto como
  "sujeta-enlace" y fijaba el canal a mano. Alternativa: Android barato.

## 2026-12-10 — CONFIGURACIÓN COMPLETADA
Resultado: canal Wear OS abierto, miles de mensajes relé, y el setup recorre WatchConnection, FactoryResetProtection,
GoogleAccounts, TermsOfService hasta `ExitSetupStep`: `Exit setup status: Success`, estado del reloj `FINISHED`
(01:01:43). Unos 3 minutos desde el emparejamiento con el reloj falso hasta el final.

Lo aprendido en esta sesión:
- **Internet del reloj**: el Pixel Watch 5 nunca abrió canales Flow15/Flow hacia el Mac (vigilado 3,5 min con el
  espía de `watch-proxy`). Wear OS actual hace el proxy de red de forma transparente. Solución práctica:
  conectar el reloj a Wi-Fi desde su pantalla antes de emparejar. Así el GMS check-in ya no falla.
- **Estado viejo de GMS**: tras un intento fallido, `com.google.android.gms` conserva configuraciones
  `WearableConn` hacia relojes falsos anteriores y los hilos se pisan. `pm clear` de la app **y** de GMS.
- **Enlace viejo en el Mac**: tras `blueutil --unpair`, macOS puede seguir conectado al reloj sin emparejar.
  `watch-bridge` decía "ya conectado", nunca pedía emparejar y el SDP fallaba con -536870212.
  Arreglo en `connectBaseband`: si está conectado y no emparejado, cierra el enlace y reconecta.
  Si `openConnection` devuelve 0xe00002d6 (timeout), reiniciar el Bluetooth del Mac con `blueutil -p 0/1`.
- **Abrir el RFCOMM real antes de tiempo no sirve**: probado abrirlo nada más descubrir el canal. El reloj lo
  cierra a los ~0,5 s si nadie responde. Se mantiene la apertura perezosa (al llegar el TCP del reloj falso).
- **Emulador con Bluetooth atascado**: tras muchos intentos, la app se emparejaba con el reloj falso pero el
  RFCOMM se quedaba en `RFC_MX_STATE_IDLE` → `Socket connect stalled` cada 10 s y Bumble nunca recibía la
  conexión L2CAP. Ni `pm clear` ni reiniciar el emulador ni apagar/encender Bluetooth lo arreglaron.
  `android-emulator.sh -y reset data` sí. Hay que volver a iniciar sesión en Google e instalar la app;
  el APK queda guardado en `apk/` (no se sube al repo) para reinstalar con `adb install`.
- `fake_watch.py -v` (log detallado de Bumble) ahora va activado en `run_all.sh`: deja ver si la conexión
  L2CAP/RFCOMM del emulador llega al reloj falso o se pierde antes.

#!/usr/bin/env python3
"""Reloj falso: un "Pixel Watch 5" virtual dentro del Bluetooth del emulador (netsim).

La app Google Pixel Watch (en el emulador) lo ve como si fuera el reloj real. Esta es la
versión 1: se anuncia con los mismos datos que el reloj real y registra todo lo que la app
haga con él (conexiones, emparejamiento, canales RFCOMM), para ir iterando.

Uso (con el emulador corriendo):
    .venv/bin/python fake_watch.py --watch-address AA:BB:CC:DD:EE:FF [--name "Pixel Watch 5 608X"]
"""
import argparse
import asyncio
import logging
import os
import time

from bumble import rfcomm
from bumble.core import UUID, AdvertisingData, PhysicalTransport
from bumble.device import Device, DeviceConfiguration
from bumble.keys import JsonKeyStore
from bumble.hci import Address, OwnAddressType
from bumble.pairing import PairingConfig, PairingDelegate
from bumble.transport import open_transport

# El anuncio largo del reloj real se construye con watch_adv.mfr_for(<dirección BR/EDR del reloj>).
# La app filtra: byte1 == 0x14 y byte6 in (0x80, 0x81).
from watch_adv import GOOGLE_COMPANY_ID, mfr_for
FAST_PAIR_SERVICE = 0xFE2C
FAST_PAIR_MODEL = bytes.fromhex("4bf056")  # Pixel Watch 5

# Servicio RFCOMM que usa la pila Wear OS del teléfono para hablar con el reloj.
WEAR_OS_SERVICE_UUID = UUID("5E8945B0-9525-11E3-A5E2-0800200C9A66")
WEAR_OS_SDP_HANDLE = 0x00010001

log = logging.getLogger("fake_watch")


RELAY_PORT = None


def on_wear_dlc(dlc):
    """El teléfono abrió el canal Wear OS (el teléfono habla primero: 4 bytes de longitud + protobuf)."""
    log.info("CANAL WEAR OS abierto (dlc=%s)", dlc)
    os.makedirs("captures", exist_ok=True)
    path = f"captures/wear_{int(time.time())}.bin"
    capture = open(path, "ab")

    if RELAY_PORT is None:
        def sink(data: bytes):
            capture.write(data); capture.flush()
            log.info("◄ teléfono → reloj: %d bytes (guardado en %s) %s", len(data), path, data[:48].hex())
        dlc.sink = sink
        return
    asyncio.get_running_loop().create_task(relay(dlc, RELAY_PORT, capture))


async def relay(dlc, port, capture):
    """Un canal del teléfono = una sesión TCP con el ayudante del Mac (que tiene el canal RFCOMM al reloj real)."""
    try:
        reader, writer = await asyncio.open_connection("127.0.0.1", port)
    except OSError as e:
        log.warning("relé: el ayudante del Mac no responde en el puerto %d: %s", port, e)
        dlc.disconnect()
        return
    log.info("relé: conectado al ayudante del Mac (puerto %d)", port)

    def phone_to_watch(data: bytes):
        log.info("relé: teléfono → reloj %d bytes %s", len(data), data[:24].hex())
        capture.write(data); capture.flush()
        writer.write(data)

    dlc.sink = phone_to_watch                       # lo ya encolado se vuelca aquí
    dlc.on("close", lambda: (log.info("relé: el teléfono cerró el canal"), writer.close()))
    try:
        while data := await reader.read(65536):
            log.info("relé: reloj → teléfono %d bytes %s", len(data), data[:24].hex())
            dlc.write(data)
    except ConnectionError as e:
        log.info("relé: error del lado Mac: %r", e)
    finally:
        writer.close()
        log.info("relé: lado Mac cerrado")
        try:
            await dlc.disconnect()
        except Exception:  # noqa: BLE001
            pass


# Proxy de internet del teléfono para el reloj ("Flow15"): el reloj abre un canal hacia el Mac, el ayudante del
# Mac lo entrega por TCP (puerto del relé + 1) y aquí se abre el canal equivalente hacia la app del emulador.
FLOW15_UUID = UUID("6A1EAFB1-61C0-42A0-8BB0-A336FB1C3F00")
FLOW_UUID = UUID("FAFBDD20-83F0-4389-ADDF-917AC9DAE5B2")


class Phone:
    """Enlace del emulador con este reloj falso, guardado para la dirección reloj → teléfono."""
    connection = None   # conexión ACL BR/EDR
    multiplexer = None  # sesión RFCOMM que abrió el teléfono


phone = Phone()


async def open_dlc_to_phone(multiplexer, channel):
    """Abre un canal hacia el teléfono por el multiplexor que ÉL inició (Bumble solo abre desde el iniciador).
    Quien responde en el multiplexor debe poner a 1 el bit de dirección del DLCI y C/R=0 en la trama UIH."""
    responder = multiplexer.role == rfcomm.Multiplexer.Role.RESPONDER
    multiplexer.open_pn = rfcomm.RFCOMM_MCC_PN(
        dlci=(channel << 1) | (1 if responder else 0),
        cl=0xF0, priority=7, ack_timer=0,
        max_frame_size=rfcomm.RFCOMM_DEFAULT_MAX_FRAME_SIZE,
        max_retransmissions=0,
        initial_credits=rfcomm.RFCOMM_DEFAULT_INITIAL_CREDITS,
    )
    mcc = rfcomm.RFCOMM_Frame.make_mcc(mcc_type=rfcomm.MccType.PN, c_r=1, data=bytes(multiplexer.open_pn))
    multiplexer.open_result = asyncio.get_running_loop().create_future()
    multiplexer.change_state(rfcomm.Multiplexer.State.OPENING)
    multiplexer.send_frame(rfcomm.RFCOMM_Frame.uih(c_r=0 if responder else 1, dlci=0, information=mcc))
    return await asyncio.wait_for(multiplexer.open_result, timeout=10)


async def proxy_session(reader, writer, service_uuid=FLOW15_UUID, service_name="Flow15"):
    """Un canal Flow/Flow15 abierto por el reloj (entregado por el ayudante del Mac)."""
    log.info("proxy: el reloj abrió un canal %s hacia el proxy del teléfono", service_name)
    try:
        if phone.connection is None or phone.multiplexer is None:
            raise RuntimeError("el teléfono no está conectado")
        channel = await asyncio.wait_for(rfcomm.find_rfcomm_channel_with_uuid(phone.connection, service_uuid), 10)
        log.info("proxy: servicio %s del teléfono en RFCOMM canal %s", service_name, channel)
        if channel is None:
            raise RuntimeError(f"el teléfono no ofrece {service_name}")
        dlc = await open_dlc_to_phone(phone.multiplexer, channel)
    except Exception as e:  # noqa: BLE001
        log.warning("proxy: no se pudo llegar al proxy del teléfono: %r", e)
        writer.close()
        return
    log.info("proxy: canal abierto hacia el teléfono (%s)", dlc)
    counts = {"up": 0, "down": 0}

    def phone_to_watch(data: bytes):
        counts["down"] += len(data)
        writer.write(data)

    dlc.sink = phone_to_watch
    dlc.on("close", lambda: (log.info("proxy: el teléfono cerró el canal"), writer.close()))
    try:
        while data := await reader.read(65536):
            counts["up"] += len(data)
            if dlc.state == rfcomm.DLC.State.CONNECTED:
                dlc.write(data)
    except ConnectionError as e:
        log.info("proxy: error del lado Mac: %r", e)
    finally:
        writer.close()
        log.info("proxy: cerrado, %d bytes reloj→teléfono, %d bytes teléfono→reloj", counts["up"], counts["down"])
        if dlc.state == rfcomm.DLC.State.CONNECTED:
            try:
                await dlc.disconnect()
            except Exception:  # noqa: BLE001
                pass


class AutoConfirmDelegate(PairingDelegate):
    """Acepta automáticamente la comparación de códigos (equivale a pulsar 'Emparejar' en el reloj)."""

    def __init__(self):
        super().__init__(io_capability=PairingDelegate.IoCapability.DISPLAY_OUTPUT_AND_YES_NO_INPUT)

    async def compare_numbers(self, number, digits):
        log.info("CÓDIGO DE EMPAREJAMIENTO: %0*d  (aceptado automáticamente)", digits, number)
        return True

    async def confirm(self, auto=False):
        log.info("confirm(auto=%s) → sí", auto)
        return True


async def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--name", default="Pixel Watch 5 608X")
    ap.add_argument("--watch-address", default=None,
                    help="dirección BR/EDR del reloj REAL (AA:BB:CC:DD:EE:FF); se copia en el anuncio, como hace el reloj real")
    ap.add_argument("--mfr", default=None, help="datos del fabricante (hex, sin company id); por defecto se calculan de --watch-address")
    ap.add_argument("--address", default="B0:D5:FB:0A:3C:5E")
    ap.add_argument("--transport", default="android-netsim:name=fake-pixel-watch")
    ap.add_argument("--relay", type=int, help="puerto TCP del ayudante del Mac (relé del canal Wear OS)")
    ap.add_argument("-v", "--verbose", action="store_true")
    args = ap.parse_args()
    try:
        mfr_hex = args.mfr or (mfr_for(args.watch_address) if args.watch_address else mfr_for())
    except ValueError as e:
        ap.error(str(e))
    global RELAY_PORT
    RELAY_PORT = args.relay
    logging.basicConfig(level=logging.DEBUG if args.verbose else logging.INFO,
                        format="%(asctime)s %(levelname)-5s %(name)s: %(message)s")

    async with await open_transport(args.transport) as (hci_source, hci_sink):
        config = DeviceConfiguration(
            name=args.name,
            address=Address("F0:F1:F2:F3:F4:F5"),  # solo la usa BLE si cae a dirección aleatoria
            class_of_device=0x000704,              # Wearable / Wristwatch
            classic_enabled=True,
            le_enabled=True,
            le_simultaneous_enabled=True,          # dual-mode: el teléfono lo trata como BR/EDR + BLE
            io_capability=PairingDelegate.IoCapability.DISPLAY_OUTPUT_AND_YES_NO_INPUT,
        )
        device = Device.from_config_with_hci(config, hci_source, hci_sink)
        # Guarda las claves de enlace: sin ellas el reloj no puede autenticar cuando el teléfono reconecta.
        device.keystore = JsonKeyStore(filename="keys.json")
        device.pairing_config_factory = lambda connection: PairingConfig(
            sc=True, mitm=True, bonding=True, delegate=AutoConfirmDelegate()
        )

        mfr = GOOGLE_COMPANY_ID.to_bytes(2, "little") + bytes.fromhex(mfr_hex)
        device.advertising_data = bytes(AdvertisingData([
            (AdvertisingData.FLAGS, bytes([0x02])),  # LE General Discoverable
            (AdvertisingData.MANUFACTURER_SPECIFIC_DATA, mfr),
        ]))  # 3 + 21 = 24 bytes (límite 31)
        device.scan_response_data = bytes(AdvertisingData([
            (AdvertisingData.COMPLETE_LOCAL_NAME, args.name.encode()),
        ]))  # sin Fast Pair (FE2C): dispararía el flujo de Fast Pair de Google y estorbaría

        async def encrypt_soon(connection):
            """Tras el emparejamiento, cifra el enlace sin esperar al teléfono (si no, tarda ~35 s)."""
            for _ in range(40):
                await asyncio.sleep(0.25)
                if connection.is_encrypted:
                    return
                if device.keystore and await device.keystore.get(str(connection.peer_address)):
                    break
            try:
                await connection.encrypt()
                log.info("enlace cifrado por el reloj (is_encrypted=%s)", connection.is_encrypted)
            except Exception as e:  # noqa: BLE001
                log.warning("no se pudo cifrar desde el reloj: %r", e)

        @device.on("connection")
        def on_connection(connection):
            log.info("CONEXIÓN de %s (transporte=%s)", connection.peer_address, connection.transport)
            if connection.transport == PhysicalTransport.BR_EDR:
                phone.connection = connection
                asyncio.get_running_loop().create_task(encrypt_soon(connection))

            async def rearm():
                # Tras una conexión/desconexión el controlador virtual puede dejar de atender "page":
                # sin esto el teléfono recibe PAGE_TIMEOUT al reconectar el canal Wear OS.
                for _ in range(3):
                    try:
                        await device.set_connectable(True)
                        await device.set_discoverable(True)
                        log.info("rearmado: connectable+discoverable")
                        return
                    except Exception as e:  # noqa: BLE001
                        log.warning("rearmado falló: %r", e)
                        await asyncio.sleep(0.5)

            asyncio.get_running_loop().create_task(rearm())

            @connection.on("disconnection")
            def on_disc(reason):
                log.info("desconexión (motivo %s)", reason)
                if phone.connection is connection:
                    phone.connection = None; phone.multiplexer = None
                asyncio.get_running_loop().create_task(rearm())

            @connection.on("pairing")
            def on_pairing(keys):
                log.info("EMPAREJADO con %s", connection.peer_address)

            @connection.on("pairing_failure")
            def on_pairing_failure(reason):
                log.warning("emparejamiento FALLÓ: %s", reason)

        # Registro SDP + servidor RFCOMM para el servicio Wear OS
        rfcomm_server = rfcomm.Server(device)
        channel = rfcomm_server.listen(on_wear_dlc)

        def remember_mux(multiplexer):
            phone.multiplexer = multiplexer
            log.info("rfcomm: el teléfono inició una sesión RFCOMM")
        rfcomm_server.on(rfcomm.Server.EVENT_START, remember_mux)
        device.sdp_service_records = {
            WEAR_OS_SDP_HANDLE: rfcomm.make_service_sdp_records(WEAR_OS_SDP_HANDLE, channel, WEAR_OS_SERVICE_UUID)
        }
        log.info("Servicio Wear OS en RFCOMM canal %d", channel)

        await device.power_on()
        if RELAY_PORT:
            await asyncio.start_server(proxy_session, "127.0.0.1", RELAY_PORT + 1)
            await asyncio.start_server(lambda r, w: proxy_session(r, w, FLOW_UUID, "Flow"), "127.0.0.1", RELAY_PORT + 2)
            log.info("proxy: Flow15 en 127.0.0.1:%d, Flow en 127.0.0.1:%d", RELAY_PORT + 1, RELAY_PORT + 2)
        await device.set_discoverable(True)
        await device.set_connectable(True)
        # Dirección PÚBLICA: la app empareja por BR/EDR con la misma dirección que ve en BLE.
        await device.start_advertising(own_address_type=OwnAddressType.PUBLIC, auto_restart=True)
        log.info("Anunciando como %r (%s). company=0x%04X mfr=%s", args.name, args.address,
                 GOOGLE_COMPANY_ID, mfr_hex)
        await hci_source.terminated


if __name__ == "__main__":
    try:
        asyncio.run(main())
    except KeyboardInterrupt:
        pass

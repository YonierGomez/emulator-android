"""Prueba: ¿llega una conexión BR/EDR (clásica) de un chip a otro a través de netsim?"""
import asyncio, logging, sys
from bumble.device import Device
from bumble.hci import Address
from bumble.core import PhysicalTransport
from bumble.transport import open_transport

TARGET = sys.argv[1] if len(sys.argv) > 1 else "05:00:00:00:00:00"

async def main():
    logging.basicConfig(level=logging.INFO)
    async with await open_transport("android-netsim:name=probe") as (src, sink):
        dev = Device.with_hci("probe", Address("C0:C1:C2:C3:C4:C5"), src, sink)
        dev.classic_enabled = True
        await dev.power_on()
        print("mi dirección pública:", dev.public_address, flush=True)
        print("conectando (clásico) a", TARGET, flush=True)
        try:
            conn = await asyncio.wait_for(dev.connect(TARGET, transport=PhysicalTransport.BR_EDR), 15)
            print("CONECTADO:", conn, flush=True)
            await conn.disconnect()
        except Exception as e:
            print("FALLÓ:", type(e).__name__, e, flush=True)

asyncio.run(main())

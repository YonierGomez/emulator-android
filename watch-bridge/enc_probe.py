"""¿Cuánto tarda en cifrarse un enlace BR/EDR entre dos chips netsim? (sin el teléfono)"""
import asyncio, sys, time, logging
from bumble.device import Device, DeviceConfiguration
from bumble.hci import Address
from bumble.core import PhysicalTransport
from bumble.pairing import PairingConfig, PairingDelegate
from bumble.transport import open_transport

TARGET = sys.argv[1]
class D(PairingDelegate):
    def __init__(self): super().__init__(io_capability=PairingDelegate.IoCapability.DISPLAY_OUTPUT_AND_YES_NO_INPUT)
    async def compare_numbers(self, number, digits): print("código", number, flush=True); return True
    async def confirm(self, auto=False): return True

async def main():
    logging.basicConfig(level=logging.WARNING)
    async with await open_transport("android-netsim:name=encprobe") as (src, sink):
        cfg = DeviceConfiguration(name="probe", address=Address("C0:C1:C2:C3:C4:C9"), classic_enabled=True, le_enabled=True, le_simultaneous_enabled=True,
                                  io_capability=PairingDelegate.IoCapability.DISPLAY_OUTPUT_AND_YES_NO_INPUT)
        dev = Device.from_config_with_hci(cfg, src, sink)
        dev.pairing_config_factory = lambda c: PairingConfig(sc=True, mitm=True, bonding=True, delegate=D())
        await dev.power_on()
        t=time.time()
        conn = await dev.connect(TARGET, transport=PhysicalTransport.BR_EDR)
        print(f"conectado en {time.time()-t:.1f}s", flush=True)
        t=time.time(); await conn.authenticate(); print(f"autenticado en {time.time()-t:.1f}s", flush=True)
        t=time.time(); await conn.encrypt();      print(f"cifrado en {time.time()-t:.1f}s", flush=True)
        await conn.disconnect()
asyncio.run(main())

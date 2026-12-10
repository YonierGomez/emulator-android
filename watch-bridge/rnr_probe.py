import asyncio, sys
from bumble.device import Device
from bumble.hci import Address
from bumble.transport import open_transport
async def main():
    import logging; logging.basicConfig(level=logging.DEBUG, format='%(message)s')
    async with await open_transport("android-netsim:name=probe2") as (src, sink):
        dev = Device.with_hci("probe2", Address("C0:C1:C2:C3:C4:C6"), src, sink)
        dev.classic_enabled = True
        await dev.power_on()
        try:
            n = await asyncio.wait_for(dev.request_remote_name(Address(sys.argv[1])), 12)
            print("NOMBRE REMOTO:", n, flush=True)
        except Exception as e:
            print("FALLÓ:", type(e).__name__, e, flush=True)
asyncio.run(main())

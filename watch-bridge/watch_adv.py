"""Anuncio BLE del Pixel Watch 5, sin dependencias (para poder probarlo sin instalar Bumble).

El anuncio largo del reloj real (visto con `mac/watch-scan --google`) lleva, tras el company id de Google (0x00E0):

    08 14 00 01 00 01 81 08 00 07 | AA BB CC DD EE FF | 00
    '---------- cabecera --------'   '- BR/EDR del reloj -'  '-'

La app Google Pixel Watch filtra por la cabecera (byte 1 == 0x14 y byte 6 en 0x80/0x81). Los bytes 10 a 15 son la
dirección Bluetooth clásica del reloj real, en el mismo orden en que se escribe (AA:BB:CC:DD:EE:FF).
"""

GOOGLE_COMPANY_ID = 0x00E0
MFR_PREFIX = bytes.fromhex("08140001000181080007")
MFR_SUFFIX = bytes.fromhex("00")
NO_ADDRESS = "00:00:00:00:00:00"


def parse_address(address: str) -> bytes:
    """'AA:BB:CC:DD:EE:FF' (o con guiones) -> 6 bytes. ValueError si el formato es incorrecto."""
    parts = address.replace("-", ":").split(":")
    if len(parts) != 6 or any(len(p) != 2 for p in parts):
        raise ValueError(f"dirección Bluetooth inválida: {address!r} (formato AA:BB:CC:DD:EE:FF)")
    return bytes(int(p, 16) for p in parts)


def mfr_for(address: str = NO_ADDRESS) -> str:
    """Datos de fabricante (hex, sin company id) del anuncio largo para el reloj con esa dirección BR/EDR."""
    return (MFR_PREFIX + parse_address(address) + MFR_SUFFIX).hex()

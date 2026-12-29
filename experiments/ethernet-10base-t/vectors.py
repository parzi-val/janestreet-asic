import pathlib
import sys
import zlib

# Broadcast Ethernet II frame, local source, IPv4 EtherType and a minimum
# IPv4 header with no payload. Ethernet zero padding brings it to 60 bytes.
body = bytes.fromhex(
    "ffffffffffff 020000000001 0800"
    "450000140001000040018eb1c0000201c6336402"
).ljust(60, b"\0")
long_body = body[:14] + bytes((index * 73 + 39) % 256 for index in range(1500))

def save(name, payload):
    fcs = zlib.crc32(payload).to_bytes(4, "little")
    vector = b"\x55" * 7 + b"\xd5" + payload + fcs
    path = pathlib.Path(sys.argv[1]) / name
    path.write_text("".join(f"{value:02x}\n" for value in vector))

save("short.hex", body)
save("long.hex", long_body)

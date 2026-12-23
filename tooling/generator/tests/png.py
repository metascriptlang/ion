import struct
import zlib


def chunk(kind, body):
    return struct.pack(">I", len(body)) + kind + body + struct.pack(">I", zlib.crc32(kind + body))


def png(width, height, color_type=2, extra=b""):
    row = b"\0" + b"\x20" * (width * {2: 3, 6: 4}[color_type])
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, color_type, 0, 0, 0))
            + extra + chunk(b"IDAT", zlib.compress(row * height)) + chunk(b"IEND", b""))

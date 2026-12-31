#!/usr/bin/env python3
"""Generate a clean racing steering-wheel AppIcon.icns with zero third-party deps."""
import math
import os
import struct
import subprocess
import sys
import tempfile
import zlib


def write_png(path: str, size: int) -> None:
    raw = bytearray()
    cx = cy = size / 2.0
    for y in range(size):
        raw.append(0)
        for x in range(size):
            nx = abs(x - cx) / (size * 0.46)
            ny = abs(y - cy) / (size * 0.46)
            dist = (max(nx - 0.55, 0) ** 2 + max(ny - 0.55, 0) ** 2) ** 0.5
            if dist > 0.45:
                raw.extend((0, 0, 0, 0))
                continue
            t = (x + y) / (2.0 * size)
            r = int(255 - 15 * t)
            g = int(175 - 85 * t)
            b = int(30 + 60 * t)

            dx = (x - cx) / size
            dy = (y - cy) / size
            rad = math.hypot(dx, dy)
            # Steering wheel rim & spokes
            if 0.25 < rad < 0.34:
                r, g, b = (255, 65, 85) if (dy < -0.22 and abs(dx) < 0.05) else (255, 255, 255)
            elif rad <= 0.11:
                r, g, b = 30, 34, 48
            elif rad < 0.26 and ((abs(dy) < 0.045) or (dy > 0 and abs(dx) < 0.045)):
                r, g, b = 245, 248, 252
            raw.extend((r, g, b, 255))

    def chunk(tag: bytes, data: bytes) -> bytes:
        crc = zlib.crc32(tag + data) & 0xFFFFFFFF
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", crc)

    ihdr = struct.pack(">IIBBBBB", size, size, 8, 6, 0, 0, 0)
    png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", zlib.compress(bytes(raw), 9)) + chunk(b"IEND", b"")
    with open(path, "wb") as f:
        f.write(png)


def main(out_icns: str) -> None:
    sizes = [
        ("icon_16x16.png", 16), ("icon_16x16@2x.png", 32),
        ("icon_32x32.png", 32), ("icon_32x32@2x.png", 64),
        ("icon_128x128.png", 128), ("icon_128x128@2x.png", 256),
        ("icon_256x256.png", 256), ("icon_256x256@2x.png", 512),
        ("icon_512x512.png", 512), ("icon_512x512@2x.png", 1024),
    ]
    with tempfile.TemporaryDirectory() as td:
        iconset = os.path.join(td, "AppIcon.iconset")
        os.makedirs(iconset, exist_ok=True)
        for name, px in sizes:
            write_png(os.path.join(iconset, name), px)
        subprocess.run(["iconutil", "-c", "icns", iconset, "-o", out_icns], check=True)


if __name__ == "__main__":
    main(sys.argv[1])

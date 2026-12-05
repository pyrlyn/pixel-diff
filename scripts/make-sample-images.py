#!/usr/bin/env python3
"""Writes a pair of sample screenshots for trying pixeldiff (Python standard library only).

expected.png: a light card UI with a blue button and a green badge.
actual.png:   the same UI with the button recolored and the badge moved by (4, 2) px.

Usage: scripts/make-sample-images.py <output-dir> [--size WIDTHxHEIGHT]

With --size the layout is scaled to the requested size (the badge still moves by 4, 2 px);
scripts/bench.sh uses this for a 2560x1600 benchmark.
"""
import struct
import sys
import zlib
from pathlib import Path

BASE_WIDTH, BASE_HEIGHT = 400, 300
BACKGROUND = (245, 245, 247)
CARD = (255, 255, 255)
CARD_RECT = (20, 20, 360, 260)
TEXT_BAR = (60, 60, 67)
TEXT_BARS = [(40, 40, 200, 12), (40, 64, 140, 8)]
BUTTON_RECT = (40, 110, 120, 40)
BUTTON_EXPECTED = (0x33, 0x66, 0xFF)
BUTTON_ACTUAL = (0xFF, 0x2D, 0x55)
BADGE_RECT = (240, 180, 60, 40)
BADGE = (0x30, 0xD1, 0x58)
BADGE_SHIFT = (4, 2)
PNG_SIGNATURE = b"\x89PNG\r\n\x1a\n"
BIT_DEPTH = 8
COLOR_TYPE_RGB = 2


def scaled(rect, sx, sy):
    x, y, w, h = rect
    return (round(x * sx), round(y * sy), round(w * sx), round(h * sy))


def fill(pixels, width, rect, color):
    x, y, w, h = rect
    row = bytes(color) * w
    for yy in range(y, y + h):
        start = (yy * width + x) * len(color)
        pixels[start:start + len(row)] = row


def scene(width, height, button, badge_offset):
    sx, sy = width / BASE_WIDTH, height / BASE_HEIGHT
    pixels = bytearray(bytes(BACKGROUND) * (width * height))
    fill(pixels, width, scaled(CARD_RECT, sx, sy), CARD)
    for bar in TEXT_BARS:
        fill(pixels, width, scaled(bar, sx, sy), TEXT_BAR)
    fill(pixels, width, scaled(BUTTON_RECT, sx, sy), button)
    x, y, w, h = scaled(BADGE_RECT, sx, sy)
    fill(pixels, width, (x + badge_offset[0], y + badge_offset[1], w, h), BADGE)
    return pixels


def chunk(kind, body):
    return struct.pack(">I", len(body)) + kind + body + struct.pack(">I", zlib.crc32(kind + body))


def write_png(path, width, height, pixels):
    stride = width * len(BACKGROUND)
    raw = b"".join(b"\x00" + bytes(pixels[y * stride:(y + 1) * stride]) for y in range(height))
    header = struct.pack(">IIBBBBB", width, height, BIT_DEPTH, COLOR_TYPE_RGB, 0, 0, 0)
    data = PNG_SIGNATURE + chunk(b"IHDR", header) + chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b"")
    path.write_bytes(data)


def main():
    args = sys.argv[1:]
    width, height = BASE_WIDTH, BASE_HEIGHT
    if len(args) == 3 and args[1] == "--size":
        width, height = (int(v) for v in args[2].lower().split("x"))
        args = args[:1]
    if len(args) != 1:
        sys.exit(__doc__)
    out = Path(args[0])
    out.mkdir(parents=True, exist_ok=True)
    write_png(out / "expected.png", width, height, scene(width, height, BUTTON_EXPECTED, (0, 0)))
    write_png(out / "actual.png", width, height, scene(width, height, BUTTON_ACTUAL, BADGE_SHIFT))
    print(f"wrote {out / 'expected.png'} and {out / 'actual.png'}")


if __name__ == "__main__":
    main()

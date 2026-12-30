#!/usr/bin/env python3
"""Writes Navi/Media/*.tga from art/*.svg: 32-bit uncompressed, bottom-left origin, straight alpha.

art/diamond-glow.svg becomes Navi/Media/DiamondGlow.tga. art/fairy.svg, the addon's icon, has its own file already
and is skipped. Needs rsvg-convert and ImageMagick.
"""
import pathlib
import re
import struct
import subprocess

root = pathlib.Path(__file__).resolve().parent.parent
# tinted in the game: white wherever clear, so that filtering draws no dark fringe
PAINTED = {"badge", "tab", "leather", "diamond", "fairy-fly", "fairy-pin"}

for source in sorted((root / "art").glob("*.svg")):
    if source.stem == "fairy":
        continue
    head = source.read_text()[:400]
    width, height = (int(re.search(r'<svg[^>]* %s="(\d+)"' % side, head).group(1)) for side in ("width", "height"))
    assert width & (width - 1) == 0 and height & (height - 1) == 0, source.name
    png = subprocess.run(["rsvg-convert", str(source)], check=True, capture_output=True).stdout
    rgba = bytearray(subprocess.run(["magick", "png:-", "-depth", "8", "rgba:-"], input=png, check=True,
                                    capture_output=True).stdout)
    assert len(rgba) == width * height * 4, source.name
    for i in range(0, len(rgba), 4):
        if source.stem not in PAINTED:
            if source.stem != "tile" or rgba[i + 3] == 0:
                rgba[i:i + 3] = b"\xff\xff\xff"
        rgba[i], rgba[i + 2] = rgba[i + 2], rgba[i]
    rows = [bytes(rgba[y * width * 4:(y + 1) * width * 4]) for y in range(height)]
    name = "".join(part.capitalize() for part in source.stem.split("-"))
    header = struct.pack("<BBBHHBHHHHBB", 0, 0, 2, 0, 0, 0, 0, 0, width, height, 32, 8)
    (root / "Navi" / "Media" / (name + ".tga")).write_bytes(header + b"".join(reversed(rows)))

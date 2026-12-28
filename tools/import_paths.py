#!/usr/bin/env python3
"""Writes tools/paths.txt: the worn paths upstream's road data has not got, from the paint of an installed game's own
terrain, which it only reads.

Upstream knows a road by the textures that are only ever painted on roads. Stonetalon's one is also the bare ground on
its slopes, so upstream leaves it out and with it every road in the zone. Here the paint counts by how strong it is,
box by box, and only where it makes a long enough strip. Each box was looked at as a picture.

A line of tools/paths.txt is a map, a column of walking cells (world x / 7.96 yd, rounded down) and the cells of it
that are road (world y the same way). tools/import_engine.py makes them road.
"""

import argparse
import collections
import math
import struct
import sys
from pathlib import Path

sys.path.append(str(Path(__file__).resolve().parent))
from import_terrain import GAME, WDT, Casc, chunks  # noqa: E402

TILE = 1600 / 3
MID = 32 * TILE
CELL = TILE / 67
SAMPLES = 16  # a side of a terrain chunk: one every 4 texels
SAMPLE = TILE / 16 / SAMPLES
STONETALON = 188814
# map, the box's south, north, east and west edges, texture, how strong the paint has to be (of 255), the share of a
# cell it has to cover, and how long a strip has to be, in yards
BOXES = (
    (1, 1100, 1880, 700, 1320, STONETALON, 215, 0.12, 100),  # Windshear Crag to Sun Rock Retreat
    (1, 2230, 2500, 980, 1480, STONETALON, 100, 0.12, 100),  # up to Stonetalon Peak
    (1, 1850, 2260, 900, 1060, STONETALON, 170, 0.12, 60),  # Mirkfallon Lake
    (1, 590, 1240, 370, 760, STONETALON, 205, 0.12, 40),  # Webwinder Path
    (1, 90, 620, -120, 400, STONETALON, 100, 0.12, 80),  # Webwinder Path to the Barrens
    (1, 1440, 1570, 1080, 1440, STONETALON, 110, 0.12, 60),  # the way to the Charred Vale
    (1, 960, 1460, 1370, 1560, STONETALON, 110, 0.12, 60),
    (1, 1100, 1210, 730, 1410, STONETALON, 110, 0.12, 60),
)


def alpha(data, start, flags):
    """a layer's 64x64 weights"""
    if not flags & 0x200:
        return data[start:start + 4096]
    out, i = bytearray(), start
    while len(out) < 4096:
        count = data[i] & 127
        if data[i] & 128:
            out += bytes([data[i + 1]]) * count
            i += 2
        else:
            out += data[i + 1:i + 1 + count]
            i += 1 + count
    return bytes(out[:4096])


def painted(casc, files, box):
    """(row, column) of a sample, counted from the continent's north-west corner -> how strong the box's texture is"""
    low_x, high_x, low_y, high_y, texture = box
    out = collections.Counter()
    for index, file in files.items():
        row, column = divmod(index, 64)
        north, west = (32 - row) * TILE, (32 - column) * TILE
        if north < low_x or north - TILE > high_x or west < low_y or west - TILE > high_y:
            continue
        data, textures, chunk = casc.read(file), (), 0
        for tag, at, size in chunks(data):
            if tag == b"MDID":
                textures = struct.unpack_from(f"<{size // 4}I", data, at)
            elif tag == b"MCNK":
                layers, weights = [], 0
                for part, start, length in chunks(data, at, at + size):
                    if part == b"MCLY":
                        layers = [struct.unpack_from("<IIIi", data, start + 16 * i) for i in range(length // 16)]
                    elif part == b"MCAL":
                        weights = start
                r, c = divmod(chunk, 16)
                chunk += 1
                over = [alpha(data, weights + layer[2], layer[1]) for layer in layers[1:]]
                for p in range(SAMPLES):
                    for q in range(SAMPLES):
                        texel, shares = (p * 4 + 2) * 64 + q * 4 + 2, [255.0]
                        for one in over:
                            shares = [share * (255 - one[texel]) / 255 for share in shares] + [float(one[texel])]
                        for layer, share in zip(layers, shares):
                            if textures[layer[0]] == texture:
                                out[(row * 16 + r) * SAMPLES + p, (column * 16 + c) * SAMPLES + q] += share
    return out


def strips(cells, length):
    """the cells of those pieces that are as long as that, in yards"""
    left, kept = set(cells), set()
    while left:
        piece = [left.pop()]
        for x, y in piece:
            for near in [(x + i, y + j) for i in (-1, 0, 1) for j in (-1, 0, 1)]:
                if near in left:
                    left.remove(near)
                    piece.append(near)
        if max(max(axis) - min(axis) for axis in zip(*piece)) * CELL >= length:
            kept.update(piece)
    return kept


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("--game", default=GAME, help="the World of Warcraft folder")
    parser.add_argument("--out", default=Path(__file__).resolve().parent / "paths.txt", type=Path)
    args = parser.parse_args()
    casc, found = Casc(args.game), collections.defaultdict(set)
    for number, low_x, high_x, low_y, high_y, texture, strong, share, length in BOXES:
        wdt = casc.read(WDT[number])
        at = next(at for tag, at, _ in chunks(wdt) if tag == b"MAID")
        files = {i: struct.unpack_from("<I", wdt, at + i * 32 + 12)[0] for i in range(4096)}
        files = {i: file for i, file in files.items() if file}
        covered = collections.Counter()
        for (row, column), weight in painted(casc, files, (low_x, high_x, low_y, high_y, texture)).items():
            if weight >= strong:
                x, y = MID - (row + 0.5) * SAMPLE, MID - (column + 0.5) * SAMPLE
                covered[math.floor(x / CELL), math.floor(y / CELL)] += 1
        cells = [(x, y) for (x, y), n in covered.items()
                 if n >= share * 16 and low_x <= x * CELL <= high_x and low_y <= y * CELL <= high_y]
        for x, y in strips(cells, length):
            found[number, x].add(y)
    args.out.write_text(f"# Generated by tools/import_paths.py from game {casc.version}; do not edit.\n" + "".join(
        f"{number} {x} {' '.join(map(str, sorted(found[number, x])))}\n" for number, x in sorted(found)))
    print(sum(map(len, found.values())), "cells", file=sys.stderr)


if __name__ == "__main__":
    main()

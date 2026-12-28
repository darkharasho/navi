#!/usr/bin/env python3
"""Floors data made from made geometry by the importer's own sampling and packing, for tests/floors_spec.lua.

Writes Lua: NaviPathData.floors for map 0, and ground(name) -> terrain height of each shape. Shapes stand apart along
the y axis, each running north (+x) from x = -9000.
"""

import math
import sys
from pathlib import Path

sys.path.append(str(Path(__file__).resolve().parent.parent / "tools"))
import import_floors as floors  # noqa: E402

START = -9000


class Everywhere:
    """a walking map with a floor at every height asked about"""

    def get(self, cell, default=()):
        return [float(z) for z in range(-12, 60, 4)]


def quad(x0, x1, y, z0, z1, wide=8):
    """two triangles from x0 to x1 (yards north of START), wide yards across about y, rising from z0 to z1"""
    a, b = (START + x0, y - wide / 2, z0), (START + x1, y - wide / 2, z1)
    c, d = (START + x1, y + wide / 2, z1), (START + x0, y + wide / 2, z0)
    return [(a, b, c), (a, c, d)]


def profile(y, points, wide=8):
    return [t for (x0, z0), (x1, z1) in zip(points, points[1:]) for t in quad(x0, x1, y, z0, z1, wide)]


def spiral(y):
    """a turn and a half about (START + 30, y), 3 to 9 yards out, climbing 18 yards"""
    out = []
    for i in range(72):
        ring = []
        for k in (i, i + 1):
            angle, z = k * math.pi * 3 / 72, k * 18 / 72
            ring += [(START + 30 + r * math.cos(angle), y + r * math.sin(angle), z) for r in (3, 9)]
        a, b, c, d = ring
        out += [(a, b, d), (a, d, c)]
    return out


# name: y, the terrain there, triangles
SHAPES = {
    # up in three flights with landings between
    "stair": (100, 0, profile(100, [(20, 0), (32, 8), (38, 8), (50, 16), (56, 16), (66, 24), (90, 24)])),
    # a deck 8 yards over another, both reached by a ramp of their own
    "decks": (300, 0, profile(300, [(10, 0), (20, 4), (90, 4)])
              + profile(300, [(30, 12), (90, 12)]) + profile(300, [(20, 4), (30, 12)], 2)),
    "spiral": (500, 0, spiral(500)),
    # planks a yard and a half over water, from the shore
    "pier": (700, -1.5, profile(700, [(10, -1.5), (16, 3), (80, 3)], 5)),
    # a ramp that levels out at once, and one that starts at once
    "crest": (900, 0, profile(900, [(20, 0), (44, 16), (90, 16)])),
}


def main():
    records = {}
    for name, (y, ground, triangles) in SHAPES.items():
        points = [p for t in triangles for p in t]
        indices = [(i, i + 1, i + 2) for i in range(0, len(points), 3)]
        # up-facing whichever way round the corners were given
        for n, (i, j, k) in enumerate(indices):
            (ax, ay, _), (bx, by, _), (cx, cy, _) = points[i], points[j], points[k]
            if (bx - ax) * (cy - ay) - (cx - ax) * (by - ay) < 0:
                indices[n] = (i, k, j)
        for row in range(64):
            for column in range(64):
                found = {}
                north, west = floors.MID - row * floors.TILE, floors.MID - column * floors.TILE
                if not (north > START - 20 and north - floors.TILE < START + 100 and west > y - 20
                        and west - floors.TILE < y + 20):
                    continue
                floors.raster(points, indices, row, column, Everywhere(), 8, found)
                for point, values in found.items():
                    u, v = divmod(point, floors.POINTS)
                    values = floors.keep(values, ground, ground)
                    if values:
                        key = row * 16 + u // floors.CHUNK, column * 16 + v // floors.CHUNK
                        records.setdefault(key, {})[u % floors.CHUNK * floors.CHUNK + v % floors.CHUNK] = values
    records = {key: floors.pack(spots) for key, spots in records.items()}
    blocks = {}
    for row, column in records:
        top, left = row // 4 * 4, column // 4 * 4
        blocks[row // 4 * 256 + column // 4] = floors.block(
            [records.get((top + r, left + c)) for r in range(4) for c in range(4)])
    print("return {" + "".join(f'[{key}]="{value}",' for key, value in sorted(blocks.items())) + "}")


if __name__ == "__main__":
    main()

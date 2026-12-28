#!/usr/bin/env python3
"""The true floor along some walks, for tests/floors_spec.lua: from the game's own triangles, not from Navi's data.

Reads lines "name map z x y x y ..." and writes, for each, "name x y z" every tenth of a yard: the highest thing to
stand on, triangle or terrain, within a step of where one was, z to begin with.
"""

import math
import struct
import sys
from pathlib import Path

sys.path.append(str(Path(__file__).resolve().parent.parent / "tools"))
import import_floors as floors  # noqa: E402

EVERY = 0.1  # yards
STEP_UP = 0.8  # yards one can be taken up by at once
SLOPE = 1.25  # yards a yard the ground can be walked up: about 50 degrees
CELL = 4  # yards, of the lookup over the triangles
HOLE = floors.TILE / 128  # yards a side of a square a hole in the terrain is cut in
BODY = 0.3  # yards about a spot the character rests on, which the seams between triangles do not let through


def holes(data, row, column):
    """the squares of a tile, HOLE yards a side, where the terrain is left out for a way in"""
    for name, start, _ in floors.chunks(data):
        if name != b"MCNK":
            continue
        flags, x, y = struct.unpack_from("<III", data, start)
        if flags & 0x10000:
            bits = struct.unpack_from("<Q", data, start + 0x14)[0]
            cut = [(r, c) for r in range(8) for c in range(8) if bits >> (r * 8 + c) & 1]
        else:
            bits = struct.unpack_from("<H", data, start + 0x3C)[0]
            cut = [(r * 2 + a, c * 2 + b) for r in range(4) for c in range(4) if bits >> (r * 4 + c) & 1
                   for a in (0, 1) for b in (0, 1)]
        for r, c in cut:
            yield row * 128 + y * 8 + r, column * 128 + x * 8 + c


class World:
    """every triangle that can be stood on around some walks of one continent, props and all"""

    def __init__(self, casc, number, boxes):
        floors.BIG = 0
        files = floors.Files(casc.game, {})
        tiles = floors.gather(casc, files, floors.WDT[number])
        data = casc.read(floors.WDT[number])
        at = floors.named(data)[b"MAID"][0]
        wanted = {(row, column) for x0, x1, y0, y1 in boxes
                  for row in range(int((floors.MID - x1) / floors.TILE), int((floors.MID - x0) / floors.TILE) + 1)
                  for column in range(int((floors.MID - y1) / floors.TILE), int((floors.MID - y0) / floors.TILE) + 1)}
        self.grid, self.ground, self.holed, loaded, seen = {}, {}, set(), {}, set()
        for row, column in sorted(wanted):
            adt = struct.unpack_from("<I", data, at + (row * 64 + column) * 32)[0]
            if adt and files.find(casc, adt):
                tile = files.read(adt)
                self.ground[row, column] = floors.grounds(tile)[0]
                self.holed.update(holes(tile, row, column))
            for thing in tiles.get((row, column), ()):
                file, matrix, scale, origin, is_model = thing
                if (file, origin, matrix) in seen:
                    continue
                seen.add((file, origin, matrix))
                if file not in loaded:
                    loaded[file] = (floors.m2 if is_model else floors.group)(files, file)
                points, triangles = loaded[file]
                points = floors.move(points, matrix, scale, origin)
                for triangle in triangles:
                    self.add([points[i] for i in triangle], boxes)

    def add(self, corners, boxes):
        xs, ys = [p[0] for p in corners], [p[1] for p in corners]
        if not any(max(xs) >= x0 and min(xs) <= x1 and max(ys) >= y0 and min(ys) <= y1 for x0, x1, y0, y1 in boxes):
            return
        a, b, c = corners
        e, f = [b[i] - a[i] for i in range(3)], [c[i] - a[i] for i in range(3)]
        n = (e[1] * f[2] - e[2] * f[1], e[2] * f[0] - e[0] * f[2], e[0] * f[1] - e[1] * f[0])
        if n[2] <= 0 or n[2] < floors.UPRIGHT * math.sqrt(sum(v * v for v in n)):
            return
        for i in range(math.floor(min(xs) / CELL), math.floor(max(xs) / CELL) + 1):
            for j in range(math.floor(min(ys) / CELL), math.floor(max(ys) / CELL) + 1):
                self.grid.setdefault((i, j), []).append(corners)

    def terrain(self, x, y):
        if (int((floors.MID - x) / HOLE), int((floors.MID - y) / HOLE)) in self.holed:
            return None
        u, v = (floors.MID - x) / floors.TILE, (floors.MID - y) / floors.TILE
        found = self.ground.get((int(u), int(v)))
        if found:
            return floors.height(found, (u - int(u)) * floors.POINTS, (v - int(v)) * floors.POINTS)

    def over(self, x, y):
        out = []
        ground = self.terrain(x, y)
        if ground is not None:
            out.append(ground)
        for a, b, c in self.grid.get((math.floor(x / CELL), math.floor(y / CELL)), ()):
            area = (b[0] - a[0]) * (c[1] - a[1]) - (c[0] - a[0]) * (b[1] - a[1])
            if abs(area) < 1e-9:
                continue
            s = ((x - a[0]) * (c[1] - a[1]) - (c[0] - a[0]) * (y - a[1])) / area
            t = ((b[0] - a[0]) * (y - a[1]) - (x - a[0]) * (b[1] - a[1])) / area
            if s >= -1e-6 and t >= -1e-6 and s + t <= 1 + 1e-6:
                out.append(a[2] + s * (b[2] - a[2]) + t * (c[2] - a[2]))
        return out


def walk(world, z, points):
    for (x0, y0), (x1, y1) in zip(points, points[1:]):
        length = math.hypot(x1 - x0, y1 - y0)
        for k in range(int(length / EVERY)):
            x, y = x0 + (x1 - x0) * k * EVERY / length, y0 + (y1 - y0) * k * EVERY / length
            here = [h for dx, dy in ((0, 0), (BODY, 0), (-BODY, 0), (0, BODY), (0, -BODY))
                    for h in world.over(x + dx, y + dy)]
            ground = world.terrain(x, y)
            # terrain steeper than one can walk is a wall, a kerb of a triangle is a step
            under = [h for h in here if h <= z + STEP_UP and (ground is None or h != ground or h <= z + SLOPE * EVERY)]
            if under:
                z = max(under)
            yield x, y, z


def main():
    walks = []
    for line in sys.stdin if len(sys.argv) < 2 else open(sys.argv[1], encoding="ascii"):
        name, number, z, *rest = line.split()
        walks.append((name, int(number), float(z), [(float(x), float(y)) for x, y in zip(rest[::2], rest[1::2])]))
    casc = floors.Casc(floors.GAME)
    for number in sorted({w[1] for w in walks}):
        boxes = [(min(p[0] for p in w[3]) - 2, max(p[0] for p in w[3]) + 2,
                  min(p[1] for p in w[3]) - 2, max(p[1] for p in w[3]) + 2) for w in walks if w[1] == number]
        world = World(casc, number, boxes)
        for name, _, z, points in [w for w in walks if w[1] == number]:
            for x, y, height in walk(world, z, points):
                print(name, f"{x:.2f} {y:.2f} {height:.2f}")


if __name__ == "__main__":
    main()

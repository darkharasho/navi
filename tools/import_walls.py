#!/usr/bin/env python3
"""Writes Navi_Maps/Walls/ from the buildings and objects in an installed game's own files, which it only reads.

Everything it writes is generated: never edit it by hand, change this script and run it again.

For the ground about buildings it says where a wall, or anything else one cannot walk through, stands in the way of
somebody on foot. The world is cut into squares 1/512 of a tile wide, counted like the points of tools/import_floors.py;
what is kept is for somebody standing in the middle of one.

Layout: a chunk is 32x32 squares and 4x4 chunks make a block, keyed row * 256 + column. A block is base64 of zlib of: 16
offsets (uint32, 0 for a chunk with nothing in the way), then for each chunk the number of its storeys, and for each
storey, 4 yards of height, its number (int16) and half a byte a square, the first of two in the lower half. Its lowest
bit says that the nearest such thing is under 0.6 yards off, the next that one stands between the middle of the square
and that of the next to the east, the third the same for the one to the south. How near the squares about those are to
it is worked out by Navi/Walls.lua.
"""

import argparse
import base64
import math
import multiprocessing
import shutil
import struct
import sys
import zlib
from pathlib import Path

sys.path.append(str(Path(__file__).resolve().parent))
import import_floors as floors  # noqa: E402
from import_floors import CHUNK, MID, POINTS, SPACE, UPRIGHT, height, keep, move, raster  # noqa: E402
from import_terrain import FILE_BYTES, GAME, WDT  # noqa: E402

THING = 0.6  # yards across the collision mesh of the smallest thing walked round
STOREY = 4  # yards
ABOUT = 1  # chunks about a building that are looked at
NEAR = 0.6  # yards from a wall
REACH = 1.1  # yards from one at which there may be one before the next square
BODY = (0.6, 0.85, 1.3, 1.8)  # yards over the feet at which something is in the way
LEVEL = 0.25  # yards the floor beside one may differ by where what is only knee-high is kept clear of
RAIL, SHARP = 0.35, 0.25  # yards a floor is over what is on both sides of it to be a rail, and at least at one step
BESIDE = 1.5  # yards a floor may be from the walking map's height to be the one it has
HEAD = 2  # yards of room somebody needs over what they stand on
STEP = 1.5  # yards the floors of two squares next to each other may differ by
WALKED = 8  # yards the terrain may be from the walking map's height, as in Navi/Climb.lua
WAYS = ((0, 1), (1, 0))  # south, east
WORKERS = 1
ROOT = Path(__file__).resolve().parent.parent


def solid(points, triangles):
    """of some triangles, those too steep to stand on, once each"""
    out = {}
    for one, two, three in triangles:
        a, b, c = points[one], points[two], points[three]
        ex, ey, ez = b[0] - a[0], b[1] - a[1], b[2] - a[2]
        fx, fy, fz = c[0] - a[0], c[1] - a[1], c[2] - a[2]
        nx, ny, nz = ey * fz - ez * fy, ez * fx - ex * fz, ex * fy - ey * fx
        size = nx * nx + ny * ny + nz * nz
        if size > 1e-8 and nz * nz < UPRIGHT * UPRIGHT * size:
            out[tuple(sorted((a, b, c)))] = (a, b, c, (ex, ey, ez), (fx, fy, fz))
    return list(out.values())


def away(triangle, z, x, y):
    """yards, seen from above, from a spot to where a triangle is at height z"""
    ends = []
    for i in range(3):
        a, b = triangle[i], triangle[(i + 1) % 3]
        if (a[2] < z) != (b[2] < z):
            t = (z - a[2]) / (b[2] - a[2])
            ends.append((a[0] + t * (b[0] - a[0]) - x, a[1] + t * (b[1] - a[1]) - y))
    if len(ends) < 2:
        return math.inf
    (ax, ay), (bx, by) = ends
    dx, dy = bx - ax, by - ay
    long = dx * dx + dy * dy
    t = max(0, min(1, -(ax * dx + ay * dy) / long)) if long > 0 else 0
    return math.hypot(ax + t * dx, ay + t * dy)


def between(triangle, start, way):
    """whether a triangle is met on the straight from start along way"""
    a, _, _, e, f = triangle
    px, py, pz = way[1] * f[2] - way[2] * f[1], way[2] * f[0] - way[0] * f[2], way[0] * f[1] - way[1] * f[0]
    det = e[0] * px + e[1] * py + e[2] * pz
    if abs(det) < 1e-9:
        return False
    tx, ty, tz = start[0] - a[0], start[1] - a[1], start[2] - a[2]
    u = (tx * px + ty * py + tz * pz) / det
    if u < -1e-6 or u > 1 + 1e-6:
        return False
    qx, qy, qz = ty * e[2] - tz * e[1], tz * e[0] - tx * e[2], tx * e[1] - ty * e[0]
    v = (way[0] * qx + way[1] * qy + way[2] * qz) / det
    if v < -1e-6 or u + v > 1 + 1e-6:
        return False
    return 0 <= (f[0] * qx + f[1] * qy + f[2] * qz) / det <= 1


def marks(triangles, stand, row, column):
    """(square, height stood at) -> its byte, for squares of a tile. stand: square -> the heights one can stand at"""
    out, level = {}, {}
    top, left = MID - row * POINTS * SPACE, MID - column * POINTS * SPACE

    def beside(u, v, h):
        """the floor of another square that somebody at h goes on to"""
        if not (0 <= u < POINTS and 0 <= v < POINTS):
            return h
        near = min(stand.get(u * POINTS + v, ()), key=lambda other: abs(other - h), default=h)
        return near if abs(near - h) <= STEP else h

    def flat(square, u, v, h):
        if (square, h) not in level:
            level[square, h] = all(abs(beside(u + a, v + b, h) - h) <= LEVEL for a, b in ((0, 1), (1, 0), (0, -1), (-1, 0)))
        return level[square, h]

    reach = REACH
    for triangle in triangles:
        a, b, c = triangle[:3]
        bottom, high = min(a[2], b[2], c[2]), max(a[2], b[2], c[2])
        first = max(0, math.ceil((top - max(a[0], b[0], c[0]) - reach) / SPACE - 0.5))
        last = min(POINTS - 1, math.floor((top - min(a[0], b[0], c[0]) + reach) / SPACE - 0.5))
        west = max(0, math.ceil((left - max(a[1], b[1], c[1]) - reach) / SPACE - 0.5))
        east = min(POINTS - 1, math.floor((left - min(a[1], b[1], c[1]) + reach) / SPACE - 0.5))
        for u in range(first, last + 1):
            x = top - (u + 0.5) * SPACE
            for v in range(west, east + 1):
                square = u * POINTS + v
                for h in stand.get(square, ()):
                    if h + BODY[-1] + STEP < bottom or h + BODY[0] - STEP > high:
                        continue
                    y = left - (v + 0.5) * SPACE
                    mark = out.get((square, h), 0)
                    least = math.inf
                    for over in BODY[0 if flat(square, u, v, h) else 1:]:
                        if bottom < h + over <= high:
                            least = min(least, away(triangle, h + over, x, y))
                    if least < NEAR:
                        mark |= 1
                    if least < reach or bottom < h + BODY[-1] + STEP:
                        for bit, (down, over) in enumerate(WAYS):
                            if not mark & 2 << bit:
                                rise = beside(u + down, v + over, h) - h
                                way = (-down * SPACE, -over * SPACE, rise)
                                if any(between(triangle, (x, y, h + body), way) for body in BODY):
                                    mark |= 2 << bit
                    if mark:
                        out[square, h] = mark
    return out


def halves(squares):
    """two squares a byte"""
    return bytes(squares[i] | squares[i + 1] << 4 for i in range(0, len(squares), 2))


def work(job):
    """one tile -> its continent and its chunks' records, (row, column) -> bytes"""
    number, (row, column), adt, things, walked, size, game, where = job
    files = floors.Files(game, where)
    found, triangles, about, loaded = {}, [], set(), {}
    for file, matrix, scale, origin, is_model in things:
        if (file, is_model) not in loaded:
            loaded[file, is_model] = (floors.m2 if is_model else floors.group)(files, file)
        points, parts = loaded[file, is_model]
        points = move(points, matrix, scale, origin)
        if not parts:
            continue
        # as the floors are, but in the middle of the squares
        raster([(x + SPACE / 2, y + SPACE / 2, z) for x, y, z in points], parts, row, column, walked, size, found)
        triangles += solid(points, parts)
        if not is_model:
            used = {i for part in parts for i in part}
            xs, ys = [points[i][0] for i in used], [points[i][1] for i in used]
            side = CHUNK * SPACE
            about.update((r, c)
                         for r in range(int((MID - max(xs)) / side) - ABOUT, int((MID - min(xs)) / side) + ABOUT + 1)
                         for c in range(int((MID - max(ys)) / side) - ABOUT, int((MID - min(ys)) / side) + ABOUT + 1))
    about = {(r - row * 16, c - column * 16) for r, c in about if r // 16 == row and c // 16 == column}
    if not about:
        return number, {}
    tile = files.read(adt) if adt else b""
    dry, wet = floors.grounds(tile) if adt else ({}, {})
    cut = {(r, c) for r, c in floors.holes(tile) if not floors.flooded(dry, wet, r, c)} if adt else set()

    def ground(point):
        """the terrain in the middle of a square, and the water over it"""
        u, v = divmod(point, POINTS)
        if ((u * 2 + 1) * 64 // POINTS, (v * 2 + 1) * 64 // POINTS) in cut:
            return None, None
        return height(dry, u + 0.5, v + 0.5), height(wet, u + 0.5, v + 0.5)

    def near(point):
        """the heights the walking map has at and beside a square's cell"""
        u, v = divmod(point, POINTS)
        x, y = MID - (row * POINTS + u + 0.5) * SPACE, MID - (column * POINTS + v + 0.5) * SPACE
        gx, gy = math.floor(x / size), math.floor(y / size)
        return [z for a in (-1, 0, 1) for b in (-1, 0, 1) for z in walked.get((gx + a, gy + b), ())]

    # of the floors, those somebody gets to: roofs and beams have as many walls about them as the streets
    spots, seeds = {}, []
    for point, values in found.items():
        values = keep(values, *ground(point))
        if values:
            spots[point], others = values, near(point)
            seeds += [(point, z) for z in values if any(abs(z - other) <= floors.REACH for other in others)]
    stand = {}
    kept = floors.reached(floors.joined(spots, seeds), lambda point: ground(point)[1])
    for r, c in about:
        for u in range(r * CHUNK, (r + 1) * CHUNK):
            for v in range(c * CHUNK, (c + 1) * CHUNK):
                point = u * POINTS + v
                values = sorted(kept.get(point, ()))
                # what stands on the ground under a low bridge is not in the way of who walks over it
                values = [z for z in values if not any(0.3 < other - z < HEAD for other in values)]
                land, water = ground(point)
                if land is not None and water <= land + 0.05 and not any(
                        0.3 < z - land < HEAD for z in values) and any(abs(land - z) <= WALKED for z in near(point)):
                    values.append(land)
                if values:
                    stand[point] = values
    # the top of a rail or a low wall is no place to step on to: it falls off on both sides, and not bit by bit
    def off(point, a, b, h):
        """yards the floor of the square a, b further on is lower than h, and more than any where there is none"""
        u, v = divmod(point, POINTS)
        if not (0 <= u + a < POINTS and 0 <= v + b < POINTS):
            return 0
        about_it = [z for z in stand.get((u + a) * POINTS + v + b, ()) if abs(h - z) <= 2.5]
        return max(0, h - max(about_it)) if about_it else 9

    def rail(point, h):
        if h == ground(point)[0]:
            return False
        for a, b in ((0, 1), (1, 0), (1, 1), (1, -1)):
            sides = []
            for sign in (1, -1):
                near_by, far = off(point, a * sign, b * sign, h), 0
                if not (a and b):
                    far = off(point, 2 * a * sign, 2 * b * sign, h)
                sides.append(max(near_by, far) if max(near_by, far - near_by) >= SHARP else 0)
            if RAIL <= min(sides) <= 2:
                return True
        return False

    stand = {point: left for point, values in stand.items() if (left := [h for h in values if not rail(point, h)])}
    # a floor ends at a wall, often before the middle of the square the wall is in: that counts with the floor beside it
    more, beyond, floored = {}, set(), set(kept)
    for point in stand:
        u, v = divmod(point, POINTS)
        for a, b in ((-1, -1), (-1, 0), (-1, 1), (0, -1), (0, 1), (1, -1), (1, 0), (1, 1)):
            other = (u + a) * POINTS + v + b
            if 0 <= u + a < POINTS and 0 <= v + b < POINTS and ((u + a) // CHUNK, (v + b) // CHUNK) in about:
                for h in stand[point]:
                    if all(abs(h - z) > STEP for z in (*stand.get(other, ()), *more.get(other, ()))):
                        more.setdefault(other, []).append(h)
    for point, values in more.items():
        stand[point] = stand.get(point, []) + values
        if point not in floored:
            beyond.update((point, h) for h in values)
    storeys, chosen = {}, {}

    def shown(square, h):
        """whether it is this floor of a storey that is kept: one the walking map has, and of those the upper one"""
        one = square, math.floor(h / STOREY)
        if one not in chosen:
            here = [z for z in stand[square] if math.floor(z / STOREY) == one[1]]
            others = near(square) if len(here) > 1 else ()
            chosen[one] = max(here, key=lambda z: (z not in more.get(square, ()), any(abs(z - other) <= BESIDE for other in others), z))
        return h == chosen[one]

    for (square, h), mark in marks(triangles, stand, row, column).items():
        if (square, h) in beyond and mark < 2 or not shown(square, h):
            continue
        u, v = divmod(square, POINTS)
        one = storeys.setdefault((row * 16 + u // CHUNK, column * 16 + v // CHUNK), {}).setdefault(
            math.floor(h / STOREY), bytearray(CHUNK * CHUNK))
        at = u % CHUNK * CHUNK + v % CHUNK
        one[at] |= mark
    return number, {chunk: bytes([len(own)]) + b"".join(struct.pack("<h", s) + halves(own[s]) for s in sorted(own))
                    for chunk, own in storeys.items()}


def write(out, version, found):
    """the generated files, from continent -> block key -> packed block"""
    if out.exists():
        shutil.rmtree(out)
    out.mkdir(parents=True)
    scripts = []
    for number, blocks in found.items():
        lines, size, part, keys = [], 0, 0, sorted(blocks)
        for key in keys:
            lines.append(f'[{key}]="{blocks[key]}",\n')
            size += len(lines[-1])
            if size >= FILE_BYTES or key == keys[-1]:
                part += 1
                script = f"Walls{number}_{part:02d}.lua"
                (out / script).write_text(
                    f"-- Generated by tools/import_walls.py from game {version}; do not edit.\n"
                    "NaviPathData.walls = NaviPathData.walls or {}\n"
                    f"local t = NaviPathData.walls[{number}] or {{}}\n"
                    f"NaviPathData.walls[{number}] = t\n"
                    "for k, v in pairs({\n" + "".join(lines) + "}) do t[k] = v end\n", encoding="ascii")
                scripts.append(script)
                lines, size = [], 0
    (out / "Walls.xml").write_text(
        '<Ui xmlns="http://www.blizzard.com/wow/ui/">\n'
        + "".join(f'\t<Script file="{script}"/>\n' for script in scripts) + "</Ui>\n", encoding="ascii")


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("--game", default=GAME, help="the World of Warcraft folder")
    parser.add_argument("--out", default=ROOT / "Navi_Maps/Walls", type=Path)
    parser.add_argument("--only", action="append", metavar="MAP:ROW:COLUMN", help="just these tiles, to try it out")
    args = parser.parse_args()
    only = {tuple(int(v) for v in one.split(":")) for one in args.only or ()}
    floors.BIG = THING
    with multiprocessing.get_context("fork").Pool(WORKERS) as pool:
        version, todo, _ = floors.jobs(args.game, only)
        records = {number: {} for number in WDT}
        for done, (number, found) in enumerate(pool.imap_unordered(work, todo, 1)):
            records[number].update(found)
            if done % 50 == 0:
                print(f"{done} of {len(todo)} tiles", file=sys.stderr)
    write(args.out, version, {number: floors.blocked(found) for number, found in records.items()})
    total = sum(f.stat().st_size for f in args.out.iterdir())
    print(f"{total / 1e6:.1f} MB from game {version}", file=sys.stderr)


if __name__ == "__main__":
    main()

#!/usr/bin/env python3
"""Writes Navi_Maps/Floors/ from the buildings and objects in an installed game's own files, which it only reads.

Everything it writes is generated: never edit it by hand, change this script and run it again.

A floor is a surface of what the client collides with (buildings, their furnishings, and objects placed on the land)
that faces up and can be stood on. It is sampled on a lattice 1/512 of a tile apart, and kept where the walking map
(Navi_Maps/Nav) has a floor near it or it joins on to one that has, where it is not simply the terrain, and where there
is room over it.

Layout: a chunk is 32x32 points, counted south and east from the continent's north-west corner like the terrain's,
and 4x4 of them make a block, keyed row * 256 + column. A block is base64 of zlib of: 16 offsets (uint32, 0 for a
chunk with no floor), then for each chunk its number of layers, and for each layer 32 rows of 32 bits (which points
have a height, the west-most in the lowest bit) followed by those heights in tenths of a yard, each as the difference
from what the points before it predict, zigzagged into a byte, 255 meaning a uint16 follows.

Gaps.lua says where the terrain and the floors are not the whole truth. holes: the squares where the terrain is cut out
for a way in, a terrain cell each: a chunk's key is row * 1024 + column, and its 8 bytes are its rows of 8 cells, the
west-most in the lowest bit. unknown: the chunks about something whose model this install has not got, 16 bits a block,
so that a floor may be missing there.
"""

import argparse
import base64
import math
import multiprocessing
import re
import shutil
import struct
import sys
import zlib
from pathlib import Path

sys.path.append(str(Path(__file__).resolve().parent))
from import_terrain import FILE_BYTES, GAME, STEP, WDT, Casc, chunks, tile as ground_tile  # noqa: E402

MID = 32 * 1600 / 3
TILE = 1600 / 3
POINTS = 512  # lattice points a tile has on each side
SPACE = TILE / POINTS
CHUNK = 32  # points a side of a chunk
UPRIGHT = 0.64  # the upward part of a normal that can be stood on: about 50 degrees
REACH = 5  # yards a floor may be from a floor the walking map has at or beside its cell
FAR = 24  # the same for floors joined to one that near: a bridge the walking map's wide cells cut across
JOINED = 1.3  # yards neighbouring points of one floor differ by at most
MERGE = 0.5  # yards: surfaces this close are one
HEADROOM = 1.7  # yards of room a floor needs under the floor above
SAME = 0.15  # yards: a floor this near the terrain is the terrain
STAIR = 0.8  # yards one can step up from the terrain
SMALL = 150  # points: a floor smaller than this with no step up to it is a thing standing on the ground
STANDS = 5  # yards over the terrain at most that such a thing's top is
ABOUT = 20  # yards about a thing whose model is not stored here in which it may be a floor
BIG = 5  # yards across a model's collision mesh must be to be a floor and not a thing standing on one
WORKERS = 4
ROOT = Path(__file__).resolve().parent.parent


def named(data, start=0, end=None):
    return {name: (at, size) for name, at, size in chunks(data, start, end)}


def vectors(data, at, count):
    assert 0 <= at and at + 12 * count <= len(data), "vectors past the end"
    return [struct.unpack_from("<3f", data, at + 12 * i) for i in range(count)]


def m2(casc, file):
    """(vertices, triangles) of a model's collision mesh"""
    data = casc.read(file)
    if data[:4] == b"MD21":
        data = data[8:8 + struct.unpack_from("<I", data, 4)[0]]
    assert data[:4] == b"MD20"
    ni, oi, nv, ov = struct.unpack_from("<IIII", data, 0xD8)
    assert oi + 2 * ni <= len(data)
    index = struct.unpack_from(f"<{ni}H", data, oi)
    points = vectors(data, ov, nv)
    assert all(i < nv for i in index)
    return points, [index[i:i + 3] for i in range(0, ni - 2, 3)]


def group(casc, file):
    data = casc.read(file)
    at, size = named(data)[b"MOGP"]
    parts = named(data, at + 68, at + size)
    points = vectors(data, parts[b"MOVT"][0], parts[b"MOVT"][1] // 12) if b"MOVT" in parts else []
    if b"MOVI" in parts:
        p, n = parts[b"MOVI"]
        index = struct.unpack_from(f"<{n // 2}H", data, p)
    elif b"MOVX" in parts:
        p, n = parts[b"MOVX"]
        index = struct.unpack_from(f"<{n // 4}I", data, p)
    else:
        index = ()
    if b"MOPY" in parts:
        p, n = parts[b"MOPY"]
        flags = data[p:p + n:2]
    elif b"MPY2" in parts:
        p, n = parts[b"MPY2"]
        flags = data[p:p + n:4]
    else:
        flags = b""
    triangles = []
    for t, f in enumerate(flags[:len(index) // 3]):
        # what the client collides with: marked for collision, or drawn and not a detail
        if f & 0x08 or (f & 0x20 and not f & 0x04):
            tri = index[t * 3:t * 3 + 3]
            if all(i < len(points) for i in tri):
                triangles.append(tri)
    return points, triangles


def wmo(casc, file):
    """a building's root: its group files, doodad sets, doodads and bounds"""
    data = casc.read(file)
    parts = named(data)
    head = parts[b"MOHD"][0]
    groups = struct.unpack_from("<I", data, head + 4)[0]
    bounds = struct.unpack_from("<6f", data, head + 36)
    at, size = parts[b"GFID"]
    files = struct.unpack_from(f"<{min(groups, size // 4)}I", data, at)
    sets, doodads = [], []
    if b"MODS" in parts:
        at, size = parts[b"MODS"]
        sets = [struct.unpack_from("<II", data, at + i + 20) for i in range(0, size - 31, 32)]
    if b"MODI" in parts and b"MODD" in parts:
        at, size = parts[b"MODI"]
        ids = struct.unpack_from(f"<{size // 4}I", data, at)
        at, size = parts[b"MODD"]
        for i in range(0, size - 39, 40):
            name = struct.unpack_from("<I", data, at + i)[0] & 0xFFFFFF
            values = struct.unpack_from("<8f", data, at + i + 4)
            doodads.append((ids[name] if name < len(ids) else 0, values[:3], values[3:7], values[7]))
    return files, sets, doodads, bounds


def rotation(angles):
    """matrix that turns a placed object's own axes into the world's, from the three angles of a placement"""
    a, b, c = (math.radians(v) for v in angles)
    ca, sa, cb, sb, cc, sc = math.cos(a), math.sin(a), math.cos(b), math.sin(b), math.cos(c), math.sin(c)
    # Rz(b) Ry(a) Rx(c), then half a turn about the upright, which the file's axes are from the world's
    m = ((cb * ca, cb * sa * sc - sb * cc, cb * sa * cc + sb * sc),
         (sb * ca, sb * sa * sc + cb * cc, sb * sa * cc - cb * sc),
         (-sa, ca * sc, ca * cc))
    return (tuple(-v for v in m[0]), tuple(-v for v in m[1]), m[2])


def quaternion(q):
    x, y, z, w = q
    n = math.sqrt(x * x + y * y + z * z + w * w) or 1
    x, y, z, w = x / n, y / n, z / n, w / n
    return ((1 - 2 * (y * y + z * z), 2 * (x * y - z * w), 2 * (x * z + y * w)),
            (2 * (x * y + z * w), 1 - 2 * (x * x + z * z), 2 * (y * z - x * w)),
            (2 * (x * z - y * w), 2 * (y * z + x * w), 1 - 2 * (x * x + y * y)))


def move(points, matrix, scale, origin):
    (a, b, c), (d, e, f), (g, h, i) = matrix
    ox, oy, oz = origin
    return [(ox + scale * (a * x + b * y + c * z), oy + scale * (d * x + e * y + f * z),
             oz + scale * (g * x + h * y + i * z)) for x, y, z in points]


def world(position):
    """a placement's position in world x, y, z"""
    return MID - position[2], MID - position[0], position[1]


def placements(casc, wdt):
    """tile (row, column) -> the buildings and the objects placed on it, once each however many tiles list them"""
    data = casc.read(wdt)
    at, _ = named(data)[b"MAID"]
    buildings, objects = {}, {}
    for i in range(64 * 64):
        file = struct.unpack_from("<I", data, at + i * 32 + 4)[0]
        if not file or file not in casc.root:
            continue
        tile = casc.read(file)
        parts = named(tile)
        if b"MODF" in parts:
            at2, size = parts[b"MODF"]
            for p in range(at2, at2 + size - 63, 64):
                name, unique = struct.unpack_from("<II", tile, p)
                values = struct.unpack_from("<12f", tile, p + 8)
                flags, doodads, _, scale = struct.unpack_from("<4H", tile, p + 56)
                if flags & 0x8:
                    buildings[unique] = (name, values[:3], values[3:6], scale / 1024 if flags & 0x4 else 1, doodads,
                                         values[6:])
        if b"MDDF" in parts:
            at2, size = parts[b"MDDF"]
            for p in range(at2, at2 + size - 35, 36):
                name, unique = struct.unpack_from("<II", tile, p)
                values = struct.unpack_from("<6f", tile, p + 8)
                scale, flags = struct.unpack_from("<HH", tile, p + 32)
                if flags & 0x40:
                    objects[unique] = (name, values[:3], values[3:6], scale / 1024)
    return buildings, objects


def walking(path, number):
    """(x, y) of a walking cell -> its floors' heights, for one continent, from the walking map's own files"""
    b64 = {c: i for i, c in enumerate("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/")}
    texts = [f.read_text(encoding="utf-8") for f in sorted(path.glob(f"Nav{number}*.lua"))]
    meta = {name: int(value) for name, value in re.findall(r"^\t(cx0|cy0|ny|cells|zstep) = (-?\d+),", texts[0], re.M)}
    packed = {}
    for text in texts:
        for field, key, body in re.findall(r"^data\.packed\.(grid|height|floor)\[(\d+)\] = \{(.*)\}$", text, re.M):
            packed[field, int(key) - 1] = b"".join(
                zlib.decompress(base64.b64decode(part)) for part in re.findall(r'"([^"]*)"', body)).decode("latin1")
    size, step = meta["cells"], meta["zstep"]
    floors = {}

    def num(s, at, width):
        value = 0
        for c in s[at:at + width]:
            value = value * 64 + b64[c]
        return value

    for (field, k), s in sorted(packed.items()):
        if field != "grid":
            continue
        base_x = meta["cx0"] * size + k // meta["ny"] * size
        base_y = meta["cy0"] * size + k % meta["ny"] * size
        count = b64[s[0]]
        palette = [num(s, 1 + i * 2, 2) // 256 for i in range(count)]
        values, value, at = [], 0, 1 + count * 2
        while at < len(s):
            symbol = b64[s[at]]
            at += 1
            if symbol >= 48:
                values.extend([value] * (symbol - 47))
                continue
            if symbol == 47:
                value = num(s, at, 2) // 256
                at += 2
            else:
                value = palette[symbol]
            values.append(value)
        heights, at, repeat, delta, last = [None] * (size * size), 0, 0, 0, 0
        h = packed["height", k]
        for i, value in enumerate(values[:size * size]):
            if not value:
                continue
            guess = heights[i - 1] if i % size and heights[i - 1] is not None else None
            if guess is None and i >= size:
                guess = heights[i - size]
            if guess is None:
                guess = last
            if repeat:
                repeat -= 1
                v = guess + delta
            elif b64[h[at]] == 47:
                v, at = num(h, at + 1, 2) - 2048, at + 3
            else:
                delta, at = b64[h[at]] - 23, at + 1
                while at < len(h) and b64[h[at]] >= 48:
                    repeat, at = repeat + b64[h[at]] - 47, at + 1
                v = guess + delta
            heights[i] = last = v
        for i, v in enumerate(heights):
            if v is not None:
                floors.setdefault((base_x + i // size, base_y + i % size), []).append(v * step)
        s = packed.get(("floor", k))
        if not s:
            continue
        columns = s[0] == ":"
        total = num(s, 1 if columns else 0, 3)
        at = 4 + total * 4 if columns else 3
        cell, z = 0, 0
        raw = s.encode("latin1")
        for i in range(total):
            symbol = b64[s[at]]
            at += 1
            if symbol < 63:
                cell += symbol
            else:
                cell, at = cell + 63 + num(s, at, 3), at + 3
            if columns:
                z = (z + raw[4 + i + total] + 256 * raw[4 + i + 2 * total]) % 4096
                height = z - 2048
            else:
                height = num(s, at + 1, 2) - 2048
                at += 5
            floors.setdefault((base_x + cell // size, base_y + cell % size), []).append(height)  # these are in yards
    return floors, TILE / size


class Files:
    """Files of the game's storage by ID, from where each one lies: little to hand to a worker."""

    def __init__(self, game, where):
        self.game, self.where = Path(game), where

    def find(self, casc, file):
        """notes where a file lies; False when the storage has not got it"""
        if file not in self.where:
            key = casc.encoding.get(casc.root.get(file))
            if key is None or key[:9] not in casc.index:
                return False
            self.where[file] = casc.index[key[:9]]
        return True

    def read(self, file):
        archive, offset, size = self.where[file]
        with open(self.game / "Data/data" / f"data.{archive:03d}", "rb") as f:
            f.seek(offset + 30)
            return Casc.unpack(Casc, f.read(size - 30))


def bounds(points):
    return [(min(p[i] for p in points), max(p[i] for p in points)) for i in range(3)]


def gather(casc, files, wdt):
    """What stands on each tile, (row, column) -> (group or model file, matrix, scale, origin, whether a model), and the
    chunks within ABOUT of something that is not stored here"""
    buildings, objects = placements(casc, wdt)
    tiles, models, roots, missing, unknown = {}, {}, {}, set(), set()

    def absent(file, x, y):
        missing.add(file)
        unknown.update((int((MID - x + a) / SPACE) // CHUNK, int((MID - y + b) / SPACE) // CHUNK)
                       for a in (-ABOUT, 0, ABOUT) for b in (-ABOUT, 0, ABOUT))

    def model(file):
        if file not in models:
            models[file] = None
            if files.find(casc, file):
                points, triangles = m2(files, file)
                models[file] = bounds(points) if triangles else False
        return models[file]

    def corners(box, matrix, scale, origin):
        return bounds(move([(x, y, z) for x in box[0] for y in box[1] for z in box[2]], matrix, scale, origin))

    def place(box, what):
        (x0, x1), (y0, y1), _ = box
        for row in range(max(0, int((MID - x1) / TILE)), min(63, int((MID - x0) / TILE)) + 1):
            for column in range(max(0, int((MID - y1) / TILE)), min(63, int((MID - y0) / TILE)) + 1):
                tiles.setdefault((row, column), []).append(what)

    def thing(file, matrix, scale, origin):
        box = model(file)
        if box is None:
            absent(file, *origin[:2])
        elif box:
            if max(box[0][1] - box[0][0], box[1][1] - box[1][0]) * scale >= BIG:
                place(corners(box, matrix, scale, origin), (file, matrix, scale, origin, True))

    for unique in sorted(buildings):
        name, position, angles, scale, chosen, _ = buildings[unique]
        if name not in roots:
            roots[name] = None
            if files.find(casc, name):
                roots[name] = wmo(files, name)
        if not roots[name]:
            absent(name, *world(position)[:2])
            continue
        groups, sets, doodads, box = roots[name]
        matrix, origin = rotation(angles), world(position)
        for file in groups:
            if files.find(casc, file):
                data = files.read(file)
                at = named(data)[b"MOGP"][0]
                own = struct.unpack_from("<6f", data, at + 12)
                place(corners(((own[0], own[3]), (own[1], own[4]), (own[2], own[5])), matrix, scale, origin),
                      (file, matrix, scale, origin, False))
            else:
                absent(file, *origin[:2])
        for one in sorted({0, chosen}):
            if one >= len(sets):
                continue
            start, count = sets[one]
            for file, spot, turn, size in doodads[start:start + count]:
                if not file:
                    continue
                inner = quaternion(turn)
                both = tuple(tuple(sum(matrix[r][k] * inner[k][c] for k in range(3)) for c in range(3))
                             for r in range(3))
                thing(file, both, size * scale, move([spot], matrix, scale, origin)[0])
    for unique in sorted(objects):
        name, position, angles, scale = objects[unique]
        thing(name, rotation(angles), scale, world(position))
    if missing:
        print(f"{len(missing)} files are not stored here and were left out", file=sys.stderr)
    return tiles, unknown


def raster(points, triangles, row, column, floors, size, found):
    """Adds to found (point of the tile -> heights) what these triangles have to stand on."""
    top, left = row * POINTS, column * POINTS
    flat = [((MID - x) / SPACE - top, (MID - y) / SPACE - left, z) for x, y, z in points]
    for one, two, three in triangles:
        (ax, ay, az), (bx, by, bz), (cx, cy, cz) = points[one], points[two], points[three]
        ex, ey, ez, fx, fy, fz = bx - ax, by - ay, bz - az, cx - ax, cy - ay, cz - az
        nx, ny, nz = ey * fz - ez * fy, ez * fx - ex * fz, ex * fy - ey * fx
        if nz <= 0 or nz * nz < UPRIGHT * UPRIGHT * (nx * nx + ny * ny + nz * nz):
            continue
        (au, av, _), (bu, bv, _), (cu, cv, _) = flat[one], flat[two], flat[three]
        low, high = max(0, math.ceil(min(au, bu, cu) - 1e-6)), min(POINTS - 1, math.floor(max(au, bu, cu) + 1e-6))
        west, east = max(0, math.ceil(min(av, bv, cv) - 1e-6)), min(POINTS - 1, math.floor(max(av, bv, cv) + 1e-6))
        if low > high or west > east:
            continue
        area = (bu - au) * (cv - av) - (cu - au) * (bv - av)
        if abs(area) < 1e-9:
            continue
        under, over = min(az, bz, cz) - FAR, max(az, bz, cz) + FAR
        # nowhere near a floor the walking map has: a roof, or the inside of a rock
        if not any(under <= z <= over
                   for gx in range(math.floor((MID - (top + high) * SPACE) / size) - 1,
                                   math.floor((MID - (top + low) * SPACE) / size) + 2)
                   for gy in range(math.floor((MID - (left + east) * SPACE) / size) - 1,
                                   math.floor((MID - (left + west) * SPACE) / size) + 2)
                   for z in floors.get((gx, gy), ())):
            continue
        for u in range(low, high + 1):
            for v in range(west, east + 1):
                s = ((u - au) * (cv - av) - (cu - au) * (v - av)) / area
                t = ((bu - au) * (v - av) - (u - au) * (bv - av)) / area
                if s >= -1e-6 and t >= -1e-6 and s + t <= 1 + 1e-6:
                    found.setdefault(u * POINTS + v, []).append(az + s * ez + t * fz)


def holes(data):
    """the squares of a tile, a terrain cell each, where the terrain is left out for a way in"""
    for name, start, _ in chunks(data):
        if name != b"MCNK":
            continue
        flags, column, row = struct.unpack_from("<III", data, start)
        if flags & 0x10000:
            bits = struct.unpack_from("<Q", data, start + 0x14)[0]
            cut = [(r, c) for r in range(8) for c in range(8) if bits >> (r * 8 + c) & 1]
        else:
            bits = struct.unpack_from("<H", data, start + 0x3C)[0]
            cut = [(r * 2 + a, c * 2 + b) for r in range(4) for c in range(4) if bits >> (r * 4 + c) & 1
                   for a in (0, 1) for b in (0, 1)]
        for r, c in cut:
            yield row * 8 + r, column * 8 + c


def flooded(dry, wet, r, c):
    """whether a square of a tile has water over its middle: there one swims, hole or not"""
    chunk, middle = (r // 8, c // 8), r % 8 * 17 + c % 8 + 9
    return chunk in dry and wet[chunk][middle] > dry[chunk][middle] + 0.05


def grounds(data):
    """the terrain of a tile without and with its water, as the terrain import reads it"""
    wet = ground_tile(data)
    dry = {}
    for name, start, size in chunks(data):
        if name == b"MCNK":
            column, row = struct.unpack_from("<II", data, start + 4)
            base = struct.unpack_from("<f", data, start + 0x70)[0]
            for part, at, _ in chunks(data, start + 128, start + size):
                if part == b"MCVT":
                    dry[row, column] = [base + h for h in struct.unpack_from("<145f", data, at)]
                    break
    return dry, wet


def height(found, u, v):
    """the terrain at point u, v of a tile, as Terrain.Height has it"""
    i, j = u * 128 / POINTS, v * 128 / POINTS  # cells
    heights = found.get((int(i) // 8, int(j) // 8))
    if not heights:
        return None
    r, c = int(i) % 8, int(j) % 8
    south, east = i - int(i), j - int(j)
    corner = r * 17 + c
    a, b, d, e, m = (round(heights[corner + k] / STEP) for k in (0, 1, 17, 18, 9))
    if south <= east:
        if south <= 1 - east:
            h = a + (b - a) * east + (2 * m - a - b) * south
        else:
            h = b + (e - b) * south + (2 * m - b - e) * (1 - east)
    elif south <= 1 - east:
        h = a + (d - a) * south + (2 * m - a - d) * east
    else:
        h = d + (e - d) * east + (2 * m - d - e) * (1 - south)
    return h * STEP


def keep(values, dry, wet):
    """the floors at a point, lowest first, from all the surfaces over it and the terrain there"""
    values.sort(reverse=True)
    out, above = [], None
    for z in values:
        if above is not None and above - z < HEADROOM:
            if above - z > MERGE:
                above = z  # no room to stand, and in the way of what is under it
            continue
        above = z
        if dry is not None:
            if abs(z - wet) < SAME or abs(z - dry) < SAME:
                continue
            if wet > dry + 0.05 and dry - 1 < z < wet:
                continue  # under water, where one swims
        out.append(z)
    out.reverse()
    return out


def pack(spots):
    """spots: point of a chunk -> floors, lowest first"""
    layers = max(len(z) for z in spots.values())
    out = bytearray([min(layers, 255)])
    last = 0
    for layer in range(min(layers, 255)):
        units = {p: round(z[layer] / STEP) for p, z in spots.items() if layer < len(z)}
        for r in range(CHUNK):
            out.extend(struct.pack("<I", sum(1 << c for c in range(CHUNK) if r * CHUNK + c in units)))
        for p in sorted(units):
            r, c = divmod(p, CHUNK)
            west = units.get(p - 1) if c else None
            north = units.get(p - CHUNK) if r else None
            both = units.get(p - CHUNK - 1) if r and c else None
            if west is not None and north is not None and both is not None:
                guess = west + north - both
            elif west is not None:
                guess = west
            elif north is not None:
                guess = north
            else:
                guess = last
            last = units[p]
            difference = last - guess
            value = difference * 2 if difference >= 0 else -difference * 2 - 1
            if value < 255:
                out.append(value)
            else:
                out.append(255)
                out.extend(struct.pack("<H", value))
    return bytes(out)


def work(job):
    """one tile -> its continent, its chunk records and the holes in its chunks' terrain, both (row, column) -> bytes"""
    number, (row, column), adt, things, floors, size, game, where = job
    files = Files(game, where)
    found, loaded = {}, {}
    for file, matrix, scale, origin, is_model in things:
        if (file, is_model) not in loaded:
            loaded[file, is_model] = (m2 if is_model else group)(files, file)
        points, triangles = loaded[file, is_model]
        raster(move(points, matrix, scale, origin), triangles, row, column, floors, size, found)
    tile = files.read(adt) if adt else b""
    dry, wet = grounds(tile) if adt else ({}, {})
    cut = {(r, c) for r, c in holes(tile) if not flooded(dry, wet, r, c)} if adt else set()
    spots, seeds = {}, []
    for point, values in found.items():
        u, v = divmod(point, POINTS)
        if (u * 128 // POINTS, v * 128 // POINTS) in cut:
            values = keep(values, None, None)
        else:
            values = keep(values, height(dry, u, v), height(wet, u, v))
        if not values:
            continue
        x, y = MID - (row * POINTS + u) * SPACE, MID - (column * POINTS + v) * SPACE
        gx, gy = math.floor(x / size), math.floor(y / size)
        near = [z for a in (-1, 0, 1) for b in (-1, 0, 1) for z in floors.get((gx + a, gy + b), ())]
        spots[point] = values
        seeds += [(point, z) for z in values if any(abs(z - other) <= REACH for other in near)]
    records = {}

    def ground(point):
        u, v = divmod(point, POINTS)
        return None if (u * 128 // POINTS, v * 128 // POINTS) in cut else height(wet, u, v)

    for point, values in filled(reached(joined(spots, seeds), ground)).items():
        u, v = divmod(point, POINTS)
        records.setdefault((u // CHUNK, v // CHUNK), {})[u % CHUNK * CHUNK + v % CHUNK] = sorted(values)
    ways = {}
    for r, c in cut:
        ways.setdefault((row * 16 + r // 8, column * 16 + c // 8), bytearray(8))[r % 8] |= 1 << c % 8
    return number, {(row * 16 + r, column * 16 + c): pack(one) for (r, c), one in records.items()}, ways


def joined(spots, seeds):
    """of the floors at the points of a tile, those there is a way onto: the seeds and all that join on to them"""
    out = {}
    for point, z in seeds:
        out.setdefault(point, set()).add(z)
    while seeds:
        point, z = seeds.pop()
        for other, inside in beside(point):
            for height in spots.get(other, ()) if inside else ():
                if abs(height - z) <= JOINED and height not in out.get(other, ()):
                    out.setdefault(other, set()).add(height)
                    seeds.append((other, height))
    return out


def beside(point):
    """the points next to one, and whether they are on its tile"""
    u, v = divmod(point, POINTS)
    return ((point - POINTS, u > 0), (point + POINTS, u < POINTS - 1), (point - 1, v > 0), (point + 1, v < POINTS - 1))


def reached(spots, ground):
    """the floors without the rocks, carts and the like that one walks round: small, and with no step up to them"""
    left = {(point, z) for point, values in spots.items() for z in values}
    while left:
        one = [left.pop()]
        keep_it = False
        for point, z in one:  # grows as it goes
            under = ground(point)
            keep_it = keep_it or under is None or not under <= z <= under + STANDS or z - under <= STAIR
            for other, inside in beside(point):
                if not inside:
                    keep_it = True  # the rest of it is on the next tile
                    continue
                around = [height for height in spots.get(other, ()) if abs(height - z) <= JOINED]
                for height in around:
                    if (other, height) in left:
                        left.remove((other, height))
                        one.append((other, height))
                if not around:
                    under = ground(other)
                    keep_it = keep_it or under is None or abs(z - under) <= STAIR
        if not keep_it and len(one) < SMALL:
            for point, z in one:
                spots[point].discard(z)
                if not spots[point]:
                    del spots[point]
    return spots


def filled(spots):
    """the floors with the points filled that the seams between triangles left out: a floor on both sides of one"""
    add = {}
    for point, values in spots.items():
        for step in (1, POINTS):
            middle, other = point + step, point + 2 * step
            if other not in spots or (step == 1 and point % POINTS > POINTS - 3):
                continue
            for z in values:
                for far in spots[other]:
                    height = (z + far) / 2
                    if abs(z - far) <= 2 * JOINED and all(abs(height - one) > MERGE + JOINED / 2
                                                          for one in spots.get(middle, ())):
                        add.setdefault(middle, {})[round(height)] = height
    for point, values in add.items():
        spots[point] = set(spots.get(point, ())) | set(values.values())
    return spots


def block(records):
    """records: the 16 chunk records of a block, row by row, None where there is no floor"""
    offsets, body = [], bytearray()
    for one in records:
        offsets.append(64 + len(body) if one else 0)
        body += one or b""
    return base64.b64encode(zlib.compress(struct.pack("<16I", *offsets) + bytes(body), 9)).decode("ascii")


def around(floors, size, row, column):
    """the walking floors at and beside one tile"""
    x, y = MID - row * TILE, MID - column * TILE
    return {(gx, gy): floors[gx, gy]
            for gx in range(math.floor((x - TILE) / size) - 2, math.floor(x / size) + 3)
            for gy in range(math.floor((y - TILE) / size) - 2, math.floor(y / size) + 3) if (gx, gy) in floors}


def jobs(game, only):
    """the game's version, what there is to do, a tile each, and continent -> chunks about what is not stored here"""
    casc = Casc(game)
    files = Files(game, {})
    out, unknown = [], {}
    for number, wdt in WDT.items():
        tiles, unknown[number] = gather(casc, files, wdt)
        data = casc.read(wdt)
        at, _ = named(data)[b"MAID"]
        floors, size = walking(ROOT / "Navi_Maps/Nav", number)
        for row, column in sorted(tiles):
            if only and (number, row, column) not in only:
                continue
            things = tiles[row, column]
            adt = struct.unpack_from("<I", data, at + (row * 64 + column) * 32)[0]
            adt = adt if adt and files.find(casc, adt) else None
            where = {file: files.where[file] for file in {one[0] for one in things} | {adt} if file}
            out.append((number, (row, column), adt, things, around(floors, size, row, column), size, game, where))
    # the busiest first, so that no worker is left with one of them at the end
    out.sort(key=lambda job: (-len(job[3]), job[0], job[1]))
    return casc.version, out, unknown


def blocked(records):
    """block key -> packed block"""
    blocks = {}
    for row, column in records:
        top, left = row // 4 * 4, column // 4 * 4
        key = row // 4 * 256 + column // 4
        if key not in blocks:
            blocks[key] = block([records.get((top + r, left + c)) for r in range(4) for c in range(4)])
    return blocks


def floors_of(game, only):
    """game version, continent -> block key -> packed block, continent -> (row, column) of a chunk -> its holes,
    and continent -> chunks about what is not stored here"""
    # the workers are forked before the game's lookup tables are read, so that they hold none of them
    with multiprocessing.get_context("fork").Pool(WORKERS) as pool:
        version, todo, unknown = jobs(game, only)
        records, ways = {number: {} for number in WDT}, {number: {} for number in WDT}
        for number, found, cut in pool.imap_unordered(work, todo, 1):
            records[number].update(found)
            ways[number].update(cut)
    for number, found in records.items():
        print(f"continent {number}: {len(found)} chunks, {len(ways[number])} with holes", file=sys.stderr)
    return version, {number: blocked(found) for number, found in records.items()}, ways, unknown


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("--game", default=GAME, help="the World of Warcraft folder")
    parser.add_argument("--out", default=ROOT / "Navi_Maps/Floors", type=Path)
    parser.add_argument("--only", action="append", metavar="MAP:ROW:COLUMN", help="just these tiles, to try it out")
    args = parser.parse_args()
    only = {tuple(int(v) for v in one.split(":")) for one in args.only or ()}
    version, found, ways, unknown = floors_of(args.game, only)
    out = args.out
    if out.exists():
        shutil.rmtree(out)
    out.mkdir(parents=True)
    with open(out / "Gaps.lua", "w", encoding="ascii") as file:
        file.write(f"-- Generated by tools/import_floors.py from game {version}; do not edit.\nNaviPathData.holes = {{\n")
        for number, cut in ways.items():
            file.write(f"[{number}]={{\n" + "".join(
                f'[{row * 1024 + column}]="{"".join(f"\\{b}" for b in cut[row, column])}",\n'
                for row, column in sorted(cut)) + "},\n")
        file.write("}\nNaviPathData.unknown = {\n")
        for number, lost in unknown.items():
            masks = {}
            for row, column in lost:
                key = row // 4 * 256 + column // 4
                masks[key] = masks.get(key, 0) | 1 << (row % 4 * 4 + column % 4)
            file.write(f"[{number}]={{" + "".join(f"[{key}]={masks[key]}," for key in sorted(masks)) + "},\n")
        file.write("}\n")
    scripts = ["Gaps.lua"]
    for number, blocks in found.items():
        lines, size, part = [], 0, 0
        keys = sorted(blocks)
        for index, key in enumerate(keys):
            lines.append(f'[{key}]="{blocks[key]}",\n')
            size += len(lines[-1])
            if size >= FILE_BYTES or index == len(keys) - 1:
                part += 1
                script = f"Floors{number}_{part:02d}.lua"
                (out / script).write_text(
                    f"-- Generated by tools/import_floors.py from game {version}; do not edit.\n"
                    "NaviPathData.floors = NaviPathData.floors or {}\n"
                    f"local t = NaviPathData.floors[{number}] or {{}}\n"
                    f"NaviPathData.floors[{number}] = t\n"
                    "for k, v in pairs({\n" + "".join(lines) + "}) do t[k] = v end\n", encoding="ascii")
                scripts.append(script)
                lines, size = [], 0
    (out / "Floors.xml").write_text(
        '<Ui xmlns="http://www.blizzard.com/wow/ui/">\n'
        + "".join(f'\t<Script file="{script}"/>\n' for script in scripts) + "</Ui>\n", encoding="ascii")
    total = sum(f.stat().st_size for f in out.iterdir())
    print(f"{total / 1e6:.1f} MB from game {version}", file=sys.stderr)


if __name__ == "__main__":
    main()

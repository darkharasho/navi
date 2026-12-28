#!/usr/bin/env python3
"""Writes Navi_Maps/Terrain/ from the ground heights in an installed game's own files, which it only reads.

Everything it writes is generated: never edit it by hand, change this script and run it again.

A height is the terrain, or SWIM yards under the water where that is higher: the level you stand or float at.
Buildings, bridges and caves are not terrain.

Layout: a tile (533.33 yd) has 16x16 chunks of 8x8 cells; a cell has its four corners and a middle point. Chunks are
counted south and east from the continent's north-west corner, and 4x4 of them make a block, keyed row * 256 + column.
A block is base64 of zlib of: 16 offsets (uint16, 0 for a chunk with no tile), then each chunk's 9x9 corners and
8x8 middles in tenths of a yard: the first as int16, the rest as differences from what their neighbours predict,
zigzagged into a byte, 255 meaning a uint16 follows.
"""

import argparse
import base64
import shutil
import struct
import sys
import zlib
from pathlib import Path

GAME = "/var/mnt/data/Games/World of Warcraft"
PRODUCT = "wowf"
WDT = {0: 775971, 1: 782779}  # file data IDs of azeroth.wdt and kalimdor.wdt
SWIM = 1.5  # yards under the surface a swimmer's feet are
STEP = 0.1  # yards
FILE_BYTES = 1_000_000
NO_NAME_HASH = 0x10000000
ENGLISH = 0x2


class Casc:
    """Just enough of the game's local storage to read a file by its ID."""

    def __init__(self, game):
        self.game = Path(game)
        lines = (self.game / ".build.info").read_text(encoding="utf-8").splitlines()
        names = [column.split("!")[0] for column in lines[0].split("|")]
        rows = [dict(zip(names, line.split("|"))) for line in lines[1:]]
        row = next(r for r in rows if r["Product"] == PRODUCT and r["Active"] == "1")
        self.version = row["Version"]
        key = row["Build Key"]
        config = {}
        for line in (self.game / "Data/config" / key[:2] / key[2:4] / key).read_text(encoding="utf-8").splitlines():
            if " = " in line:
                name, value = line.split(" = ", 1)
                config[name] = value.split()
        self.index = {}
        newest = {path.name[:2]: path for path in sorted((self.game / "Data/data").glob("*.idx"))}
        for path in newest.values():
            self.read_index(path.read_bytes())
        self.archives = {}
        self.encoding = self.read_encoding(self.unpack(self.raw(bytes.fromhex(config["encoding"][1]))))
        self.root = self.read_root(self.by_content(bytes.fromhex(config["root"][0])))

    def read_index(self, data):
        start = (8 + struct.unpack_from("<I", data, 0)[0] + 15) & ~15
        size = struct.unpack_from("<I", data, start)[0]
        for at in range(start + 8, start + 8 + size - 17, 18):
            high, low = data[at + 9], struct.unpack_from(">I", data, at + 10)[0]
            where = (high << 2 | low >> 30, low & 0x3FFFFFFF, struct.unpack_from("<I", data, at + 14)[0])
            self.index.setdefault(data[at:at + 9], where)

    def raw(self, key):
        archive, offset, size = self.index[key[:9]]
        if archive not in self.archives:
            self.archives[archive] = open(self.game / "Data/data" / f"data.{archive:03d}", "rb")
        self.archives[archive].seek(offset + 30)
        return self.archives[archive].read(size - 30)

    def unpack(self, data):
        assert data[:4] == b"BLTE", data[:4]
        header = struct.unpack_from(">I", data, 4)[0]
        if header == 0:
            return self.chunk(data[8:])
        at, out = header, []
        for i in range(int.from_bytes(data[9:12], "big")):
            size = struct.unpack_from(">I", data, 12 + i * 24)[0]
            out.append(self.chunk(data[at:at + size]))
            at += size
        return b"".join(out)

    @staticmethod
    def chunk(data):
        if data[:1] == b"N":
            return data[1:]
        if data[:1] == b"Z":
            return zlib.decompress(data[1:])
        raise ValueError(f"cannot read a {data[:1]!r} block")

    def by_content(self, key):
        return self.unpack(self.raw(self.encoding[key]))

    @staticmethod
    def read_encoding(data):
        assert data[:2] == b"EN"
        page = struct.unpack_from(">H", data, 5)[0] * 1024
        pages = struct.unpack_from(">I", data, 9)[0]
        start = 22 + struct.unpack_from(">I", data, 18)[0] + pages * 32
        keys = {}
        for i in range(pages):
            at, end = start + i * page, start + (i + 1) * page
            while at + 22 <= end and data[at]:
                keys[data[at + 6:at + 22]] = data[at + 22:at + 38]
                at += 22 + 16 * data[at]
        return keys

    @staticmethod
    def read_root(data):
        assert data[:4] == b"TSFM", data[:4]
        first, second = struct.unpack_from("<II", data, 4)
        at, version = (first, second) if first < 100 else (12, 0)
        files = {}
        while at + 12 <= len(data):
            if version == 2:
                count, locale, one, two, three = struct.unpack_from("<IIIIB", data, at)
                flags = one | two | three << 17
                at += 17
            else:
                count, flags, locale = struct.unpack_from("<III", data, at)
                at += 12
            gaps = struct.unpack_from(f"<{count}i", data, at)
            keys = at + 4 * count
            at = keys + 16 * count
            if not flags & NO_NAME_HASH:
                at += 8 * count
            file = -1
            for i, gap in enumerate(gaps):
                file += gap + 1
                if locale & ENGLISH and file not in files:
                    files[file] = data[keys + 16 * i:keys + 16 * i + 16]
        return files

    def read(self, file):
        return self.by_content(self.root[file])


def chunks(data, start=0, end=None):
    end = len(data) if end is None else end
    while start + 8 <= end:
        size = struct.unpack_from("<I", data, start + 4)[0]
        yield data[start:start + 4][::-1], start + 8, size
        start += 8 + size


def flood(data, start, size, heights, chunk):
    """Raises a chunk's heights to the swimming level where its water is deeper."""
    offset, layers, _ = struct.unpack_from("<III", data, start + chunk * 12)
    for layer in range(layers):
        at = start + offset + layer * 24
        low, high = struct.unpack_from("<ff", data, at + 4)
        x0, y0, width, height = struct.unpack_from("<BBBB", data, at + 12)
        bitmap, vertices = struct.unpack_from("<II", data, at + 16)
        surface = None
        count = (width + 1) * (height + 1)
        if vertices and vertices + 4 * count <= size:
            values = struct.unpack_from(f"<{count}f", data, start + vertices)
            if all(low - 1 <= v <= high + 1 for v in values):
                surface = values
        bits = (1 << width * height) - 1
        if bitmap:
            bits = int.from_bytes(data[start + bitmap:start + bitmap + (width * height + 7) // 8], "little")
        for r in range(height):
            for c in range(width):
                if not bits >> (r * width + c) & 1:
                    continue
                corners = [surface[(r + i) * (width + 1) + c + j] if surface else high for i in (0, 1) for j in (0, 1)]
                row, column = y0 + r, x0 + c
                points = [(row + i) * 17 + column + j for i in (0, 1) for j in (0, 1)] + [row * 17 + 9 + column]
                for point, level in zip(points, corners + [sum(corners) / 4]):
                    heights[point] = max(heights[point], level - SWIM)


def tile(data):
    """(row, column) of a chunk within its tile -> its 145 heights, rows of 9 corners and 8 middles in turn."""
    found, water = {}, None
    for name, start, size in chunks(data):
        if name == b"MH2O":
            water = (start, size)
        elif name == b"MCNK":
            column, row = struct.unpack_from("<II", data, start + 4)
            base = struct.unpack_from("<f", data, start + 0x70)[0]
            for part, at, _ in chunks(data, start + 128, start + size):
                if part == b"MCVT":
                    found[row, column] = [base + h for h in struct.unpack_from("<145f", data, at)]
                    break
    if water:
        for (row, column), heights in found.items():
            flood(data, *water, heights, row * 16 + column)
    return found


def record(heights):
    units = [round(h / STEP) for h in heights]
    out = bytearray(struct.pack("<h", units[0]))

    def put(difference):
        value = difference * 2 if difference >= 0 else -difference * 2 - 1
        if value < 255:
            out.append(value)
        else:
            out.append(255)
            out.extend(struct.pack("<H", value))

    for r in range(9):
        for c in range(9):
            i = r * 17 + c
            if i == 0:
                continue
            if r == 0:
                guess = units[i - 1]
            elif c == 0:
                guess = units[i - 17]
            else:
                guess = units[i - 1] + units[i - 17] - units[i - 18]
            put(units[i] - guess)
    for r in range(8):
        for c in range(8):
            i = r * 17 + c
            put(units[i + 9] - (units[i] + units[i + 1] + units[i + 17] + units[i + 18] + 2) // 4)
    return bytes(out)


def block(records):
    """records: the 16 chunk records of a block, row by row, None where there is no tile."""
    offsets, body = [], bytearray()
    for one in records:
        offsets.append(32 + len(body) if one else 0)
        body += one or b""
    return base64.b64encode(zlib.compress(struct.pack("<16H", *offsets) + bytes(body), 9)).decode("ascii")


def continent(casc, wdt):
    """block key -> packed block, for every chunk of a continent's tiles"""
    world = casc.read(wdt)
    records = {}
    for name, start, _ in chunks(world):
        if name != b"MAID":
            continue
        for i in range(64 * 64):
            file = struct.unpack_from("<I", world, start + i * 32)[0]
            if file and file in casc.root:
                for (row, column), heights in tile(casc.read(file)).items():
                    records[i // 64 * 16 + row, i % 64 * 16 + column] = record(heights)
    blocks = {}
    for row, column in records:
        top, left = row // 4 * 4, column // 4 * 4
        key = row // 4 * 256 + column // 4
        if key not in blocks:
            blocks[key] = block([records.get((top + r, left + c)) for r in range(4) for c in range(4)])
    print(f"{len(records)} chunks in {len(blocks)} blocks", file=sys.stderr)
    return blocks


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("--game", default=GAME, help="the World of Warcraft folder")
    args = parser.parse_args()
    casc = Casc(args.game)
    out = Path(__file__).resolve().parent.parent / "Navi_Maps/Terrain"
    if out.exists():
        shutil.rmtree(out)
    out.mkdir(parents=True)
    scripts = []
    for number, wdt in WDT.items():
        blocks = continent(casc, wdt)
        lines, size, part = [], 0, 0
        keys = sorted(blocks)
        for index, key in enumerate(keys):
            lines.append(f'[{key}]="{blocks[key]}",\n')
            size += len(lines[-1])
            if size >= FILE_BYTES or index == len(keys) - 1:
                part += 1
                script = f"Terrain{number}_{part:02d}.lua"
                (out / script).write_text(
                    f"-- Generated by tools/import_terrain.py from game {casc.version}; do not edit.\n"
                    "NaviPathData.terrain = NaviPathData.terrain or {}\n"
                    f"local t = NaviPathData.terrain[{number}] or {{}}\n"
                    f"NaviPathData.terrain[{number}] = t\n"
                    "for k, v in pairs({\n" + "".join(lines) + "}) do t[k] = v end\n", encoding="ascii")
                scripts.append(script)
                lines, size = [], 0
    (out / "Terrain.xml").write_text(
        '<Ui xmlns="http://www.blizzard.com/wow/ui/">\n'
        + "".join(f'\t<Script file="{script}"/>\n' for script in scripts) + "</Ui>\n", encoding="ascii")
    total = sum(f.stat().st_size for f in out.iterdir())
    print(f"{total / 1e6:.1f} MB from game {casc.version}", file=sys.stderr)


if __name__ == "__main__":
    main()

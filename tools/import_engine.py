#!/usr/bin/env python3
"""Imports Shortest Path Forever's planner and trip logic (GPL-3.0-or-later) from one pinned commit.

Everything it writes is generated: never edit it by hand, change this script and run it again.

The road data is not upstream's (see ROAD_PAINT), and neither are a few lines of its planner (see PATCHES). Baking the road edges from it takes about a minute and needs luajit
and tar; --no-bake leaves Navi_Maps/RoadEdges.lua alone.
"""

import argparse
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

REPO = "https://github.com/cjber/shortest-path-forever"
PIN = "7f1ae769716c79d08562c2b92cdee5d31dec1212"

ENGINE = "Navi/Engine/spf"
MAPS = "Navi_Maps"

CORE = ("Objectives", "Core", "Distance", "PortalProviders", "PlanContext", "Progress")
JOURNEY = ("JourneySteps", "Hazards", "JourneySearch", "JourneyWalks", "JourneyStopArea", "JourneyBearing",
           "Journey", "AvoidTransport", "Resume")
LEFT_DATA = ("RoadEdges", "Services", "Credits")

# Thin dirt roads cover only a part of a walking cell, so upstream's share-weighted cost barely prefers them. A cell
# painted at least this much counts as road in full, and fainter paint as none.
ROAD_PAINT = 0.12
ALPHABET = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
# Desolace's roads and its cracked ground share one texture, and no threshold keeps the one without the other, so the
# paint there stays as upstream has it. (map, zone)
UPSTREAM_PAINT = (1, 1443)
ZONE_SQUARE, TILE = 64, 1600 / 3  # yards: a square of Data/ZoneCells.lua, and of one walking map cluster

# Exact replacements in upstream's code, each of which must find its text once.
PATCHES = {
    "Routing/Path.lua": (
        # Planning prices walks with roads off: preferring roads changes which way a walk goes, never whether to walk,
        # and the bounds the planner prunes by stay as tight as with roads off.
        ("""-- Sliced A* and refinement share scratch trees; splitting adds hot-path calls and upvalues
local function run(map, from, to, waterCost, costOnly, hz, job)
\tif hz and hz.ConnectorWalk and hz.ConnectorWalk(from, to) then
\t\thz = nil
\tend
""", """-- The same hazards without the road preference, for what only asks what a walk costs.
local function Unroaded(hz)
\tif not (hz and hz.roads) then
\t\treturn hz
\tend
\thz.unroaded = hz.unroaded
\t\tor setmetatable({ roads = false, roadFactor = false, key = (hz.key:gsub(":roads:[^:]*", "")) }, { __index = hz })
\treturn hz.unroaded
end
Path.Unroaded = Unroaded
-- How many times the plain walk's length a walk along roads may be.
local ROAD_STRETCH = 1.6

-- Sliced A* and refinement share scratch trees; splitting adds hot-path calls and upvalues
local function run(map, from, to, waterCost, costOnly, hz, job)
\tif hz and hz.ConnectorWalk and hz.ConnectorWalk(from, to) then
\t\thz = nil
\tend
\tif costOnly then
\t\thz = Unroaded(hz)
\tend
"""),
        ("""local function runMany(map, from, targets, waterCost, reverse, job, hz)
""", """local function runMany(map, from, targets, waterCost, reverse, job, hz)
\thz = Unroaded(hz)
"""),
        # A yard off the road costs three, so an estimate of one a yard spreads the search over the whole region.
        ("""\t\t\treturn max(0, gap - margin) * lower
""", """\t\t\treturn max(0, gap - margin) * lower * (roadsOn and 2.5 or 1)
"""),
        # A road walk is only drawn while it is at most ROAD_STRETCH times the plain one, so nothing longer is searched.
        ("""\t\tlocal function relax(v, gv, rv, fromNode)
""", """\t\tlocal cap = job and job.cap
\t\tlocal function relax(v, gv, rv, fromNode)
\t\t\tif cap and rv + (v ~= GOAL and h(v) / 2.5 or 0) > cap then
\t\t\t\treturn
\t\t\tend
"""),
        ("""local function start(job)
""", """-- Whether the road walk meets a hostile town or a high zone that the plain walk keeps out of.
local function Strays(hz, road, plain)
\tlocal function met(points)
\t\tlocal at = { from = points[1], to = points[1] }
\t\treturn ns.Hazards and ns.Hazards.Notes(hz, at, points) or {}
\tend
\tlocal allowed = {}
\tfor _, note in ipairs(met(plain)) do
\t\tallowed[note] = true
\tend
\tfor _, note in ipairs(met(road)) do
\t\tif not allowed[note] then
\t\t\treturn true
\t\tend
\tend
\treturn false
end

-- Planning milliseconds a road walk may take before the plain one is kept.
Path.roadCPU = 1500

-- search, given up with job.gaveUp set once it has used that much. A search run at once has nothing counting.
local function Capped(job, search)
\tif not job.cpu then
\t\treturn search()
\tend
\tlocal limit, co = job.cpu + Path.roadCPU, coroutine.create(search)
\twhile true do
\t\tlocal ok, points, cost = coroutine.resume(co)
\t\tif not ok then
\t\t\terror(points, 0)
\t\tend
\t\tif coroutine.status(co) == "dead" then
\t\t\treturn points, cost
\t\tend
\t\tcoroutine.yield()
\t\tif job.cpu > limit then
\t\t\tjob.gaveUp = true
\t\t\treturn nil
\t\tend
\tend
end

-- The walk to draw while roads are preferred: along them, unless that goes too far round or somewhere the plain walk
-- does not.
local function AlongRoads(job)
\tlocal hz = job.hazards
\tlocal plain, plainCost = run(job.map, job.from, job.to, job.waterCost, false, Unroaded(hz), job)
\tif not plain then
\t\treturn plain, plainCost
\tend
\tjob.cap = plainCost * ROAD_STRETCH
\tlocal road, cost = Capped(job, function()
\t\treturn run(job.map, job.from, job.to, job.waterCost, false, hz, job)
\tend)
\tjob.cap = nil
\tif road and cost <= plainCost * ROAD_STRETCH and not Strays(hz, road, plain) then
\t\t-- priced as the plain walk: a longer line to follow must not make another way of travel look quicker
\t\treturn road, plainCost
\tend
\treturn plain, plainCost
end

local function start(job)
"""),
        ("""\treturn run(job.map, job.from, job.to, job.waterCost, job.costOnly, job.hazards, job)
""", """\tif not job.costOnly and job.hazards and job.hazards.roads then
\t\treturn AlongRoads(job)
\tend
\treturn run(job.map, job.from, job.to, job.waterCost, job.costOnly, job.hazards, job)
"""),
    ),
    # A long road walk can take seconds longer to find than a plain one. The first route shows the plain walk, and is
    # redrawn along the road when that one lands.
    "Journey/JourneyWalks.lua": (
        ("""local function FindWalk(planned, leg, key, water, done)
""", """-- Walks first drawn without the preference whose road walk is still to come, and the searches for those of the plan
-- on show. A replan stops the searches; the plan that stays or is taken up starts them again (Walks.Resume).
local drafts, upgrades = {}, {}
-- Destinations whose road walk took too long: walks there are drawn plain until the walks are forgotten.
local given = {}
-- Yards between a walk's ends over which the road walk takes long enough not to be waited for.
local DRAFT_OVER = 1000
-- Seconds a road walk may take once its plain walk shows, and how many walks have been given up on.
Walks.roadWait, Walks.capped = 10, 0

local function Destination(to)
\treturn table.concat({ to.map, to.x, to.y }, ":")
end

local function StopUpgrade(key)
\tif upgrades[key] then
\t\tns.Path.Cancel(upgrades[key])
\t\tupgrades[key] = nil
\tend
end

local function GiveUp(to)
\tgiven[Destination(to)] = true
\tWalks.capped = Walks.capped + 1
end

local function Upgrade(key, draft)
\tlocal from, to = draft.from, draft.to
\tlocal job = ns.Path.Find(from.map, from, to, function(points, cost, finished)
\t\tif upgrades[key] ~= finished then
\t\t\treturn
\t\tend
\t\tupgrades[key], drafts[key] = nil, nil
\t\tif finished.gaveUp then
\t\t\tGiveUp(to)
\t\telseif points then
\t\t\tlocal notes = hazards and ns.Hazards.Notes(hazards, { from = from, to = to }, points) or nil
\t\t\tlocal entry = { points = points, cost = cost, notes = notes }
\t\t\tCacheWalk(key, entry)
\t\t\tns.JourneySearch.Redraw(key, entry, WalkKey)
\t\tend
\tend, draft.water, hazards, to.z == nil and "blocked" or nil)
\tupgrades[key], job.onError = job, ns.JourneySearch.JobFailed
end

-- Searches the road walks a plan now on show still waits for.
function Walks.Resume(planned)
\tfor _, leg in ipairs(planned and planned.legs or {}) do
\t\tlocal key = leg.mode == "walk" and WalkKey(leg.from, leg.to)
\t\tlocal draft = key and drafts[key]
\t\tif draft and not upgrades[key] then
\t\t\tif not draft.timed then
\t\t\t\tdraft.timed = true
\t\t\t\tC_Timer.After(Walks.roadWait, function()
\t\t\t\t\tif drafts[key] == draft then
\t\t\t\t\t\tStopUpgrade(key)
\t\t\t\t\t\tdrafts[key] = nil
\t\t\t\t\t\tGiveUp(draft.to)
\t\t\t\t\tend
\t\t\t\tend)
\t\t\tend
\t\t\tUpgrade(key, draft)
\t\tend
\tend
end

function Walks.Upgrading()
\treturn next(upgrades) ~= nil
end

local function FindWalk(planned, leg, key, water, done)
"""),
        ("""\tpendingWalks = pendingWalks + 1
\tlocal job = ns.Path.Find(leg.from.map, leg.from, leg.to, function(points, cost, finished)
""", """\tpendingWalks = pendingWalks + 1
\tlocal roads = hazards and hazards.roads
\tlocal plain = roads and given[Destination(leg.to)]
\tlocal draft = roads and not plain and not ns.JourneyPlan()
\t\tand (leg.to.x - leg.from.x) ^ 2 + (leg.to.y - leg.from.y) ^ 2 > DRAFT_OVER ^ 2
\tlocal job = ns.Path.Find(leg.from.map, leg.from, leg.to, function(points, cost, finished)
"""),
        ("""\t\t\tnotes = points and leg.hazardNotes,
\t\t})
""", """\t\t\tnotes = points and leg.hazardNotes,
\t\t})
\t\tif finished.gaveUp then
\t\t\tGiveUp(leg.to)
\t\telseif draft and points then
\t\t\tdrafts[key] = { from = leg.from, to = leg.to, water = water }
\t\tend
"""),
        ("""\tend, water, hazards, leg.to.z == nil and "blocked" or nil)
""", """\tend, water, (draft or plain) and ns.Path.Unroaded(hazards) or hazards, leg.to.z == nil and "blocked" or nil)
"""),
        ("""\tplanned.walksDropped = true
""", """\tplanned.walksDropped = true
\tfor _, leg in ipairs(planned.legs) do
\t\tif leg.mode == "walk" then
\t\t\tStopUpgrade(WalkKey(leg.from, leg.to))
\t\tend
\tend
"""),
        ("""function Walks.Cancel()
""", """function Walks.Cancel()
\tfor key in pairs(upgrades) do
\t\tStopUpgrade(key)
\tend
"""),
        ("""function Walks.Clear()
""", """function Walks.Clear()
\tfor key in pairs(upgrades) do
\t\tStopUpgrade(key)
\tend
\tdrafts, given = {}, {}
"""),
    ),
    "Journey/JourneySearch.lua": (
        ("""-- A proved journey keeps exact endpoint vectors""", """-- The road walk for a leg drawn without it has landed (JourneyWalks).
function Search.Redraw(key, entry, keyOf)
\tlocal redrawn = false
\tfor _, planned in pairs({ followed, search and search.candidate, search and search.offer }) do
\t\tfor _, leg in ipairs(planned.legs) do
\t\t\tif leg.mode == "walk" and leg.measured and keyOf(leg.from, leg.to) == key then
\t\t\t\tleg.walkPoints, leg.walkCost = entry.points, entry.cost
\t\t\t\tleg.wet, leg.hazardNotes = entry.points.wet, entry.notes
\t\t\t\tredrawn = redrawn or planned == followed
\t\t\tend
\t\tend
\tend
\tif redrawn then
\t\tpublish(followed, "walks")
\tend
end

-- A proved journey keeps exact endpoint vectors"""),
        ("""\tfollowed = planned
\tlocal timing = Search.timing
""", """\tfollowed = planned
\tWalks.Resume(planned)
\tlocal timing = Search.timing
"""),
        ("""\tif keep then
\t\tfollowed.provisional = nil
""", """\tif keep then
\t\tWalks.Resume(followed)
\t\tfollowed.provisional = nil
"""),
    ),
}

# Order matters: the second rule acts on the result of the first.
RENAMES = (
    ("ShortestPathForever", "NaviEngine"),
    ("NaviEnginePathData", "NaviPathData"),
    ("ForeverCore", "NaviHost"),
)
# The engine keeps a table of its own, apart from the addon's.
NAMESPACE = re.compile(r"^local (?:ns = select\(2, \.\.\.\)|_, ns = \.\.\.)$", re.MULTILINE)


def git(source, *args):
    return subprocess.run(["git", "-C", str(source), *args], check=True, capture_output=True).stdout


def takes(path):
    """Whether this upstream file goes into the main addon."""
    folder, _, name = path.partition("/")
    stem, dot, suffix = name.rpartition(".")
    if not dot or suffix != "lua" or "/" in name:
        return False
    if folder == "Locales":
        return stem == "enUS"
    if folder == "Core":
        return stem in CORE
    if folder == "Data":
        return stem not in LEFT_DATA
    if folder == "Journey":
        return stem in JOURNEY
    return folder in ("Routing", "Transport")


def convert(data):
    text = data.decode("utf-8")
    for old, new in RENAMES:
        text = text.replace(old, new)
    return NAMESPACE.sub("local ns = NaviPathData.ns", text).encode("utf-8")


def patch(path, data):
    for old, new in PATCHES.get(path, ()):
        count = data.count(old.encode("utf-8"))
        if count != 1:
            sys.exit(f"{path}: found this text {count} times, not once:\n{old}")
        data = data.replace(old.encode("utf-8"), new.encode("utf-8"))
    return data


def zone_lookup(zone_cells, map_id):
    """The zone at a world point, from Data/ZoneCells.lua as the engine reads it."""
    found = re.search(rb"\[%d\] = \{ i0 = (-?\d+), j0 = (-?\d+), columns = \{(.*?)\}" % map_id, zone_cells, re.DOTALL)
    if not found:
        sys.exit(f"Data/ZoneCells.lua has no map {map_id}")
    i0, j0 = int(found[1]), int(found[2])
    columns = []
    for runs in re.findall(rb'"([^"]*)"', found[3]):
        numbers = [int(n) for n in runs.split()]
        columns.append([zone for zone, count in zip(numbers[::2], numbers[1::2]) for _ in range(count)])

    def zone(x, y):
        i, j = int(x // ZONE_SQUARE) - i0, int(y // ZONE_SQUARE) - j0
        return columns[i][j] if 0 <= i < len(columns) and 0 <= j < len(columns[i]) else 0

    return zone


def solid_roads(cells, zone_cells, nav):
    """Data/RoadCells.lua with each cell's coverage all or nothing, but for UPSTREAM_PAINT."""
    kept_map, kept_zone = UPSTREAM_PAINT
    zone_at = zone_lookup(zone_cells, kept_map)
    grid = {name: re.search(rb"\b%s = (-?\d+)," % name.encode(), nav) for name in ("cx0", "cy0", "ny", "cells")}
    if not all(grid.values()):
        sys.exit("the walking map does not say how its clusters lie")
    cx0, cy0, ny, side = (int(found[1]) for found in grid.values())
    yards = TILE / side

    def kept(k, cell):
        x = cx0 * TILE + (k // ny * side + cell // side + 0.5) * yards
        y = cy0 * TILE + (k % ny * side + cell % side + 0.5) * yards
        return zone_at(x, y) == kept_zone

    def solid(runs, k=None):
        if len(runs) % 3:
            sys.exit("Data/RoadCells.lua has a record that is not runs of three symbols")
        out, cell = [], 0  # [length, level]
        for i in range(0, len(runs), 3):
            length = ALPHABET.index(runs[i]) * 64 + ALPHABET.index(runs[i + 1])
            level = ALPHABET.index(runs[i + 2])
            full = 63 if level / 63 >= ROAD_PAINT else 0
            if k is None:
                out.append([length, full])
                continue
            for at in range(cell, cell + length):
                value = level if level and kept(k, at) else full
                if out and out[-1][1] == value and out[-1][0] < 4095:
                    out[-1][0] += 1
                else:
                    out.append([1, value])
            cell += length
        return bytes(ALPHABET[v] for length, level in out for v in (length // 64, length % 64, level))

    lines, map_id = [], None
    for line in cells.split(b"\n"):
        opened = re.fullmatch(rb"\t\[(\d+)\] = \{", line)
        if opened:
            map_id = int(opened[1])
        record = re.fullmatch(rb'(\t\t\[(\d+)\] = ")([^"]*)(",)', line)
        if record:
            k = int(record[2]) - 1
            line = record[1] + solid(record[3], k if map_id == kept_map else None) + record[4]
        elif b'= "' in line:
            sys.exit(f"Data/RoadCells.lua has a record laid out unexpectedly: {line[:80]!r}")
        lines.append(line)
    return b"\n".join(lines)


def bake_edges(source, cells):
    """Data/RoadEdges.lua as upstream's own tool bakes it from these road cells."""
    with tempfile.TemporaryDirectory() as folder:
        archive = git(source, "archive", PIN, "Data", "Routing", "Nav", "tools")
        subprocess.run(["tar", "-x", "-C", folder], input=archive, check=True)
        write(Path(folder) / "Data/RoadCells.lua", cells)
        # one process a map, side by side
        return subprocess.run(["nice", "-n", "19", "luajit", "tools/bake_roads.lua"], cwd=folder, check=True,
                              stdout=subprocess.PIPE).stdout


def write(path, data):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(data)


def toc_block(toc, files):
    lines = ["Engine\\Host.lua"]
    lines += ["Engine\\spf\\" + f.replace("/", "\\") for f in files]
    lines += ["Engine\\Ready.lua"]
    block = "# engine\n" + "".join(line + "\n" for line in lines) + "# /engine\n"
    text, count = re.subn(r"^# engine\n.*?^# /engine\n", lambda _: block, toc, flags=re.MULTILINE | re.DOTALL)
    if count != 1:
        sys.exit("Navi.toc needs one '# engine' ... '# /engine' block")
    return text


def run(source, out, bake):
    head = git(source, "rev-parse", "HEAD").decode().strip()
    if head != PIN:
        sys.exit(f"{source} is at {head}, not the pinned {PIN}")

    def read(path):
        return git(source, "show", f"{PIN}:{path}")

    tree = set(git(source, "ls-tree", "-r", "--name-only", PIN).decode().splitlines())
    listed = read("ShortestPathForever.toc").decode().splitlines()
    order = [line.strip().replace("\\", "/") for line in listed if line.strip() and not line.startswith("#")]
    files = [f for f in order if takes(f)]
    missed = sorted(f for f in tree if takes(f) and f not in files)
    if missed:
        sys.exit(f"wanted files absent from the upstream TOC: {missed}")

    cells = solid_roads(read("Data/RoadCells.lua"), read("Data/ZoneCells.lua"), read("Nav/Nav%d.lua" % UPSTREAM_PAINT[0]))
    missed = sorted(set(PATCHES) - set(files))
    if missed:
        sys.exit(f"patched files that are not imported: {missed}")
    # Everything is made before anything is touched, so a failure leaves the last engine whole.
    made = {out / ENGINE / f: convert(cells if f == "Data/RoadCells.lua" else patch(f, read(f))) for f in files}
    nav = sorted(f for f in tree if f.startswith("Nav/"))
    made.update({out / MAPS / f: convert(read(f)) for f in nav})
    if bake:
        made[out / MAPS / "RoadEdges.lua"] = convert(bake_edges(source, cells))
    toc = out / "Navi/Navi.toc"
    made[toc] = toc_block(toc.read_text(encoding="utf-8"), files).encode("utf-8")

    for generated in (out / ENGINE, out / MAPS / "Nav"):
        shutil.rmtree(generated, ignore_errors=True)
    for path, data in made.items():
        write(path, data)
    print(f"imported {len(files)} engine files and {len(nav) + bake} map files")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", type=Path, help="a checkout of the pinned commit (default: clone it)")
    parser.add_argument("--out", type=Path, default=Path(__file__).resolve().parent.parent,
                        help="repository to write into (default: this one)")
    parser.add_argument("--no-bake", action="store_true", help="do not rebake the road edges")
    args = parser.parse_args()
    if args.source:
        run(args.source.expanduser(), args.out, not args.no_bake)
        return
    with tempfile.TemporaryDirectory() as folder:
        subprocess.run(["git", "clone", "--quiet", "--no-checkout", REPO, folder], check=True)
        git(folder, "checkout", "--quiet", PIN)
        run(Path(folder), args.out, not args.no_bake)


if __name__ == "__main__":
    main()

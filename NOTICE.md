# Notices

Navi is licensed under the GPL, version 3 or later ([LICENSE](LICENSE)).

## Shortest Path Forever

Navi's route planner, trip logic, travel data and walking maps come from
[Shortest Path Forever](https://github.com/cjber/shortest-path-forever) by cjber, licensed GPL-3.0-or-later, at
commit `7f1ae769716c79d08562c2b92cdee5d31dec1212`. They are in `Navi/Engine/spf/`, `Navi_Maps/Nav/` and
`Navi_Maps/RoadEdges.lua`. None of its interface is included.

`tools/import_engine.py` writes those files and changes them in these ways only (first imported 2026-12-27):

- `ShortestPathForever` becomes `NaviEngine`, except the walking map table, which becomes `NaviPathData`.
- `ForeverCore` becomes `NaviHost`.
- Each file takes the engine's table from `NaviPathData.ns` instead of from the game's addon arguments.
- The road data is changed (2026-12-27), so that thin dirt roads are preferred too. In `Data/RoadCells.lua` a walking
  cell at least 0.12 painted counts as road in full, and a fainter one as not road at all. Cells in Desolace keep
  upstream's paint, as its cracked ground is painted with its road texture. `Navi_Maps/RoadEdges.lua` is not
  upstream's file: it is baked from that changed data with upstream's `tools/bake_roads.lua`, patched to
  weigh climbs.
- Town streets are changed (2026-12-28). The bake patches upstream's `tools/bake_road_coverage.lua` so that, inside
  the boxes of the capitals, Lakeshire and Astranaar listed in `tools/import_engine.py`, a floor over water counts as
  road in full (but keeps its recorded trail's level outside Darnassus and Thunder Bluff), water never counts as road,
  the part of Lakeshire's bridge that rests on its pier counts as the rest of it does, and in Darnassus and Thunder
  Bluff (whose paving is painted) a recorded trail off the paint counts a third. The boxes are also written to
  `Navi_Maps/RoadEdges.lua`, some with how many times the plain walk's cost the way along their streets may be where
  that is more than elsewhere (Goldshire, 1.75).
- A short walk to a flight master or a dock, for which upstream drops the hazards, keeps the road preference.
- With long swims asked for, a road walk does not replace a plain walk that swims over 100 yd more.
- With roads preferred, a yard off a road weighs three times one on it when a walk is chosen (2026-12-28). Upstream's
  setting goes no further than that either, and starts at one and a half times. In `Routing/Path.lua` a walk along roads
  is drawn unless it meets a hostile town or a high zone that the walk across country keeps out of, or, inside a town, is
  over 1.6 times as long as straight across and as the plain walk (or as many times as the town's box says). What a walk
  costs when ways of travel are compared is the length of the walk that is drawn.
- Walks keep off what a player cannot climb (2026-12-28). `Navi/Climb.lua` is Navi's own and reads `Navi_Maps/Climbs/`
  (below).
  - `Routing/Path.lua` and `Routing/PathGrid.lua`: a yard of ground weighs up to 5 times as much the steeper it is, a
    steep step counts 60 yd more, and a step nobody can climb is taken only where there is no other way. One nobody can
    climb counts 200 yd when ways of travel are compared. `Navi_Maps/RoadEdges.lua` is baked with the same weights, its ratios are written on a scale of
    their own, and those of one cluster are read as they are needed.
  - `Routing/Path.lua`: the drawn line is looked at against the true ground and floors. A piece that goes up what
    nobody can climb is drawn again over the ground beside it; where there is no way beside it either, the walk is
    planned once more without that step, up to 8 times. A line to a goal on a rock ends at its foot.
- The search is changed (2026-12-28), so that roads and hills do not slow it more than they must:
  - `Routing/Path.lua`: a search for one walk heads for the goal more the longer it takes. A search for many tells the
    fewest yards a walk to each can still have, from the way over its frontier.
  - `Journey/JourneySearch.lua`: that bound is used for the walks a plan waits for. Single walks are searched beside the
    shared searches for up to 3 times as long as those have taken, and dropped once their journey can no longer win.
  - `Routing/PathJobs.lua`: the longest turn a job took is noted, for Navi's own report.
  - `Routing/Planner.lua`: the search for a ride that is shorter than a long walk gives up after 4,000 arrivals, or
    1,000 where only a first way is asked for.
- The line on show stays where it is (2026-12-28), in `Journey/JourneySearch.lua`. Upstream plans a trip again every 5 s,
  and took the new walk each time where a trip goes over ground without a walking map, as by the Deeprun Tram, and at the
  borders of zones. Now the walk you are on is kept while the new plan goes the same way and saves no more than 30 yd or a
  tenth. Where another walk does take its place, the first 40 yd from you stay as they were if the two run together there.
  Where the two meet at a corner, that corner is drawn once and not twice (2026-12-30).
- A drop of 8 yd or more weighs 75 yd more than it is long when the way is chosen (2026-12-28), in `Routing/Path.lua`
  and in the baked edges, so that a walk does not jump to save a few steps.
- Of two ways as long, the one is taken that does not step between the bank and a cell a bridge over water only reaches
  into (2026-12-28), in `Routing/Path.lua`: such a step weighs 0.05% more when the way is chosen.
- A place given without a height may stand on any dry floor at its own spot (2026-12-28), in `Routing/Path.lua`.
  Upstream leaves out a floor within 10 yd of another there.
- Nobody is put on the ground a city is built over (2026-12-29). `Navi/Buried.lua` is Navi's own and takes that ground
  out of a walking map as it is decoded, by `Navi_Maps/Buried.lua` (below). `Routing/PathGrid.lua`, `Routing/Path.lua` and
  `Routing/Floor.lua` skip what was taken out, and find a street over it that upstream has as a second floor.
- The drawn walk is changed (2026-12-28), so that it runs smoothly. Costs, and so how you travel, are untouched.
  - `Routing/PathGrid.lua`: with roads preferred, the string pull no longer weighs how much of a straight segment is
    painted road. It draws the segment if every road point of the walk that it skips lies within 8 yd of it, 6 in a town.
    The line's first and last stretch is drawn by the same rule.
  - `Routing/Path.lua`: on a walkway (water or a drop past both edges, at most 34 yd wide) the line is moved to the
    middle of the walkable cells. Corners over 25 degrees are rounded where every piece of the curve can be walked, and
    kept sharp where it cannot. A rounded corner keeps the line's own height where the floor is near it. A moved
    segment may cross cells next to water that the string pull would refuse, but only from one dry floor to another. It moves sideways no faster than half a yard a yard. Each stretch that
    centring changes is then compared with the same stretch uncentred, and kept only if it turns no more (but for
    getting off a walkway's very edge), turns back no
    more often, has no more or sharper corners, and lies over no more water or unfloored ground. With roads preferred,
    only the walk that is kept is smoothed.
    A stretch that turns back less often and turns less than 0.6 times as much may have one sharper corner (2026-12-30).

`Navi/Media/Zeppelin.tga`, the zeppelin icon on Navi's signs, is copied unchanged from the same commit's `media/`.
`Navi/Media/Fairy.tga`, the addon's icon, is Navi's own, drawn from `art/fairy.svg`. The other pictures of the message
at the top are Navi's own too, drawn from the `art/*.svg` of the same name by `tools/make_art.py`: `Badge`, `Band`,
`Corner`, `Diamond`, `DiamondGlow`, `FairyFly`, `Glow`, `Leather`, `Round`, `Soft`, `Tab`, `Taper`, `Thread`, `Tile`
and every `Icon*`.

`Navi/Engine/Host.lua` and `Navi/Engine/Ready.lua` are Navi's own. They stand in for what was left out and change
some of the engine's settings.

## What the imported data is built from

As listed in Shortest Path Forever's `THIRD_PARTY.md`:

| Input | Used for | Licence |
|---|---|---|
| WoW: Forever client tables, via [wago.tools](https://wago.tools) | Flight paths, transports, lifts, portals, teleports, zones and towns | Blizzard Entertainment's game data |
| [CMaNGOS classic-db](https://github.com/cmangos/classic-db) | Portal and teleport destinations, transport spawns and periods, spawn heights | GPL-3.0 |
| [CMaNGOS mangos-classic](https://github.com/cmangos/mangos-classic) | The transport timetable model and flight speed, reimplemented | GPL-2.0-or-later |
| [InFlight](https://github.com/LudiusMaximus/InFlight) | Recorded flight durations | MIT |
| [Polestar](https://github.com/fitzforge/polestar) by Fitz | Road coverage, road textures, and search priority and walking sketches, used with permission | GPL-3.0-or-later |
| Local client terrain, baked with TrinityCore's tools and the player's collision limits from benilla-re | The walking maps | Derived data, GPL-3.0-or-later; Blizzard's EULA applies to the client files |

The camera's method and its timing figures come from Drawcraft's published write-up (MIT).

## Ground heights

`Navi_Maps/Terrain/` holds terrain and water heights read from the files of an installed copy of World of Warcraft:
Forever (build 1.60.1.71619) by `tools/import_terrain.py`. World of Warcraft and its game data are the property of
Blizzard Entertainment, Inc.; this data is not covered by Navi's licence. It is included only so that the line can
follow the ground of the game it was read from.

## Floors

`Navi_Maps/Floors/` holds the heights of floors: the upward surfaces of buildings, bridges, docks and large objects that
can be stood on. `tools/import_floors.py` works them out from the models and their places in the same installed copy
(build 1.60.1.71619), which it only reads. What is stored is

- sampled heights, a point every 1.04 yards, rounded to a tenth of a yard, and only where the walking map has a floor
  near;
- one bit for each 4-yard square of terrain that is cut out for a way in;
- one bit for each 33-yard square near an object whose model that copy had not downloaded, where a floor may be missing.

No model, triangle, texture, name or file number is stored, and no file of the game is copied. As with the ground
heights, the game data this is derived from is the property of Blizzard Entertainment, Inc., it is not covered by Navi's
licence, and it is included only so that the line can follow the floors of the game it was read from.

## Climbs

`Navi_Maps/Climbs/` holds, for each cell of the walking maps, how steep its ground is in five classes, and which steps
from one cell to the next a player cannot climb. `tools/import_climbs.py` works it out, with `tools/climbs.lua`, from the
walking maps, ground heights and floors above and from nothing else. As those are, it is derived from the game data of
Blizzard Entertainment, Inc. and from Shortest Path Forever's walking maps, and is included only so that the way keeps
to ground that can be walked in the game it was read from.

## Walls

`Navi_Maps/Walls/` says where something a player cannot walk through stands on or beside ground they can walk on, near
buildings: walls, rails, fences, trees, stalls and the like. `tools/import_walls.py` works it out from the models and
their places in the same installed copy (build 1.60.1.71619), which it only reads. What is stored is three bits for each
square 1.04 yards wide and 4-yard storey: whether such a thing is within 0.6 yards of its middle, and whether one is on
the straight way from there to the middle of the next square to the east and to the south.

No model, triangle, texture, name or file number is stored, and no file of the game is copied. The game data this is
derived from is the property of Blizzard Entertainment, Inc., it is not covered by Navi's licence, and it is included
only so that the line can keep clear of the walls of the game it was read from.

## Buried ground

`Navi_Maps/Buried.lua` says which places of the walking maps are on the ground that Stormwind and Stratholme are built
over, where nobody can be. `tools/buried.lua` works it out from the walking maps,
ground heights, floors and climbs above and from nothing else, and what is said of those holds for it too.

No file from Drawcraft is included: its MIT licence says that it does not cover its terrain data.

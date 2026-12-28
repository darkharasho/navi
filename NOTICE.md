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
  upstream's file: it is baked from that changed data with upstream's own `tools/bake_roads.lua`.
- Town streets are changed (2026-12-28). The bake patches upstream's `tools/bake_road_coverage.lua` so that, inside
  the boxes of the capitals, Lakeshire and Astranaar listed in `tools/import_engine.py`, a floor over water counts as
  road in full (but keeps its recorded trail's level outside Darnassus and Thunder Bluff), water never counts as road,
  the part of Lakeshire's bridge that rests on its pier counts as the rest of it does, and in Darnassus and Thunder
  Bluff (whose paving is painted) a recorded trail off the paint counts a third. The boxes are also written to
  `Navi_Maps/RoadEdges.lua`, some with how many times the plain walk's cost the way along their streets may be where
  that is more than elsewhere (Goldshire, 1.75).
- A short walk to a flight master or a dock, for which upstream drops the hazards, keeps the road preference.
- With long swims asked for, a road walk does not replace a plain walk that swims over 100 yd more.
- The planner is changed (2026-12-27), so that preferring roads does not slow it or change how you travel:
  - `Routing/Path.lua`: what a walk costs is searched without the road preference, and the search for a walk along
    roads weights its estimate of the way left by 2.5, unless its ends are under 600 yd apart. A walk along roads is
    drawn only if it is at most 1.6 times as long as the plain walk and meets no hostile town or high zone that one
    keeps out of;
    otherwise the plain walk is drawn. A walk along roads counts as the plain walk's length when ways of travel are
    compared. Its search is given up after 1.5 s of planning CPU, and the plain walk drawn.
  - `Journey/JourneyWalks.lua` and `Journey/JourneySearch.lua`: a journey's first route draws a long walk as found
    without the preference, and redraws it along the road once that walk is found. That search is given up after
    10 s. A walk given up on is not searched along roads again for the same destination until the engine drops its
    measured walks, as when roads are switched off and on. A replan or a cancelled journey stops the search, and a
    replan that keeps the route starts it again, with its 10 s counted afresh.
- The drawn walk no longer jumps to save a few steps (2026-12-28). What a walk costs the planner is untouched. In
  `Routing/Path.lua` a drop of 8 yd or more weighs 75 yd more than it is long when the way is chosen. Between ends under
  600 yd apart the drops along the baked edges count too: an edge found to drop is remembered and the walk searched
  again, up to 12 times, and a walk along roads that drops 8 yd or more, and further than the plain one, is
  not taken.
- Of two ways as long, the one is taken that does not step between the bank and a cell a bridge over water only reaches
  into (2026-12-28), in `Routing/Path.lua`: such a step weighs 0.05% more when the way is chosen.
- A place given without a height may stand on any dry floor at its own spot (2026-12-28), in `Routing/Path.lua`.
  Upstream leaves out a floor within 10 yd of another there.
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

No file from Drawcraft is included: its MIT licence says that it does not cover its terrain data.

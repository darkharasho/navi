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

No file from Drawcraft is included: its MIT licence says that it does not cover its terrain data.

# Navi: design

A World of Warcraft: Forever addon (client 1.60.1, interface 16001). Pick a spot on the map and follow a line on the
ground to it, including flights, boats, zeppelins, the tram, portals and the Hearthstone.

"Owner" below means the person this is for. Points marked **(call)** were chosen by the author of this document, not
by the owner. What the owner asked for while playing is under "Added since"; where it differs from the first version
below, it wins.

## Why

The owner likes RuneLite's Shortest Path plugin and finds every WoW equivalent confusing and not much help. Of TomTom
they said they have no idea how to use it, and that it only draws an arrow on the screen. So the line on the ground is
the product, and having nothing to learn matters as much as the line.

## Goals

1. One thing to learn: hold a key and click the map.
2. A line on the ground that stays put as you move and turn the camera.
3. The fastest trip the character can actually take, with travel included.
4. It corrects itself when you leave the route, and goes away when you arrive.

## Non-goals (first version)

- Quest guides (what to do and in which order), nearby services, farming routes, multiple stops, dungeons and raids.
- An arrow, compass, step list or tracker section.
- An API for other addons, and translations. Text is English.
- Publishing. It is built for the owner to use; keep it publishable, but do not release it as part of this work.

## Settings

The owner asked for a settings icon: one small, plain panel with nothing to learn, opened by a round minimap button
(`LibDBIcon10_Navi`, so Omni gathers it) or `/navi settings`. It has: prefer roads, line color, opacity, thickness,
hide in combat, Friend of Fishes (long swims; off, so Navi tells people to swim off) and Reset. Changes show at once.

It also has: show on minimap, Follow my quests, show the way to your body, and the look of the top message.

## Added since

Asked for by the owner while playing the first version, 2026-12-27 and 28.

- **Roads.** On by default and strongly preferred, most of all in towns: a street may be up to 1.6 times as long there.
  Never at the price of a jump the plain walk doesn't make. Routes are smoothed and kept to the middle of streets,
  piers and bridges; staying on a deck matters more than turning less.
- **Real floors.** The walking maps are too coarse for stairs, bridges and docks, so `Navi_Maps/Floors` holds floor
  heights worked out from the owner's own game files (`tools/import_floors.py`). Numbers only, none of the game's
  models or names. The line keeps still when the player jumps or climbs.
- **Signs.** One floats at the next boarding place and says where the ride goes, so the player learns the docks.
  Another marks the end.
- **Minimap.** The route shows there too.
- **Top message.** A card instead of plain text, in four looks (Floating words by default, Fairy, Plaque, GPS). It
  stays clear of the game's zone and error text.
- **Follow my quests.** Off by default; right-click the minimap fairy. Leads to the focused quest, else the nearest
  watched one, then to its hand-in. Places come from Questie when it is there, else from the game. The player's own
  trip always comes first and the quests resume after it.
- **The way back to the body.** On by default. After release the line leads straight to the body, over water. Where the
  height at the body is unsure, only the map and minimap lead near it. The trip resumes once alive.

## Anti-goals

It has failed, even if it works, if the owner needs instructions beyond "Alt-click the map", if it adds clutter when
no trip is running, or if the line visibly slides over the ground in normal play.

## What the owner experiences

1. **Pick.** Alt-click anywhere on the world map **(call: Alt, because Shift-clicking a quest icon opens Questie's
   "hide this quest?" popup, and Questie is installed)**. It works on Blizzard's map and on OpenMap's
   stitched map, which the owner has installed. Alt-clicking a Questie icon routes to it. Making every other
   addon's icons work is not required.
2. **Plan.** The destination gets a marker on the map at once. The route appears on the world map as a line in the same
   colour **(call)**, usually within a second or two; long searches may take longer but never freeze the game.
3. **Follow.** The ground line starts just ahead of the character and runs along the route as far as is useful
   (about 150 yards), fading at the far end. The look is the test build's style 1: a glowing blue line with a bright
   pulse running along it in the direction of travel **(call: the owner called the test "perfect" and did not name a
   style; 1 is its default)**.
4. **Act.** When something other than walking is needed, one line of text appears near the top centre of the screen,
   with a second smaller line only for a wait time. Examples:
   - `Take the boat to Theramore` / `leaves in about 2 min`
   - `Right-click the flight master` / `flying to Crossroads`
   - `Use your Hearthstone`

   It appears within about 40 yards of the boarding place, or at once when no walk is needed. The line leads all the
   way to the dock, tower or flight master. If no departure has been observed, leave the wait out rather than guess.
   Navi does not cast or use items for the player **(call)**; the Hearthstone step is text only.

   **Flights are automatic (owner asked for this).** The game does not let an addon open a flight master from afar or
   click one, so the player right-clicks them once. Navi then picks "show me where I can fly" if there is a chat
   window, and takes the trip's flight at once. Only when the trip's next step is a flight; holding Shift while
   clicking skips it. Upstream's `Transport/Taxi.lua` (`autoTaxi`) does exactly this and is the reference.
5. **Ride.** During a flight or crossing there is no ground line; the text says where you are going
   (`Flying to Crossroads`). The line returns on landing.
6. **Stray.** More than about 15 yards off the route, Navi replans from where you are. The old line stays until the
   new one is ready. If you skip or miss a ride, it replans too.
7. **Arrive.** Within about 8 yards of the destination the line fades out and the map marker goes. No sound or popup.
8. **Cancel.** Alt-click the destination marker, or type `/navi`. A new Alt-click elsewhere replaces the trip.
   `/navi` with no trip prints the one-sentence instruction.

A trip survives `/reload` and logging out: it replans on login. In a dungeon or raid the line and text hide, and the
trip resumes outside. While dead, the way back to the body takes the trip's place (see "Added since").

When it cannot help, the text line says so plainly and goes away after a few seconds: `I can't find a way there`, or
`I can't draw the line here, follow the map`. A click on ground nobody can reach goes to the nearest reachable spot.

**Flights on day one (call).** If OpenMap is installed, first import the flight points it has already saved for this
character (`OpenMapCharDB`, `flightsKnown`, keyed by point name; import only, never write). Otherwise: The game only reveals which flight points a character has when a flight master's map is
open. Until Navi has seen one, it plans without flights, and on a trip long enough for a flight to matter it says
`Open any flight master's map once so I can use your flights`. It replans when that happens. It never assumes flights.

## Constraints

- **No camera, no 3D drawing.** The client exposes neither. The camera's yaw and pitch are solved every frame from
  where the game draws its waypoint marker on screen. The test build proved this in the owner's game.
- **Navi owns the waypoint while a trip runs.** Only one exists. Save the owner's waypoint and tracking, hide the
  game's marker both on screen and on the maps (it would otherwise show as a stray pin near the player), and restore
  both afterwards. Something the player tracks mid-trip is remembered and restored at the
  end. If another addon keeps taking it, do not fight every frame: retry at intervals and show the "can't draw" text.
- **Some values can be secret** (Blizzard's addon restrictions). Check before using positions; hide rather than error.
- **Never write to Blizzard's own tables or map state**, so protected actions keep working.
- **The line is drawn on top of the picture.** It hides behind hills using terrain heights, but cannot hide behind
  buildings, trees or characters. The owner has been told this.
- **Performance.** Nothing runs every frame when there is no trip. Navi still learns in the background (call): it
  listens for flight maps, inn binding and Hearthstone use, and notes times only while the character is aboard a boat or
  zeppelin. Planning is spread across frames, at most 3 ms in any frame, and
  waits out combat (a click made in combat is planned when it ends). Aim for under 1 ms a frame for the line.
- **Licence.** GPL-3.0-or-later, because the route calculator is. Keep its notices and list what is bundled.
- No real names in the repository; the author is `darkharasho`.

## Approaches considered

**How to get routes**

| | Trade-off |
|---|---|
| **A. Bundle Shortest Path Forever's calculator and walking maps (chosen by the owner)** | One install and no foreign interface. Navi must pull in updates and be GPL. |
| B. Require Shortest Path Forever alongside | Quicker, and fixes arrive on their own, but brings its icons, tracker, arrow and settings: the clutter this exists to avoid. |
| C. Straight lines, or building our own walking maps | Straight lines run into mountains; own maps are a huge job A avoids. |

**How to take the calculator (call)**: a script copies the needed upstream files at a pinned commit and renames their
global names to Navi's, and one adapter file supplies what they expect. No hand edits: they would make each later
update a manual merge. The renaming is needed because upstream's data and saved settings use global names, which would
collide if Shortest Path Forever were also installed.

## Structure

Two folders in one download: `Navi` (code) and `Navi_Maps` (about 77 MB of walking, road, terrain and floor data, loaded on
the first trip so idle play costs almost no memory). Upstream's data files write to their own addon's private table, so
the copy script also points them at one table shared by both folders. The small transport and flight tables needed for
background learning stay in `Navi`.

| Part | Job | Depends on |
|---|---|---|
| `Camera` | Solve and predict the camera; own, hide and restore the waypoint; project world points to screen | game API |
| `Line` | Draw a list of world points as the glowing ground line, with fading and hill hiding | `Camera`, `Terrain` |
| `Terrain` | Height lookup, and whether a hill blocks the view of a point | `Navi_Maps` |
| `Engine` | Copied upstream files plus the adapter. One entry: plan from the player to a place; returns ordered legs | `Navi_Maps` |
| `Trip` | The state machine: planning, walking, waiting, riding, arrived; replanning; saving | `Engine` |
| `Map` | Alt-click, destination marker, route on the world map | `Trip` |
| `Prompt` | The message at the top, in four looks | `Trip` |
| `Minimap` | The route on the minimap | `Trip` |
| `Marker` | Signs over boarding places and the end | `Camera`, `Trip` |
| `Ride`, `Air`, `Flights` | Noticing boats, lifts, flights and jumps; buying the trip's flight | game API |
| `Floors` | Heights of stairs, bridges and docks | `Navi_Maps` |
| `Corpse` | The way back to the body | `Camera`, `Trip` |
| `Quests`, `QuestSources` | Which quest place is next; where places come from | `Trip`, Questie or the game |
| `Settings`, `Button`, `Icons` | The panel, the minimap fairy, the pictures | |

A leg is `{ mode, seconds, from, to, points, wait }`. `points` exist for walks only, each with map, x, y and height.
Everything outside `Engine` uses only this shape and never touches upstream internals.

### Engine

Source: `github.com/cjber/shortest-path-forever`, pinned at `7f1ae769716c79d08562c2b92cdee5d31dec1212`. Its public
`PlanRoute` call is the right shape (a full route from the player, without starting its own guidance) but falls short
in two ways: it does not avoid dangerous areas or prefer roads, and it drops walk heights. Both exist in upstream's
full journey search (`Journey/JourneySearch.lua` with `Journey/Hazards.lua`). Prefer driving that search from the
adapter; if it is too entangled, add the hazard profile to the simpler planner. This is the largest unknown in the
work, so settle it first within step 2. It also expects a helper
library, ForeverCore; the adapter supplies the few functions the kept files call, or bundles its non-visual parts.
Copy only what planning needs: routing, transport timetables, known flight points, teleports, hazard avoidance and
the player's own height (`Routing/Floor.lua`; the client does not report it).
None of its interface files load. A script performs the copy from a given commit, so updating is one command plus the
tests. Navi must also work if the owner later installs Shortest Path Forever itself: no shared global names.

Planning uses the character's real situation: faction, level, known flight points, Hearthstone location and cooldown,
and class teleports. It avoids hostile towns and zones far above the character's level, as upstream's journeys do by default.
The game does not say where the Hearthstone is bound, so it only counts after the character binds or hearths with Navi
on; until then the trip is planned without it, silently.

### Camera

Start from the test build (`~/dev/navi-spike`), which is reference code to rewrite, not to ship. Keep: solving on the
previous frame's position, one frame of prediction, delayed zoom easing, and moving the waypoint when it nears the
screen edge. Add:

- **Camera height learned automatically.** The test build guesses it for most races. Estimate it from marker readings
  while playing, and remember it per race, form and mount. No setting.
- **Steady when unsure.** When the camera cannot be solved, predict for up to a quarter of a second, then hide the line.

### Terrain

Hill hiding needs ground heights everywhere, including unwalkable slopes, which the walking maps lack. First choice is
Drawcraft's published height data (MIT; CurseForge project `drawcraft`). If its format proves impractical, extract
heights from the owner's own game files. A hidden stretch of line is not drawn. Line height itself comes from the route
points, so bridges, caves and city levels are right even where terrain data is not.

## Quality

- **Automated first.** The owner does not want manual test checklists. Extend the test build's simulated game client so
  camera, line, trip states, cancelling, waypoint restore and `/reload` are all covered from the command line
  (`luajit` is installed). Run the relevant upstream route tests against the copied files; they need
  ForeverCore v1.18.13, fetched for tests at that version.
- Route tests with known answers, for example a same-zone walk, a cross-continent trip per faction, a character with
  no flight points, and a spot in water or on a mountain.
- In simulation, 95% of frames keep the line within 6 pixels of true while running and turning.
- In game, Navi records errors and a short trip report to its saved data, readable from disk after `/reload`.
- Install by copying both folders to `/var/mnt/data/Games/World of Warcraft/_forever_/Interface/AddOns`, removing the
  `NaviSpike` test addon at the same time. HML does not support WoW.

## Build order (call)

1. Real ground line with learned camera height, on a fixed path that includes slopes.
2. Engine: plan and return legs, tested outside the game.
3. Map click, trip and walking: usable for same-continent walks.
4. Flights, boats, portals and Hearthstone, with the text line.
5. Hill hiding and polish.

The owner can play with it after steps 3, 4 and 5.

## Left to the builder

File layout within each part, drawing details, exact distances and timings above (tune them), the wording of prompts in
the same plain style, and how the adapter is written.

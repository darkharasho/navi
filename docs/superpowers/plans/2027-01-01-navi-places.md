# Going to a Place by Name Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** `/navi deadmines`, `/navi dm`, `/navi dead`, `/navi bb` start a trip to that dungeon's door or that town's inn at once.

**Architecture:** A hand-written list in `Navi/Places.lua` (full name, short names, and either a dungeon's instance map ID, whose door comes from `Engine.Entrance`, or a town's innkeeper creature ID, whose spot comes from the engine's idle-spawn table). `Coords.Go` asks `Places.Find` when the text holds no coordinates, before printing its help.

**Tech Stack:** Lua 5.1 (WoW 1.60.1 client), offline specs run with `luajit` through `tests/run.sh` and the fake client `tests/client.lua`.

**Spec:** `docs/superpowers/specs/2027-01-01-navi-places-design.md`

## Global Constraints

- Work in the worktree `~/dev/navi-places`, branch `places`. Heavy runs under `nice -n 19 taskset -c 0-3`.
- Player-facing text starts with `Navi: ` and is plain English, like the rest of `Coords.lua`.
- Order in `/navi`: `settings`, then stop words and coordinates (unchanged), then place names, then the help.
- Matching: case-insensitive, `’` = `'`, punctuation and spaces ignored; exact short name, then exact full name, then the start of a full name. One match starts at once; several print them and start nothing.
- `dm` = Deadmines. Dire Maul: `dire`, `diremaul`, `dm east`, `dm west`, `dm north`, `dme`, `dmw`, `dmn`.
- Towns lead to their inn. No faction filtering.
- A door past the end of the walking maps leads to where the map ends (via `Navi.Unmapped.Door`) and says so.
- Out of scope: flight points, NPCs, whole zones, typo forgiveness.
- Never put the owner's real name in commits, docs or code.

## Review Focus

- **Full name that is also the start of another:** `/navi stormwind` must go to Stormwind, not list Stormwind Stockade. Exact full name beats a prefix (test in Task 1).
- **Apostrophes and spacing:** `zul'farrak`, `zulfarrak`, `Zul’Farrak`, `ZUL FARRAK` all find Zul'Farrak; `dm east` = `dmeast` (test in Task 1).
- **Very short prefix:** `/navi s` matches dozens. Print at most 6 names then `…`; start nothing (test in Task 2).
- **Typed during a trip:** `/navi sfk` while a trip runs replaces it with the new goal (test in Task 2).
- **Coordinates still win:** `/navi Westfall 45.8, 58.2` and `/navi 45 58` behave exactly as before; `/navi aq40` is a place, not coordinates (test in Task 2).

---

### Task 1: The place list and its matcher

**Files:**
- Create: `Navi/Places.lua`
- Modify: `Navi/Engine/Ready.lua` (add `Engine.Spawn` beside `Engine.Entrance`, line ~493)
- Modify: `Navi/Navi.toc` (add `Places.lua` right before `Coords.lua`)
- Test: `tests/places_spec.lua` (same `case`/`is` harness as `tests/coords_spec.lua`)

**Interfaces:**
- Produces: `Navi.Places.Find(text: string) -> { entry, ... }` (empty table when nothing fits); an entry is `{ name = string, short = { string, ... }, dungeon = number? , inn = number?, map = number? }`.
- Produces: `Navi.Places.Spot(entry) -> { map, x, y, z? } | nil, cave | nil` — a dungeon's door or a town's inn; when `Navi.Unmapped.Door` returns a cave for that door, the spot is the cave's `{ map, x, y, z }` and the cave is the second value.
- Produces: `Engine.Spawn(map: number, creature: number) -> x, y, z | nil` — the first triple of `ns.IdleSpawns[map][creature]` (space-separated whole yards), nil when missing.

- [ ] **Step 1: Pick the towns' innkeepers.** From `~/dev/navi-doors/cdb/full.sql.gz` (cmangos classic-db: `creature_template` rows with the innkeeper npcflag, `creature` spawns), find the innkeeper creature ID for each town below, keeping only IDs that have exactly one spawn in `ns.IdleSpawns[map]`. Where a town has none usable, note it and use its flight master's standing spot instead (builder's call, mark it with a comment).
  Towns and short names:
  Stormwind `sw`; Ironforge `if`; Darnassus `darn`; Orgrimmar `org`, `orgri`; Undercity `uc`; Thunder Bluff `tb`;
  Goldshire `gs`; Lakeshire; Darkshire; Sentinel Hill; Southshore `ss`; Menethil Harbor `menethil`; Thelsamar; Kharanos; Auberdine; Astranaar; Theramore; Feathermoon Stronghold `feathermoon`; Nijel's Point `nijels`; Stonetalon Peak;
  The Crossroads `xroads`, `crossroads`; Razor Hill; Bloodhoof Village `bloodhoof`; Brill; Tarren Mill `tm`; Hammerfall; Kargath; The Sepulcher `sepulcher`; Splintertree Post `splintertree`; Camp Taurajo `taurajo`; Freewind Post `freewind`; Sun Rock Retreat `sun rock`; Shadowprey Village `shadowprey`; Camp Mojache `mojache`; Stonard; Grom'gol Base Camp `gromgol`;
  Booty Bay `bb`; Gadgetzan `gadget`; Ratchet; Everlook; Cenarion Hold; Light's Hope Chapel `lhc`, `lights hope`; Thorium Point; Nighthaven `moonglade`.
  Dungeons and raids (instance map ID → short names):
  33 Shadowfang Keep `sfk`; 34 Stormwind Stockade `stocks`, `stockade`; 36 Deadmines `dm`, `vc`; 43 Wailing Caverns `wc`; 47 Razorfen Kraul `rfk`; 48 Blackfathom Deeps `bfd`; 70 Uldaman `ulda`; 90 Gnomeregan `gnomer`; 109 Sunken Temple `st`, `temple`; 129 Razorfen Downs `rfd`; 189 Scarlet Monastery `sm`, `smgy`, `smlib`, `smarm`, `smcath`; 209 Zul'Farrak `zf`; 229 Blackrock Spire `brs`, `lbrs`, `ubrs`; 230 Blackrock Depths `brd`; 249 Onyxia's Lair `ony`; 289 Scholomance `scholo`; 309 Zul'Gurub `zg`; 329 Stratholme `strat`; 349 Maraudon `mara`; 389 Ragefire Chasm `rfc`; 409 Molten Core `mc`; 429 Dire Maul (short names in Global Constraints); 469 Blackwing Lair `bwl`; 509 Ruins of Ahn'Qiraj `aq20`; 531 Ahn'Qiraj Temple `aq40`; 533 Naxxramas `naxx`.
  Check each ID against the keys of `ns.Entrances` in `Navi/Engine/spf/Data/Portals.lua`.

- [ ] **Step 2: Write the failing tests** in `tests/places_spec.lua`:
  - `"short names"`: `Find("dm")[1].name == "Deadmines"`, `#Find("dm") == 1`; `Find("bb")[1].name == "Booty Bay"`; `Find("DM EAST")[1].name == "Dire Maul"`.
  - `"full and started names"`: `Find("deadmines")`, `Find("dead")` → Deadmines; `Find("stormwind")` → exactly `{ Stormwind }`; `Find("stock")` → exactly `{ Stormwind Stockade }`.
  - `"apostrophes and spaces"`: `"zul'farrak"`, `"zulfarrak"`, `"Zul’Farrak"`, `"ZUL FARRAK"` → Zul'Farrak.
  - `"several"`: `#Find("razorfen") == 2`; `#Find("nothing like it") == 0`.
  - `"no short name twice"`: over all entries, no compact short name appears on two entries, and none equals another entry's compact full name.
  - `"every place has a spot"`: for every entry, `Places.Spot(entry)` returns a spot with `map`, `x`, `y`; every `dungeon` is a key of `NaviPathData.ns.Entrances`; every `inn` resolves through `Engine.Spawn`.
  - `"a door past the maps"`: with `Navi.Unmapped.Door` stubbed to return a fake cave `{ map = 1, x = 1, y = 2, z = 3 }` for Blackfathom Deeps' door, `Places.Spot` returns that cave as its second value and `{ map = 1, x = 1, y = 2, z = 3 }` as the spot. (No real door is known to be past the maps yet: `ns.Entrances` holds the ghost's way-in point, which for Blackfathom is 178 yd from the cave in `Unmapped.lua`. Task 3 finds the real ones.)

- [ ] **Step 3: Run it to see it fail.** `nice -n 19 luajit tests/places_spec.lua` → FAIL (`Navi.Places` is nil).

- [ ] **Step 4: Implement `Engine.Spawn` and `Navi/Places.lua`.** Compact key = lowercase, `’` → `'`, then every non-alphanumeric removed. `Find` keeps three passes (short, full, prefix of full) and returns the first non-empty one, in list order.

- [ ] **Step 5: Run it to see it pass.** `nice -n 19 luajit tests/places_spec.lua` → every line `ok`.

- [ ] **Step 6: Commit.**
```bash
git add Navi/Places.lua Navi/Engine/Ready.lua Navi/Navi.toc tests/places_spec.lua
git commit -m "Places by name: the list of dungeons and towns, and how a typed name finds one"
```

### Task 2: `/navi <place>`

**Files:**
- Modify: `Navi/Coords.lua` (`Coords.Go`, the `if not x then` branch; `EXAMPLE`)
- Test: `tests/coords_spec.lua` (new cases at the end)

**Interfaces:**
- Consumes: `Navi.Places.Find`, `Navi.Places.Spot` from Task 1; `Trip.Start(point)`; `Trip.Goal()`.
- Produces: nothing new; `Coords.Go` still returns false for stop words, true otherwise.

- [ ] **Step 1: Write the failing tests** (new `case`s in `tests/coords_spec.lua`):
  - `"a place by name"`: `SlashCmdList.NAVI("sfk")` → `near(Trip.Goal(), 0, -230.99, 1571.57)`, `#printed == 0`.
  - `"a town by name"`: `SlashCmdList.NAVI("goldshire")` → goal is Goldshire's inn spot from `Places.Spot`, nothing printed.
  - `"a place replaces the trip"`: `SlashCmdList.NAVI("45 58")`, then `SlashCmdList.NAVI("sfk")` → goal is Shadowfang Keep's door.
  - `"several places"`: `SlashCmdList.NAVI("razorfen")` → no trip; `printed[1] == "Navi: razorfen could be Razorfen Kraul or Razorfen Downs. Type more of the name."`.
  - `"too many places"`: `SlashCmdList.NAVI("s")` → no trip; the printed line names 6 places and ends `…. Type more of the name.`.
  - `"a door past the maps"`: with the same stubbed `Navi.Unmapped.Door` as Task 1, `SlashCmdList.NAVI("bfd")` → goal is the fake cave spot; `printed[1] == "Navi: the maps end before Blackfathom Deeps' door, so I'll take you as far as they go."`.
  - `"coordinates still first"`: `SlashCmdList.NAVI("aq40")` → goal is Ahn'Qiraj Temple's door; the existing coordinate cases still pass unchanged.
  - `"unknown words"`: `SlashCmdList.NAVI("nowhere")` → no trip; printed help contains `/navi deadmines`.

- [ ] **Step 2: Run it to see it fail.** `nice -n 19 luajit tests/coords_spec.lua` → the new cases FAIL.

- [ ] **Step 3: Implement.** In `Coords.Go`, when no coordinates are found: `Find` the trimmed text; one → `Trip.Start(spot)` (printing the "maps end" line when `Spot` returns a cave); several → the "could be A, B or C" line (at most 6 names, then `…`); none → the old help. `EXAMPLE` becomes `"Type it like this: /navi deadmines, /navi 45.8, 58.2 or /navi Westfall 45.8, 58.2"`.

- [ ] **Step 4: Run it to see it pass.** `nice -n 19 luajit tests/coords_spec.lua` → all `ok`.

- [ ] **Step 5: Run the whole suite.** `nice -n 19 taskset -c 0-3 tests/run.sh` → exits 0 apart from the known old failures `skips` and `why`.

- [ ] **Step 6: Commit.**
```bash
git add Navi/Coords.lua tests/coords_spec.lua
git commit -m "/navi deadmines: a place's name starts the trip there"
```

### Task 3: Every place can be walked to

**Files:**
- Create: `tools/places_reach.lua` (a check run by hand, not part of `tests/run.sh`; pattern: `~/dev/navi-doors/arrive_m.lua`)
- Modify: `Navi/Places.lua` (spot fixes), `Navi/Unmapped.lua` (new caves, if any), `README.md` (one line under the `/navi` usage)

**Interfaces:**
- Consumes: `Navi.Places` (all entries), `Engine.Go`, `Engine.Plan`, `Engine.LoadMaps`, the setup in `tests/planning_spec.lua`.

- [ ] **Step 1: Write the check.** For each entry, start the player at the nearest flight master on the same continent (from `ns.TaxiNodes`), `Engine.Go(spot)`, step the client until the plan is final (cap 7200 frames), and print `name`, the last walk point's distance to the spot, and whether the plan failed. Flag entries whose line ends more than 40 yd from the spot, or whose last point's height is more than 15 yd from the spot's height where the spot has one.

- [ ] **Step 2: Run it.** `nice -n 19 taskset -c 0-3 luajit tools/places_reach.lua` → a table of every place; note the flagged ones.

- [ ] **Step 3: Fix each flagged place.** Dungeon door past the maps: add a cave entry to `Navi/Unmapped.lua` (same shape as the existing four; survey with `~/dev/navi-doors/survey.py`). Town spot in a wall or on a roof: pick another standing spot in the same inn. Re-run until nothing is flagged, or list what is left for the owner.

- [ ] **Step 4: Run the whole suite.** `nice -n 19 taskset -c 0-3 tests/run.sh` → exit 0 apart from `skips` and `why`.

- [ ] **Step 5: README line.** Under the `/navi` usage: `/navi deadmines` or `/navi dm` — go to a dungeon's door or a town's inn by name.

- [ ] **Step 6: Commit.**
```bash
git add tools/places_reach.lua Navi/Places.lua Navi/Unmapped.lua README.md
git commit -m "Every named place can be walked to; README"
```

After the branch review: merge to `build`, then install locally once the game is closed (the `/var/tmp/navi-cf/install-local.sh` pattern). Releasing to GitHub and CurseForge waits for the owner.

# Navi: going to a place by name

Short design, approved approach A (2027-01-01).

## Intent

`/navi deadmines` or `/navi dm` starts a trip to that place at once, with no map click. Typing a name is quicker
than opening the map for places everyone knows. It stays one step to learn: type where you want to go.

## Goals

- Dungeons and raids: lead to the entrance.
- Capital cities and well-known towns (Crossroads, Booty Bay, Goldshire, Tarren Mill, Gadgetzan…): lead to one
  hand-picked spot, normally the inn.
- Community short names: `dm`, `vc`, `wc`, `sfk`, `rfc`, `bfd`, `stocks`, `gnomer`, `rfk`, `rfd`, `sm`, `ulda`, `zf`,
  `mara`, `st`, `brd`, `lbrs`, `ubrs`, `dire`, `strat`, `scholo`, `mc`, `ony`, `bwl`, `zg`,
  `aq20`, `aq40`, `naxx`, `sw`, `if`, `darn`, `org`, `uc`, `tb`, `xroads`, `bb`, `gs`, `tm`…

## Non-goals

- Flight points by name, NPCs by name, whole zones, typo forgiveness (options 2, 3 and C; can come later).

## Anti-goals

- Never start a trip to a place the player didn't mean. A name that fits several places lists them and starts nothing.

## Approaches

- **A, picked:** a hand-written list in `Navi/Places.lua`. Each entry: full name, short names, and where it leads.
  Dungeon entries point at `ns.Portals` by name so their spots aren't typed twice; towns carry their own spot.
- B, not picked: generate the list from game data; most subzone names are noise and towns and short names still need
  hand work.
- C, not picked: A plus typo forgiveness; risks a silent wrong trip.

## How it behaves

- Order in `/navi`: `settings`, then stop words and coordinates (as today), then place names, then the current
  "didn't get that" help, which gains one example: `/navi deadmines`.
- Matching, case-insensitive, `’` treated as `'`, punctuation ignored: exact short name, then exact full name, then
  the start of a full name (`/navi dead`). One match: `Trip.Start` at once. Several: print them
  ("Navi: dm could be Deadmines or Dire Maul; type more of the name."). None: the usual help.
- `dm`: the community uses it for both Deadmines and Dire Maul. Builder's call: `dm` = Deadmines (the one a levelling
  player means far more often); Dire Maul is `dire`, `diremaul`, `dm east`/`dm west`/`dm north` all lead to its
  entrance area.
- Dungeons whose door lies past the end of the walking maps lead to where the map ends and say so, through the same
  path `Navi/Unmapped.lua` uses. Which dungeons that affects is found by testing each entry (Deadmines is suspected).
- Faction: no filtering; Alliance can walk to Orgrimmar if they type it.

## Left to the builder

- The exact town list and each town's spot (inn, from the game's recorded NPC spawn positions).
- Tests: every entry resolves to a reachable spot in the offline route tests; no short name belongs to two entries;
  every dungeon name in the list exists in `ns.Portals`.

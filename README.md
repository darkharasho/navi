<p align="center">
  <img src="docs/images/hero.png" alt="Navi: pick a spot on your map, follow the line">
</p>

<p align="center">
  <b>A glowing line on the ground, from where you stand to where you want to be.</b><br>
  For World of Warcraft: Forever &nbsp;·&nbsp; GPL-3.0 &nbsp;·&nbsp; by darkharasho
</p>

---

Most navigation addons give you an arrow and leave the rest to you. Arrows point through mountains.

Navi works out the whole trip, including the flight, the boat and the tram, and draws the way on the ground in front
of your feet.

<p align="center">
  <img src="docs/images/in-game.jpg" alt="Navi in Stormwind: the route on the ground, the world map and the minimap">
  <br><sub>In game, in Stormwind: one route on the ground, the world map and the minimap.</sub>
</p>

## Three steps

<p align="center">
  <img src="docs/images/how.png" alt="Open your map, hold Alt and click, follow the line">
</p>

1. **Open your map.**
2. **Hold Alt and click** where you want to go.
3. **Follow the line.**

That's all there is to learn. To stop, Alt-click the marker or type `/navi`. To go somewhere else, Alt-click there.

Got coordinates from a guide? Type `/navi 45.8, 58.2` for the zone you're in, or `/navi Westfall 45.8, 58.2` for another.

Going to a dungeon or a town? Type its name, or the short name everyone uses: `/navi deadmines`, `/navi dm`, `/navi brd`, `/navi booty bay`. Dungeons lead to the way in, towns to the inn.

## What you get

<p align="center">
  <img src="docs/images/trip.png" alt="One trip: walk, fly to Menethil Harbor, take the boat to Theramore, walk the rest">
</p>

**🗺️ The whole trip, not just the walk.** Navi compares walking with flight paths you know, boats, zeppelins, lifts,
portals and the Deeprun Tram, then picks the quickest. Right-click the flight master and it buys the flight for you.

**✨ A line that stays on the ground.** It follows real hills and valleys, fades out ahead of you, and keeps still when
you jump.

**⛵ Signs that teach you the way.** One floats over the next boat, zeppelin, tram or flight master and says where it
goes, so after a few trips you'll know the docks by heart. Another marks the end of your walk.

**📜 Follow my quests.** Right-click the fairy on your minimap and the line leads to your next quest objective or
turn-in. It goes by the quest you've focused, or else the nearest one you're watching. Once your focused quest is
handed in, it waits for you to pick the next. It uses [Questie](https://github.com/Questie/Questie) if you have it.
Untrack or unfocus the quest and
the line goes. Whichever you chose last wins: your Alt-click, or a quest you select.

**👻 The way back to your body.** Die, release, and the line leads there by itself, straight over water, since ghosts
don't mind. Once you're alive again, it picks up where you left off.

<p align="center">
  <img src="docs/images/more.png" alt="Follow your quests, and find your way back to your body">
</p>

**🧭 The same route everywhere.** On the ground, on the world map and on the minimap.

**🤫 Nothing in your way.** While you're walking there is only the line. A message appears when there's something else to
do, then leaves.

## Pick your message

Four looks for the message at the top of the screen. Choose one under **Top message** in the settings.

<p align="center">
  <img src="docs/images/styles.png" alt="The four message styles: Fairy, Plaque, GPS and Floating words">
</p>

<sub>Apart from the Stormwind screenshot, pictures on this page are drawings. The game uses its own lettering.</sub>

## Make it yours

Click the fairy on your minimap, or type `/navi settings`.

| Setting | What it does |
|---|---|
| **Prefer roads** | Keeps to roads, even where that is a good deal longer than cutting across; off, it takes the shortest way you can walk |
| **Efficiency or Convenience** | How many minutes a trip with changes has to save before Navi picks it over one flight all the way. 5 to begin with; 0 always takes the quickest |
| **Line color, opacity, thickness** | Loud or subtle, any color you like |
| **Curve from you, Corner softness, Pull towards you** | How gently the line leaves your feet, rounds its corners and leans your way. The moving picture at the top shows what you'll get, and **Reset curve** puts just these three back |
| **Hide in combat** | Clears the line off the ground while you fight |
| **Show on minimap** | Draws your route there too |
| **Minimap pin** | Navi flies ahead of you on the minimap, or a plain dot in the line's color does |
| **Friend of Fishes** | Allows long swims when they're quicker. Off unless you like it wet |
| **Follow my quests** | Leads you from one quest objective to the next. Off until you turn it on |
| **Show the way to your body** | Leads you back after you die. On unless you'd rather wander |
| **Top message** | Fairy, Plaque, GPS or Floating words |
| **Reset all** | Puts everything back |

## Install

1. Download `Navi-<version>.zip` from the [latest release](https://github.com/darkharasho/navi/releases/latest).
2. Close the game and unzip it into `World of Warcraft/_forever_/Interface/AddOns`. To update, delete the old `Navi` and
   `Navi_Maps` folders first; your settings stay.
3. Start the game.

You need both folders: `Navi` is the addon, `Navi_Maps` is what it knows about the world.

## Good to know

- The game doesn't tell addons what is in front of what, so the line hides behind hills
  but can show through buildings, trees and characters.
- In towns the line keeps mostly clear of walls. It can still touch one, above all near the start or end of a trip
  indoors; walk round it.
- It has mostly been played as Alliance. Horde trips have only been tested in simulation.
- There is no line inside the Deeprun Tram, which has no map. Navi tells you what to do instead.
- Open a flight master's map once, and Navi knows your flight points from then on.

## For the curious

<details>
<summary><b>How do you draw on the ground when addons can't?</b></summary>
<br>

The game won't tell an addon where the camera is. It does have a waypoint marker that floats over a spot in the world,
though, and an addon can see where on the screen that marker lands. Navi plants one, watches how it moves, and works out
the camera's angle, distance and height from it. Then it knows where on your screen each yard of the route belongs, and
draws it there every frame.

</details>

<details>
<summary><b>Building and testing</b></summary>
<br>

There is nothing to build. The tests run outside the game with LuaJIT, against a pretend client:

```sh
tests/run.sh       # every test
NAVI_ADDONS="/path/to/_forever_/Interface/AddOns" tools/install.sh   # and, if they pass, copies it into the game
```

Tests that need the game installed, or a checkout of the original engine, say so and are skipped where it is missing.

`tools/import_engine.py` brings in the route engine. `tools/import_terrain.py` reads ground heights from your own copy
of the game, `tools/import_floors.py` the floors of its buildings, bridges and docks, and `tools/import_walls.py` the walls
and other things the line keeps clear of.
`tools/import_climbs.py` works out from those what nobody can climb, so that the line goes round it.

</details>

## Thanks

Navi stands on [**Shortest Path Forever**](https://github.com/cjber/shortest-path-forever) by cjber, which supplies the
route engine, travel data and walking maps. The way it reads the camera comes from Drawcraft's published write-up. The
idea comes from RuneLite's Shortest Path plugin.

Licensed under [GPL-3.0-or-later](LICENSE). Everything bundled, and what it was made from, is in [NOTICE.md](NOTICE.md).
World of Warcraft belongs to Blizzard Entertainment, who have nothing to do with this addon.

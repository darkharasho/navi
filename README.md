# Navi

A World of Warcraft: Forever addon by darkharasho. Pick a spot on your map and follow a line on the ground to it.

## Using it

- Hold **Alt** and click a spot on your world map. The line appears on the ground, on the map and on the minimap. Follow it.
- When there is something else to do, such as taking a boat or a flight, a message near the top of the screen says
  what, and how far off it is.
- `/navi settings` picks how that message looks, under "Top message": Fairy, Plaque, GPS or Floating words.
- Signs stand over the boat, zeppelin, tram or flight master to go to next, and over the end of your walk.
- To stop, Alt-click the destination marker or type `/navi`. Alt-click somewhere else to go there instead.

The line is drawn over the picture, so it does not hide behind buildings, trees or characters.

## Follow my quests

Turn it on in the settings, or right-click the Navi button on the minimap (off until you do, and remembered for each
character). Navi then draws the way to your next quest objective, or to whom a finished quest is handed in: the quest
you have focused if there is one, otherwise the nearest among those you watch. It stays with that objective until it is
done, lets the line go while you are there, and moves on to the next by itself. Your own Alt-click comes first; when
you get there, the quests take over again. To stop, right-click the button again or type `/navi` while a quest line is
drawn.

Places come from [Questie](https://github.com/Questie/Questie) when you have it, and otherwise from the game's own
quest markers.

## Settings

Click the Navi button on the minimap, or type `/navi settings`. Drag the button to move it round the minimap.

You can have it prefer roads, pick the line's color, opacity and thickness, hide the line on the ground while you're
fighting, show your route on the minimap or not, and, as a Friend of Fishes, be sent on long swims when they're
quicker. **Reset** puts all of these back.

## Installing

Copy the `Navi` and `Navi_Maps` folders into your game's `_forever_/Interface/AddOns` folder and restart the game.

## Licence and credits

GPL-3.0-or-later ([LICENSE](LICENSE)). Routes, travel data and walking maps come from
[Shortest Path Forever](https://github.com/cjber/shortest-path-forever) by cjber. The camera method comes from
Drawcraft's published write-up. Everything bundled and what it is built from is listed in [NOTICE.md](NOTICE.md).

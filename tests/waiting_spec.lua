-- A search of half a minute: the card says so all the while, walking about does not start it over, and once a line is
-- up it stays until the next one is ready.
jit.off() -- the game's Lua has no compiler

local client = dofile("tests/client.lua")
local Navi = client.login()
client.useZones(NaviPathData.ns.Zones)
local player = client.player
player.map, player.x, player.y = 0, -4821, -1152
client.step(60)

local function pace(frame) -- back and forth over 40 yards, at a run
	local yards = frame / 60 * 7 % 80
	player.x = -4821 + math.min(yards, 80 - yards)
	client.step(1)
end

Navi.Trip.Start({ map = 0, x = -6510, y = -1160 }) -- Thorium Point, over 5,000 yards round the mountains
local took
for frame = 1, 90 * 60 do
	pace(frame)
	local shown = Navi.Trip.Snapshot()
	if shown.path then
		took = frame / 60
		break
	end
	assert(shown.state == "planning", ("after %.1f s of searching the card is %s"):format(frame / 60, tostring(shown.state)))
	assert(frame < 65 or shown.text == "Finding the way...", ("after %.1f s the card says %s"):format(frame / 60, tostring(shown.text)))
end
assert(took, "no line in 90 s of walking about")

local first = Navi.Trip.Snapshot().path
player.x, player.y = -4900, -960 -- off the line, by the Military Ward
local again
for frame = 1, 90 * 60 do
	client.step(1)
	local shown = Navi.Trip.Snapshot()
	assert(shown.path, ("the line went %.1f s after leaving it"):format(frame / 60))
	if shown.path ~= first then
		again = frame / 60
		break
	end
end
assert(again, "never planned again from off the line")
print(("waiting: a line after %.1f s, the next after %.1f s"):format(took, again))

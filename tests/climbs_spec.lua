-- The drawn walk goes up nothing a player cannot climb, on the real maps: neither cliffs nor walls, and it keeps to
-- the road. Measured against the true ground, without the addon's own check of the same.
local client = dofile("tests/client.lua")
NaviDB = { preferRoads = true }
local Navi = client.login()
local ns, Engine, Terrain = NaviPathData.ns, Navi.Engine, Navi.Terrain
client.useZones(ns.Zones)
assert(Engine.LoadMaps(), "maps did not load")
client.player.level = 20

local failures = 0
local function expect(ok, message)
	if not ok then
		failures = failures + 1
		print("not ok " .. message)
	end
end

local function go(trip)
	Engine.Clear()
	client.step(5)
	local p = client.player
	p.map, p.x, p.y = trip.map, trip.from[1], trip.from[2]
	Engine.Go({ map = trip.map, x = trip.to[1], y = trip.to[2] })
	for frame = 1, 7200 do
		client.step(1)
		local plan = Engine.Plan()
		if frame > 120 and plan and not plan.provisional and not Engine.Status() and not ns.JourneyStatus() then
			assert(#Engine.errors == 0, Engine.errors[1])
			return plan
		end
	end
	error("still planning")
end

local DIGIT = {}
for i = 1, 64 do
	DIGIT[("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"):byte(i)] = i - 1
end

local clusters = {}
local function painted(map, x, y)
	local st = ns.PathGrid.State(map)
	local C = st.C
	local gx, gy = math.floor((x - st.x0) / st.cs), math.floor((y - st.y0) / st.cs)
	local k = math.floor(gx / C) * st.ny + math.floor(gy / C)
	local id = map * 1e7 + k
	if not clusters[id] then
		local set, runs, cell = {}, ns.RoadCells[map][k + 1] or "", 0
		for i = 1, #runs, 3 do
			local n = DIGIT[runs:byte(i)] * 64 + DIGIT[runs:byte(i + 1)]
			for j = cell, cell + n - 1 do set[j] = DIGIT[runs:byte(i + 2)] > 0 end
			cell = cell + n
		end
		clusters[id] = set
	end
	return clusters[id][(gx % C) * C + gy % C]
end

local function byRoad(map, x, y)
	for dx = -8, 8, 8 do
		for dy = -8, 8, 8 do
			if painted(map, x + dx, y + dy) then return true end
		end
	end
end

local APART = 0.25 -- yards
local CLIFF, STEEP = math.tan(math.rad(50)), math.tan(math.rad(35))

-- yards of the walks up open ground over 50 degrees and over 35, how often they step up a wall, how long they are
-- and how much of that is by a road
local function measure(plan)
	local cliff, steep, walls, yards, road = 0, 0, 0, 0, 0
	for _, leg in ipairs(plan.legs) do
		local points = leg.mode == "walk" and leg.walkPoints or {}
		local feet, above = nil, 0
		for i = 2, #points do
			local a, b = points[i - 1], points[i]
			local long = math.sqrt((b.x - a.x) ^ 2 + (b.y - a.y) ^ 2)
			local n = math.max(1, math.ceil(long / APART))
			local before, wasFloor
			if b.jump or a.jump then feet = nil end
			for s = 0, a.jump and -1 or n do
				local t = s / n
				local x, y, z = a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t, a.z + (b.z - a.z) * t
				local h, _, floor = Terrain.Floor(a.map, x, y, z, 3)
				h = h or Terrain.Height(a.map, x, y)
				if h and math.abs(h - z) > 5 then h = nil end
				if h and before and not floor and not wasFloor and long > 0 then
					local slope = (h - before) / (long / n)
					if slope > CLIFF then cliff = cliff + long / n end
					if slope > STEEP then steep = steep + long / n end
				end
				before, wasFloor = h, floor
				-- the feet go up a stair at a time; a surface over 2.5 yd above them for 2 yd was not walked onto
				local on = feet and Terrain.Floor(a.map, x, y, feet, 1.6)
				if on and math.abs(on - feet) <= 1.6 then
					feet = on
				elseif h and (not feet or h < feet) then
					feet = h
				end
				above = h and feet and h - feet > 2.5 and above + long / n or 0
				if above > 2 then walls, feet, above = walls + 1, h, 0 end
				if s > 0 then
					yards = yards + long / n
					if s % 8 == 0 and byRoad(a.map, x, y) then road = road + 8 * long / n end
				end
			end
		end
	end
	return cliff, steep, walls, yards, 100 * road / math.max(1, yards)
end

-- each walk up a cliff or a wall before the climbs were priced (2026-12-28). road: percent it must keep to one, 5 less
-- than measured; steep: yards it may go up over 35 degrees, 10 where not said, and more only where it was measured so
local WALKS = {
	{ name = "Duskwood", map = 0, from = { -10981, -1381 }, to = { -10341, -411 }, road = 69 },
	{ name = "Elwynn", map = 0, from = { -9142, -291 }, to = { -9685, -619 }, road = 72 },
	{ name = "Loch Modan", map = 0, from = { -5298, -2723 }, to = { -5703, -3927 }, steep = 30, road = 8 },
	{ name = "Lakeshire's hills", map = 0, from = { -9249, -2153 }, to = { -8997, -2275 }, road = 26 },
	{ name = "Redridge", map = 0, from = { -9710, -3067 }, to = { -9024, -2493 }, road = 27 },
	{ name = "Wetlands", map = 0, from = { -2651, -2453 }, to = { -3419, -2437 }, steep = 20, road = 75 },
	{ name = "Dun Morogh", map = 0, from = { -5797, -427 }, to = { -5523, -1334 }, steep = 22, road = 83 },
	{ name = "Stonetalon, a valley", map = 1, from = { 1222, 211 }, to = { 920, 1069 }, road = 21 },
	{ name = "Stonetalon, a ridge", map = 1, from = { 695, 1350 }, to = { 938, 823 }, steep = 70, road = 59 },
	{ name = "Stonetalon, a lake", map = 1, from = { 878, 365 }, to = { 1055, 844 }, steep = 30, road = 54 },
	{ name = "Darkshore", map = 1, from = { 6214, -155 }, to = { 6877, -640 }, steep = 15, road = 30 },
	{ name = "Ashenvale", map = 1, from = { 1787, -1232 }, to = { 1706, -2601 }, road = 34 },
	{ name = "Stormwind Harbour", map = 0, from = { -8640, 1330 }, to = { -8833, 628 } },
	{ name = "to Stormwind Harbour", map = 0, from = { -8400, 630 }, to = { -8600, 1230 } },
}

for _, walk in ipairs(WALKS) do
	local cliff, steep, walls, yards, road = measure(go(walk))
	print(("climbs: %-22s %5.0f yd, %3.0f%% on road, %5.1f yd up over 35 degrees, %4.1f over 50, %d walls"):format(
		walk.name, yards, road, steep, cliff, walls))
	expect(cliff <= 1, walk.name .. ": " .. cliff .. " yd up ground over 50 degrees")
	expect(walls == 0, walk.name .. ": steps up " .. walls .. " walls")
	expect(steep <= (walk.steep or 10), walk.name .. ": " .. steep .. " yd up ground over 35 degrees")
	expect(road >= (walk.road or 0), walk.name .. ": only " .. road .. "% on road")
end

if failures > 0 then os.exit(1) end
print("ok climbs")

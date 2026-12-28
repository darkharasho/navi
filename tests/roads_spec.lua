-- Prefer roads, on the real walking maps: how much of each walk is on a painted road, and the switch for it.
jit.off() -- the game's Lua has no compiler

local client, Navi, ns, Engine

local function check(ok, message)
	if not ok then error(message, 2) end
end

-- engineDB, naviDB: the saved variables from the last session
local function start(engineDB, naviDB)
	client = dofile("tests/client.lua")
	NaviEngineDB, NaviDB, NaviEngineCharDB = engineDB, naviDB, nil
	Navi = client.login()
	ns, Engine = NaviPathData.ns, Navi.Engine
	client.useZones(ns.Zones)
	check(Engine.LoadMaps(), "maps did not load")
end

local function settle()
	for frame = 1, 7200 do
		client.step(1)
		local plan = Engine.Plan()
		if frame > 120 and plan and not plan.provisional and not Engine.Status() and not ns.JourneyStatus() then
			check(#Engine.errors == 0, "engine error: " .. tostring(Engine.errors[1]))
			return plan
		end
	end
	error("still planning")
end

local function go(trip)
	Engine.Clear()
	client.step(5)
	local p = client.player
	p.map, p.x, p.y = trip.map, trip.from[1], trip.from[2]
	Engine.Go({ map = trip.map, x = trip.to[1], y = trip.to[2] })
	return settle()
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

-- yards walked, and the percentage of them within a cell's width of a road
local function measure(plan)
	local yards, road = 0, 0
	for _, leg in ipairs(plan.legs) do
		local points = leg.mode == "walk" and leg.walkPoints or {}
		for i = 2, #points do
			local a, b = points[i - 1], points[i]
			local d = math.sqrt((b.x - a.x) ^ 2 + (b.y - a.y) ^ 2)
			local n = math.max(1, math.ceil(d / 2))
			for s = 0, n - 1 do
				local t = (s + 0.5) / n
				local x, y = a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t
				local on = false
				for dx = -8, 8, 8 do
					for dy = -8, 8, 8 do on = on or painted(a.map, x + dx, y + dy) end
				end
				yards = yards + d / n
				if on then road = road + d / n end
			end
		end
	end
	return yards, 100 * road / math.max(1, yards)
end

-- road: the share measured when the road data was changed; least: what it must beat;
-- short: yards with Follow roads off, measured before the change
local TRIPS = {
	{ name = "the owner's trip", map = 1, from = { 7218, -63 }, to = { 6120, -250 }, road = 60, least = 50, short = 1124 },
	{ name = "Auberdine south", map = 1, from = { 6402, 490 }, to = { 4600, 390 }, road = 95, least = 90, short = 1832 },
	{ name = "Auberdine north-east", map = 1, from = { 6402, 490 }, to = { 7300, -750 }, road = 94, least = 90, short = 1579 },
	{ name = "Crossroads to Ratchet", map = 1, from = { -440, -2650 }, to = { -950, -3700 }, road = 100, least = 95,
		short = 1210 },
	{ name = "Goldshire to Westfall", map = 0, from = { -9464, 62 }, to = { -10629, 1037 }, least = 90, short = 1544 },
	{ name = "a hop with no road", map = 1, from = { 6300, 150 }, to = { 6200, -100 }, short = 292 },
}

local failures = {}
local function expect(ok, message)
	if not ok then
		failures[#failures + 1] = message
		print("FAIL " .. message)
	end
end

---------------------------------------------------------------- on, as a new player has it
start()
check(ns.db.followRoads == true and ns.db.roadDetour == 200,
	"a new player: followRoads " .. tostring(ns.db.followRoads) .. ", roadDetour " .. tostring(ns.db.roadDetour))
local hop
for _, trip in ipairs(TRIPS) do
	local yards, share = measure(go(trip))
	print(string.format("roads: %-22s %5.0f yd, %3.0f%% on road", trip.name, yards, share))
	if trip.road then expect(math.abs(share - trip.road) <= 5, trip.name .. ": " .. share .. "% on road") end
	if trip.least then expect(share > trip.least, trip.name .. ": only " .. share .. "% on road") end
	if not trip.least then hop = yards end
end
expect(hop <= 1.1 * TRIPS[#TRIPS].short, "the hop grew to " .. hop .. " yd")

---------------------------------------------------------------- switched off during a trip
local owner = TRIPS[1]
local on = measure(go(owner))
Engine.PreferRoads(false)
check(NaviDB.preferRoads == false, "not saved")
local off = measure(settle())
expect(math.abs(off / owner.short - 1) <= 0.02, "the trip under way was not replanned short: " .. off .. " yd")
Engine.PreferRoads(true)
check(NaviDB.preferRoads == true, "not saved")
local again = measure(settle())
expect(math.abs(again / on - 1) <= 0.02, "the trip under way did not go back to the road: " .. again .. " yd")

Engine.PreferRoads(false)
for _, trip in ipairs(TRIPS) do
	local yards = measure(go(trip))
	expect(math.abs(yards / trip.short - 1) <= 0.02, trip.name .. " with roads off: " .. yards .. " yd")
end

---------------------------------------------------------------- what an earlier session saved
start({ followRoads = true, roadDetour = 50 })
check(ns.db.roadDetour == 200, "a saved 50 stayed: " .. ns.db.roadDetour)
start({ followRoads = true, roadDetour = 200 }, { preferRoads = false })
check(ns.db.followRoads == false, "switched off last session, on again")
Engine.PreferRoads(true)
check(ns.db.followRoads == true and ns.db.roadDetour == 200 and NaviDB.preferRoads == true, "not switched on")

check(#failures == 0, #failures .. " road checks failed")
print("roads: preferred, and switched off and on")

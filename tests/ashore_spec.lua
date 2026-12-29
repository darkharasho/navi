-- Getting off a ship or a zeppelin that the trip did not plan: the pier is the floor, not the water under it.
jit.off() -- the game's Lua has no compiler

local abs, floor = math.abs, math.floor
local client, Navi, ns, Engine, Trip, Terrain

local failures = 0
local function case(name, fn)
	local ok, problem = pcall(fn)
	if not ok then failures = failures + 1 end
	print(ok and "ok   " .. name or "FAIL " .. name .. ": " .. tostring(problem))
end

local QUEST = { 0, -3585.85, -865.16 } -- in Menethil Harbor, past the keep

local function start()
	client = dofile("tests/client.lua")
	NaviDB, NaviCharDB, NaviEngineDB, NaviEngineCharDB = nil, nil, nil, nil
	Navi = client.login()
	ns, Engine, Trip, Terrain = NaviPathData.ns, Navi.Engine, Navi.Trip, Navi.Terrain
	client.useZones(ns.Zones)
	assert(Engine.LoadMaps(), "maps did not load")
end

local function place(map, x, y) client.player.map, client.player.x, client.player.y = map, x, y end
local function run(seconds) for _ = 1, floor(seconds * 60 + 0.5) do client.step(1) end end

-- where the transport is `phase` ms into its round
local function along(route, phase)
	local frames = route.frames
	for i, a in ipairs(frames) do
		local b = frames[i + 1]
		if phase <= a[2] or not b or phase < b[1] and a[6] then return a[3], a[4], a[5] end
		if phase < b[1] then
			local t = (phase - a[2]) / (b[1] - a[2])
			return a[3], a[4] + (b[4] - a[4]) * t, a[5] + (b[5] - a[5]) * t
		end
	end
end

-- the last seconds of a crossing, to where the ship lies at the dock
local function arrive(id, dock, seconds, each)
	local route, stop = ns.Routes[id], nil
	for _, s in ipairs(route.stops) do if s.dock == dock then stop = s end end
	local from, map = stop.arrive - seconds * 1000, nil
	for ms = 0, seconds * 1000, 50 do
		place(along(route, (from + ms) % route.period))
		if map and client.player.map ~= map then client.fire("PLAYER_ENTERING_WORLD") end
		map = client.player.map
		client.step(3)
		if each then each(ms / 1000) end
	end
end

local function walk(spots, each)
	client.player.speed = 9.8 -- in cat form
	for _, to in ipairs(spots) do
		local ax, ay = client.player.x, client.player.y
		local d = ((to[1] - ax) ^ 2 + (to[2] - ay) ^ 2) ^ 0.5
		for s = 9.8 / 60, d, 9.8 / 60 do
			place(0, ax + (to[1] - ax) * s / d, ay + (to[2] - ay) * s / d)
			client.step(1)
			if each then each() end
		end
	end
	client.player.speed = 0
end

local function go() Trip.Start({ map = QUEST[1], x = QUEST[2], y = QUEST[3] }) end

-- from Auberdine's pier over the sea, with what may happen at sea; what the trip said of it
local function voyage(each)
	place(1, 6419.9, 823.9)
	local said = {}
	Trip.OnChange(function(s) said[#said + 1] = s.state .. (s.text and ": " .. s.text or "") end)
	return said, function()
		arrive(295, 9, 79, each)
		run(3)
	end
end

local ALONG = { { -3712, -600 }, { -3718, -612 }, { -3752, -635 }, { -3748, -665 } }
local function onPier()
	walk(ALONG)
	assert(Navi.Line.feet and abs(Navi.Line.feet - 8.7) < 1, "the feet are at " .. tostring(Navi.Line.feet))
	local path = Trip.Snapshot().path
	assert(path and path[1].z and path[1].z > 3, "the line comes out of the water")
end

case("the trip ended and begun again past the crossing: still the same ride, which ends on the pier", function()
	start()
	local again, back
	local said, sail = voyage(function(t)
		if t >= 50 and not again then
			again = true
			assert(Trip.Snapshot().state == "riding", "not riding: " .. Trip.Snapshot().state)
			Trip.Cancel()
		elseif t >= 53 and not back then
			back = true
			go()
		end
		if t > 60 and t < 75 then assert(Trip.Snapshot().state == "riding", "forgotten: " .. Trip.Snapshot().state) end
	end)
	go()
	for _ = 1, 600 do
		run(0.1)
		if Trip.Snapshot().state == "waiting" then break end
	end
	sail()
	assert(said[#said]:find("walking"), said[#said])
	onPier()
end)

case("quest mode, with the quest's place known only once over the sea", function()
	local h = dofile("tests/questclient.lua")
	h.start({ quests = { { id = 98461, title = "Quest", objectives = {}, ready = true, pin = { 1437, QUEST[2], QUEST[3] } } } })
	client, Navi, Trip, Terrain = h.client, h.Navi, h.Trip, h.Navi.Terrain
	ns, Engine = NaviPathData.ns, Navi.Engine
	local info, zones = C_Map.GetMapInfo, { [0] = { 1437 }, [1] = { 1448, 1439 } }
	C_Map.GetMapInfo = function(uiMap)
		local map = info(uiMap)
		if map then map.parentMapID = 9000 + client.maps[uiMap].continent end
		return map
	end
	C_Map.GetMapChildrenInfo = function(parent)
		local list = {}
		for i, uiMap in ipairs(zones[parent - 9000] or {}) do list[i] = { mapID = uiMap } end
		return list
	end
	local _, sail = voyage()
	C_SuperTrack.SetSuperTrackedQuestID(98461)
	h.follow()
	run(5)
	assert(not Trip.Active(), "the place is known already")
	sail()
	assert(Trip.Active(), "no trip")
	onPier()
end)

local PIERS = {
	{ name = "Menethil's north pier", route = 295, dock = 9, spots = { { -3712, -600 }, { -3718, -612 }, { -3752, -635 },
		{ -3757, -648 }, { -3748, -665 }, { -3735, -685 } } },
	{ name = "Menethil's south pier", route = 292, dock = 5, spots = { { -3896.5, -593 }, { -3899.5, -637 }, { -3889, -660 },
		{ -3867, -697 }, { -3836, -748 }, { -3824, -758 }, { -3806, -758 }, { -3769, -752 } } },
}
for _, pier in ipairs(PIERS) do
	for _, when in ipairs({ "at sea", "in the harbour", "on the pier" }) do
		case(pier.name .. ", the trip begun " .. when .. ": the feet and the line are on the pier", function()
			start()
			arrive(pier.route, pier.dock, 60, function(t) if when == "at sea" and t == 30 then go() end end)
			run(2)
			if when == "in the harbour" then go() end
			run(3)
			local clock, on, worst, wet, drawn = 0, nil, 0, 0, 0
			walk(pier.spots, function()
				clock = clock + 1 / 60
				local p = client.player
				if when == "on the pier" and not on and clock > 1 and not Trip.Active() then go() end
				local deck, _, own = Terrain.Floor(0, p.x, p.y, 12, 0)
				on = on or own and clock
				if not on or clock < on + 1.5 then return end
				if Navi.Line.feet and own then worst = math.max(worst, abs(Navi.Line.feet - deck)) end
				-- and once there has been time to plan, the way does not begin with a swim
				if clock < on + 3 then return end
				local path = Trip.Snapshot().path
				drawn = drawn + (path and 1 or 0)
				wet = wet + (path and path[1].z and path[1].z < 3 and 1 or 0)
			end)
			print(("     feet at most %.2f off the pier, %d of %d frames with a line from the water"):format(worst, wet, drawn))
			assert(worst < 1.2, "the feet are off the pier by " .. worst)
			assert(drawn > 60, "no line")
			assert(wet == 0, "the line comes out of the water")
			assert(#Engine.errors == 0, Engine.errors[1])
		end)
	end
end

-- a spot of the stop's own floor, some yards on to it, that the walking map has too
local function landing(dock)
	local w = dock.walk
	local best, least
	for a = -40, 40, 2 do
		for b = -40, 40, 2 do
			local x, y = w.x + a, w.y + b
			local z, _, own = Terrain.Floor(dock.map, x, y, w.z, 3)
			if own and abs(z - w.z) <= 2 and Terrain.Flat(dock.map, x, y, z) and (not least or a * a + b * b < least) then
				best, least = { x, y, z }, a * a + b * b
			end
		end
	end
	return best
end

local stops = {}
start()
for id, route in pairs(ns.Routes) do
	for _, stop in ipairs((route.kind == "boat" or route.kind == "zeppelin") and route.stops or {}) do
		local dock = ns.Docks[stop.dock]
		if dock.walk then stops[#stops + 1] = { id, stop.dock, route.kind, dock } end
	end
end
table.sort(stops, function(a, b) return a[2] < b[2] or a[2] == b[2] and a[1] < b[1] end)
for _, stop in ipairs(stops) do
	local id, number, kind, dock = unpack(stop)
	local spot = Terrain.Has(dock.map) and landing(dock)
	if spot then
		case(("off the %s at %d (%d %.0f, %.0f)"):format(kind, number, dock.map, dock.x, dock.y), function()
			start()
			arrive(id, number, 40)
			run(2)
			local x, y = client.player.x, client.player.y
			client.player.speed = 7
			local steps = floor(((spot[1] - x) ^ 2 + (spot[2] - y) ^ 2) ^ 0.5 / 7 * 60)
			for i = 1, steps do
				place(dock.map, x + (spot[1] - x) * i / steps, y + (spot[2] - y) * i / steps)
				client.step(1)
			end
			client.player.speed = 0
			Trip.Start({ map = dock.map, x = spot[1] + 200, y = spot[2] + 200 })
			run(4)
			local height = Engine.Feet(dock.map, spot[1], spot[2])
			assert(height and abs(height - spot[3]) <= 3, "the engine has them at " .. tostring(height) .. ", not " .. spot[3])
		end)
	else
		print(("--   the %s at %d: no floor of its own in the data"):format(kind, number))
	end
end

---------------------------------------------------------------- where it is not so
local PIER = { -3748, -665 } -- the middle of the north pier, 8.7 over the water

-- in the water under the pier, as the engine has it, with a trip
local function under(before)
	start()
	if before then before() end
	client.swimming = true
	place(0, -3730, -640)
	run(1)
	go()
	run(4)
	for i = 1, 60 do
		place(0, -3730 + (PIER[1] + 3730) * i / 60, -640 + (PIER[2] + 640) * i / 60)
		client.step(3)
	end
	assert(abs(Engine.Feet(0, PIER[1], PIER[2])) < 1, "not in the water to begin with")
end
local function height() return Engine.Feet(0, client.player.x, client.player.y) end
local function wet(what) assert(height() and abs(height()) < 1, what .. ": taken to be at " .. tostring(height())) end

case("swimming under the pier, and with the swimming withheld", function()
	under()
	run(5)
	wet("swimming")
	local asked = IsSwimming
	client.secret("position")
	local secret = C_Map.GetPlayerMapPosition(client.uiMap or 1437, "player")
	secret = secret and secret:GetXY()
	client.secret(false)
	assert(secret ~= nil and not canaccessvalue(secret), "nothing withheld to give")
	IsSwimming = function() return secret end
	run(5)
	IsSwimming = asked
	wet("withheld")
end)

case("said to swim only half a second after jumping in", function()
	under()
	client.swimming = false
	run(0.5)
	client.swimming = true
	run(3)
	wet("late")
end)

case("not swimming under the pier for longer: they are on it", function()
	under()
	client.swimming = false
	run(3)
	assert(abs(height() - 8.7) <= 3, "at " .. height())
end)

case("walking on water, and as a ghost", function()
	under()
	local auras = C_UnitAuras
	C_UnitAuras = { GetAuraDataBySpellName = function(_, name) if name == "Water Walking" then return {} end end }
	client.swimming = false
	run(4)
	C_UnitAuras = auras
	wet("with the aura")
	under()
	client.ghost, client.swimming = true, false
	for _ = 1, 40 do
		Engine.Follow()
		run(0.1)
	end
	wet("a ghost")
end)

case("carried by under a pier: not on it yet", function()
	under()
	client.swimming = false
	for i = 1, 240 do
		place(0, PIER[1] + 8 * math.sin(i / 20), PIER[2] + 8 * math.cos(i / 20) - 8)
		client.step(1)
	end
	wet("carried")
end)

case("in a rowing boat, and with several floors above", function()
	local real, floors = nil, nil
	local function over(list)
		floors = list
		real = real or Terrain.Floor
		Terrain.Floor = function(map, x, y, near, reach, rough)
			local best
			for _, z in ipairs(floors) do
				if z <= near + (reach or 2) and (not best or abs(z - near) < abs(best - near)) then best = z end
			end
			if best then return best, true, true end
			return -1.5, true, false
		end
	end
	under()
	over({ 0.6, 8.7 })
	client.swimming = false
	run(4)
	wet("in the rowing boat")
	real = nil
	under()
	over({ 8.7, 16 })
	client.swimming = false
	run(4)
	assert(abs(height() - 8.7) <= 3, "not the lowest: " .. height())
	real = nil
	under()
	over({})
	client.swimming = false
	run(4)
	wet("no floor known")
end)

if failures > 0 then error(failures .. " failed", 0) end
print("all passed")

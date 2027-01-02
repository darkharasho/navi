-- /navi with map coordinates.
jit.off() -- the game's Lua has no compiler
local client, Navi, Trip, printed
local say, failed = print, 0

local function is(got, want, message)
	if got ~= want then error((message or "") .. " wanted " .. tostring(want) .. ", got " .. tostring(got), 2) end
end

local function near(goal, map, x, y)
	assert(goal, "no trip")
	is(goal.map, map)
	assert(math.abs(goal.x - x) < 0.5 and math.abs(goal.y - y) < 0.5, ("at %.1f %.1f"):format(goal.x, goal.y))
end

local NAMES = { [1429] = "Elwynn Forest", [1436] = "Westfall", [1431] = "Duskwood", [1413] = "The Barrens",
	[1439] = "Darkshore", [1430] = "Deadwind Pass" }
local FIXED = { [4242] = { mapID = 4242, mapType = 5, name = "A cave", parentMapID = 1429 } }

local function case(name, fn)
	client = dofile("tests/client.lua")
	NaviDB, NaviCharDB, NaviEngineDB, NaviEngineCharDB = nil, nil, nil, nil
	Navi = client.login()
	Trip = Navi.Trip
	client.useZones(NaviPathData.ns.Zones)
	local p = client.player
	p.map, p.x, p.y = 0, -9464, 62 -- Goldshire
	client.uiMap = 1429
	local info = C_Map.GetMapInfo
	C_Map.GetMapInfo = function(id)
		local known = info(id)
		if known then known.name = NAMES[id] or known.name end
		return FIXED[id] or known
	end
	printed = {}
	print = function(text) printed[#printed + 1] = text end
	local ok, problem = pcall(fn)
	print = say
	if not ok then failed = failed + 1 end
	say((ok and "ok   " or "FAIL ") .. name .. (ok and "" or ": " .. tostring(problem)))
end

-- the world place of map coordinates, from the zone's box
local function world(id, x, y)
	local z = NaviPathData.ns.Zones[id]
	return z.map, z.maxX - y / 100 * (z.maxX - z.minX), z.maxY - x / 100 * (z.maxY - z.minY)
end

case("in the player's zone, however it is written", function()
	for _, text in ipairs({ "45.8, 58.2", "45.8 58.2", "45.8,58.2", "  45.8 ,  58.2  ", "45.8, 58.2 the old mine" }) do
		SlashCmdList.NAVI(text)
		near(Trip.Goal(), world(1429, 45.8, 58.2))
		Trip.Cancel()
	end
	SlashCmdList.NAVI("45 58")
	near(Trip.Goal(), world(1429, 45, 58))
	is(#printed, 0, "printed:")
end)

case("in a cave of the zone, the zone's coordinates", function()
	client.uiMap = 4242
	SlashCmdList.NAVI("45.8, 58.2")
	near(Trip.Goal(), world(1429, 45.8, 58.2))
end)

case("in a zone named first, in any case or its beginning", function()
	for text, id in pairs({ ["Westfall 45.8, 58.2"] = 1436, ["westf 45.8 58.2"] = 1436, ["elwynn forest 10 20"] = 1429,
		["THE BARRENS 50, 50"] = 1413 }) do
		SlashCmdList.NAVI(text)
		local x, y = text:match("(%d+%.?%d*),?%s+(%d+%.?%d*)")
		near(Trip.Goal(), world(id, tonumber(x), tonumber(y)))
	end
	is(#printed, 0, "printed:")
end)

case("it takes the place of the trip under way", function()
	SlashCmdList.NAVI("45.8, 58.2")
	SlashCmdList.NAVI("40, 60")
	near(Trip.Goal(), world(1429, 40, 60))
end)

case("no such zone, a name two zones begin with, or a number past the map: said, and the trip under way goes on", function()
	SlashCmdList.NAVI("40, 60")
	for _, text in ipairs({ "Atlantis 40, 50", "D 40, 50", "145, 58", "45, 158" }) do
		local before = #printed
		SlashCmdList.NAVI(text)
		is(#printed, before + 1, text)
		near(Trip.Goal(), world(1429, 40, 60))
	end
end)

case("where the game tells no zone, it asks for the name", function()
	client.placeless = true
	SlashCmdList.NAVI("40, 60")
	is(Trip.Active(), false)
	is(#printed, 1)
end)

case("decimal commas, brackets, a slash and a colon", function()
	for _, text in ipairs({ "45,8 58,2", "45,8, 58,2", "45,8,58,2", "(45.8, 58.2)", "45.8 / 58.2", "Elwynn Forest: 45.8, 58.2" }) do
		SlashCmdList.NAVI(text)
		near(Trip.Goal(), world(1429, 45.8, 58.2))
		Trip.Cancel()
	end
	SlashCmdList.NAVI("45,58")
	near(Trip.Goal(), world(1429, 45, 58))
	is(#printed, 0, "printed:")
end)

case("what is not understood is answered, and the trip goes on", function()
	SlashCmdList.NAVI("40, 60")
	for i, text in ipairs({ "45.8", "Westfall", "x 45.8 y 58.2" }) do
		SlashCmdList.NAVI(text)
		is(#printed, i, text)
		near(Trip.Goal(), world(1429, 40, 60))
	end
	for _, text in ipairs({ "stop", " Cancel " }) do
		SlashCmdList.NAVI("40, 60")
		SlashCmdList.NAVI(text)
		is(Trip.Active(), false, text)
	end
end)

case("nothing does what it did", function()
	SlashCmdList.NAVI("")
	is(Trip.Active(), false)
	is(printed[1], "Hold Alt and click a spot on your map, then follow the line.")
	SlashCmdList.NAVI("40, 60")
	SlashCmdList.NAVI("")
	is(Trip.Active(), false)
end)

case("a place by name", function()
	SlashCmdList.NAVI("sfk")
	near(Trip.Goal(), 0, -230.99, 1571.57)
	is(#printed, 1, "printed:")
	is(printed[1], "Navi: going to Shadowfang Keep (the way in).")
end)

case("a town by name", function()
	SlashCmdList.NAVI("Goldshire")
	near(Trip.Goal(), 0, -9463, 16)
	is(#printed, 1, "printed:")
	is(printed[1], "Navi: going to Goldshire (the inn).")
	SlashCmdList.NAVI("tm")
	is(printed[2], "Navi: going to Tarren Mill (the flight master).")
end)

case("a place replaces the trip", function()
	SlashCmdList.NAVI("45 58")
	SlashCmdList.NAVI("sfk")
	near(Trip.Goal(), 0, -230.99, 1571.57)
end)

case("several places", function()
	SlashCmdList.NAVI("razorfen")
	is(Trip.Active(), false)
	is(printed[1], "Navi: razorfen could be Razorfen Kraul or Razorfen Downs. Type more of the name.")
end)

case("too many places", function()
	local find = Navi.Places.Find
	Navi.Places.Find = function()
		local all = {}
		for i, entry in ipairs(Navi.Places.List()) do all[i] = entry end
		return all
	end
	SlashCmdList.NAVI("s")
	Navi.Places.Find = find
	is(Trip.Active(), false)
	is(#printed, 1)
	local names = printed[1]:match("^Navi: s could be (.-)…%. Type more of the name%.$")
	assert(names, printed[1])
	local count = select(2, names:gsub(", ", "")) + 1
	is(count, 6, names)
end)

case("a door past the maps", function()
	local cave = { map = 1, x = 4151, y = 896, z = -17 }
	local door = NaviPathData.ns.Entrances[48]
	Navi.Unmapped.Door = function(map, x, y)
		if map == door.map and x == door.x and y == door.y then return cave end
	end
	SlashCmdList.NAVI("bfd")
	near(Trip.Goal(), 1, 4151, 896)
	is(#printed, 1, "printed:")
	is(printed[1], "Navi: going to Blackfathom Deeps. The maps end before its door, so I'll take you as far as they go.")
end)

case("coordinates still first", function()
	SlashCmdList.NAVI("aq40")
	local door = NaviPathData.ns.Entrances[531]
	near(Trip.Goal(), door.map, door.x, door.y)
	Trip.Cancel()
	SlashCmdList.NAVI("Westfall 45.8, 58.2")
	near(Trip.Goal(), world(1436, 45.8, 58.2))
end)

case("unknown words", function()
	SlashCmdList.NAVI("h")
	is(Trip.Active(), false)
	SlashCmdList.NAVI("nowhere")
	is(Trip.Active(), false)
	assert(printed[2]:find("/navi deadmines", 1, true), printed[2])
end)

if failed > 0 then
	print(failed .. " failed")
	os.exit(1)
end

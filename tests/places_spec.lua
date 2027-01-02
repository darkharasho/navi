-- Places by name: the list of dungeons and towns /navi knows, and how a typed name finds one.
jit.off() -- the game's Lua has no compiler
local client, Navi, Places
local say, failed = print, 0

local function is(got, want, message)
	if got ~= want then error((message or "") .. " wanted " .. tostring(want) .. ", got " .. tostring(got), 2) end
end

local function case(name, fn)
	client = dofile("tests/client.lua")
	NaviDB, NaviCharDB, NaviEngineDB, NaviEngineCharDB = nil, nil, nil, nil
	Navi = client.login()
	Places = Navi.Places
	local ok, problem = pcall(fn)
	if not ok then failed = failed + 1 end
	say((ok and "ok   " or "FAIL ") .. name .. (ok and "" or ": " .. tostring(problem)))
end

local function only(text, name)
	local found = Places.Find(text)
	is(#found, 1, text .. ": how many")
	is(found[1].name, name, text .. ":")
end

local function compact(text) return (text:lower():gsub("[^%w]", "")) end

case("short names", function()
	only("dm", "Deadmines")
	only("bb", "Booty Bay")
	only("DM EAST", "Dire Maul")
	only("dmw", "Dire Maul")
	only("xroads", "The Crossroads")
end)

case("full and started names", function()
	only("deadmines", "Deadmines")
	only("dead", "Deadmines")
	only("stormwind", "Stormwind")
	only("stock", "Stormwind Stockade")
	only("Booty Bay", "Booty Bay")
end)

case("apostrophes and spaces", function()
	for _, text in ipairs({ "zul'farrak", "zulfarrak", "Zul’Farrak", "ZUL FARRAK" }) do only(text, "Zul'Farrak") end
end)

case("several", function()
	is(#Places.Find("razorfen"), 2)
	is(#Places.Find("nothing like it"), 0)
	is(#Places.Find(""), 0)
end)

case("one or two letters are only ever a short name", function()
	for _, text in ipairs({ "h", "i", "x", "v", "s", "ah", "on", "go", "me", "te" }) do is(#Places.Find(text), 0, text) end
	for _, text in ipairs({ "dm", "if", "bb", "st", "sw", "tm" }) do is(#Places.Find(text), 1, text) end
	only("gol", "Goldshire")
end)

case("no short name twice", function()
	local owner = {}
	for _, entry in ipairs(Places.List()) do
		local full = compact(entry.name)
		assert(not owner[full] or owner[full] == entry, full .. " twice")
		owner[full] = entry
	end
	for _, entry in ipairs(Places.List()) do
		for _, short in ipairs(entry.short or {}) do
			local key = compact(short)
			assert(not owner[key] or owner[key] == entry, key .. " belongs to " .. (owner[key] and owner[key].name or "?")
				.. " and " .. entry.name)
			owner[key] = entry
		end
	end
end)

case("every place has a spot", function()
	local entrances = NaviPathData.ns.Entrances
	local count = 0
	for _, entry in ipairs(Places.List()) do
		count = count + 1
		if entry.dungeon then assert(entrances[entry.dungeon], entry.name .. ": no door " .. entry.dungeon) end
		if entry.inn then assert(Navi.Engine.Spawn(entry.map, entry.inn), entry.name .. ": no innkeeper " .. entry.inn) end
		local spot = Places.Spot(entry)
		assert(spot and spot.map and spot.x and spot.y, entry.name .. ": no spot")
	end
	assert(count > 70, "only " .. count .. " places")
end)

case("a town's spot is its innkeeper", function()
	local spot = Places.Spot(Places.Find("goldshire")[1])
	is(spot.map, 0)
	is(spot.x, -9463)
	is(spot.y, 16)
	is(spot.z, 58)
end)

case("a door past the maps", function()
	local cave = { map = 1, x = 1, y = 2, z = 3 }
	local door = NaviPathData.ns.Entrances[48]
	Navi.Unmapped.Door = function(map, x, y)
		if map == door.map and x == door.x and y == door.y then return cave end
	end
	local spot, past = Places.Spot(Places.Find("bfd")[1])
	is(past, cave)
	is(spot.map, 1)
	is(spot.x, 1)
	is(spot.y, 2)
	is(spot.z, 3)
	local other, none = Places.Spot(Places.Find("sfk")[1])
	is(none, nil)
	is(other.x, -230.99)
end)

if failed > 0 then
	say(failed .. " failed")
	os.exit(1)
end

-- The line keeps clear of walls, planters and stalls, goes through doors, and begins at a player beside it.
jit.off() -- the game's Lua has no compiler
local max, sqrt, ceil = math.max, math.sqrt, math.ceil

local failures = 0
local function test(name, fn)
	local ok, err = pcall(fn)
	if ok then
		print("ok   " .. name)
	else
		failures = failures + 1
		print("FAIL " .. name .. "\n     " .. tostring(err))
	end
end

local client = dofile("tests/client.lua")
local Navi = client.login()
local ns, Engine = NaviPathData.ns, Navi.Engine
client.useZones(ns.Zones)
assert(Engine.LoadMaps(), "maps did not load")
local Walls, Terrain = Navi.Walls, Navi.Terrain

local function go(map, from, to)
	Engine.Clear()
	client.step(5)
	local p = client.player
	p.map, p.x, p.y = map, from[1], from[2]
	if from[3] then Engine.StandOn({ map = map, x = from[1], y = from[2], z = from[3] }) end
	Engine.Go({ map = map, x = to[1], y = to[2], z = to[3] })
	for frame = 1, 7200 do
		client.step(1)
		local plan = Engine.Plan()
		if frame > 120 and plan and not plan.provisional and not Engine.Status() and not ns.JourneyStatus() then
			assert(#Engine.errors == 0, "engine error: " .. tostring(Engine.errors[1]))
			return plan
		end
	end
	error("still planning")
end

-- every half yard of a walk: see(x, y, what is stood on, x, y and height before, yards along, yards in all)
local function follow(map, points, see)
	local all, along = 0, 0
	for i = 2, #points do all = all + sqrt((points[i].x - points[i - 1].x) ^ 2 + (points[i].y - points[i - 1].y) ^ 2) end
	local f, px, py = points[1].z, points[1].x, points[1].y
	for i = 2, #points do
		local a, b = points[i - 1], points[i]
		local long = sqrt((b.x - a.x) ^ 2 + (b.y - a.y) ^ 2)
		local n = max(1, ceil(long / 0.5))
		for s = 1, n do
			local x, y, z = a.x + (b.x - a.x) * s / n, a.y + (b.y - a.y) * s / n, a.z + (b.z - a.z) * s / n
			local h = Terrain.Floor(map, x, y, z, 2) or z
			along = along + long / n
			see(x, y, h, px, py, f, along, all)
			px, py, f = x, y, h
		end
	end
	return all
end

-- the same trip planned without the wall data: the line as it was before there was any
local function before(map, from, to)
	local kept = NaviPathData.walls
	NaviPathData.walls = nil
	local ok, plan = pcall(go, map, from, to)
	NaviPathData.walls = kept
	return assert(ok and plan, plan)
end

local function walked(map, points)
	local walls, tight, yards = 0, 0, 0
	local all = follow(map, points, function(x, y, h, px, py, f, along, whole)
		if along > 4 and along < whole - 4 then
			yards = yards + 0.5
			if Walls.Between(map, px, py, f, x, y, h) then walls = walls + 1 end
			if Walls.Near(map, x, y, h) >= 2 then tight = tight + 0.5 end
		end
	end)
	return walls, tight, yards, all
end

test("the data: the owner's corner has its house, planter and brazier, and the street beside them is clear", function()
	for name, at in pairs({ ["house's corner"] = { -8473.5, 558.5 }, planter = { -8478.5, 551.5 }, brazier = { -8463, 563 } }) do
		local near = 0
		for a = -2, 2 do
			for b = -2, 2 do near = max(near, Walls.Near(0, at[1] + a, at[2] + b, 98)) end
		end
		assert(near == 3, "no " .. name)
	end
	for _, at in ipairs({ { -8485.8, 553.3 }, { -8481, 560 }, { -8475, 566 } }) do
		assert(Walls.Near(0, at[1], at[2], 98) < 2, "a wall in the street at " .. at[1] .. ", " .. at[2])
	end
end)

-- from the game's own triangles: the planter's posts, the corners of the house, the brazier
local THINGS = { { -8481.98, 547.76 }, { -8481.38, 548.46 }, { -8479.16, 551.06 }, { -8478.55, 551.77 }, { -8477.1, 553.2 },
	{ -8472, 549.3 }, { -8469.2, 563.7 }, { -8463, 563 } }

test("the owner's trip: past the planter, the house and the brazier, in the street", function()
	for _, from in ipairs({ { -8500, 525 }, { -8520, 515 }, { -8495, 540 } }) do
		local plan = go(0, from, { -4830, -1150 })
		local points, least, what = plan.legs[1].walkPoints, math.huge, nil
		follow(0, points, function(x, y)
			for i, at in ipairs(THINGS) do
				local d = sqrt((x - at[1]) ^ 2 + (y - at[2]) ^ 2)
				if d < least then least, what = d, i end
			end
		end)
		assert(least >= 0.9, string.format("%.1f yd from thing %d", least, what))
		local walls = walked(0, points)
		assert(walls == 0, walls .. " walls in the way")
	end
end)

-- from person to person: these once went through a house or two
local WALKS = {
	{ map = 0, from = { -9473, -27, 58 }, to = { -9472, 34, 64 } },
	{ map = 0, from = { -9466, 74, 58 }, to = { -9473, -5, 50 } },
	{ map = 0, from = { -9532, 68, 60 }, to = { -9467, -6, 50 } },
	{ map = 0, from = { -8608, 358, 100 }, to = { -8821, 598, 96 } },
	{ map = 0, from = { -8832, 614, 94 }, to = { -8817, 357, 101 } },
	{ map = 0, from = { -8714, 801, 98 }, to = { -8877, 542, 107 } },
}

test("walks between people in Goldshire and Stormwind keep out of walls and off them, and are hardly longer", function()
	local sum = { { 0, 0, 0 }, { 0, 0, 0 } }
	for _, walk in ipairs(WALKS) do
		for n, plan in ipairs({ before(walk.map, walk.from, walk.to), go(walk.map, walk.from, walk.to) }) do
			local walls, tight, _, all = walked(walk.map, plan.legs[1].walkPoints)
			sum[n] = { sum[n][1] + walls, sum[n][2] + tight, sum[n][3] + all }
		end
	end
	local old, new = sum[1], sum[2]
	print(string.format("     %d walls in the way, before %d; %.0f yd close to one, before %.0f; %.0f yd in all, before %.0f",
		new[1], old[1], new[2], old[2], new[3], old[3]))
	assert(old[1] > 20 and new[1] <= old[1] / 5, "walls in the way")
	assert(new[2] <= old[2] / 2, "yards close to one")
	assert(new[3] <= old[3] * 1.12, "yards in all")
end)

-- innkeepers, a banker and a trainer, behind doors and counters
local INDOORS = {
	{ "Goldshire's inn", 0, { -9400, 60, 57 }, { -9462.7, 16.2, 57 } },
	{ "Stormwind's inn", 0, { -8830, 640, 95 }, { -8867.8, 673.5, 97.9 } },
	{ "Ironforge's inn", 0, { -4900, -960, 502 }, { -4840.6, -857.4, 502 } },
	{ "Stormwind's bank", 0, { -8880, 600, 93 }, { -8931, 617, 99.6 } },
	{ "Stormwind's harbour", 0, { -8750, 800, 98 }, { -8640, 1330, 5.2 } },
	{ "the tram, from the Dwarven District", 0, { -8400, 600, 97 }, { -8364, 535, 92 } },
}

test("doors, stairs and gates: people indoors are still reached by about the same way", function()
	for _, one in ipairs(INDOORS) do
		local name, map, from, to = one[1], one[2], one[3], one[4]
		local _, _, _, was = walked(map, before(map, from, to).legs[1].walkPoints)
		local points = go(map, from, to).legs[1].walkPoints
		local last = points[#points]
		local off = sqrt((last.x - to[1]) ^ 2 + (last.y - to[2]) ^ 2)
		assert(off < 6, string.format("%s: ends %.1f yd off", name, off))
		local _, _, _, long = walked(map, points)
		print(string.format("     %s: %d yd, before %d, ends %.1f yd off", name, long, was, off))
		assert(long <= was * 1.2 + 10, name .. ": " .. long .. " yd")
	end
end)

-- up a stair whose foot the walking map has wrong, with walls close by: the way up was given up for the walls' sake; and
-- in an inn, where the way round the walls came out a floor lower
local UPSTAIRS = {
	{ "Theramore's keep", 1, { -3829, -4518 }, { -3735, -4421, 28 } },
	{ "Theramore's keep, from the north", 1, { -3685, -4506 }, { -3735, -4421, 28 } },
	{ "over Ironforge's hall", 0, { -5046, -1266 }, { -4650, -1121, 509 } },
	{ "upstairs in Darkshire", 0, { -10516, -1161 }, { -10557, -1110, 30 } },
}

test("walls keep nobody from where they were going: upstairs too the way ends as near, on the same floor", function()
	for _, one in ipairs(UPSTAIRS) do
		local name, map, from, to = one[1], one[2], one[3], one[4]
		local was, points = before(map, from, to).legs[1].walkPoints, go(map, from, to).legs[1].walkPoints
		local old, last = was[#was], points[#points]
		local far, off = sqrt((old.x - to[1]) ^ 2 + (old.y - to[2]) ^ 2), sqrt((last.x - to[1]) ^ 2 + (last.y - to[2]) ^ 2)
		assert(off <= far + 1 and math.abs(last.z - old.z) <= 1, string.format("%s: ends %.1f yd off at %.1f, before %.1f at %.1f",
			name, off, last.z, far, old.z))
	end
end)

test("without the wall data everything goes on as it did", function()
	assert(before(0, { -8500, 525 }, { -8364, 535, 92 }).legs[1].walkPoints, "no walk")
end)

-- the near end, drawn: the points of the line's first pieces in the world
local function nearEnd(map, points, x, y, frames)
	local Line, Camera = Navi.Line, Navi.Camera
	local seen, View, Player = {}, Camera.View, Camera.Player
	Camera.Player = function() return map, x, y end
	Camera.View = function(px, py, pz)
		seen[#seen + 1] = { px, py, pz }
		return py - y, px - x, 1
	end
	Line.SetPath()
	Line.SetPath(points, {})
	local ok, err = pcall(function()
		for i = 1, frames do
			seen = {}
			Line.Draw(x, y, points[1].z, 1000 + i / 60)
		end
	end)
	Camera.View, Camera.Player = View, Player
	Line.SetPath()
	assert(ok, err)
	return seen
end

local function least(seen, x, y)
	local best = math.huge
	for _, at in ipairs(seen) do best = math.min(best, sqrt((at[1] - x) ^ 2 + (at[2] - y) ^ 2)) end
	return best
end

test("the near end: at the player in an open street, and where it is behind a wall", function()
	local street = { { map = 0, x = -8500, y = 531.8, z = 97.7 }, { map = 0, x = -8484, y = 562, z = 97.4 }, { map = 0, x = -8474, y = 572, z = 96.5 } }
	local seen = nearEnd(0, street, -8493, 556, 120)
	assert(#seen > 0, "nothing drawn")
	local d = least(seen, -8493, 556)
	assert(d <= 2.2, "it begins " .. d .. " yd off")
	-- indoors, with the house's wall between them and the street
	for _, at in ipairs({ { -8468, 553 } }) do
		seen = nearEnd(0, street, at[1], at[2], 120)
		assert(#seen > 0, "nothing drawn")
		local px, py
		for i = 1, #seen do
			local x, y = seen[i][1], seen[i][2]
			if px and (x - px) ^ 2 + (y - py) ^ 2 < 1 then
				local h = Terrain.Floor(0, px, py, 98, 2)
				assert(not (h and Walls.Between(0, px, py, h, x, y, h)), string.format("through a wall at %.1f, %.1f", x, y))
			end
			px, py = x, y
		end
	end
end)

os.exit(failures == 0 and 0 or 1)

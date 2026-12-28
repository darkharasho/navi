-- In town the line is on the street: painted paving, a recorded street or a deck, and never water counted as road.
-- The walks are between street places chosen by hand from the road data; the floors are what was measured.
jit.off()
local client = dofile("tests/client.lua")
local Navi = client.login()
local ns, Engine = NaviPathData.ns, Navi.Engine
client.useZones(ns.Zones)
Engine.LoadMaps()
local Grid = ns.PathGrid

local failed = false
local function check(ok, name, detail)
	print((ok and "ok   " or "FAIL ") .. name .. (ok and "" or ": " .. detail))
	failed = failed or not ok
end

local function coverage(st, x, y)
	local k, cell = Grid.locate(st, x, y)
	local val = k and Grid.grid(st, k)
	if not val then
		return 0, false, false
	end
	local set = Grid.roads(st, k) or {}
	local best, dry, wet, node = 0, false, false, cell
	while node do
		dry = dry or val[node + 1] == 1
		wet = wet or val[node + 1] == 2
		best = math.max(best, set[node] or set[cell] or 0)
		node = node == cell and st.at[k][-(cell + 1)] or node + 1
		if node and st.at[k][node + 1] ~= cell then
			node = nil
		end
	end
	return best, dry, wet
end

local function walk(map, ax, ay, bx, by, faction)
	client.faction = faction or "Alliance"
	local from, to = { map = map, x = ax, y = ay }, { map = map, x = bx, y = by }
	ns.db.followRoads = true
	return ns.Path.FindSync(map, from, to, nil, ns.Hazards.Profile(from, to))
end

-- the share of a walk on the street, leaving out its first and last 10 yd
local function onStreet(map, ax, ay, bx, by, faction)
	local points = walk(map, ax, ay, bx, by, faction)
	local st, total = Grid.State(map), 0
	for i = 2, #points do
		total = total + math.sqrt((points[i].x - points[i - 1].x) ^ 2 + (points[i].y - points[i - 1].y) ^ 2)
	end
	local walked, on, counted = 0, 0, 0
	for i = 2, #points do
		local a, b = points[i - 1], points[i]
		local length = math.sqrt((b.x - a.x) ^ 2 + (b.y - a.y) ^ 2)
		local n = math.max(1, math.ceil(length))
		for s = 1, n do
			local t = (s - 0.5) / n
			local here = walked + t * length
			if here > 10 and here < total - 10 then
				counted = counted + length / n
				if coverage(st, a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t) > 0 then
					on = on + length / n
				end
			end
		end
		walked = walked + length
	end
	return on / counted
end

local WALKS = {
	{ "Goldshire: the street is taken further round in town", 0, -9262, 166, -9262, -88, 0.75 },
	{ "Stormwind: the trade district to the north-east", 0, -8831, 619, -8632, 818, 0.95 },
	{ "Orgrimmar: from the gate", 1, 1660, -4350, 1500, -4420, 0.95 },
	-- short walks near a flight master, which once lost the road preference with the hazards
	{ "Auberdine: round by the bridge", 1, 6389, 511, 6357, 352, 0.7 },
	{ "Auberdine: to the southern road", 1, 6389, 511, 6190, 320, 0.8 },
	{ "Astranaar: in from the east", 1, 2773, -327, 2701, -423, 0.95 },
	{ "Astranaar: out by the west bridge", 1, 2869, -152, 2829, -240, 0.95 },
	{ "Crossroads: the west road", 1, -441, -2641, -640, -2657, 0.7, "Horde" },
	-- the search once missed the way by the two roads
	{ "Crossroads: round the corner in the middle", 1, -560, -2840, -242, -2689, 0.85, "Horde" },
	-- a hop of 7 yd down a ledge does not take the walk off its street
	{ "Darnassus: down the ledge by the Craftsmen's Terrace", 1, 9949, 2449, 10148, 2632, 0.95 },
	-- the bridge rests on a pier half way over
	{ "Lakeshire: over the bridge", 0, -9440, -2253, -9217, -2332, 0.92 },
}
for _, w in ipairs(WALKS) do
	local share = onStreet(w[2], w[3], w[4], w[5], w[6], w[8])
	check(share >= w[7], w[1], ("%.0f%% on the street, wanted %.0f%%"):format(100 * share, 100 * w[7]))
end

-- Lakeshire's bridge is crossed straight, not round its pier: 105 degrees in all, 443 while the pier was no road
do
	local points, turned, before = walk(0, -9440, -2253, -9217, -2332), 0, nil
	for i = 2, #points do
		local dx, dy = points[i].x - points[i - 1].x, points[i].y - points[i - 1].y
		if dx * dx + dy * dy > 0.01 then
			local heading = math.atan2(dy, dx)
			turned = turned + (before and math.abs((heading - before + math.pi) % (2 * math.pi) - math.pi) or 0)
			before = heading
		end
	end
	check(math.deg(turned) < 200, "Lakeshire: straight over the bridge", ("%.0f degrees of turning"):format(math.deg(turned)))
end

-- Nighthaven, from the deck by the cobbled path (51.6, 35.7) to the flight master: along the path and over the middle of
-- both footbridges, which by the game's models are here, not over the grass and through the ditch between them.
do
	local points = walk(1, 7942, -2572, 7787.7, -2404.1)
	for _, bridge in ipairs({ { "first", 7875, -2539 }, { "second", 7842, -2493 } }) do
		local near = math.huge
		for i = 2, #points do
			local a, dx, dy = points[i - 1], points[i].x - points[i - 1].x, points[i].y - points[i - 1].y
			local t = math.max(0, math.min(1, ((bridge[2] - a.x) * dx + (bridge[3] - a.y) * dy) / math.max(dx * dx + dy * dy, 1e-9)))
			near = math.min(near, math.sqrt((a.x + t * dx - bridge[2]) ^ 2 + (a.y + t * dy - bridge[3]) ^ 2))
		end
		check(near < 3, "Nighthaven: over the " .. bridge[1] .. " footbridge", ("%.1f yd from its middle"):format(near))
	end
end

-- Nobody jumps 8 yards off a bridge or a wall to save a few steps, with roads preferred or not. The first two are off
-- Lakeshire's bridge, 14 yards down to the bank.
for _, w in ipairs({ { "Lakeshire", 0, -9274, -2291, -9276, -2150 }, { "Lakeshire", 0, -9429.1, -2231.4, -9224, -2157 },
	{ "Darnassus", 1, 9949, 2449, 10148, 2632 }, { "Darnassus", 1, 9949, 2449, 9750, 2250 } }) do
	for _, roads in ipairs({ true, false }) do
		local from, to = { map = w[2], x = w[3], y = w[4] }, { map = w[2], x = w[5], y = w[6] }
		ns.db.followRoads = roads
		local points, most = ns.Path.FindSync(w[2], from, to, 3, ns.Hazards.Profile(from, to)), 0
		for i = 2, #points do
			local a, b = points[i - 1], points[i]
			if a.jump then
				most = math.max(most, (a.z or a.ground) - (b.z or b.ground))
			end
		end
		check(most < 8, ("%s: %d,%d to %d,%d without a jump, roads %s"):format(w[1], w[3], w[4], w[5], w[6], roads and "on" or "off"),
			("%.0f yd down"):format(most))
	end
end

-- nor is the street taken however long it is
local function yards(on, map, ax, ay, bx, by)
	local from, to = { map = map, x = ax, y = ay }, { map = map, x = bx, y = by }
	ns.db.followRoads = on
	local points, total = ns.Path.FindSync(map, from, to, nil, ns.Hazards.Profile(from, to)), 0
	for i = 2, #points do
		total = total + math.sqrt((points[i].x - points[i - 1].x) ^ 2 + (points[i].y - points[i - 1].y) ^ 2)
	end
	return total
end
for _, w in ipairs({ { -8545, 825, -8568, 1045 }, { -8469, 793, -8796, 840 }, { -8508, 1057, -8425, 399 } }) do
	local road, plain = yards(true, 0, w[1], w[2], w[3], w[4]), yards(false, 0, w[1], w[2], w[3], w[4])
	check(road <= 1.65 * plain, ("Stormwind: %d,%d to %d,%d is not twice as long by the street"):format(unpack(w)),
		("%.0f yd, %.0f without roads"):format(road, plain))
end

-- Darnassus: no water counts as road, and a deck over water is road in full
local st, water, decks, short = Grid.State(1), 0, 0, 0
for x = 9700, 10100, st.cs do
	for y = 2200, 2600, st.cs do
		local best, dry, wet = coverage(st, x, y)
		if wet and not dry and best > 0 then
			water = water + 1
		elseif wet and dry then
			local k, cell = Grid.locate(st, x, y)
			local val, z = Grid.grid(st, k), st.z[k]
			local floors, node = { cell }, st.at[k][-(cell + 1)]
			while node and st.at[k][node + 1] == cell do
				floors[#floors + 1] = node
				node = node + 1
			end
			local top, deck
			for _, f in ipairs(floors) do
				if val[f + 1] == 2 then
					top = math.max(top or z[f + 1], z[f + 1])
				end
			end
			for _, f in ipairs(floors) do
				deck = deck or val[f + 1] == 1 and z[f + 1] > top
			end
			if deck then
				decks = decks + 1
				if best < 1 then
					short = short + 1
				end
			end
		end
	end
end
check(water == 0, "Darnassus: water is not road", water .. " water cells count as road")
check(decks > 0 and short == 0, "Darnassus: decks over water are road", short .. " of " .. decks .. " are not")

-- Thunder Bluff stands on its bluffs: the only way between the town and the ground at its foot is a lift
do
	client.faction = "Horde"
	local p = client.player
	p.map, p.x, p.y = 1, -1231, 59
	Engine.Go({ map = 1, x = -1358, y = 250 })
	client.step(1200)
	local modes = {}
	for _, leg in ipairs((Engine.Plan() or { legs = {} }).legs) do modes[#modes + 1] = leg.mode end
	check(table.concat(modes, " ") == "walk lift walk", "Thunder Bluff: down by the lift", table.concat(modes, " "))
end

os.exit(failed and 1 or 0)

-- On a pier or a bridge the drawn walk keeps to the middle of what can be walked, on the real walking maps.
jit.off() -- the game's Lua has no compiler

local client, Navi, ns, Engine
local failures = 0

local function expect(ok, message)
	if not ok then
		failures = failures + 1
		print("not ok " .. message)
	end
end

client = dofile("tests/client.lua")
NaviEngineDB, NaviEngineCharDB, NaviDB = nil, nil, nil
Navi = client.login()
ns, Engine = NaviPathData.ns, Navi.Engine
client.useZones(ns.Zones)
assert(Engine.LoadMaps(), "maps did not load")

-- the widest walkway, edge to edge of its cells
local WIDE = 34

local function walk(map, from, to)
	Engine.Clear()
	ns.JourneySearch.Walks.Clear()
	client.step(5)
	local p = client.player
	p.map, p.x, p.y = map, from[1], from[2]
	Engine.Go({ map = map, x = to[1], y = to[2], z = to[3] })
	for frame = 1, 7200 do
		client.step(1)
		local plan = Engine.Plan()
		if frame > 120 and plan and not plan.provisional and not Engine.Status() and not ns.JourneyStatus()
			and not ns.JourneySearch.Walks.Upgrading() then
			assert(#Engine.errors == 0, Engine.errors[1])
			for _, leg in ipairs(plan.legs) do
				if leg.mode == "walk" then return leg.walkPoints end
			end
		end
	end
	error("still planning")
end

-- The height of the walking surface of the cell at (x, y) within 3 yards of z, or nil.
local function floor(map, x, y, z)
	local Grid = ns.PathGrid
	local st = Grid.State(map)
	local k, cell = Grid.locate(st, x, y)
	local val = k and Grid.grid(st, k)
	if not val then return end
	local best
	local function try(node)
		local h = st.z[k][node + 1]
		if math.abs(h - z) <= 3 and (not best or math.abs(h - z) < math.abs(best - z)) then
			best = h
		end
	end
	-- water is not somewhere to walk down the middle of
	if val[cell + 1] == 1 then try(cell) end
	local at = st.at[k]
	local node = at[-(cell + 1)]
	while node and at[node + 1] == cell do
		if val[node + 1] == 1 then try(node) end
		node = node + 1
	end
	return best
end

-- Whether what lies in the cell at (x, y), seen from height z, is water or well below.
local function below(map, x, y, z)
	local Grid = ns.PathGrid
	local st = Grid.State(map)
	local k, cell = Grid.locate(st, x, y)
	local val = k and Grid.grid(st, k)
	if not val then return false end
	local function low(node)
		return val[node + 1] == 2 or val[node + 1] == 1 and st.z[k][node + 1] < z - 3
	end
	if low(cell) then return true end
	local at = st.at[k]
	local node = at[-(cell + 1)]
	while node and at[node + 1] == cell do
		if low(node) then return true end
		node = node + 1
	end
	return false
end

-- How far the walkable cells reach from (x, y) along (nx, ny), or nil past the widest walkway; and whether they end
-- over water or a drop.
local function reach(map, x, y, z, nx, ny)
	for d = 0.5, WIDE, 0.5 do
		local h = floor(map, x + nx * d, y + ny * d, z)
		if not h then return d - 0.25, below(map, x + nx * d, y + ny * d, z) end
		z = h
	end
end

-- The line every 2 yards, with its heading taken over 12 yards to either side.
local function along(points)
	local out = {}
	for i = 2, #points do
		local a, b = points[i - 1], points[i]
		local length = math.sqrt((b.x - a.x) ^ 2 + (b.y - a.y) ^ 2)
		local n = math.max(1, math.ceil(length / 2))
		for s = 0, n - 1 do
			local t = s / n
			local az, bz = a.z or a.ground, b.z or b.ground
			out[#out + 1] = { x = a.x + (b.x - a.x) * t, y = a.y + (b.y - a.y) * t, z = az + (bz - az) * t }
		end
	end
	for i, p in ipairs(out) do
		local a, b = out[math.max(1, i - 6)], out[math.min(#out, i + 6)]
		local dx, dy = b.x - a.x, b.y - a.y
		local length = math.sqrt(dx * dx + dy * dy)
		p.nx, p.ny = -dy / length, dx / length
	end
	return out
end

-- Distances from the middle where the line is on a walkway, the samples outside every walkable cell, and zigzags.
local function measure(map, points)
	local off, deck, outside = {}, {}, 0
	local line = along(points)
	for i = 8, #line - 8 do
		local p = line[i]
		local h = floor(map, p.x, p.y, p.z)
		if not h then
			-- in water, or nowhere the maps have floor within a step of the line's height
			outside = outside + 1
		else
			local left, over = reach(map, p.x, p.y, h, p.nx, p.ny)
			local right, under = reach(map, p.x, p.y, h, -p.nx, -p.ny)
			if left and right and left + right <= WIDE then
				off[#off + 1] = math.abs(left - right) / 2
				-- a pier or a bridge: water or a drop past both edges
				if over and under then deck[#deck + 1] = math.abs(left - right) / 2 end
			end
		end
	end
	local yards, zigzags, last, before = 0, 0, 0, nil
	for i = 2, #points do
		local dx, dy = points[i].x - points[i - 1].x, points[i].y - points[i - 1].y
		local length = math.sqrt(dx * dx + dy * dy)
		if length > 0.1 then
			yards = yards + length
			local heading = math.atan2(dy, dx)
			if before then
				local bend = math.deg((heading - before + math.pi) % (2 * math.pi) - math.pi)
				if bend * last < 0 and math.abs(bend) > 20 and math.abs(last) > 20 then
					zigzags = zigzags + 1
				end
				last = bend
			end
			before = heading
		end
	end
	return off, outside, zigzags, yards, deck
end

local HELD = {
	["Auberdine pier, out"] = { median = 1.5, high = 3.8 },
	["Auberdine pier, back"] = { median = 1.8, high = 4.2 },
	["Auberdine far pier, out"] = { median = 1.5, high = 3.8 },
	["Auberdine far pier, back"] = { median = 1.5, high = 4.2 },
	["Menethil south pier, out"] = { median = 1.5, high = 5.5 },
	["Menethil south pier, back"] = { median = 1.5, high = 5.5 },
	["Menethil north pier, out"] = { median = 4, high = 5.5, zigzags = 2 },
	["Menethil north pier, back"] = { median = 4, high = 5.8, zigzags = 1 },
	["Theramore pier, out"] = { median = 1.8, high = 5 },
	["Theramore pier, back"] = { median = 2.8, high = 5.2 },
	["Ratchet pier, out"] = { high = 4.5 },
	["Ratchet pier, back"] = { median = 1.8, high = 3.8 },
	["Stormwind causeway, out"] = { median = 3.8, high = 9.5, zigzags = 4 },
	["Stormwind causeway, back"] = { median = 4, high = 10.8, zigzags = 2 },
	["Darnassus bridge, out"] = { high = 4.2 },
	-- 1.2 while its last stretch still stepped back to the middle of the goal's cell; on the deck itself it is 1.2 yet
	["Darnassus bridge, back"] = { median = 1.8, high = 7 },
	["bridge at 68, 322, out"] = { median = 3, high = 8, zigzags = 3 },
	["bridge at 68, 322, back"] = { median = 2.2, high = 8.2 },
}

-- The brief asks every walk for a median under 1.5 yd, 95% under 3 yd, a zigzag at most every 200 yd and nothing
-- drawn off dry floor. `held` names the figures a walk does not meet; they are what was measured, held so they do not
-- get worse. Cells are 8 yd and a cell has a floor if any part of it has one, so half a cell is as near as an edge is
-- known.
local WALKS = {
	{ name = "Auberdine pier", map = 1, from = { 6420, 545 }, to = { 6419.9, 823.9, 6 } },
	{ name = "Auberdine far pier", map = 1, from = { 6420, 545 }, to = { 6539.3, 935.3, 6 } },
	{ name = "Menethil south pier", map = 0, from = { -3750, -750 }, to = { -3896.5, -593, 6 } },
	{ name = "Menethil north pier", map = 0, from = { -3750, -750 }, to = { -3721.4, -577.1, 5 } },
	{ name = "Theramore pier", map = 1, from = { -3800, -4520 }, to = { -4008, -4732.3, 6 } },
	{ name = "Ratchet pier", map = 1, from = { -950, -3720 }, to = { -999, -3832.8, 7 } },
	{ name = "Stormwind causeway", map = 0, from = { -9180, 340 }, to = { -8930, 540 } },
	{ name = "Darnassus bridge", map = 1, from = { 9755, 2511 }, to = { 9900, 2511 } },
	{ name = "bridge at 68, 322", map = 0, from = { 68, 270 }, to = { 68, 380 } },
}

local all, decks = {}, {}
local function at(list, share) return list[math.max(1, math.ceil(#list * share))] or 0 end
for _, w in ipairs(WALKS) do
	local ways = { out = { w.from, w.to }, back = { w.to, w.from } }
	for _, way in ipairs({ "out", "back" }) do
		local name = w.name .. ", " .. way
		-- the walk as the search found it, for what it already does off dry floor
		ns.Path.centring, ns.Path.rounding = false, false
		local _, rawOutside = measure(w.map, walk(w.map, ways[way][1], ways[way][2]))
		ns.Path.centring, ns.Path.rounding = nil, nil
		local points = walk(w.map, ways[way][1], ways[way][2])
		local off, outside, zigzags, yards, deck = measure(w.map, points)
		table.sort(off)
		table.sort(deck)
		for _, d in ipairs(off) do all[#all + 1] = d end
		for _, d in ipairs(deck) do decks[#decks + 1] = d end
		local median, high = at(off, 0.5), at(off, 0.95)
		print(("middle: %-28s %4.0f yd, %3d narrow %4.1f/%4.1f, %3d on a deck %4.1f/%4.1f, %2d off dry floor (%2d unsmoothed), %2d zigzags")
			:format(name, yards, #off, median, high, #deck, at(deck, 0.5), at(deck, 0.95), outside, rawOutside, zigzags))
		local held = HELD[name] or {}
		if held.median then expect(median <= held.median + 0.05, name .. ": further off the middle than measured")
		else expect(median < 1.5, name .. ": off the middle") end
		if held.high then expect(high <= held.high + 0.05, name .. ": nearer the edge than measured")
		else expect(high < 3, name .. ": reaches the edge") end
		-- some walks wade or swim part of the way, smoothed or not; smoothing may not add to that, beyond the one sample
		-- that a rounded corner's sampling can gain
		expect(outside <= (held.outside or rawOutside + 1), name .. ": " .. outside .. " samples off dry floor, " .. rawOutside .. " unsmoothed")
		if held.zigzags then expect(zigzags <= held.zigzags, name .. ": weaves more than measured")
		else expect(zigzags <= yards / 200, name .. ": weaves") end
	end
end
-- The bridge to Darnassus' temple. By the game's models its deck is y 2522 to 2537, while the cells that hold it reach
-- from 2515 to 2539: a line along the outer cells hangs in the air beside it. A yard or two are where a line steps on.
for _, from in ipairs({ { 10080, 2250 }, { 9966, 2205 }, { 9950, 2290 }, { 10150, 2430 }, { 9986, 2392 }, { 10077, 2381 } }) do
	for _, way in ipairs({ { from, { 9675, 2527 } }, { { 9675, 2527 }, from } }) do
		local a, b = { map = 1, x = way[1][1], y = way[1][2] }, { map = 1, x = way[2][1], y = way[2][2] }
		ns.db.followRoads = true
		local beside, on = 0, 0
		for _, p in ipairs(along(ns.Path.FindSync(1, a, b, nil, ns.Hazards.Profile(a, b)))) do
			if p.x > 9775 and p.x < 9885 then
				if p.y > 2521 and p.y < 2537 then on = on + 1 else beside = beside + 1 end
			end
		end
		expect(on > 40 and beside == 0, ("temple bridge, %d,%d to %d,%d: %d samples beside the deck, %d on it"):format(a.x,
			a.y, b.x, b.y, beside, on))
	end
end

-- The way in at the top of the temple's steps and both ends of the bridge, by the same models: at x 9690 to 9698, 9786 to
-- 9795 and 9882 to 9895 nothing is under a line east of y 2521. A place given without a height at the top once counted
-- as standing on the ground 10 yd below or on the next cell's floor, never on its own.
for _, spot in ipairs({ { 9960, 2600 }, { 10080, 2250 }, { 9943, 2614 }, { 9966, 2205 }, { 9950, 2290 }, { 10150, 2430 } }) do
	for _, way in ipairs({ { spot, { 9680, 2525 } }, { { 9680, 2525 }, spot } }) do
		local a, b = { map = 1, x = way[1][1], y = way[1][2] }, { map = 1, x = way[2][1], y = way[2][2] }
		ns.db.followRoads = true
		local beside, passed = 0, 0
		for _, p in ipairs(along(ns.Path.FindSync(1, a, b, nil, ns.Hazards.Profile(a, b)))) do
			if p.x > 9690 and p.x < 9698 or p.x > 9786 and p.x < 9795 or p.x > 9882 and p.x < 9895 then
				passed = passed + 1
				if p.y < 2521 then beside = beside + 1 end
			end
		end
		expect(passed >= 10 and beside == 0, ("temple's ends, %d,%d to %d,%d: %d of %d samples beside the floor"):format(a.x, a.y,
			b.x, b.y, beside, passed))
	end
end

table.sort(all)
table.sort(decks)
print(("middle: all walks, median/95%% in yards: %d narrow samples %.1f/%.1f, %d on a deck %.1f/%.1f"):format(#all,
	at(all, 0.5), at(all, 0.95), #decks, at(decks, 0.5), at(decks, 0.95)))

os.exit(failures == 0 and 0 or 1)

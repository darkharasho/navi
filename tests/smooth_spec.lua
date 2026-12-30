-- A smooth drawn walk, on the real walking maps: it neither weaves nor kinks, and it stays where the walk itself goes.
jit.off() -- the game's Lua has no compiler

local client, Navi, ns, Engine
local failures = 0

local function expect(ok, message)
	if not ok then
		failures = failures + 1
		print("not ok " .. message)
	end
end

local function start(roads)
	client = dofile("tests/client.lua")
	NaviEngineDB, NaviEngineCharDB, NaviDB = nil, nil, { preferRoads = roads }
	Navi = client.login()
	ns, Engine = NaviPathData.ns, Navi.Engine
	client.useZones(ns.Zones)
	assert(Engine.LoadMaps(), "maps did not load")
end

local function walkOf(plan)
	for _, leg in ipairs(plan.legs) do
		if leg.mode == "walk" then return leg end
	end
end

local function settle()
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

local function go(trip)
	Engine.Clear()
	ns.JourneySearch.Walks.Clear()
	client.step(5)
	local p = client.player
	p.map, p.x, p.y = trip.map, trip.from[1], trip.from[2]
	Engine.Go({ map = trip.map, x = trip.to[1], y = trip.to[2] })
	local leg = walkOf(settle())
	return leg.walkPoints, leg.walkCost
end

-- The walk as the search found it: nothing straightened past a road point, no corner rounded.
local function raw(trip)
	ns.PathGrid.roadTolerance, ns.Path.rounding, ns.Path.centring = 0, false, false
	local points, cost = go(trip)
	ns.PathGrid.roadTolerance, ns.Path.rounding, ns.Path.centring = nil, nil, nil
	return points, cost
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

-- calls fn(x, y, yards) along the line, every 2 yards or so
local function samples(points, fn)
	for i = 2, #points do
		local a, b = points[i - 1], points[i]
		local dx, dy = b.x - a.x, b.y - a.y
		local length = math.sqrt(dx * dx + dy * dy)
		local n = math.max(1, math.ceil(length / 2))
		for s = 1, n do
			fn(a.x + dx * (s - 0.5) / n, a.y + dy * (s - 0.5) / n, length / n)
		end
	end
end

-- percentage of the line within a cell's width of a road
local function share(map, points)
	local on, all = 0, 0
	samples(points, function(x, y, yards)
		all = all + yards
		for ox = -1, 1 do
			for oy = -1, 1 do
				if painted(map, x + ox * 4.17, y + oy * 4.17) then
					on = on + yards
					return
				end
			end
		end
	end)
	return 100 * on / all
end

local function shape(points)
	local yards, turn, zigzags, joints, last, before = 0, 0, 0, 0, 0, nil
	for i = 2, #points do
		local dx, dy = points[i].x - points[i - 1].x, points[i].y - points[i - 1].y
		local length = math.sqrt(dx * dx + dy * dy)
		if length > 0.1 then
			yards = yards + length
			local heading = math.atan2(dy, dx)
			if before then
				local bend = math.deg((heading - before + math.pi) % (2 * math.pi) - math.pi)
				turn = turn + math.abs(bend)
				if math.abs(bend) > 25.01 and not points[i - 1].sharp then
					joints = joints + 1
					if os.getenv("JOINTS") then
						for j = math.max(1, i - 3), math.min(#points, i + 1) do
							local q = points[j]
							print(("  %d%s %.2f,%.2f z %s %s%s%s%.0f"):format(j, j == i - 1 and "*" or " ", q.x, q.y, tostring(q.z),
								q.arc and "arc " or "", q.grade and "grade " or "", q.sharp and "sharp " or "", bend))
						end
					end
				end
				if bend * last < 0 and math.abs(bend) > 20 and math.abs(last) > 20 then
					zigzags = zigzags + 1
				end
				last = bend
			end
			before = heading
		end
	end
	return { yards = yards, turn = turn / yards * 100, zigzags = zigzags, joints = joints }
end

local function apart(x, y, points)
	local best = math.huge
	for i = 2, #points do
		local a, b = points[i - 1], points[i]
		local dx, dy = b.x - a.x, b.y - a.y
		local len2 = dx * dx + dy * dy
		local t = len2 > 0 and math.max(0, math.min(1, ((x - a.x) * dx + (y - a.y) * dy) / len2)) or 0
		best = math.min(best, (x - a.x - t * dx) ^ 2 + (y - a.y - t * dy) ^ 2)
	end
	return math.sqrt(best)
end

local function node(st, point)
	local k, cell = ns.PathGrid.locate(st, point.x, point.y)
	local found, gap = ns.PathGrid.standing(st, k, cell, point.z, point.x, point.y)
	if found and gap <= ns.PathGrid.ZTOL then
		return k, found
	end
end

-- Whether the drawn segment can be walked from a to b, floor to floor, without entering water.
local function walkable(map, a, b)
	local Grid = ns.PathGrid
	local st = Grid.State(map)
	local k, from = node(st, a)
	local tk, to = node(st, b)
	if not (from and to) then return false end
	local wet = Grid.grid(st, k)[from + 1] == 2 or Grid.grid(st, tk)[to + 1] == 2
	local reached, at = Grid.Quiet(Grid.toward, st, {}, k, from, (a.x - st.x0) / st.cs, (a.y - st.y0) / st.cs,
		(b.x - st.x0) / st.cs, (b.y - st.y0) / st.cs, wet, nil, nil, false, tk, to)
	return reached == tk and at == to
end

-- rough: what a walk with roads off may turn where it goes round ground too steep to climb. Before it kept off
-- that it went straight up it. Yards of the drawn line up ground steeper than 35 degrees, before and now: north-east of
-- Auberdine 50 and 2 (15 of them steeper than 50 degrees, now none), Goldshire to Westfall 12 and 3.
-- Since the line goes round walls, fences and trees it turns more there: with roads off, at Auberdine 91 degrees in 100
-- yards (79 through the houses about 6350, 337 and 6340, 419), to Westfall 78 (66 through the fences about -9791, 366 and
-- -9508, 115).
local TRIPS = {
	{ name = "Auberdine south", map = 1, from = { 6402, 490 }, to = { 4600, 390 }, share = 89 },
	{ name = "Auberdine north-east", map = 1, from = { 6402, 490 }, to = { 7300, -750 }, share = 92,
		rough = 92 },
	-- 61.7 degrees, and what is over 60 comes from one place: near -9745, 638 the road moves 16 yd to its side within 30, and the
	-- walk takes that as one bend of 38 degrees and one of 31 back. Of two ways along the same road cells the search has
	-- the one that turns later since the price of swimming changed (58 before), though neither goes near water. Both bends
	-- are rounded, no joint over 21 degrees. A straighter line would leave the road by more than the 8 yd allowed.
	-- off: a tree stands by the road near -9759, 752, which the line went through; round it is 9.3 yd from the walk's cells.
	{ name = "Goldshire to Westfall", map = 0, from = { -9464, 62 }, to = { -10629, 1037 }, share = 96, turn = 62,
		rough = 80, off = 9.5 },
	{ name = "Crossroads to Ratchet", map = 1, from = { -440, -2650 }, to = { -950, -3700 }, share = 100 },
}

local rounds = 0
for _, roads in ipairs({ true, false }) do
	start(roads)
	for _, trip in ipairs(TRIPS) do
		local name = trip.name .. (roads and ", roads on" or ", roads off")
		local points, cost = go(trip)
		local drawn = shape(points)
		local arcs, broken, sharp = 0, 0, 0
		for i = 1, #points do
			if points[i].sharp then sharp = sharp + 1 end
			if points[i].arc then arcs = arcs + 1 end
			local a, b = points[i - 1], points[i]
			if a and b.arc and not walkable(trip.map, a, b) then broken = broken + 1 end
		end
		local unsmoothed, rawCost = raw(trip)
		-- how far the line leaves the road where the unsmoothed walk was on it
		local off = 0
		if roads then
			samples(unsmoothed, function(x, y)
				if painted(trip.map, x, y) then off = math.max(off, apart(x, y, points)) end
			end)
		end
		local percent = roads and share(trip.map, points)
		print(("smooth: %-36s %5.0f yd, %3.0f deg/100yd, %2d zigzags, %2d rounded, %d kept sharp%s"):format(name,
			drawn.yards, drawn.turn, drawn.zigzags, arcs, sharp,
			roads and (", %.0f%% road, %.1f yd off it at most"):format(percent, off) or ""))
		local rough = not roads and trip.rough
		expect(drawn.zigzags <= drawn.yards / 200, name .. ": weaves")
		expect(drawn.turn <= (rough or roads and trip.turn or 60), name .. ": turns too much")
		expect(drawn.joints == 0, name .. ": " .. drawn.joints .. " joints over 25 degrees")
		rounds = rounds + arcs
		expect(broken == 0, name .. ": " .. broken .. " rounded segments cannot be walked")
		expect(cost == rawCost, name .. ": smoothing changed the walk's cost")
		if roads then
			expect(percent >= trip.share - 3, name .. ": left the road")
			expect(off <= (trip.off or 9), name .. ": strays from the road the walk was on")
		end
	end
end

expect(rounds > 100, "hardly a corner rounded")

-- Replans from along the drawn line redraw much the same line. The route search itself may pick another way from
-- another start, so the smoothed line is held to what the unsmoothed one does.
local function replanned(trip, smooth)
	if not smooth then
		ns.PathGrid.roadTolerance, ns.Path.rounding, ns.Path.centring = 0, false, false
	end
	local first = go(trip)
	local walked, next, replans, moved = 0, 150, 0, 0
	for i = 2, #first do
		local a, b = first[i - 1], first[i]
		walked = walked + math.sqrt((b.x - a.x) ^ 2 + (b.y - a.y) ^ 2)
		-- near the goal the journey is over and there is nothing to replan
		if walked >= next and replans < 4 and (b.x - trip.to[1]) ^ 2 + (b.y - trip.to[2]) ^ 2 > 30 ^ 2 then
			next, replans = walked + 250, replans + 1
			local again = go({ map = trip.map, from = { b.x, b.y }, to = trip.to })
			-- the new line's first 15 yards join it to where you stand
			local along = 0
			samples(again, function(x, y, yards)
				along = along + yards
				if along > 15 then moved = math.max(moved, apart(x, y, first)) end
			end)
		end
	end
	ns.PathGrid.roadTolerance, ns.Path.rounding, ns.Path.centring = nil, nil, nil
	return replans, moved
end

for _, roads in ipairs({ true, false }) do
	start(roads)
	for _, trip in ipairs(TRIPS) do
		local replans, moved = replanned(trip, true)
		local _, unsmoothed = replanned(trip, false)
		local name = trip.name .. (roads and ", roads on" or ", roads off")
		print(("smooth: %-36s %d replans move the line %.1f yd at most, %.1f unsmoothed"):format(name, replans, moved,
			unsmoothed))
		expect(moved <= math.max(12, unsmoothed + 4), name .. ": smoothing made a replan move the line")
	end
end

os.exit(failures == 0 and 0 or 1)

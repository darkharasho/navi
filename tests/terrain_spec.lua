-- Ground heights: the real terrain data against the real walking maps, and a walk over both with the player's true
-- height taken from the terrain.
local abs, max, min, sqrt, atan2 = math.abs, math.max, math.min, math.sqrt, math.atan2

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

local function near(got, want, slack, what)
	assert(got and abs(got - want) <= slack, (what or "value") .. ": got " .. tostring(got) .. ", want " .. want)
end

local function percentile(list, p)
	table.sort(list)
	return list[max(1, math.ceil(#list * p))] or 0
end

---------------------------------------------------------------- the whole addon, over the real maps
local client, Navi, ns, Engine, Terrain, Line, Camera

local function start()
	client = dofile("tests/client.lua")
	Navi = client.login()
	ns, Engine, Terrain, Line, Camera = NaviPathData.ns, Navi.Engine, Navi.Terrain, Navi.Line, Navi.Camera
	client.useZones(ns.Zones)
	client.player.map, client.player.x, client.player.y = 1, 6402, 490
	Engine.LoadMaps()
end

local function walking(map, from, to)
	client.player.map, client.player.x, client.player.y = map, from[1], from[2]
	Engine.Go({ map = map, x = to[1], y = to[2] })
	for _ = 1, 40 * 60 do client.step(1) end
	for _, leg in ipairs(Engine.Plan().legs) do
		if leg.mode == "walk" then
			Engine.Clear()
			return leg.walkPoints
		end
	end
	error("no walk")
end

-- map, start, goal; open where there is terrain to walk on all the way, but for any bridge { x, x, y, y }
local ROUTES = {
	south = { 1, { 6402, 490 }, { 5900, 480 }, open = true }, -- Auberdine, down the coast
	-- Auberdine, over the river bridge and the hills
	north = { 1, { 6402, 490 }, { 6900, 300 }, open = true, bridge = { 6425, 6450, 420, 446 } },
	-- out of Stormwind, over its bridge, to Goldshire: on the paving and the bridge, 20 to 45 yd over the terrain, as far
	-- as x -9076. Between two decks at the gate the walking map leads over a parapet and a gap 13 yd deep, where there
	-- is nothing to stand on to measure from.
	elwynn = { 0, { -8833, 628 }, { -9464, 62 }, paved = -9076,
		gap = { -8968, -8925, 545, 560 } },
}
local paths

local function plan()
	if paths then return end
	start()
	paths = {}
	for name, r in pairs(ROUTES) do paths[name] = walking(r[1], r[2], r[3]) end
end

-- The walking maps give heights in steps of 2 yd (98% of spots are even), so not every spot of open ground can be
-- this close: these are on roads, where the data's alignment shows. tools/import_terrain.py's output was also
-- compared zone by zone: on flat ground 66-97% of spots are within 1.5 yd and nearly all within 4.
test("20 walking-map spots on open ground agree with the terrain within 1.5 yd", function()
	start()
	client.step(30)
	local spots = {
		-- map, x, y
		{ 1, 6181, 482 }, { 1, 6101, 482 }, { 1, 5902, 482 }, { 1, 5926, 482 }, { 1, 6810, 386 },
		{ 1, 6706, 386 }, { 1, 6858, 338 }, { 1, 6372, 490 }, { 1, 6420, 474 }, { 0, -9102, 410 },
		{ 0, -9182, 243 }, { 0, -9222, 195 }, { 0, -9262, 155 }, { 0, -9301, 147 }, { 0, -9333, 123 },
		{ 0, -9365, 107 }, { 0, -9389, 100 }, { 0, -9317, 139 }, { 0, -9464, 62 }, { 0, -9182, 322 },
	}
	local Floor, off = ns.Floor, {}
	for i, s in ipairs(spots) do
		local map, x, y = s[1], s[2], s[3]
		client.player.map, client.player.x, client.player.y = map, x, y
		Floor.Forget()
		local walk
		for _ = 1, 60 do
			Floor.Sample(map, x, y)
			client.step(1)
			walk = Floor.Height(map, x, y)
			if walk then break end
		end
		assert(walk, "no walking height at spot " .. i)
		local terrain = Terrain.Height(map, x, y)
		near(terrain, walk, 1.5, "spot " .. i)
		off[#off + 1] = abs(terrain - walk)
	end
	print(string.format("     median %.2f yd, worst %.2f yd", percentile(off, 0.5), percentile(off, 1)))
end)

test("no data means no height", function()
	start()
	assert(Terrain.Height(1, 18000, 17000) == nil, "a height off the edge of the world")
	assert(Terrain.Height(530, 0, 0) == nil, "a height on a continent without data")
end)

-- the route's own height at its nearest place to a spot
local function routeHeight(path, x, y)
	local best, height = math.huge, nil
	for i = 2, #path do
		local a, b = path[i - 1], path[i]
		local dx, dy = b.x - a.x, b.y - a.y
		local t = max(0, min(1, ((x - a.x) * dx + (y - a.y) * dy) / max(dx * dx + dy * dy, 1e-9)))
		local d = (x - a.x - t * dx) ^ 2 + (y - a.y - t * dy) ^ 2
		if d < best then best, height = d, a.z + (b.z - a.z) * t end
	end
	return height
end

-- Walks a route `side` yards to the left of it, the player's true height taken from the terrain (from the route
-- where the terrain is another floor), and calls each(state) every frame once the camera is solved.
local function stroll(name, side, each)
	plan()
	start()
	local path, map, open = paths[name], ROUTES[name][1], ROUTES[name].open
	local p = client.player
	p.map, p.x, p.y = map, path[1].x, path[1].y
	-- the walking map only says where the floor is while a trip is on
	Engine.Go({ map = map, x = ROUTES[name][3][1], y = ROUTES[name][3][2] })
	Line.SetPath(path, 1)
	Camera.Start()
	client.mouse.right = true
	client.camera.pitch, client.camera.zoom, client.camera.pivot = 0.35, 12, 1.8

	-- the ground truly under a spot, and whether that is known: the floor of a building where there is one (checked
	-- against the game's triangles along these routes, tests/floors_spec.lua does it at other places), or the terrain
	local bridge = ROUTES[name].bridge
	local standing -- the height the player last stood at
	local function ground(x, y, near)
		local terrain = Terrain.Height(map, x, y)
		local over = bridge and x > bridge[1] and x < bridge[2] and y > bridge[3] and y < bridge[4]
		if ROUTES[name].paved and x > ROUTES[name].paved then
			local floor, _, own = Terrain.Floor(map, x, y, near or routeHeight(path, x, y))
			local gap = ROUTES[name].gap
			if own then return floor, not (x > gap[1] and x < gap[2] and y > gap[3] and y < gap[4]) end
		end
		if open and not over then return terrain, true end
		local route = routeHeight(path, x, y)
		if terrain and abs(terrain - route) <= 4 then return terrain, true end
		return route, false
	end

	Camera.Body = function() return 0, 0 end -- the sections of the ground alone are recorded
	local state = { points = {}, ground = ground }
	local View = Camera.View
	local drawing = false
	Camera.View = function(x, y, z)
		if drawing then
			local n = #state.points
			state.points[n + 1], state.points[n + 2], state.points[n + 3] = x, y, z
		end
		return View(x, y, z)
	end
	state.View = View

	local truth
	local driver = CreateFrame("Frame")
	driver:SetScript("OnUpdate", function(_, dt)
		local usable = Camera.Update(dt)
		for i = #state.points, 1, -1 do state.points[i] = nil end
		local walk = Engine.Feet(map, p.x, p.y)
		drawing = true
		Line.Draw(p.x, p.y, walk, GetTime())
		drawing = false
		if usable and truth then
			state.truth, state.walk = truth, walk
			each(state)
		end
	end)

	local north, west, z = path[1].x, path[1].y, path[1].z
	local leg, heading = 2, nil
	while leg <= #path do
		local q = path[leg]
		local dx, dy = q.x - north, q.y - west
		local d = sqrt(dx * dx + dy * dy)
		if d <= 7 / 60 then
			north, west, z, leg = q.x, q.y, q.z, leg + 1
		else
			local t = 7 / 60 / d
			north, west, z = north + dx * t, west + dy * t, z + (q.z - z) * t
			local want = atan2(dy, dx)
			heading = heading or want
			heading = heading + max(-0.05, min(0.05, (want - heading + math.pi) % (2 * math.pi) - math.pi))
			p.facing, client.camera.yaw = heading, heading
			p.x, p.y = north - math.sin(heading) * side, west + math.cos(heading) * side
			truth = ground(p.x, p.y, standing)
			standing = truth
			client.step(1)
		end
	end
end

for _, name in ipairs({ "south", "north", "elwynn" }) do
	test("feet on the " .. name .. " route: within 0.3 yd of the ground at p95, no steps", function()
		local off, worst = {}, 0
		local last, lastTruth
		stroll(name, 0, function(state)
			local truth, feet, walk = state.truth, Line.feet, state.walk
			-- open ground: the walking map agrees that this is the floor
			if walk and abs(walk - truth) <= 4 then off[#off + 1] = abs(feet - truth) end
			-- on a real cliff the ground itself moves faster than the limit
			if last and abs(truth - lastTruth) <= 0.15 then worst = max(worst, abs(feet - last)) end
			last, lastTruth = feet, truth
		end)
		local p95 = percentile(off, 0.95)
		print(string.format("     %d frames on open ground: p95 %.2f yd; most in one frame %.3f yd", #off, p95, worst))
		assert(#off > 1000, "hardly any open ground")
		assert(p95 <= 0.3, "p95 " .. p95)
		assert(worst <= 0.15 + 1e-9, "a step of " .. worst)
	end)
end

for _, name in ipairs({ "south", "north", "elwynn" }) do
	test("6 yd to either side of the " .. name .. " route: the line within 8 px of the ground at p95", function()
		local miss = {}
		for _, side in ipairs({ 6, -6 }) do
			local frame = 0
			stroll(name, side, function(state)
				frame = frame + 1
				if frame % 10 ~= 0 then return end
				local points = state.points
				-- each section is its middle, then a yard to its left: the edges of the glow are between
				for i = 1, #points, 6 do
					local x, y, z, lx, ly, lz = unpack(points, i, i + 5)
					for _, edge in ipairs({ 0.55, -0.55 }) do
						local ex, ey = x + (lx - x) * edge, y + (ly - y) * edge
						local truth, terrain = state.ground(ex, ey)
						local right, up, depth = state.View(ex, ey, z + (lz - z) * edge)
						if terrain and depth > 1 then
							local sx, sy = Camera.Screen(right, up, depth)
							local tx, ty = client.project(ex, ey, truth - state.truth)
							if sx > 0 and sx < client.width and sy > 0 and sy < client.height then
								miss[#miss + 1] = sqrt((sx - tx) ^ 2 + (sy - ty) ^ 2)
							end
						end
					end
				end
			end)
		end
		local p95 = percentile(miss, 0.95)
		print(string.format("     %d edge points: median %.1f px, p95 %.1f px, worst %.0f px", #miss, percentile(miss, 0.5), p95, percentile(miss, 1)))
		assert(#miss > 2000, "hardly anything on screen")
		assert(p95 <= 8, "p95 " .. p95 .. " px")
	end)
end

---------------------------------------------------------------- a bridge and a street, made to order
-- flat ground at 0 with a ravine 20 yd deep from 40 to 80 yd ahead, and a street 9 yd over the ground from 120 yd
local function synthetic()
	client = dofile("tests/client.lua")
	local t = {}
	t.Terrain = {
		Has = function() return true end,
		Blocked = function() return false end,
		Height = function(_, x)
			local ahead = x + 9000
			if ahead > 40 and ahead < 80 then return -20 end
			return 0
		end,
	}
	client.ns.Terrain = t.Terrain
	client.load("Navi/Camera.lua")
	client.ns.Camera.Body = function() return 0, 0 end
	client.load("Navi/Extras.lua")
	client.load("Navi/Sweep.lua")
	client.load("Navi/Line.lua")
	return client.ns.Line, client.ns.Camera
end

test("onto a bridge and a street from the terrain: feet and line have no jump", function()
	local line, camera = synthetic()
	local points = {}
	for i, p in ipairs({ { 0, 0 }, { 30, 0 }, { 50, 0 }, { 70, 0 }, { 90, 0 }, { 110, 0 }, { 126, 9 }, { 190, 9 } }) do
		points[i] = { map = 0, x = -9000 + p[1], y = 100, z = p[2] }
	end
	line.SetPath(points, 1)
	local recorded = {}
	camera.View = function(x, _, z)
		recorded[#recorded + 1] = { x, z }
		return 0, 0, 0
	end
	local last, worstFeet, worstLine, now = nil, 0, 0, 0
	for ahead = 0, 180, 7 / 60 do
		now = now + 1 / 60
		for i = #recorded, 1, -1 do recorded[i] = nil end
		-- the walking map gives whole yards, and steps from one to the next
		local walk = ahead < 112 and 0 or min(9, math.floor((ahead - 112) / 8 + 1) * 4.5)
		line.Draw(-9000 + ahead, 100, walk, now)
		if last then worstFeet = max(worstFeet, abs(line.feet - last)) end
		last = line.feet
		local before
		for i = 1, #recorded, 2 do
			local height = recorded[i][2] + line.feet
			if before then
				worstLine = max(worstLine, abs(height - before[2]) / max(recorded[i][1] - before[1], 1))
			end
			before = { recorded[i][1], height }
		end
	end
	print(string.format("     most: feet %.3f yd a frame, line %.2f yd a yard", worstFeet, worstLine))
	assert(worstFeet <= 0.15 + 1e-9, "feet stepped " .. worstFeet)
	assert(worstLine <= 1.5, "line stepped " .. worstLine)
	near(line.feet, 9, 0.1, "feet on the street")
end)

---------------------------------------------------------------- hills
-- the real Terrain.Blocked over ground made to order: height(ahead) yards, ahead north of the player
local function hills(height)
	client = dofile("tests/client.lua")
	client.load("Navi/Camera.lua")
	client.load("Navi/Terrain.lua")
	local T = client.ns.Terrain
	T.Height = height and function(_, x) return height(x + 9000) end or function() end
	T.Has = function() return true end
	return T
end

-- a ridge 20 yd high, its crest from 50 to 60 yd ahead
local function ridge(ahead) return max(0, min(20, (ahead - 30), 80 - ahead)) end

local function blocked(T, eyeZ, ahead, z, eyeBehind)
	return T.Blocked(0, -9000 - (eyeBehind or 15), 100, eyeZ, -9000 + ahead, 100, z)
end

test("behind a 20 yd ridge is blocked, its crest is not", function()
	local T = hills(ridge)
	assert(T.Blocked, "no Terrain.Blocked")
	assert(blocked(T, 8, 100, 0), "the far side shows")
	assert(not blocked(T, 8, 52, 20), "the crest is hidden")
	assert(not blocked(T, 8, 25, 0), "this side is hidden")
end)

test("flat ground never blocks at any pitch the game allows, nor does no data", function()
	local T = hills(function() return 0 end)
	for _, zoom in ipairs({ 3, 15, 40 }) do
		for pitch = -1.55, 1.55, 0.05 do
			local back, up = zoom * math.cos(pitch), 1.8 + zoom * math.sin(pitch)
			for _, ahead in ipairs({ 2, 10, 60, 150 }) do
				assert(not blocked(T, up, ahead, 0, back), "pitch " .. pitch .. " zoom " .. zoom .. " ahead " .. ahead)
			end
		end
	end
	assert(not blocked(hills(), 8, 100, 0), "blocked without data")
end)

-- the whole line over made ground, seen from 15 yd behind and 8 up
local function scene(height, points, feet)
	local T = hills(height)
	client.load("Navi/Extras.lua")
	client.load("Navi/Sweep.lua")
	client.load("Navi/Line.lua")
	local Line, Camera = client.ns.Line, client.ns.Camera
	Camera.Body = function() return 0, 0 end
	Camera.Origin = function() return -9000 - 15, 100, 8 end
	local seen = {}
	Camera.View = function(x, y, z)
		seen[#seen + 1] = x + 9000
		return y - 100, z, x + 9000 + 15
	end
	local list = {}
	for i, p in ipairs(points) do list[i] = { map = 0, x = -9000 + p[1], y = 100, z = p[2] } end
	Line.SetPath(list, 1)
	-- the furthest yard of the line drawn in the last of the frames
	local clock = 0
	local function draw(frames, walk)
		for _ = 1, frames do
			clock = clock + 1
			for k = #seen, 1, -1 do seen[k] = nil end
			Line.Draw(-9000, 100, walk or feet, clock / 60)
		end
		local shown = {}
		for _, frame in ipairs(client.frames) do
			for _, t in ipairs(frame.textures or {}) do
				if t.shown and t.color[4] > 0.05 then shown[#shown + 1] = t end
			end
		end
		return shown, T
	end
	return draw, Line, seen
end

-- a fake camera that puts each yard of line at its own place up the screen, so the drawn reach can be read back
local function reach(height, points, feet)
	local draw, Line = scene(height, points, feet)
	client.ns.Camera.View = function(x, y, z) return y - 100, x + 9000, 10 end
	client.ns.Camera.Screen = function(right, up) return client.width / 2 + right * 10, up * 3 end
	local shown = draw(60)
	local far = 0
	for _, t in ipairs(shown) do
		far = max(far, (t.offsets[1][2] + 1) / 3)
	end
	return far, Line
end

test("the line behind a hill is not drawn", function()
	local far = reach(ridge, { { 0, 0 }, { 30, 0 }, { 50, 20 }, { 60, 20 }, { 80, 0 }, { 140, 0 } }, 0)
	assert(far > 45 and far < 90, "drawn to " .. far .. " yd")
	far = reach(function() return 0 end, { { 0, 0 }, { 140, 0 } }, 0)
	assert(far > 135, "on the flat, drawn to " .. far .. " yd")
end)

test("under a bridge or inside a cave nothing is hidden by the hill above", function()
	-- the route runs level at 0 into a cliff face, where the terrain stands 20 yd over it from 30 yd on
	local far = reach(function(ahead) return ahead > 30 and 20 or 0 end, { { 0, 0 }, { 140, 0 } }, 0)
	assert(far > 135, "drawn to " .. far .. " yd")
end)

test("hill hiding costs a 150 yd line under 0.5 ms a frame, and looks at a spot at most 10 times a second", function()
	plan()
	start()
	local path = paths.north
	local x, y = path[1].x, path[1].y
	client.player.map, client.player.x, client.player.y = 1, x, y
	-- a camera 15 yd behind the player and 8 up, along the way the route sets off
	local away = sqrt((path[3].x - x) ^ 2 + (path[3].y - y) ^ 2)
	local ax, ay = (path[3].x - x) / away, (path[3].y - y) / away
	Camera.Origin = function() return x - 15 * ax, y - 15 * ay, 8 end
	Line.SetPath(path, 1)
	local frame = 0
	local function draw(frames)
		for _ = 1, frames do
			frame = frame + 1
			Line.Draw(x, y, Terrain.Height(1, x, y), frame / 60)
		end
	end
	draw(30)
	local Blocked, looks = Terrain.Blocked, {}
	Terrain.Blocked = function(map, ex, ey, ez, sx, sy, sz)
		local key = sx .. " " .. sy
		looks[key] = (looks[key] or 0) + 1
		return Blocked(map, ex, ey, ez, sx, sy, sz)
	end
	draw(60)
	local spots, most = 0, 0
	for _, n in pairs(looks) do spots, most = spots + 1, max(most, n) end
	assert(spots >= 40, "only " .. spots .. " spots looked at")
	assert(most <= 10, "a spot looked at " .. most .. " times in a second")
	-- the same drawing both times: the answer is thrown away, so that only the looking is measured
	local function cost(look)
		Terrain.Blocked = function(...)
			if look then Blocked(...) end
			return false
		end
		draw(60)
		local start = os.clock()
		draw(1200)
		return (os.clock() - start) * 1000 / 1200
	end
	jit.off()
	jit.flush()
	local without, with = cost(false), cost(true)
	jit.on()
	print(string.format("     hills %.3f ms a frame", with - without))
	assert(with - without < 0.5, "hills cost " .. (with - without) .. " ms")
end)

---------------------------------------------------------------- feet and line keep to the same floor
-- made ground and a made walking map: terrain(ahead), and floor(ahead) where there is one
local function made(terrain, floor)
	client = dofile("tests/client.lua")
	client.ns.Terrain = { Has = function() return true end, Blocked = function() return false end,
		Height = function(_, x) return terrain(x + 9000) end }
	client.ns.Engine = floor and { Floor = function(_, x) return floor(x + 9000) end } or nil
	client.load("Navi/Camera.lua")
	client.ns.Camera.Body = function() return 0, 0 end
	client.load("Navi/Extras.lua")
	client.load("Navi/Sweep.lua")
	client.load("Navi/Line.lua")
	local seen = {}
	client.ns.Camera.View = function(x, _, z)
		seen[#seen + 1] = { x + 9000, z }
		return 0, 0, 0
	end
	return client.ns.Line, seen
end

local function straight(points)
	local list = {}
	for i, p in ipairs(points) do list[i] = { map = 0, x = -9000 + p[1], y = 100, z = p[2] } end
	return list
end

test("on a long ramp off the terrain the feet stay with it at any frame rate and speed", function()
	local worst, where = 0, ""
	local uneven = { 1 / 60, 1 / 15, 1 / 40, 1 / 20, 1 / 90 }
	for _, slope in ipairs({ 0.5, 1, -0.5, -1 }) do
		for _, speed in ipairs({ 7, 14 }) do
			for _, fps in ipairs({ 20, 30, 60, false }) do
				local line = made(function() return -500 end)
				line.SetPath(straight({ { 0, 0 }, { 160, 160 * slope } }), 1)
				local now, ahead, frame = 0, 0, 0
				while ahead < 120 do
					frame = frame + 1
					local dt = fps and 1 / fps or uneven[(frame - 1) % #uneven + 1]
					now, ahead = now + dt, ahead + speed * dt
					-- the walking map gives heights in steps of 2 yd
					line.Draw(-9000 + ahead, 100, 2 * math.floor(ahead * slope / 2), now)
					local off = abs(line.feet - ahead * slope)
					if frame > 3 and off > worst then
						worst, where = off, string.format("slope %.1f at %d yd/s, %s fps", slope, speed, fps or "uneven")
					end
				end
			end
		end
	end
	print(string.format("     worst %.2f yd (%s)", worst, where))
	assert(worst <= 0.5, "feet " .. worst .. " yd off the ramp: " .. where)
end)

-- up to a deck at height over 40 yd of ramp, and down again from 140 yd
local function deck(height)
	return function(ahead) return height * max(0, min(1, (ahead - 30) / 40, (170 - ahead) / 40)) end
end

for _, case in ipairs({
	{ "a bridge between two points on the ground", function() return 0 end, deck(12) },
	{ "a long bridge over a gentle valley", deck(-12), function() return 0 end },
	{ "a tunnel under a gentle hill", deck(12), function() return 0 end },
}) do
	test("on " .. case[1] .. " the line and feet keep to the walking floor", function()
		local terrain, floor = case[2], case[3]
		local line, seen = made(terrain, floor)
		line.SetPath(straight({ { 0, 0 }, { 200, 0 } }), 1)
		local now, worstLine, worstFeet = 0, 0, 0
		for ahead = 0, 180, 7 / 30 do
			now = now + 1 / 30
			for i = #seen, 1, -1 do seen[i] = nil end
			line.Draw(-9000 + ahead, 100, floor(ahead), now)
			if now > 1 then
				worstFeet = max(worstFeet, abs(line.feet - floor(ahead)))
				for i = 1, #seen, 2 do
					worstLine = max(worstLine, abs(seen[i][2] + line.feet - floor(seen[i][1])))
				end
			end
		end
		print(string.format("     worst from the floor: feet %.2f yd, line %.2f yd", worstFeet, worstLine))
		assert(worstFeet <= 2, "feet " .. worstFeet .. " yd off the floor")
		assert(worstLine <= 2, "line " .. worstLine .. " yd off the floor")
	end)
end

for _, case in ipairs({
	-- open ground, but a dip ten yards wide that the walking map's cells of 8 yd run level over
	{ "through a dip in the ground", function(ahead) return -max(0, 6.5 - 1.3 * abs(ahead - 100)) end, nil },
	-- the terrain comes up from 8 yd under a floor and goes on up over it, as at the mouth of a cave
	{ "into the mouth of a cave", function(ahead) return max(-8, min(30, 2.5 * (ahead - 100))) end, 0,
		function(ahead) return ahead > 92 and ahead < 108 and 2 or 0 end }, -- as near as the walking map has it
}) do
	test(case[1] .. " the line keeps to the ground walked on", function()
		local line, seen = made(case[2], case[4] or function() return 0 end)
		line.SetPath(straight({ { 0, 0 }, { 200, 0 } }), 1)
		local worst = 0
		for frame = 1, 60 do
			for i = #seen, 1, -1 do seen[i] = nil end
			line.Draw(-9000 + 60 + frame / 60, 100, 0, frame / 60)
			if frame > 30 then
				for i = 1, #seen, 2 do
					worst = max(worst, abs(seen[i][2] + line.feet - (case[3] or case[2](seen[i][1]))))
				end
			end
		end
		print(string.format("     worst %.2f yd", worst))
		assert(worst <= 1, "line " .. worst .. " yd off the ground")
	end)
end

-- yards from a height to the nearest floor the walking map has in the four cells round a spot, or to the game's own
-- floor there, or the ground where nothing is within 8 yd over it: the map is over 2 yd out in places (Auberdine's
-- bridge is at 16.9 where it says 19, and the street before it at 6.1 where it says 8)
local function offFloor(map, x, y, h)
	local st = ns.PathGrid.State(map)
	local C, best = st.C, math.huge
	local floor, _, own = Terrain.Floor(map, x, y, h)
	if own then best = abs(floor - h) end
	local top, sure = Terrain.Floor(map, x, y, h + 8, 0)
	if sure then best = min(best, abs(top - h)) end
	for _, dx in ipairs({ -0.5, 0.5 }) do
		for _, dy in ipairs({ -0.5, 0.5 }) do
			local gx, gy = math.floor((x - st.x0) / st.cs + dx), math.floor((y - st.y0) / st.cs + dy)
			local k, lc = math.floor(gx / C) * st.ny + math.floor(gy / C), (gx % C) * C + gy % C
			if ns.PathGrid.grid(st, k) then
				local node = ns.PathGrid.surface(st, k, lc, -1, h)
				if node then best = min(best, abs(st.z[k][node + 1] - h)) end
			end
		end
	end
	return best
end

local AGREE = {
	{ "Ironforge gate road", 0, { -5125, -780 }, { -5600, -500 } },
	{ "Lakeshire bridge", 0, { -9250, -2290 }, { -9380, -2300 }, floor = true },
	{ "Stranglethorn descent", 0, { -11759, -241 }, { -11650, -150 } },
	{ "Auberdine bridge", 1, { 6402, 490 }, { 6520, 420 }, floor = true },
	{ "Darnassus causeway", 1, { 9946, 2420 }, { 9946, 2520 }, floor = true },
	-- a drop the player runs down: the feet may part for a moment, half a second at most
	{ "Coldridge", 0, { -6142, 287 }, { -6256, 401 }, drop = true },
	-- Past 150 yd is the hold's mouth, where the walking map followed as the player goes and the one followed along the
	-- route come out on floors 6 yd apart and only the game can say which is walked on: it is held to 1.15 s (1.05 to
	-- 1.13 s as measured), not to the half second.
	{ "Timbermaw", 1, { 6898, -2413 }, { 6898, -2253 }, drop = true, mouth = 150 },
}

-- Walks each route, on foot and mounted, at three frame rates. The line is drawn from START yards ahead, so what it
-- is drawn at there is kept and compared with the feet when the player gets to that spot.
test("feet and line agree at the character, at every frame rate and speed, over real routes", function()
	local overall, failed = 0, {}
	for _, r in ipairs(AGREE) do
		start()
		local map = r[2]
		local path = walking(map, r[3], r[4])
		local arc = { 0 }
		for i = 2, #path do
			arc[i] = arc[i - 1] + sqrt((path[i].x - path[i - 1].x) ^ 2 + (path[i].y - path[i - 1].y) ^ 2)
		end
		local function spot(s)
			local i = 2
			while i < #path and arc[i] < s do i = i + 1 end
			local t = max(0, min(1, (s - arc[i - 1]) / max(arc[i] - arc[i - 1], 1e-9)))
			return path[i - 1].x + (path[i].x - path[i - 1].x) * t, path[i - 1].y + (path[i].y - path[i - 1].y) * t, i
		end
		-- where the route itself drops or climbs a ledge there is no one floor to agree on
		local function ledge(s)
			for i = 2, #path do
				if arc[i] > s - 6 and arc[i - 1] < s + 6 and abs(path[i].z - path[i - 1].z) > 1.5 * (arc[i] - arc[i - 1]) then
					return true
				end
			end
		end
		local worst, where, worstFloor, longest, mouth = 0, "", 0, 0, 0
		for _, speed in ipairs({ 7, 14 }) do
			for _, fps in ipairs({ 20, 30, 60 }) do
				start()
				local p = client.player
				p.map, p.x, p.y, client.mounted = map, path[1].x, path[1].y, speed > 7
				Engine.Go({ map = map, x = r[4][1], y = r[4][2] })
				for _ = 1, 600 do client.step(1) end
				local seen
				Camera.Body = function() return 0, 0 end
				Camera.View = function(x, y, z)
					seen = seen or { x, y, z }
					return 0, 0, 0
				end
				Line.SetPath(path, 1)
				local drawn, s, apart = {}, 0, 0 -- { arc, height } of the line's near end, frame by frame
				while s < min(arc[#path] - 3, 400) do
					p.x, p.y = spot(s)
					client.step(60 / fps)
					seen = nil
					Line.Draw(p.x, p.y, Engine.Feet(map, p.x, p.y), GetTime())
					if seen then
						local best, at = math.huge, s
						for k = 0, 60 do
							local x, y = spot(s + k / 10)
							local d = (x - seen[1]) ^ 2 + (y - seen[2]) ^ 2
							if d < best then best, at = d, s + k / 10 end
						end
						if not drawn[#drawn] or at > drawn[#drawn][1] then drawn[#drawn + 1] = { at, seen[3] + Line.feet } end
					end
					for i = #drawn, 2, -1 do
						local a, b = drawn[i - 1], drawn[i]
						if a[1] <= s and b[1] >= s then
							if not ledge(s) then
								local h = a[2] + (b[2] - a[2]) * (s - a[1]) / (b[1] - a[1])
								apart = abs(Line.feet - h) > 1 and apart + 1 / fps or 0
								if r.mouth and s > r.mouth then
									mouth = max(mouth, apart)
								else
									longest = max(longest, apart)
								end
								if abs(Line.feet - h) > worst then
									worst = abs(Line.feet - h)
									where = string.format("%d yd/s %d fps at %.0f yd", speed, fps, s)
								end
								if r.floor then
									worstFloor = max(worstFloor, offFloor(map, p.x, p.y, Line.feet), offFloor(map, p.x, p.y, h))
								end
							end
							break
						end
					end
					s = s + speed / fps
				end
				assert(#drawn > 20, "no line drawn on " .. r[1])
			end
		end
		print(string.format("     %s: feet and line within %.2f yd (%s)%s%s", r[1], worst, where,
			r.floor and string.format(", from the walking floor %.2f yd", worstFloor) or "",
			r.drop and string.format(", over 1 yd for %.2f s at most%s", longest, r.mouth and string.format(", %.2f s at the mouth", mouth) or "") or ""))
		if not r.drop then overall = max(overall, worst) end
		if r.drop and (longest > 0.5 or mouth > 1.15) or not r.drop and (worst > 1 or worstFloor > 2) then failed[#failed + 1] = r[1] end
	end
	print(string.format("     worst of all: %.2f yd", overall))
	assert(#failed == 0, "apart on " .. table.concat(failed, ", "))
end)

-- as start, with the engine's own price for water: at Navi's some of these routes go another way than the one measured
local function swimming()
	start()
	ns.PlanContext.SwimCost = function() return ns.Planner.FOOT_SWIM end
end

-- A walk that jumps off the side of Lakeshire's bridge, as the engine drew it once: these are about the line and the feet,
-- and where the engine's own walk jumps has changed since.
local function offLakeshire()
	local path = {}
	for i, q in ipairs({ { -9317, -2271, 72 }, { -9317.4, -2272.6, 72 }, { -9317.4, -2264.7, 56 }, { -9277.6, -2224.9, 64 },
		{ -9269.7, -2216.9, 64 }, { -9270, -2215, 64 } }) do
		path[i] = { map = 0, x = q[1], y = q[2], z = q[3], jump = i == 2 or nil }
	end
	return path
end

-- the walk from the deck of Lakeshire's bridge to the far bank leaves the deck over its side: until there the line
-- is on the deck, however near the terrain the rest of the way down comes
test("the line stays on the Lakeshire deck up to where the route drops off it", function()
	swimming()
	local path = offLakeshire()
	swimming()
	local p = client.player
	p.map, p.x, p.y = 0, path[1].x, path[1].y
	Engine.Go({ map = 0, x = -9270, y = -2215 })
	for _ = 1, 600 do client.step(1) end
	local seen
	Camera.Body = function() return 0, 0 end
	Camera.View = function(x, y, z)
		seen[#seen + 1] = { y, z }
		return 0, 0, 0
	end
	Line.SetPath(path, 1)
	for _ = 1, 10 do
		client.step(1)
		seen = {}
		Line.Draw(p.x, p.y, Engine.Feet(0, p.x, p.y), GetTime())
	end
	local least = math.huge
	for i = 1, #seen, 2 do
		-- the deck reaches 2 yd past where the route turns off it
		if seen[i][1] < -2270 then least = min(least, seen[i][2] + Line.feet) end
	end
	print(string.format("     lowest on the deck %.1f", least))
	assert(least > 68 and least < math.huge, "the line is at " .. least .. " on a deck at 72")
end)

-- run off the side of Lakeshire's bridge along the route, the walk at the deck's 72 while still on it (the walking map
-- has that floor past y -2262): the route starts down some 10 yd before the deck ends, and the feet are not to go with it
test("the feet stay on the Lakeshire deck until the player leaves it", function()
	swimming()
	local path = offLakeshire()
	swimming()
	local p = client.player
	p.map, p.x, p.y = 0, path[1].x, path[1].y
	Engine.Go({ map = 0, x = -9270, y = -2215 })
	for _ = 1, 600 do client.step(1) end
	Camera.Body = function() return 0, 0 end
	Camera.View = function() return 0, 0, 0 end
	Line.SetPath(path, 1)
	local least, leg, x, y = math.huge, 2, path[1].x, path[1].y
	while leg <= #path and y < -2265 do
		local q = path[leg]
		local d = sqrt((q.x - x) ^ 2 + (q.y - y) ^ 2)
		if d <= 7 / 30 then
			x, y, leg = q.x, q.y, leg + 1
		else
			x, y = x + (q.x - x) / d * 7 / 30, y + (q.y - y) / d * 7 / 30
		end
		p.x, p.y = x, y
		client.step(2)
		Line.Draw(x, y, 72, GetTime())
		-- The deck's boards are at 70.5 to 71.3 in the game's model, where the walking map has 72, and end at y -2268.
		local deck, _, own = Terrain.Floor(0, x, y, 71)
		if own and y < -2268 then
			assert(deck > 70 and deck < 72, "the deck is at " .. deck)
			least = min(least, Line.feet - deck)
		end
	end
	print(string.format("     lowest feet on the deck %.2f from it", least))
	assert(least >= -0.3 and least < math.huge, "the feet are " .. least .. " yd from the deck")
end)

---------------------------------------------------------------- decks over slopes, late maps and drops
for _, case in ipairs({ { 5, 0.3 }, { 6, 0.6 }, { 7, 1 }, { 6, 0 } }) do
	local depth, cross = case[1], case[2]
	test(string.format("a level deck %d yd over ground sloping %.1f across it keeps the line and feet", depth, cross), function()
		client = dofile("tests/client.lua")
		client.ns.Terrain = { Has = function() return true end, Blocked = function() return false end,
			Height = function(_, _, y) return -depth + cross * (y - 100) end }
		client.ns.Engine = { Floor = function() return 0 end }
		client.load("Navi/Camera.lua")
		client.ns.Camera.Body = function() return 0, 0 end
		client.load("Navi/Extras.lua")
		client.load("Navi/Sweep.lua")
		client.load("Navi/Line.lua")
		local line, seen = client.ns.Line, {}
		client.ns.Camera.View = function(x, y, z)
			if y == 100 then seen[#seen + 1] = z end
			return 0, 0, 0
		end
		line.SetPath(straight({ { 0, 0 }, { 200, 0 } }), 1)
		local worstLine, worstFeet = 0, 0
		for frame = 1, 300 do
			for i = #seen, 1, -1 do seen[i] = nil end
			line.Draw(-9000 + frame * 7 / 30, 100, 0, frame / 30)
			worstFeet = max(worstFeet, abs(line.feet))
			for _, z in ipairs(seen) do worstLine = max(worstLine, abs(z + line.feet)) end
		end
		assert(worstFeet <= 1 and worstLine <= 1, "off the deck: feet " .. worstFeet .. ", line " .. worstLine)
	end)
end

-- The heights the line is drawn at near a spot, from a player standing at the start of a path
local function near_spot(map, path, goal, x, y, within)
	start()
	local p = client.player
	p.map, p.x, p.y = map, path[1].x, path[1].y
	Engine.Go({ map = map, x = goal[1], y = goal[2] })
	for _ = 1, 600 do client.step(1) end
	local seen = {}
	Camera.Body = function() return 0, 0 end
	Camera.View = function(vx, vy, vz)
		seen[#seen + 1] = { vx, vy, vz }
		return 0, 0, 0
	end
	Line.SetPath(path, 1)
	for _ = 1, 30 do
		client.step(1)
		seen = {}
		Line.Draw(p.x, p.y, Engine.Feet(map, p.x, p.y), GetTime())
	end
	local found = {}
	for i = 1, #seen, 2 do
		if (seen[i][1] - x) ^ 2 + (seen[i][2] - y) ^ 2 <= within ^ 2 then
			found[#found + 1] = { x = seen[i][1], y = seen[i][2], h = seen[i][3] + Line.feet }
		end
	end
	assert(#found > 0, "no line drawn near the spot")
	return found
end

local function planned(map, from, to)
	start()
	return walking(map, from, to)
end

-- Where the walking map followed from a leg's start stays under a deck, and followed back from its end is on it: the line
-- is on the deck as far as that reaches. Heights by the game's models.
for _, r in ipairs({
	{ "Steamwheedle's pier", 1, { -6929.4, -4871 }, deck = 5.4, within = 3.5,
		path = { { -6929.4, -4827.9, 2 }, { -6929.4, -4851.7, 2 }, { -6929.4, -4875.6, 6 }, { -6929.4, -4939.3, 6 } } },
	{ "the deck beside Darnassus's temple", 1, { 9942.6, 2567.4 }, deck = 1318.2, within = 0.7,
		path = { { 9906.7, 2533.4, 1316.7 }, { 9913.9, 2536.3, 1316 }, { 9920, 2541, 1316 }, { 9935.3, 2556.6, 1316 },
			{ 9943.3, 2568.6, 1318 }, { 9954.2, 2599, 1316 } } },
}) do
	test("the line is on " .. r[1] .. ", not on the ground under it", function()
		local path = {}
		for i, q in ipairs(r.path) do path[i] = { map = r[2], x = q[1], y = q[2], z = q[3] } end
		local goal, least, most = path[#path], math.huge, -math.huge
		for _, q in ipairs(near_spot(r[2], path, { goal.x, goal.y }, r[3][1], r[3][2], r.within)) do
			least, most = min(least, q.h), max(most, q.h)
		end
		print(string.format("     %.1f to %.1f, the deck %.1f", least, most, r.deck))
		assert(least >= r.deck - 0.5 and most <= r.deck + 0.5, "line at " .. least .. " to " .. most)
	end)
end

-- Hillsides that the walking map's cells, 8 yd wide, have as a level floor. They were taken for decks here, at 110 and
-- 310, and the line held to them within 4 yd; the game's models have nothing there but a slope, at 103 and 305.
for _, r in ipairs({
	-- the planner goes round this bank now: the way over it is the one it gave before
	{ "Talondeep", 1, { 1985, -522 }, { 2071, -436 }, { 2028, -479 }, ground = 103.3, within = 1,
		path = { { map = 1, x = 1986, y = -521, z = 112 }, { map = 1, x = 2026, y = -482, z = 110 },
			{ map = 1, x = 2042, y = -466, z = 98 }, { map = 1, x = 2074, y = -434, z = 98 } } },
	-- beside the Loch dam: the planner does not start a walk up there
	{ "the Loch dam", 0, { -4798, -3110 }, { -4846, -3140 }, { -4824, -3144 }, ground = 304.8, within = 0.5,
		path = { { map = 0, x = -4806, y = -3144, z = 310 }, { map = 0, x = -4846, y = -3144, z = 310 } } },
}) do
	test("the line keeps to the hillside at " .. r[1], function()
		local path = r.path or planned(r[2], r[3], r[4])
		local worst = 0
		near(Terrain.Height(r[2], r[5][1], r[5][2]), r.ground, 0.1, "the ground there")
		for _, q in ipairs(near_spot(r[2], path, r[4], r[5][1], r[5][2], r.within)) do
			worst = max(worst, abs(q.h - Terrain.Height(r[2], q.x, q.y)))
		end
		print(string.format("     within %.2f yd of the ground", worst))
		assert(worst <= 0.5, "line " .. worst .. " yd from the ground")
	end)
end

-- A hillside in Redridge, 110 yd high at its top and 100 at its foot 12 yd on, which the walking map has as two levels.
-- It was taken for a deck here, and the line held to 106 or more; the game's models have nothing there but the terrain.
-- The planner takes the road round it now: the way over it is the one it gave before roads were preferred.
test("the line keeps to the ground down a Redridge hillside", function()
	local path = {}
	for i, q in ipairs({ { -9274, -2994, 118 }, { -9277.6, -2997, 118 }, { -9253.7, -3020.9, 112 },
		{ -9237.8, -3036.8, 110 }, { -9229.9, -3044.8, 102 }, { -9221.9, -3052.7, 102 }, { -9210.3, -3060.6, 102 },
		{ -9206, -3060.7, 100 }, { -9198, -3068.7, 98 }, { -9190, -3076.6, 98 }, { -9194, -3074, 98 } }) do
		path[i] = { map = 0, x = q[1], y = q[2], z = q[3] }
	end
	local worst = 0
	for _, q in ipairs(near_spot(0, path, { -9194, -3074 }, -9234, -3034, 12)) do
		worst = max(worst, abs(q.h - Terrain.Height(0, q.x, q.y)))
	end
	print(string.format("     %.2f yd from the ground at most", worst))
	assert(worst <= 0.5, "line " .. worst .. " yd from the ground")
end)

-- a bridge over flat ground, with a walking map that is not decoded until some seconds in
for _, late in ipairs({ 0.3, 3, 10 }) do
	test("a walking map " .. late .. " s late is still followed, the line easing to it", function()
		local now = 0
		client = dofile("tests/client.lua")
		client.ns.Terrain = { Has = function() return true end, Blocked = function() return false end,
			Height = function() return 0 end }
		client.ns.Engine = { Floor = function(_, x)
			if now < late then return nil, true end
			return deck(12)(x + 9000), false
		end }
		client.load("Navi/Camera.lua")
		client.ns.Camera.Body = function() return 0, 0 end
		client.load("Navi/Extras.lua")
		client.load("Navi/Sweep.lua")
		client.load("Navi/Line.lua")
		local line, seen = client.ns.Line, {}
		client.ns.Camera.View = function(x, _, z)
			seen[#seen + 1] = { x + 9000, z }
			return 0, 0, 0
		end
		line.SetPath(straight({ { 0, 0 }, { 200, 0 } }), 1)
		local before, jump, off = {}, 0, 0
		for frame = 1, (late + 3) * 30 do
			now = frame / 30
			for i = #seen, 1, -1 do seen[i] = nil end
			line.Draw(-9000 + 20, 100, 0, now)
			off = 0
			for i = 1, #seen, 2 do
				local ahead, h = seen[i][1], seen[i][2] + line.feet
				local key = math.floor(ahead * 4)
				if before[key] then jump = max(jump, abs(h - before[key])) end
				before[key] = h
				off = max(off, abs(h - deck(12)(ahead)))
			end
		end
		print(string.format("     %.2f yd from the deck in the end, most a spot moved in a frame %.2f yd", off, jump))
		assert(#seen > 100, "no line drawn")
		assert(off <= 2, "line " .. off .. " yd off the deck after the map arrived")
		assert(jump <= 2, "the line jumped " .. jump)
	end)
end

test("a walk height the walking map has no floor near is not the feet's", function()
	local line = made(function() return 0 end, function() return nil end)
	line.SetPath(straight({ { 0, 0 }, { 100, 0 } }), 1)
	for frame = 1, 60 do line.Draw(-9000 + frame / 10, 100, 25, frame / 30) end
	near(line.feet, 0, 0.5, "feet")
end)

-- off the terrain, on a floor that falls away just less steeply than would count as a jump, then levels
test("after a drop the feet are within a yard of the floor in half a second", function()
	for _, fps in ipairs({ 20, 30, 60 }) do
		for _, speed in ipairs({ 7, 14 }) do
			local function ground(ahead) return -max(0, min(12, (ahead - 30) * 4)) end
			local line = made(ground)
			line.SetPath(straight({ { 0, 0 }, { 30, 0 }, { 33, -12 }, { 120, -12 } }), 1)
			local ahead, now, since = 0, 0, nil
			while ahead < 60 do
				ahead, now = ahead + speed / fps, now + 1 / fps
				line.Draw(-9000 + ahead, 100, nil, now)
				if ahead >= 33 then
					since = since or now
					if now - since >= 0.5 then
						near(line.feet, -12, 1, speed .. " yd/s " .. fps .. " fps, " .. (now - since) .. " s after")
					end
				end
			end
		end
	end
end)

-- a leg too long to work out in one frame, with the player already well along it
test("the line appears for a player who is partway along a long leg", function()
	local line, seen = made(function() return 0 end)
	line.SetPath(straight({ { 0, 0 }, { 300, 0 } }), 1)
	for frame = 1, 10 do
		for i = #seen, 1, -1 do seen[i] = nil end
		line.Draw(-9000 + 100, 100, 0, frame / 30)
	end
	assert(#seen > 100, "no line drawn")
end)

---------------------------------------------------------------- what the eye would catch
test("a new route's line replaces the old one with no blank frame", function()
	local draw, Line, seen = scene(function() return 0 end, { { 0, 0 }, { 60, 0 } }, 0)
	assert(#draw(5) > 0, "nothing drawn")
	Line.SetPath(straight({ { 0, 0 }, { 140, 0 } }), 2) -- one leg, more samples than a frame reads
	local far
	for frame = 1, 10 do
		assert(#draw(1) > 0, "blank at frame " .. frame)
		far = 0
		for _, ahead in ipairs(seen) do far = max(far, ahead) end
	end
	assert(far > 100, "still the old route: drawn to " .. far .. " yd")
end)

test("a hidden stretch does not pop back when the feet leave the terrain for a moment", function()
	local draw = scene(ridge, { { 0, 0 }, { 30, 0 }, { 50, 20 }, { 60, 20 }, { 80, 0 }, { 140, 0 } }, 0)
	local T = client.ns.Terrain
	client.ns.Camera.View = function(x, y, z) return y - 100, x + 9000, 10 end
	client.ns.Camera.Screen = function(right, up) return client.width / 2 + right * 10, up * 3 end
	local function behind(shown)
		local most = 0
		for _, t in ipairs(shown) do
			if (t.offsets[1][2] + 1) / 3 > 95 then most = max(most, t.color[4]) end
		end
		return most
	end
	assert(behind(draw(60)) == 0, "not hidden to begin with")
	local Height = T.Height
	T.Height = function(map, x, y)
		if x == -9000 and y == 100 then return nil end
		return Height(map, x, y)
	end
	local popped = behind(draw(1))
	assert(popped <= 0.12, "came back at once, strength " .. popped)
	T.Height = Height
	assert(behind(draw(30)) == 0, "not hidden again")
end)

---------------------------------------------------------------- underground
-- The height of a route at a spot, for something at height h. Where the route falls straight down, both ends of the
-- drop are at one spot and the line is right at either, so within a step of it the end nearer h counts.
local function besideDrop(path, x, y, h)
	local z = routeHeight(path, x, y)
	for i = 2, #path do
		local a, b = path[i - 1], path[i]
		if (b.x - a.x) ^ 2 + (b.y - a.y) ^ 2 < 0.01 and (x - a.x) ^ 2 + (y - a.y) ^ 2 < 0.25 ^ 2 then
			for _, end_ in ipairs({ a.z, b.z }) do
				if abs(end_ - h) < abs(z - h) then z = end_ end
			end
		end
	end
	return z
end

-- Walks a route indoors on foot, its height the player's floor, and gives the most the line is drawn above and below
-- the route, and the most the feet are from it.
local function indoors(map, path)
	-- How far a height is from the route's, or 0 where it is on the real floor or ground nearest the route: that may be
	-- further off, as the route is only as good as the walking map. Another storey, or the hill over a tunnel, is not it.
	local function off(x, y, z, h)
		local real = Terrain.Floor(map, x, y, z, 24)
		return real and abs(real - h) <= 0.5 and 0 or h - z
	end
	start()
	local p = client.player
	p.map, p.x, p.y = map, path[1].x, path[1].y
	Engine.Go({ map = map, x = path[#path].x, y = path[#path].y })
	for _ = 1, 600 do client.step(1) end
	local seen
	Camera.Body = function() return 0, 0 end
	Camera.View = function(x, y, z)
		seen[#seen + 1] = { x, y, z }
		return 0, 0, 0
	end
	Line.SetPath(path, 1)
	local above, below, feet = 0, 0, 0
	local leg, x, y, z, frame = 2, path[1].x, path[1].y, path[1].z, 0
	while leg <= #path do
		local q = path[leg]
		local d = sqrt((q.x - x) ^ 2 + (q.y - y) ^ 2)
		if d <= 7 / 30 then
			x, y, z, leg = q.x, q.y, q.z, leg + 1
		else
			local t = 7 / 30 / d
			x, y, z = x + (q.x - x) * t, y + (q.y - y) * t, z + (q.z - z) * t
		end
		p.x, p.y, frame = x, y, frame + 1
		client.step(2)
		seen = {}
		Line.Draw(x, y, Engine.Feet(map, x, y), GetTime())
		if #seen > 0 then
			feet = max(feet, abs(off(x, y, z, Line.feet)))
			if frame % 15 == 0 then
				-- each section is its middle, then a yard to its left
				for i = 1, #seen, 2 do
					local sx, sy = seen[i][1], seen[i][2]
					local h = seen[i][3] + Line.feet
					local by = off(sx, sy, besideDrop(path, sx, sy, h), h)
					above, below = max(above, by), max(below, -by)
				end
			end
		end
	end
	return above, below, feet
end

-- a cave under a hill, in legs of 10 yd, with a yard the walking map has no floor for and a step of 5 yd in it
test("in a cave under a hill the line and feet stay on the cave's floor", function()
	client = dofile("tests/client.lua")
	local function floorAt(d) return d < 60 and 0 or 5 end
	client.ns.Terrain = { Has = function() return true end, Blocked = function() return false end,
		Height = function() return 50 end }
	client.ns.Engine = { Floor = function(_, x)
		local d = x + 9000
		if d >= 30 and d < 31 then return nil end
		return floorAt(d)
	end }
	client.load("Navi/Camera.lua")
	client.ns.Camera.Body = function() return 0, 0 end
	client.load("Navi/Extras.lua")
	client.load("Navi/Sweep.lua")
	client.load("Navi/Line.lua")
	local line, seen = client.ns.Line, {}
	client.ns.Camera.View = function(x, _, z)
		seen[#seen + 1] = { x + 9000, z }
		return 0, 0, 0
	end
	local points = {}
	for d = 0, 120, 10 do points[#points + 1] = { map = 0, x = -9000 + d, y = 100, z = floorAt(d) } end
	line.SetPath(points, 1)
	local worst = 0
	for s = 1, 110 do
		client.player.x, client.player.y = -9000 + s, 100
		client.step(9)
		seen = {}
		line.Draw(-9000 + s, 100, floorAt(s), GetTime())
		for _, q in ipairs(seen) do
			-- (from 50 to 65 yd the route and the line are climbing the step)
			if q[1] < 50 or q[1] > 65 then worst = max(worst, abs(q[2] + line.feet - floorAt(q[1]))) end
		end
		if s < 50 or s > 65 then worst = max(worst, abs(line.feet - floorAt(s))) end
	end
	print(string.format("     %.2f yd from the cave floor at most", worst))
	assert(worst <= 1, worst .. " yd from the cave floor")
end)

-- The yards the line may be above and below the route where it is not on the real floor nearest that, and the feet from
-- it: what is measured, and a little. The route is on the floor itself, but it passes close by the sides of ledges, 4 to 6
-- yards up, and there a section of the line is laid on the ledge.
local INDOORS = {
	{ "the Undercity", 0, { 1600, 240 }, { 1640, 420 }, above = 5.5, below = 1, feet = 5.5 },
	-- near (1527,368) the storey the route is on ends, and the next to stand on is 9 yd down
	{ "the Undercity's ruins", 0, { 1640, 420 }, { 1545, 370 }, above = 1, below = 5, feet = 6 },
	{ "Timbermaw Hold's tunnel", 1, { 6800, -2200 }, { 7200, -2350 }, above = 6.5, below = 1, feet = 6 },
	{ "Talondeep", 1, { 2000, -200 }, { 1300, 100 }, above = 4, below = 1.1, feet = 4 },
	-- the goal is in a cliff that a cell of the walking map juts into: from y 776 on there is no floor in the game's models
	{ "the Stonetalon end of Talondeep", 1, { 1100, 660 }, { 1000, 790 }, above = 1, below = 1, feet = 1, cliff = 776 },
	{ "the mouth of Timbermaw Hold", 1, { 6500, -2100 }, { 6900, -2400 }, above = 4, below = 4.5, feet = 6 },
}
for _, r in ipairs(INDOORS) do
	test("the line and feet stay on the player's floor in " .. r[1], function()
		swimming()
		local path = walking(r[2], r[3], r[4])
		while r.cliff and path[#path].y > r.cliff + 1 do path[#path] = nil end
		local above, below, feet = indoors(r[2], path)
		print(string.format("     line %.1f above and %.1f below the route at most, feet %.1f from it", above, below, feet))
		assert(above <= r.above, "line " .. above .. " yd above the route")
		assert(below <= r.below, "line " .. below .. " yd below the route")
		assert(feet <= r.feet, "feet " .. feet .. " yd from the route")
	end)
end

os.exit(failures == 0 and 0 or 1)

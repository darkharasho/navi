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
	elwynn = { 0, { -8833, 628 }, { -9464, 62 } }, -- out of Stormwind, over its bridge, to Goldshire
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

	-- the ground truly under a spot, and whether it is terrain
	local bridge = ROUTES[name].bridge
	local function ground(x, y)
		local terrain = Terrain.Height(map, x, y)
		local over = bridge and x > bridge[1] and x < bridge[2] and y > bridge[3] and y < bridge[4]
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
			truth = ground(p.x, p.y)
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

-- yards from a height to the nearest floor the walking map has in the four cells round a spot
local function offFloor(map, x, y, h)
	local st = ns.PathGrid.State(map)
	local C, best = st.C, math.huge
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
		local worst, where, worstFloor = 0, "", 0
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
				local drawn, s = {}, 0 -- { arc, height } of the line's near end, frame by frame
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
		print(string.format("     %s: feet and line within %.2f yd (%s)%s", r[1], worst, where,
			r.floor and string.format(", from the walking floor %.2f yd", worstFloor) or ""))
		overall = max(overall, worst)
		if worst > 1 or worstFloor > 2 then failed[#failed + 1] = r[1] end
	end
	print(string.format("     worst of all: %.2f yd", overall))
	assert(#failed == 0, "apart on " .. table.concat(failed, ", "))
end)

-- the walk from the deck of Lakeshire's bridge to the far bank leaves the deck over its side: until there the line
-- is on the deck, however near the terrain the rest of the way down comes
test("the line stays on the Lakeshire deck up to where the route drops off it", function()
	-- the route this is about swims the lake; at Navi's price for water it stays on the bridge longer
	local function swimming()
		start()
		ns.PlanContext.SwimCost = function() return ns.Planner.FOOT_SWIM end
	end
	swimming()
	local path = walking(0, { -9317, -2271 }, { -9270, -2215 })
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

os.exit(failures == 0 and 0 or 1)

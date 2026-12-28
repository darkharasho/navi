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

os.exit(failures == 0 and 0 or 1)

-- The ground Stormwind is built over: nobody is on it, and neither the player, a goal nor a route is put there, whatever
-- is known of their heights. What is really lower than the streets stays: canals, cellars, the ways down.
jit.off() -- the game's Lua has no compiler

local client, Navi, ns, Engine

local failures = {}
local function case(name, fn)
	local ok, problem = pcall(fn)
	if not ok then failures[#failures + 1] = name end
	print((ok and "ok   " or "FAIL ") .. name .. (ok and "" or ": " .. tostring(problem)))
end

local function start(charDB)
	client = dofile("tests/client.lua")
	NaviEngineDB, NaviDB, NaviEngineCharDB = nil, nil, charDB
	Navi = client.login()
	ns, Engine = NaviPathData.ns, Navi.Engine
	client.useZones(ns.Zones)
	assert(Engine.LoadMaps(), "maps did not load")
end

local function place(map, x, y) client.player.map, client.player.x, client.player.y = map, x, y end

local function settle(each)
	for frame = 1, 7200 do
		client.step(1)
		if each then each() end
		local plan = Engine.Plan()
		if frame > 60 and plan and not plan.provisional and not Engine.Status() and not ns.JourneyStatus() then
			assert(#Engine.errors == 0, "engine error: " .. tostring(Engine.errors[1]))
			return plan
		end
	end
	error("still planning")
end

local function route(from, to)
	Engine.Clear()
	client.step(5)
	place(0, from[1], from[2])
	Engine.Go({ map = 0, x = to[1], y = to[2] })
	return settle()
end

-- the lowest height on a plan's walks in Stormwind, and how many points they have
local function lowest(plan)
	local low, n = math.huge, 0
	for _, leg in ipairs(plan.legs) do
		assert(leg.mode ~= "walk" or leg.measured, "a walk is a guess")
		for _, p in ipairs(leg.mode == "walk" and leg.walkPoints or {}) do
			if p.x > -9100 and p.x < -8300 and p.y > 300 and p.y < 1150 then low, n = math.min(low, p.z), n + 1 end
		end
	end
	return low, n
end

local STREET = 85 -- above every canal and below every street of the parts of the city walked here
local OWNER = { from = { -8480.24, 556.61 }, to = { -8817.30, 701.87 } }

start()
case("the owner's trip after the tram goes along the streets", function()
	local low, n = lowest(route(OWNER.from, OWNER.to))
	assert(n > 10 and low > STREET, ("%d points, the lowest at %.1f"):format(n, low))
end)

case("and so do trips between places all over the city, no height known at either end", function()
	-- the Trade District, Old Town, the Dwarven District, the Cathedral, the Mage Quarter, the way to the keep
	local spots = { { -8840, 640 }, { -8700, 400 }, { -8390, 640 }, { -8560, 830 }, { -8900, 890 }, { -8480, 380 },
		{ -8436.9, 575.6 }, { -8950, 882 } }
	for i, from in ipairs(spots) do
		for j = i + 1, #spots do
			for _, pair in ipairs({ { from, spots[j] }, { spots[j], from } }) do
				local plan = route(pair[1], pair[2])
				for _, leg in ipairs(plan.legs) do
					for _, p in ipairs(leg.walkPoints or {}) do
						-- the canals are at 90 and below, the buried ground at 58 to 62 all along
						assert(p.z < 57 or p.z > 63, ("%d to %d: at %.0f, %.0f the height is %.1f"):format(i, j, p.x, p.y, p.z))
					end
				end
			end
		end
	end
end)

case("a goal given that ground's height is put on the street over it", function()
	local st = ns.PathGrid.State(0)
	local k, cell = ns.PathGrid.locate(st, -8436.9, 575.6)
	ns.PathGrid.grid(st, k)
	local node = ns.PathGrid.snap(st, k, cell, -8436.9, 575.6, 59.5)
	assert(st.z[k][node + 1] > STREET, "at " .. st.z[k][node + 1])
end)

case("lower floors people do get to stay where they were", function()
	-- creatures and people that stand below the streets: x, y, height
	for _, p in ipairs({ { -9013, 867, 30 }, { -8992, 847, 30 }, { -8982, 397, 74 }, { -8963, 1044, 54 } }) do
		local st = ns.PathGrid.State(0)
		local k, cell = ns.PathGrid.locate(st, p[1], p[2])
		assert(ns.PathGrid.grid(st, k))
		local node = ns.PathGrid.snap(st, k, cell, p[1], p[2], p[3])
		assert(math.abs(st.z[k][node + 1] - p[3]) <= 3, ("%d, %d: %d, not %d"):format(p[1], p[2], st.z[k][node + 1], p[3]))
	end
	-- and only two cities are built over ground that was taken for a floor
	for map, clusters in pairs(NaviPathData.buried) do
		local st = ns.PathGrid.State(map)
		for k in pairs(clusters) do
			local x, y = st.x0 + math.floor(k / st.ny) * st.C * st.cs, st.y0 + k % st.ny * st.C * st.cs
			local stormwind = x >= -9700 and x <= -8000 and y >= -10 and y <= 1700
			local stratholme = x >= 3100 and x <= 4300 and y >= -4300 and y <= -2600
			assert(map == 0 and (stormwind or stratholme), ("map %d: %.0f, %.0f"):format(map, x, y))
		end
	end
end)

-- off a loading screen at a spot whose floor is at a height, with a trip on: the feet are there from the first frame
-- the line is drawn, the engine's floor is right as soon as it says one, and it does say
local function arrives(from, to, height, goal)
	client.instance, client.instanceID = true, 369
	place(369, from[1], from[2])
	client.fire("PLAYER_ENTERING_WORLD", false, false)
	Navi.Trip.Start({ map = 0, x = goal[1], y = goal[2] })
	client.step(120)
	client.instance, client.instanceID = false, 0
	place(0, to[1], to[2])
	client.fire("PLAYER_ENTERING_WORLD", false, false)
	local drawn, told = 0, nil
	settle(function()
		local floor = Engine.Feet(0, to[1], to[2])
		if floor then
			told = floor
			assert(math.abs(floor - height) <= 4, "the floor is taken for " .. floor)
		end
		if Navi.Trip.Snapshot().path and Navi.Line.feet then
			drawn = drawn + 1
			assert(math.abs(Navi.Line.feet - height) <= 4, "the feet are at " .. Navi.Line.feet)
		end
	end)
	-- the line waits for the camera
	for _ = 1, 600 do
		if Navi.Line.feet then break end
		client.step(1)
	end
	assert(Navi.Line.feet and math.abs(Navi.Line.feet - height) <= 4, "in the end the feet are at " .. tostring(Navi.Line.feet))
	assert(told, "the floor is never known")
end

case("off the tram in Stormwind", function()
	start()
	arrives({ 80, 2490 }, { -8354.23, 524.07 }, 91.8, OWNER.to)
end)

case("off a loading screen in the street, at no place that is known", function()
	start()
	arrives({ 80, 2490 }, { -8436.9, 575.6 }, 94.5, OWNER.to)
end)

case("off the tram in Ironforge", function()
	start()
	arrives({ 80, 10 }, { -4838.95, -1318.46 }, 501.9, { -4900, -960 })
end)

case("a floor saved on the buried ground is not taken at the login", function()
	start()
	start({ floor = { map = 0, x = OWNER.from[1], y = OWNER.from[2], z = 60, nav = ns.NavVersion and ns.NavVersion() } })
	local low, n = lowest(route(OWNER.from, OWNER.to))
	assert(n > 10 and low > STREET, ("%d points, the lowest at %.1f"):format(n, low))
	local floor = Engine.Feet(0, OWNER.from[1], OWNER.from[2])
	assert(not floor or floor > STREET, "the floor is taken for " .. tostring(floor))
end)

assert(#failures == 0, #failures .. " cases failed")

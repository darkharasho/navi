-- The route on the minimap: the real Trip, Line and Camera over a scripted engine.
jit.off() -- the game's Lua has no compiler, and redraws are timed

local client, Navi, Engine, Trip, Small, script

local X, Y = -9000, 100
local pi, cos, sin, sqrt, abs, max, min = math.pi, math.cos, math.sin, math.sqrt, math.abs, math.max, math.min

local function start()
	client = dofile("tests/client.lua")
	OpenMapAPI, Questie = nil, nil
	UnitIsDeadOrGhost = function() return client.dead == true end
	Navi = client.login()
	Engine, Trip, Small = Navi.Engine, Navi.Trip, Navi.Minimap
	client.player.x, client.player.y, client.player.facing = X, Y, 0
	client.camera.yaw = 0
	script = { index = 1 }
	local listener
	Engine.OnChange = function(fn) listener = fn end
	Engine.LoadMaps = function() return true end
	Engine.Go = function(point) script.goal = point end
	Engine.Clear = function()
		local had = script.goal
		script.goal, script.legs = nil, nil
		if had and listener then listener("cleared") end
	end
	Engine.Goal = function() return script.goal end
	Engine.Plan = function()
		if script.goal and script.legs then
			script.plan = script.plan or {}
			script.plan.legs = script.legs
			return script.plan, script.index
		end
		return nil, 1
	end
	Engine.Status = function() return false end
	Engine.Replan = function() end
	Engine.Riding = function() end
	script.send = function(reason) listener(reason or "times") end
	script.report = function(reason)
		listener(reason or "times")
		client.step(2)
	end
end

local function run(seconds)
	for _ = 1, math.floor(seconds * 60 + 0.5) do client.step(1) end
end

-- points as { north, west, map } from where the player starts
local function points(list)
	local out = {}
	for i, p in ipairs(list) do out[i] = { map = p[3] or 0, x = X + p[1], y = Y + p[2] } end
	return out
end

local function walk(list)
	local p = points(list)
	return { mode = "walk", from = p[1], to = p[#p], walkPoints = p, measured = true }
end

local function go(legs, goal)
	local last = legs[#legs].to
	Trip.Start(goal or { map = last.map, x = last.x, y = last.y })
	script.legs = legs
	script.report("route")
	run(0.2)
end

local function lines(all)
	local list = {}
	for _, line in ipairs(Small.frame.lines or {}) do
		if line:IsShown() and (all or line.thickness < 3) then
			assert(line.from[1] == "CENTER" and line.from[2] == Small.frame, "not anchored to our frame")
			list[#list + 1] = { line.from[3], line.from[4], line.to[3], line.to[4], line = line }
		end
	end
	return list
end

local function off(x, y, s)
	local dx, dy = s[3] - s[1], s[4] - s[2]
	local span = dx * dx + dy * dy
	local t = span > 0 and max(0, min(1, ((x - s[1]) * dx + (y - s[2]) * dy) / span)) or 0
	return sqrt((x - s[1] - t * dx) ^ 2 + (y - s[2] - t * dy) ^ 2)
end

local function nearest(x, y, list)
	local least = math.huge
	for _, s in ipairs(list) do least = min(least, off(x, y, s)) end
	return least
end

-- where a world point belongs on the minimap, by its bearing from the player
local function place(x, y)
	local north, west = x - client.player.x, y - client.player.y
	local far, bearing = sqrt(north ^ 2 + west ^ 2), math.atan2(west, north)
	if client.rotateMinimap then bearing = bearing - client.player.facing end
	local k = Minimap:GetWidth() / 2 / client.viewRadius
	return -far * sin(bearing) * k, far * cos(bearing) * k
end

local function inside(x, y, pad)
	local r = Minimap:GetWidth() / 2 - pad
	if client.minimapShape == "SQUARE" then return abs(x) <= r and abs(y) <= r end
	return x * x + y * y <= r * r
end

-- every part of the walk ahead that is on the face is under a line, and every line lies on the walk, on the face
local function matches(route, what)
	local drawn = lines()
	local wanted = { { 0, 0, place(route[1].x, route[1].y) } } -- from the player to where the walk ahead begins
	for i = 2, #route do
		local a, b = route[i - 1], route[i]
		if a.map == client.player.map and b.map == client.player.map then
			local x1, y1 = place(a.x, a.y)
			wanted[#wanted + 1] = { x1, y1, place(b.x, b.y) }
		end
	end
	local missing = 0
	for _, s in ipairs(wanted) do
		for i = 0, 400 do
			local x, y = s[1] + (s[3] - s[1]) * i / 400, s[2] + (s[4] - s[2]) * i / 400
			if inside(x, y, 3) and x * x + y * y > 7.5 ^ 2 and nearest(x, y, drawn) > 0.05 then missing = missing + 1 end
		end
	end
	assert(missing == 0, what .. ": " .. missing .. " spots of the walk have no line")
	for _, s in ipairs(drawn) do
		for i = 0, 40 do
			local x, y = s[1] + (s[3] - s[1]) * i / 40, s[2] + (s[4] - s[2]) * i / 40
			assert(nearest(x, y, wanted) <= 0.05, what .. ": a line off the walk at " .. x .. ", " .. y)
			assert(inside(x, y, 2.2), what .. ": a line past the edge at " .. x .. ", " .. y)
			assert(x * x + y * y >= 7 ^ 2 - 1e-6, what .. ": a line over the arrow")
		end
	end
	return #drawn
end

local failures = {}
local function case(name, fn)
	local ok, problem = pcall(function()
		start()
		fn()
		assert(not (NaviDB and NaviDB.errors), NaviDB and NaviDB.errors and NaviDB.errors[1])
	end)
	if not ok then
		failures[#failures + 1] = name
		print("FAIL " .. name .. ": " .. tostring(problem))
	else
		print("ok   " .. name)
	end
end

-- out past the edge, round and back through the face, then away again; a corner sits near the edge
local LONG = { { 0, 0 }, { 40, 0 }, { 40, 60 }, { 300, 60 }, { 300, -30 }, { 60, -30 }, { 60, -98 }, { -20, -70 },
	{ -20, -400 }, { -75, -400 }, { -75, 500 } }

case("the walk lies where it is at every zoom, turned and not, round and square", function()
	local leg = walk(LONG)
	go({ leg })
	for _, shape in ipairs({ "ROUND", "SQUARE" }) do
		for _, turned in ipairs({ false, true }) do
			for _, facing in ipairs({ 0, 1, 2.5, 4.4 }) do
				for _, radius in ipairs({ 33, 66, 100, 233, 466 }) do
					client.minimapShape, client.rotateMinimap, client.viewRadius = shape, turned, radius
					client.player.facing = facing
					run(0.1)
					matches(leg.walkPoints, ("%s %s facing %.1f radius %d"):format(shape, tostring(turned), facing, radius))
				end
			end
		end
	end
end)

-- the far parts of a path are passed over in one go, which must not lose where it comes back
case("a path of many points that leaves and comes back is all there", function()
	local list = { { 0, 0 } }
	for i = 2, #LONG do
		local a, b = LONG[i - 1], LONG[i]
		local n = math.ceil(sqrt((b[1] - a[1]) ^ 2 + (b[2] - a[2]) ^ 2) / 7)
		for k = 1, n do list[#list + 1] = { a[1] + (b[1] - a[1]) * k / n, a[2] + (b[2] - a[2]) * k / n } end
	end
	local leg = walk(list)
	go({ leg })
	for _, radius in ipairs({ 33, 100, 233 }) do
		client.viewRadius = radius
		run(0.1)
		matches(leg.walkPoints, "radius " .. radius)
	end
end)

case("a square face is filled into its corners, a round one is not", function()
	go({ walk({ { 0, 0 }, { 500, -500 } }) })
	local function farthest()
		local far = 0
		for _, s in ipairs(lines()) do far = max(far, sqrt(s[3] ^ 2 + s[4] ^ 2)) end
		return far
	end
	assert(abs(farthest() - (70 - 2.25)) < 1e-6, "round " .. farthest())
	client.minimapShape = "SQUARE"
	run(0.1)
	assert(abs(farthest() - (70 - 2.25) * sqrt(2)) < 1e-6, "square " .. farthest())
end)

case("2.5 wide blue over a dark edge, and follows the colour", function()
	go({ walk({ { 0, 0 }, { 50, 0 } }) })
	local all = lines(true)
	assert(#all == 2, "lines " .. #all)
	assert(all[1].line.thickness == 4.5 and all[1].line.color[1] == 0 and all[1].line.color[4] < 1, "no dark edge")
	local core = lines()[1].line
	assert(core.thickness == 2.5 and core.color[1] == 0.10 and core.color[3] == 1, "not blue")
	local blue = Navi.Line.BLUE
	blue[1], blue[2], blue[3] = 1, 0.4, 0.2
	run(0.1)
	core = lines()[1].line
	assert(core.color[1] == 1 and core.color[2] == 0.4 and core.color[3] == 0.2, "colour not followed")
	assert(Small.goal.middle.color[1] == 1, "the dot kept the old colour")
end)

case("running along it, the line starts at the player and what is walked goes, as on the ground", function()
	local leg = walk({ { 0, 0 }, { 60, 0 }, { 60, 60 } })
	go({ leg })
	local function check(north, west, ahead, what)
		client.player.x, client.player.y = X + north, Y + west
		run(0.1)
		matches(points(ahead), what)
		local first = lines()[1]
		assert(abs(sqrt(first[1] ^ 2 + first[2] ^ 2) - 7) < 1e-6, what .. ": does not start at the arrow")
	end
	for north = 4, 56, 4 do check(north, 0, { { north, 0 }, { 60, 0 }, { 60, 60 } }, "north " .. north) end
	for west = 4, 40, 4 do check(60, west, { { 60, west }, { 60, 60 } }, "west " .. west) end
	-- beside the line: back to the nearest place on it, then on
	check(52, 45, { { 60, 45 }, { 60, 60 } }, "beside")
	local at = Navi.Line.At(client.player.x, client.player.y, GetTime(), Trip.Snapshot().revision)
	assert(abs(at - 105) < 1, "the ground line says " .. tostring(at))
end)

case("with the ground line not drawn, the walked part still goes", function()
	go({ walk({ { 0, 0 }, { 200, 0 } }) })
	client.markerHidden = true -- no camera
	run(1)
	for north = 5, 80, 5 do
		client.player.x = X + north
		run(0.1)
	end
	for _, s in ipairs(lines()) do assert(min(s[2], s[4]) >= 7 - 1e-6, "walked line still behind, " .. min(s[2], s[4])) end
	assert(#lines() > 0, "no line")
end)

case("a new path is drawn, not the old one's place along it", function()
	go({ walk({ { 0, 0 }, { 200, 0 } }) })
	client.player.x = X + 80
	run(0.2)
	local leg = walk({ { 80, 0 }, { 80, -50 } })
	script.legs = { leg }
	script.report("route")
	run(0.2)
	matches(leg.walkPoints, "replanned")
end)

case("a path that crosses itself is followed through the crossing", function()
	-- north, round a loop, and west back across the first stretch at north 30
	local corners = { { 0, 0 }, { 60, 0 }, { 60, -30 }, { 30, -30 }, { 30, 40 } }
	go({ walk(corners) })
	local function check(north, west, from, what)
		client.player.x, client.player.y = X + north, Y + west
		run(0.1)
		local ahead = { { north, west } }
		for i = from, #corners do ahead[#ahead + 1] = corners[i] end
		matches(points(ahead), what)
	end
	for north = 4, 56, 4 do check(north, 0, 2, "first time through, north " .. north) end
	for west = -4, -28, -4 do check(60, west, 3, "top, west " .. west) end
	for north = 56, 34, -4 do check(north, -30, 4, "coming back, north " .. north) end
	for west = -28, 36, 4 do check(30, west, 5, "across, west " .. west) end
end)

case("after a replan that starts behind the player, no frame draws back to the start", function()
	go({ walk({ { 0, 0 }, { 200, 0 } }) })
	client.player.x = X + 80
	run(0.2)
	local before = Trip.Snapshot().revision
	script.legs = { walk({ { 60, 0 }, { 80, 0 }, { 80, -50 } }) }
	script.send("route")
	local frames = 0
	for _ = 1, 30 do
		client.step(1)
		for _, s in ipairs(lines()) do
			assert(min(s[2], s[4]) >= -1e-6, "frame " .. frames .. " draws behind the player, to " .. min(s[2], s[4]))
		end
		frames = frames + 1
	end
	assert(Trip.Snapshot().revision > before, "no new path")
	matches(points({ { 80, 0 }, { 80, -50 } }), "replanned")
end)

case("another continent's part is left out", function()
	local leg = walk({ { 0, 0 }, { 30, 0 }, { 30, 30, 1 }, { 60, 30, 1 } })
	go({ leg })
	matches(leg.walkPoints, "continents")
	assert(not Small.goal.rim:IsShown(), "a goal on another continent marked")
end)

case("the end has a dot when in view, on any shape", function()
	go({ walk({ { 0, 0 }, { 80, 80 } }) })
	assert(not Small.goal.rim:IsShown(), "shown off a round face")
	client.minimapShape = "SQUARE"
	run(0.1)
	assert(Small.goal.rim:IsShown() and Small.goal.middle:IsShown(), "not shown on a square face")
	local x, y = place(X + 80, Y + 80)
	local at = Small.goal.middle.point
	assert(abs(at[4] - x) < 1e-6 and abs(at[5] - y) < 1e-6, "dot at " .. at[4] .. ", " .. at[5])
	assert(Small.goal.rim.width == 9 and Small.goal.middle.width == 6, "size")
	assert(not Small.stop.rim:IsShown(), "a stop without one")
end)

case("the next stop has a dot, walking to it and waiting at it", function()
	local leg = walk({ { 0, 0 }, { 50, 0 } })
	local flight = { mode = "flight", from = leg.to, to = points({ { 3000, 0 } })[1] }
	go({ leg, flight })
	local function dot(what)
		assert(Small.stop.rim:IsShown(), what .. ": no stop dot")
		local x, y = place(flight.from.x, flight.from.y)
		local at = Small.stop.middle.point
		assert(abs(at[4] - x) < 1e-6 and abs(at[5] - y) < 1e-6, what .. ": dot astray")
	end
	dot("walking")
	client.player.x = X + 45
	script.report()
	run(1.5)
	assert(Trip.Snapshot().state == "waiting", Trip.Snapshot().state)
	dot("waiting")
end)

case("where an airship's stop is the ship itself, the dot is where you wait for it, as with the sign and the words", function()
	start()
	local id, dock
	for key, d in pairs(NaviPathData.ns.Docks) do
		if not d.walk and (not id or key < id) then id, dock = key, d end
	end
	assert(id, "no such dock")
	-- the walk ends on the deck beside it, and the stop is in the air
	local function spot(dx, dy) return { map = dock.map, x = dock.x + dx, y = dock.y + dy, z = dock.z - 18 } end
	local from = { kind = "dock", id = id, map = dock.map, x = dock.x, y = dock.y, z = dock.z }
	local first, deck = spot(-40, 0), spot(-6, 4)
	local leg = { mode = "walk", from = first, to = from, walkPoints = { first, deck, from }, measured = true }
	local ride = { mode = "zeppelin", from = from, to = points({ { 3000, 0 } })[1] }
	client.player.map, client.player.x, client.player.y = dock.map, first.x, first.y
	script.legs = { leg, ride }
	Trip.Start({ map = dock.map, x = dock.x + 3000, y = dock.y })
	script.report()
	run(0.2)
	local wait = Engine.WaitingSpot(ride, leg)
	assert(wait.x ~= dock.x or wait.y ~= dock.y, "nothing to tell apart")
	local function dot(what)
		assert(Small.stop.rim:IsShown(), what .. ": no stop dot")
		local x, y = place(wait.x, wait.y)
		local at = Small.stop.middle.point
		assert(abs(at[4] - x) < 1e-6 and abs(at[5] - y) < 1e-6, what .. ": dot astray")
	end
	dot("walking")
	script.index = 2
	client.player.x = first.x + 20
	script.report()
	run(0.2)
	dot("waiting")
end)

local function gone(what)
	assert(#lines(true) == 0, what .. ": lines left")
	assert(not Small.goal.rim:IsShown() and not Small.goal.middle:IsShown() and not Small.stop.rim:IsShown(),
		what .. ": dots left")
end

local function here(what)
	assert(#lines() > 0 and Small.goal.rim:IsShown(), what .. ": not drawn")
end

case("an error drawing the minimap turns only it off, for that trip", function()
	go({ walk({ { 0, 0 }, { 50, 0 } }) })
	local radius = C_Minimap.GetViewRadius
	C_Minimap.GetViewRadius = function() error("boom") end
	client.player.x = X + 1
	run(0.5)
	assert(Trip.Active(), "the trip ended")
	gone("broken")
	assert(not Small.frame:GetScript("OnUpdate"), "still running")
	assert(#NaviDB.errors == 1 and NaviDB.errors[1]:match("^minimap: .*boom"), tostring(NaviDB.errors[1]))
	local quads = 0
	for _, frame in ipairs(client.frames) do
		if frame.parent == Navi.Camera.overlay then
			for _, t in ipairs(frame.textures or {}) do
				if t.shown then quads = quads + 1 end
			end
		end
	end
	assert(quads > 0, "the ground line went too")
	C_Minimap.GetViewRadius = radius
	script.report()
	Navi.Settings.Set("minimap", false)
	Navi.Settings.Set("minimap", true)
	run(0.5)
	gone("same trip")
	Trip.Cancel()
	go({ walk({ { 0, 0 }, { 50, 0 } }) })
	here("the next trip")
	NaviDB.errors = nil
end)

case("everything goes on cancel and on arrival, and comes back with a new trip", function()
	gone("no trip")
	assert(not Small.frame:GetScript("OnUpdate"), "running without a trip")
	go({ walk({ { 0, 0 }, { 50, 0 } }) })
	here("trip")
	Trip.Cancel()
	gone("cancelled")
	assert(not Small.frame:GetScript("OnUpdate"), "running after cancel")
	go({ walk({ { 0, 0 }, { 50, 0 } }) })
	here("again")
	script.report("arrived")
	gone("arrived")
end)

case("nothing while dead, in a dungeon or riding", function()
	go({ walk({ { 0, 0 }, { 50, 0 } }) })
	for _, field in ipairs({ "dead", "instance" }) do
		client[field] = true
		run(1.5)
		gone(field)
		client[field] = false
		run(1.5)
		here("after " .. field)
	end
	local lift = { mode = "lift", from = points({ { 0, 0 } })[1], to = points({ { 0, 9 } })[1], aboard = true }
	script.legs = { lift }
	script.report()
	run(1.5)
	assert(Trip.Snapshot().state == "riding", Trip.Snapshot().state)
	gone("riding")
end)

case("withheld position, facing or radius hides it without an error, and it returns", function()
	client.rotateMinimap = true
	go({ walk({ { 0, 0 }, { 50, 0 } }) })
	for _, kind in ipairs({ "position", "facing", "radius" }) do
		client.secret(kind)
		run(0.5)
		gone(kind)
		client.secret(false)
		run(0.5)
		here("after " .. kind)
	end
	client.rotateMinimap = false
	client.secret("facing")
	run(0.5)
	here("facing not needed")
end)

case("the switch is on unless turned off, and is saved", function()
	go({ walk({ { 0, 0 }, { 50, 0 } }) })
	here("default")
	Navi.Settings.Set("minimap", false)
	gone("off")
	assert(NaviDB.settings.minimap == false, "not saved")
	Trip.Cancel()
	go({ walk({ { 0, 0 }, { 50, 0 } }) })
	gone("still off")
	Navi.Settings.Set("minimap", true)
	run(0.1)
	here("on")
	assert(NaviDB.settings.minimap == true)
end)

case("our frame is no button, and follows the minimap's size", function()
	assert(Small.frame.parent == Minimap, "not on the minimap")
	for name, value in pairs(_G) do assert(value ~= Small.frame, "named " .. tostring(name)) end
	local leg = walk({ { 0, 0 }, { 500, 0 } })
	go({ leg })
	Minimap:SetSize(220, 220)
	run(0.1)
	matches(leg.walkPoints, "resized")
end)

case("redrawn at most 30 times a second, and not at all when nothing moved", function()
	go({ walk({ { 0, 0 }, { 500, 0 } }) })
	local draws, line = 0, lines()[1].line
	local set = line.SetStartPoint
	line.SetStartPoint = function(...)
		draws = draws + 1
		return set(...)
	end
	run(1)
	assert(draws == 0, "redrawn " .. draws .. " times standing still")
	for i = 1, 60 do
		client.player.y = Y + i * 0.01
		client.step(1)
	end
	assert(draws >= 25 and draws <= 30, "redrawn " .. draws .. " times in a second")
end)

---------------------------------------------------------------- the cover over Navi's own pin
-- where the client draws the waypoint it has, by its own maps
local function pin()
	local point = client.waypoint
	local _, at = C_Map.GetWorldPosFromMapPos(point.uiMapID, CreateVector2D(point.position.x, point.position.y))
	return place(at:GetXY())
end

local function covering()
	local seen
	for _, texture in ipairs({ Small.cover.fairy, Small.cover.rim, Small.cover.middle }) do
		if texture:IsShown() then
			local at = texture.point
			assert(at[1] == "CENTER" and at[2] == Small.frame and at[3] == "CENTER", "not anchored to our frame")
			assert(not seen or seen[1] == at[4] and seen[2] == at[5], "the dot is apart from its rim")
			seen = { at[4], at[5] }
		end
	end
	return seen
end

local function covered(what)
	assert(client.waypoint, what .. ": there is no pin")
	local at, x, y = covering(), pin()
	assert(at, what .. ": the pin shows")
	assert(abs(at[1] - x) < 0.01 and abs(at[2] - y) < 0.01,
		("%s: cover at %.2f, %.2f and pin at %.2f, %.2f"):format(what, at[1], at[2], x, y))
end

local AHEAD = { { 0, 0 }, { 500, 0 } }

case("the pin is under the cover at every zoom, turned and not, round and square, any size", function()
	go({ walk(AHEAD) })
	for _, shape in ipairs({ "ROUND", "SQUARE" }) do
		for _, turned in ipairs({ false, true }) do
			for _, facing in ipairs({ 0, 1, 2.5, 4.4 }) do
				for _, radius in ipairs({ 50, 66, 120, 233, 466 }) do
					client.minimapShape, client.rotateMinimap, client.viewRadius = shape, turned, radius
					client.player.facing = facing
					Minimap:SetSize(radius == 66 and 198 or 140, radius == 66 and 198 or 140)
					client.step(1)
					covered(("%s %s facing %.1f radius %d"):format(shape, tostring(turned), facing, radius))
				end
			end
		end
	end
end)

case("in the frame the pin hops the cover hops too, running and turning", function()
	client.rotateMinimap = true
	go({ walk(AHEAD) })
	local hops, was = 0, client.waypoint
	for i = 1, 600 do
		client.player.x, client.player.facing = client.player.x + 7 / 60, 0.8 * sin(i / 90)
		client.camera.yaw = client.player.facing
		client.step(1)
		if client.waypoint ~= was then hops, was = hops + 1, client.waypoint end
		covered("frame " .. i)
	end
	assert(hops >= 4, "only " .. hops .. " hops")
end)

case("the cover is there with the route off the minimap, above the lines and dots, and no mouse goes to it", function()
	Navi.Settings.Set("minimap", false)
	go({ walk(AHEAD) })
	assert(#lines() == 0 and not Small.frame:GetScript("OnUpdate"), "the route is drawn")
	covered("route off")
	Navi.Settings.Set("minimap", true)
	run(0.1)
	covered("route on")
	assert(Small.frame:GetFrameLevel() == Minimap:GetFrameLevel() + 1, "not under the buttons")
	for _, texture in ipairs({ Small.cover.fairy, Small.cover.rim, Small.cover.middle }) do
		assert(texture.parent == Small.frame and texture.layer == "OVERLAY", "not over the lines")
		assert(texture.sublevel > Small.goal.middle.sublevel, "not over the dots")
	end
	assert(not Small.frame.mouse, "it takes the mouse")
end)

case("never over the player's waypoint, and gone with the pin", function()
	local function bare(what) assert(not covering(), what .. ": the cover is still there") end
	bare("no trip")
	go({ walk(AHEAD) })
	covered("trip")
	C_Map.SetUserWaypoint(UiMapPoint.CreateFromCoordinates(client.waypoint.uiMapID, 0.31, 0.32))
	Small.Cover()
	bare("the player's, just set")
	client.step(1)
	if not Navi.Camera.Owns() then bare("the player's") end
	run(2)
	if Navi.Camera.Owns() then covered("taken over") else bare("the player's") end
	Trip.Cancel()
	bare("cancelled")
	client.step(1)
	bare("after it")
	go({ walk(AHEAD) })
	covered("again")
	client.instance = true
	run(1.5)
	bare("in a dungeon")
	client.instance = false
	run(1.5)
	covered("out of it")
	Navi.Camera.Stop()
	client.step(1)
	bare("the camera let go of it")
end)

case("nothing over a pin off the face or on another continent", function()
	go({ walk(AHEAD) })
	local x, y = pin()
	local yards = sqrt(x * x + y * y) / 70 * client.viewRadius
	client.viewRadius = yards * 1.02
	client.step(1)
	covered("just inside")
	client.viewRadius = yards * 0.98
	client.step(1)
	assert(not covering(), "over the edge")
	client.viewRadius = 100
	client.step(1)
	covered("zoomed out")
	local MapPoint = Engine.MapPoint
	Engine.MapPoint = function(...)
		local map, wx, wy = MapPoint(...)
		return map and map + 1, wx, wy
	end
	local was = client.waypoint
	client.player.x = X + 60
	run(2)
	assert(client.waypoint ~= was, "the pin has not moved")
	assert(not covering(), "from another continent")
end)

case("withheld values take the cover away without an error, and it returns", function()
	client.rotateMinimap = true
	go({ walk(AHEAD) })
	for _, kind in ipairs({ "position", "facing", "radius", "waypoint" }) do
		client.secret(kind)
		client.step(1)
		assert(not covering(), kind .. ": still there")
		client.secret(false)
		run(0.5)
		covered("after " .. kind)
	end
end)

case("Navi or a dot in the line's colour, changed at once", function()
	go({ walk(AHEAD) })
	local cover = Small.cover
	local function shown(fairy, what)
		assert(cover.fairy:IsShown() == fairy and cover.rim:IsShown() ~= fairy and cover.middle:IsShown() ~= fairy, what)
	end
	shown(true, "not Navi")
	assert(cover.fairy.file:match("FairyPin$"), "not the fairy")
	Navi.Settings.Set("minimapPin", "dot")
	client.step(1)
	shown(false, "not a dot")
	covered("dot")
	Navi.Settings.Set("lineColor", { 1, 0.4, 0.2 })
	client.step(1)
	assert(cover.middle.color[1] == 1 and cover.middle.color[2] == 0.4 and cover.middle.color[3] == 0.2, "not its colour")
	assert(cover.middle:GetWidth() < cover.rim:GetWidth() and cover.rim.color[4] == 1, "no solid edge")
	Navi.Settings.Set("minimapPin", "navi")
	client.step(1)
	shown(true, "not Navi again")
end)

-- The client's icon (waypoint-mappin-minimap-tracked, 32 across) is a diamond whose corners are 9.6 from its middle.
case("both looks are opaque over the whole of the client's diamond, and grow with the icon scale", function()
	local function solid(texture)
		local file = assert(io.open(texture.file:gsub("\\", "/"):gsub("^Interface/AddOns/", "") .. ".tga", "rb"))
		local data = file:read("*a")
		file:close()
		local size = data:byte(13) + data:byte(14) * 256
		local least = math.huge
		for i = 0, size * size - 1 do
			local a = data:byte(18 + i * 4 + 4)
			local x, y = i % size - (size - 1) / 2, math.floor(i / size) - (size - 1) / 2
			if a < 250 then least = min(least, sqrt(x * x + y * y)) end
		end
		return least / size * texture:GetWidth()
	end
	go({ walk(AHEAD) })
	for _, k in ipairs({ 1, 0.5, 2 }) do
		Minimap:SetIconScale(k)
		for _, texture in ipairs({ Small.cover.fairy, Small.cover.rim }) do
			local reach = solid(texture) / k
			assert(reach >= 9.7 and reach <= 11, texture.file .. " is solid to " .. reach .. " at " .. k)
		end
	end
	client.step(1)
	covered("scaled")
end)

case("an error in the cover takes only it away, for that trip", function()
	go({ walk(AHEAD) })
	local MapPoint = Engine.MapPoint
	Engine.MapPoint = function() error("boom") end
	client.player.x = X + 60
	run(2)
	assert(Trip.Active() and not covering(), "the trip ended, or the cover stayed")
	assert(#lines() > 0, "the route went too")
	assert(#NaviDB.errors == 1 and NaviDB.errors[1]:match("boom"), tostring(NaviDB.errors[1]))
	Engine.MapPoint = MapPoint
	Trip.Cancel()
	go({ walk(AHEAD) })
	covered("the next trip")
	NaviDB.errors = nil
end)

case("the cover costs under 0.05 ms a frame", function()
	go({ walk(AHEAD) })
	local spent, n = 0, 600
	for i = 1, n do
		client.player.x = X + i * 0.01
		local began = debugprofilestop()
		Small.Cover()
		spent = spent + debugprofilestop() - began
	end
	print(("     %.4f ms a frame"):format(spent / n))
	assert(spent / n < 0.05, spent / n .. " ms a frame")
end)

case("a long path costs under 0.1 ms a frame", function()
	local list = {}
	for i = 0, 3000 do list[#list + 1] = { i * 3, (i % 2) * 2 } end
	go({ walk(list) })
	local draw = Small.frame:GetScript("OnUpdate")
	local spent, n = 0, 300
	for i = 1, n do
		client.player.x, client.clock = X + i * 0.2, client.clock + 1 / 30
		local began = debugprofilestop()
		draw(Small.frame, 1 / 30)
		spent = spent + debugprofilestop() - began
	end
	-- drawn every other frame of 60
	local frame = spent / n / 2
	print(("     %.3f ms a frame"):format(frame))
	assert(frame < 0.1, frame .. " ms a frame")
end)

if #failures > 0 then os.exit(1) end

-- The signs over the dock, the flight master and the end of a walk: which shows when, its words, and its place on
-- screen. The whole addon on real trips, with a pretend player carried about.
jit.off() -- the game's Lua has no compiler, and the cost of a frame is timed

local client, Navi, ns, Engine, Trip, Line, Marker, Terrain

local function is(got, want, message)
	if got ~= want then
		error((message or "") .. " wanted " .. tostring(want) .. ", got " .. tostring(got), 2)
	end
end

local failures = {}
local function case(name, fn)
	local ok, problem = pcall(fn)
	if not ok then
		failures[#failures + 1] = name
		print("FAIL " .. name .. ": " .. tostring(problem))
	else
		print("ok   " .. name)
	end
end

local function copy(t)
	if type(t) ~= "table" then return t end
	local c = {}
	for k, v in pairs(t) do c[k] = copy(v) end
	return c
end

-- saved: what a reload keeps
local function start(saved)
	client = dofile("tests/client.lua")
	OpenMapCharDB = nil
	if saved then
		NaviDB, NaviCharDB = copy(saved.NaviDB), copy(saved.NaviCharDB)
		NaviEngineDB, NaviEngineCharDB = copy(saved.NaviEngineDB), copy(saved.NaviEngineCharDB)
		client.player, client.camera, client.clock = saved.player, saved.camera, saved.clock
		client.waypoint, client.tracked = saved.waypoint, saved.tracked
	end
	Navi = client.login()
	ns, Engine, Trip, Line, Marker, Terrain = NaviPathData.ns, Navi.Engine, Navi.Trip, Navi.Line, Navi.Marker, Navi.Terrain
	client.useZones(ns.Zones)
	-- the game's names for the zones these trips end in
	local names = { [1420] = "Tirisfal Glades", [1422] = "Tirisfal Glades", [1437] = "Wetlands", [1455] = "Ironforge" }
	C_Map.GetMapInfo = function(id) return { mapID = id, mapType = 3, name = names[id] or "Zone " .. id } end
end

local RUN = 7

local function run(seconds)
	for _ = 1, math.floor(seconds * 60 + 0.5) do client.step(1) end
end

local function place(map, x, y)
	client.player.map, client.player.x, client.player.y = map, x, y
end

local function begin(from, to)
	place(from[1], from[2], from[3])
	Trip.Start({ map = to[1], x = to[2], y = to[3], label = to.label })
end

local function snap() return Trip.Snapshot() end

local function until_(seconds, fn, what)
	for _ = 1, seconds * 6 do
		if fn() then return end
		run(1 / 6)
	end
	error("never: " .. what .. " (" .. snap().state .. " " .. tostring(snap().text) .. ")", 2)
end

local function routed()
	until_(120, function() return snap().path ~= nil or snap().state == "waiting" end, "a route")
end

local function legNow()
	local plan, index = Engine.Plan()
	return plan and plan.legs[index], index
end

-- 7 yd/s along the drawn path, as long as there is one
local function walkPath(yards, each)
	local path = snap().path
	assert(path, "no path to walk: " .. snap().state)
	client.player.speed = RUN
	local gone = 0
	for i = 2, #path do
		local a, b = path[i - 1], path[i]
		local d = math.sqrt((b.x - a.x) ^ 2 + (b.y - a.y) ^ 2)
		for step = RUN / 6, d + RUN / 6, RUN / 6 do
			local t = d > 0 and math.min(1, step / d) or 1
			place(a.map, a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t)
			run(1 / 6)
			gone = gone + RUN / 6
			if each then each() end
			local state = snap().state
			if state ~= "walking" and state ~= "waiting" or yards and gone >= yards then
				client.player.speed = 0
				return
			end
		end
	end
	client.player.speed = 0
end

-- where the transport is `phase` ms into its round
local function along(route, phase)
	local frames = route.frames
	for i = 1, #frames do
		local a, b = frames[i], frames[i + 1]
		if phase <= a[2] or not b then return a[3], a[4], a[5] end
		if phase < b[1] then
			if a[6] then return a[3], a[4], a[5] end
			local t = (phase - a[2]) / (b[1] - a[2])
			return a[3], a[4] + (b[4] - a[4]) * t, a[5] + (b[5] - a[5]) * t
		end
	end
end

-- the sighting that has the transport leave `seconds` from now
local function sight(leg, seconds)
	local anchor = { epoch = ns.NowMs() - (leg.boarding.depart - seconds * 1000), seen = GetServerTime() }
	ns.db.anchors = ns.db.anchors or {}
	ns.db.anchors[leg.route] = anchor
	ns.Timetable.Sighted(leg.route, anchor)
	return anchor
end

-- waits on the dock for the departure; returns how to carry the player `ms` into the crossing
local function board(seconds)
	local leg = legNow()
	local route = ns.Routes[leg.route]
	local anchor = sight(leg, seconds or 20)
	run(2)
	local departs = anchor.epoch + leg.boarding.depart
	local ride = (leg.alighting.arrive - leg.boarding.depart) % route.period
	until_(120, function() return ns.NowMs() >= departs end, "the departure")
	local function carry(upTo, each)
		until_(600, function()
			local gone = ns.NowMs() - departs
			if gone >= math.min(upTo or ride, ride) then return true end
			place(along(route, (leg.boarding.depart + gone) % route.period))
			if each then each(gone) end
			return false
		end, "the crossing")
	end
	return carry, leg, ride
end

---------------------------------------------------------------- the sign
local function shown() return Marker.frame:IsVisible() end

local function words()
	if not shown() then return "none" end
	local t = Marker.title:IsShown() and Marker.title:GetText() or ""
	return t .. " | " .. (Marker.detail:IsShown() and Marker.detail:GetText() or "")
end

-- where its foot is on screen
local function at()
	local p, k = Marker.frame.point, Marker.frame:GetScale()
	return p[4] * k, p[5] * k
end

local function from(point)
	return math.sqrt((client.player.x - point.x) ^ 2 + (client.player.y - point.y) ^ 2)
end

-- the camera behind the character, looking at the spot
local function face(point, pitch)
	local yaw = math.atan2(point.y - client.player.y, point.x - client.player.x)
	client.player.facing, client.camera.yaw, client.camera.pitch = yaw, yaw, pitch or 0.3
end

-- yards along the way from the player to the spot, straight
local function approach(point, yards)
	local d = from(point)
	if d < 0.5 then return place(point.map, point.x + yards, point.y) end
	local t = 1 - yards / d
	place(point.map, client.player.x + (point.x - client.player.x) * t, client.player.y + (point.y - client.player.y) * t)
end

-- px between the sign and where a spot z yards over its ground would be drawn, with the feet at feet
local function off(point, z, feet)
	local x, y = at()
	local wantX, wantY = client.project(point.x, point.y, z + 3 - feet)
	return math.sqrt((x - wantX) ^ 2 + (y - wantY) ^ 2)
end

local AUBERDINE, THERAMORE = { 1, 6341, 557 }, { 1, -3825, -4516 }
local STORMWIND, GOLDSHIRE = { 0, -8833, 628 }, { 0, -9464, 62 }

local function looked(point, yards)
	approach(point, yards)
	face(point)
	run(1.5)
end

case("the boat: a sign over the dock from 150 yd, with its wait, and none aboard", function()
	start()
	begin(AUBERDINE, THERAMORE)
	routed()
	run(1)
	local dock, reached
	for _, leg in ipairs(Engine.Plan().legs) do
		if leg.mode == "boat" then dock = leg.from break end
	end
	assert(from(dock) > 150, "started at the dock: " .. from(dock))
	is(words(), "none", "far off:")
	assert(dock.z, "a dock without a height")
	walkPath(nil, function()
		if from(dock) < 120 and not reached then
			reached = true
			face(dock)
			run(1.5)
			is(words(), "Boat to Menethil Harbor | Wetlands")
			is(Marker.icon.atlas, "flightmasterferry")
			local apart = off(dock, dock.z, Line.feet)
			assert(apart < 8, "off its spot: " .. apart)
		end
	end)
	assert(reached, "never came near")
	is(snap().text, "Take the boat to Menethil Harbor")
	-- on the spot
	face(dock)
	run(1.5)
	assert(shown(), "gone close up")
	assert(Marker.icon:GetAlpha() < 0.5 and Marker.title:IsShown(), "the icon covers the character")
	local leg = legNow()
	sight(leg, 130)
	looked(dock, 20)
	is(words(), "Boat to Menethil Harbor | Wetlands, leaves in about 2 min")
	is(Marker.frame:GetScale(), 1, "size at 20 yd:")
	looked(dock, 100)
	is(Marker.frame:GetScale(), 0.6, "size far off:")
	looked(dock, 143)
	local alpha = Marker.frame:GetAlpha()
	assert(alpha > 0 and alpha < 0.7, "not fading in: " .. alpha)
	looked(dock, 160)
	is(words(), "none", "out of range:")
	-- off screen
	client.player.facing = client.player.facing + math.pi
	client.camera.yaw = client.player.facing
	run(1)
	is(shown(), false, "behind the camera:")
	place(dock.map, dock.x, dock.y)
	until_(30, function() return legNow().mode == "boat" end, "back at the dock")
	local carry = board()
	carry(30000)
	is(snap().state, "riding")
	is(words(), "none", "aboard:")
end)

case("the zeppelin: its own icon and words, and on screen over the deck you wait on", function()
	start()
	client.faction, client.race, client.raceID = "Horde", "Orc", 2
	begin({ 1, 1677, -4315 }, { 0, 1568, 268 })
	routed()
	walkPath()
	local leg, index = legNow()
	is(leg.mode, "zeppelin")
	-- the walk ends at the ship; the point before is on the deck
	local points = Engine.Plan().legs[index - 1].walkPoints
	local deck = points[#points - 1]
	assert(leg.from.z - deck.z > 15, "not the airship's height: " .. leg.from.z .. " over " .. deck.z)
	for _, yards in ipairs({ 20, 0 }) do
		place(deck.map, deck.x + yards, deck.y)
		face(deck)
		run(1.5)
		assert(shown(), "off the screen from " .. yards .. " yd")
		is(words(), "Zeppelin to Undercity | Tirisfal Glades")
		is(Marker.icon.file, "Interface\\AddOns\\Navi\\Media\\Zeppelin")
		is(Marker.icon.atlas, nil)
		local apart = off(deck, deck.z, deck.z)
		assert(apart < 25, "not over the deck: " .. apart .. " px from " .. yards .. " yd")
	end
	assert(io.open("Navi/Media/Zeppelin.tga"), "no icon file")
end)

case("the tram: the way in, then the platform", function()
	start()
	begin({ 0, -8440, 440 }, { 0, -4880, -1290 })
	routed()
	until_(60, function() return snap().path ~= nil end, "a line")
	walkPath()
	local passage = legNow()
	is(passage.mode, "passage")
	until_(60, function() return not Engine.Status() end, "a settled plan")
	passage = legNow()
	face(passage.from, 0)
	run(1.5)
	is(words():match("^[^|]*"), "Go into the Deeprun Tram ")
	client.instance, client.instanceID = true, 369
	-- a map of the tunnel, without which the camera has nowhere to stand
	client.maps[9000] = { continent = 369, north = 500, west = 3000, size = 4000 }
	place(369, passage.to.x, passage.to.y)
	client.fire("PLAYER_ENTERING_WORLD")
	local platform
	until_(60, function()
		for _, l in ipairs(Engine.Plan() and Engine.Plan().legs or {}) do
			if l.mode == "tram" then platform = l.from end
		end
		return platform
	end, "the platform")
	place(369, platform.x + 15, platform.y)
	face(platform, 0)
	-- the trip is planned anew every 5 s
	until_(6, function() return words():find("^Tram") end, "the platform's sign")
	is(words(), "Tram to Ironforge | ")
	is(Marker.icon.atlas, "poi-door-arrow-down")
end)

case("the flight master: a wing, the town and its zone, over the ground there", function()
	start()
	for _, id in ipairs({ 64, 28, 32 }) do ns.SetTaxiKnown(id, true) end
	local master = ns.TaxiNodes[28]
	begin({ 1, master.x + 60, master.y }, { 1, -3625, -4440 })
	until_(120, function()
		local leg = legNow()
		local plan = Engine.Plan()
		return plan and not plan.provisional and not Engine.Status() and leg
	end, "a plan")
	run(2)
	local flight
	for _, leg in ipairs(Engine.Plan().legs) do
		if leg.mode == "flight" then flight = leg break end
	end
	assert(flight, "no flight")
	face(flight.from)
	run(1.5)
	local town, zone = ns.TaxiNodes[flight.to.id].name:match("^([^,]*), (.+)$")
	is(words(), "Fly to " .. town .. " | " .. zone)
	is(Marker.icon.atlas, "taxinode_alliance")
	assert(off(flight.from, flight.from.z, Line.feet) < 8, "off its spot: " .. off(flight.from, flight.from.z, Line.feet))
	client.taxi = true
	run(2)
	is(words(), "none", "flying:")
end)

local function lastWalk(label)
	start()
	local goal = { GOLDSHIRE[1], GOLDSHIRE[2], GOLDSHIRE[3], label = label }
	begin({ 0, GOLDSHIRE[2] + 210, GOLDSHIRE[3] }, goal)
	routed()
	until_(60, function() return snap().path ~= nil and not Engine.Status() end, "a line")
	return snap().goal
end

case("the end: nothing far off, then yards left and no name, or the goal's own", function()
	local goal = lastWalk()
	face(goal)
	run(1)
	is(words(), "none", "beyond 150 yd:")
	looked(goal, 80)
	is(words(), " | 80 yards left")
	is(Marker.icon.atlas, "Waypoint-MapPin-Tracked")
	is(Marker.title:IsShown(), false)
	goal = lastWalk("The Lion's Pride Inn")
	looked(goal, 40)
	is(words(), "The Lion's Pride Inn | 40 yards left")
end)

-- runs, jumps and turns beside the end, and the sign stays where it is in the world
case("the sign stays put while running, jumping and turning, at 20 and 60 fps", function()
	for _, fps in ipairs({ 20, 60 }) do
		local goal = lastWalk()
		looked(goal, 90)
		local base = assert(Terrain.Height(0, goal.x, goal.y))
		local function ground() return Terrain.Height(0, client.player.x, client.player.y) end
		local worst = { run = 0, jump = 0, turn = 0 }
		local function check(what, feet)
			assert(shown(), what .. ": the sign went")
			worst[what] = math.max(worst[what], off(goal, base, feet))
		end
		local function frame() client.step(60 / fps) end
		client.player.speed = RUN
		local step = RUN / fps
		for _ = 1, 4 * fps do
			approach(goal, from(goal) - step)
			frame()
			check("run", ground())
		end
		client.player.speed = 0
		run(1)
		local standing = Line.feet
		JumpOrAscendStart()
		local t = 0
		for n = 1, math.floor(0.8 * fps) do
			t = n / fps
			client.falling = n >= 2
			frame()
			if n >= 2 then check("jump", standing + 7.9555 * t - 9.6456 * t ^ 2) end
		end
		client.falling = false
		run(1)
		client.mouse.right = true
		local yaw = client.camera.yaw
		for n = 1, 2 * fps do
			client.camera.yaw = yaw + 0.5 * math.sin(n / fps * math.pi)
			client.player.facing = client.camera.yaw
			frame()
			if n > 2 then check("turn", ground()) end
		end
		client.mouse.right = false
		print(string.format("     %d fps: run %.1f, jump %.1f, turn %.1f px", fps, worst.run, worst.jump, worst.turn))
		assert(worst.run < 8 and worst.jump < 8, "it moved")
		assert(worst.turn < 30, "it swung")
	end
end)

case("nothing is left after death, cancel or a new pick; at arrival the sign fades with the line", function()
	local goal = lastWalk()
	looked(goal, 60)
	assert(shown())
	UnitIsDeadOrGhost = function() return true end
	run(2)
	is(shown(), false, "dead:")
	UnitIsDeadOrGhost = function() return false end
	run(3)
	assert(shown(), "not back")
	Trip.Cancel()
	run(0.1)
	is(shown(), false, "cancelled:")
	is(Marker.frame:IsShown(), false)

	goal = lastWalk()
	looked(goal, 30)
	approach(goal, 6)
	until_(10, function() return snap().state == "idle" end, "arrival")
	assert(shown(), "gone at once")
	assert(Line.frame:GetAlpha() < 1, "the line is not fading")
	run(1)
	is(shown(), false, "arrived:")
	is(Marker.frame:IsShown(), false)
end)

local function reload()
	client.fire("PLAYER_LOGOUT")
	start({ NaviDB = NaviDB, NaviCharDB = NaviCharDB, NaviEngineDB = NaviEngineDB, NaviEngineCharDB = NaviEngineCharDB,
		player = client.player, camera = client.camera, clock = client.clock, waypoint = client.waypoint,
		tracked = client.tracked })
end

case("waiting on a pier: the sign keeps its place after a reload, and after stepping off and back", function()
	start()
	begin(AUBERDINE, THERAMORE)
	routed()
	walkPath()
	local dock = legNow().from
	local function there(what)
		place(dock.map, dock.x, dock.y)
		face(dock)
		run(2)
		assert(shown(), what .. ": off the screen")
		local apart = off(dock, dock.z, dock.z)
		assert(apart < 8, what .. ": " .. apart .. " px off")
	end
	-- at a run, as nobody leaps 15 yards: that there and back again is what being carried by a boat looks like
	local function offAndBack()
		client.player.speed = RUN
		for step = RUN / 60, 30, RUN / 60 do
			place(dock.map, dock.x, dock.y + math.min(step, 30 - step))
			run(1 / 60)
			assert(snap().state ~= "riding", "taken for aboard on foot")
		end
		client.player.speed = 0
	end
	there("walked there")
	reload()
	routed()
	run(3)
	there("after a reload")
	offAndBack()
	there("off and back")
	-- after a crash, or a pick made on the pier: nothing knows which floor you are on
	start()
	begin({ dock.map, dock.x, dock.y }, THERAMORE)
	routed()
	run(3)
	is(snap().state, "waiting")
	there("picked on the pier")
	offAndBack()
	there("picked there, off and back")
end)

-- where you wait for an airship, as the walking map has it: the stop itself is the ship, some 18 yd higher
local DECKS = {
	[3] = { -12453.7, 218.9, 32 }, [11] = { -12406, 210.9, 32 }, [12] = { 2062.6, 235.3, 100.6 },
	[13] = { 1317.4, -4660.7, 54 }, [14] = { 2065.7, 290.5, 98 },
}

case("every boat, zeppelin and flight stop: 2 to 5 yd over where you wait, on screen from 20 yd and at it", function()
	start()
	Engine.LoadMaps()
	Navi.Camera.Start()
	local stops, kinds = {}, {}
	for _, route in pairs(ns.Routes) do
		if route.kind == "boat" or route.kind == "zeppelin" then
			for _, stop in ipairs(route.stops) do kinds[stop.dock] = route.kind end
		end
	end
	for id, mode in pairs(kinds) do
		local dock = ns.Docks[id]
		local p, deck = dock.walk or dock, DECKS[id]
		assert(dock.walk or deck, "no deck known for dock " .. id)
		local from = { kind = "dock", id = id, map = p.map, x = p.x, y = p.y, z = p.z }
		local wait = deck and { map = p.map, x = deck[1], y = deck[2], z = deck[3] } or from
		stops[#stops + 1] = { name = "dock " .. id, mode = mode, from = from, wait = wait }
	end
	for id, node in pairs(ns.TaxiNodes) do
		local from = { kind = "taxi", id = id, map = node.map, x = node.x, y = node.y, z = node.z }
		stops[#stops + 1] = { name = "flight point " .. id, mode = "flight", from = from, wait = from }
	end

	local current
	Engine.Plan = function() return current, #current.legs end
	local snapshot
	Trip.Snapshot = function() return snapshot end
	local function frames(n)
		for _ = 1, n do
			client.step(1)
			Navi.Camera.Update(1 / 60)
			local map, x, y = Navi.Camera.Player()
			if map then Marker.Draw(map, x, y, Engine.Feet(map, x, y), false) end
		end
	end
	local counts, wrong = { boat = 0, zeppelin = 0, flight = 0 }, {}
	for _, stop in ipairs(stops) do
		local wait = stop.wait
		if not C_Map.GetMapPosFromWorldPos(wait.map, CreateVector2D(wait.x, wait.y)) then
			client.maps[9000 + wait.map] = { continent = wait.map, north = wait.x + 2000, west = wait.y + 2000, size = 4000 }
		end
		local to = next(ns.TaxiNodes)
		local ride = { mode = stop.mode, from = stop.from, to = stop.mode == "flight" and { kind = "taxi", id = to }
			or { kind = "dock", id = stop.from.id } }
		-- with the walk that leads there, and as planned again on the spot
		for _, walked in ipairs({ true, false }) do
			local legs = { ride }
			if walked then
				local points = { { map = wait.map, x = wait.x, y = wait.y, z = wait.z } }
				if wait ~= stop.from then points[2] = stop.from end
				table.insert(legs, 1, { mode = "walk", walkPoints = points })
			end
			current, snapshot = { legs = legs }, { state = "waiting" }
			Marker.Hide()
			for _, yards in ipairs({ 20, 0 }) do
				place(wait.map, wait.x + yards, wait.y)
				face(wait)
				frames(yards == 20 and 90 or 40)
				local name = stop.name .. (walked and "" or " (no walk)") .. " from " .. yards .. " yd: "
				-- the ground there: the terrain, or the walking map's floor where that is a deck over it
				local floor = Engine.Floor(wait.map, wait.x, wait.y, wait.z, 4)
				local terrain = Terrain.Height(wait.map, wait.x, wait.y)
				if terrain and (not floor or math.abs(terrain - floor) <= 4) then floor = terrain end
				if not floor or math.abs(floor - wait.z) > 4 then floor = wait.z end
				if not shown() then
					wrong[#wrong + 1] = name .. "not on screen"
				else
					local above = Marker.z - floor
					if above < 2 or above > 5 then
						wrong[#wrong + 1] = name .. string.format("%.1f yd over", above)
					elseif yards == 0 and off(Marker, Marker.z - 3, floor) > 60 then
						wrong[#wrong + 1] = name .. string.format("feet lost, %.0f px", off(Marker, Marker.z - 3, floor))
					end
				end
			end
		end
		counts[stop.mode] = counts[stop.mode] + 1
	end
	print(string.format("     checked %d stops: %d boat, %d zeppelin, %d flight", #stops, counts.boat, counts.zeppelin,
		counts.flight))
	assert(#wrong == 0, #wrong .. " wrong:\n" .. table.concat(wrong, "\n"))
end)

case("no zone to name, no zone line; mounted, the words stay over your head", function()
	local goal = lastWalk()
	for _, id in ipairs({ 21, 23 }) do
		is(Engine.ZoneName({ to = { kind = "dock", id = id } }), nil, "dock " .. id .. ":")
	end
	looked(goal, 30)
	is(Marker.z - Terrain.Height(0, goal.x, goal.y), 3, "on foot:")
	client.mounted, client.race = true, "Tauren"
	run(2)
	local head = Navi.Camera.Body()
	assert(head > 3 and Marker.z - Terrain.Height(0, goal.x, goal.y) > head, "over the head: " .. head)
end)

case("a frame costs under 0.05 ms and makes no table", function()
	local goal = lastWalk()
	looked(goal, 60)
	local frame = Marker.frame
	local point = {}
	-- the fake's own anchoring makes a table, which the game's does not
	frame.SetPoint = function(self, a, b, c, d, e)
		point[1], point[2], point[3], point[4], point[5] = a, b, c, d, e
		self.point = point
	end
	local map, x, y = Navi.Camera.Player()
	local walk = Engine.Feet(map, x, y)
	for _, drawn in ipairs({ true, false }) do
		for _ = 1, 200 do Marker.Draw(map, x, y, walk, drawn) end
		collectgarbage()
		collectgarbage("stop")
		local kb, began = collectgarbage("count"), debugprofilestop()
		-- the clock runs, so that choosing, wording and looking for hills are in it
		for _ = 1, 1000 do
			client.clock = client.clock + 1 / 60
			Marker.Draw(map, x, y, walk, drawn)
		end
		local ms, grown = (debugprofilestop() - began) / 1000, collectgarbage("count") - kb
		collectgarbage("restart")
		assert(shown())
		print(string.format("     %s: %.4f ms, %.1f KB in 1000 frames", drawn and "line" or "no line", ms, grown))
		assert(ms < 0.05, "too slow")
		assert(grown < 50, "allocates")
	end
end)

print(#failures == 0 and "all passed" or #failures .. " failed")
os.exit(#failures == 0 and 0 or 1)

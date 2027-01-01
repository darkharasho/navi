-- Getting off a transport: the line and the feet start on the floor landed on, not the ground under it. Auberdine's
-- flight master stands on a deck some 11 yards over the beach, and Stormwind's pier over the sea floor.
jit.off() -- the game's Lua has no compiler

local client, Navi, ns, Engine, Trip

local function is(got, want, message)
	if got ~= want then
		error((message or "") .. " wanted " .. tostring(want) .. ", got " .. tostring(got), 2)
	end
end

local function close(got, want, within, message)
	if not (got and math.abs(got - want) <= within) then
		error((message or "") .. " wanted " .. tostring(want) .. " within " .. within .. ", got " .. tostring(got), 2)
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

local restarts

local function copy(t)
	if type(t) ~= "table" then return t end
	local c = {}
	for k, v in pairs(t) do c[k] = copy(v) end
	return c
end

local function start(saved)
	client = dofile("tests/client.lua")
	if saved then
		NaviDB, NaviCharDB = copy(saved.NaviDB), copy(saved.NaviCharDB)
		NaviEngineDB, NaviEngineCharDB = copy(saved.NaviEngineDB), copy(saved.NaviEngineCharDB)
		client.taxi, client.player = saved.taxi, copy(saved.player)
	end
	Navi = client.login()
	ns, Engine, Trip = NaviPathData.ns, Navi.Engine, Navi.Trip
	client.useZones(ns.Zones)
	restarts = 0
	local restart = Engine.Restart
	Engine.Restart = function()
		restarts = restarts + 1
		return restart()
	end
end

local function reload()
	client.fire("PLAYER_LOGOUT")
	start({ NaviDB = NaviDB, NaviCharDB = NaviCharDB, NaviEngineDB = NaviEngineDB,
		NaviEngineCharDB = NaviEngineCharDB, taxi = client.taxi, player = client.player })
end

local function run(seconds)
	for _ = 1, math.floor(seconds * 60 + 0.5) do client.step(1) end
end

local function place(map, x, y)
	client.player.map, client.player.x, client.player.y = map, x, y
end

local function until_(seconds, fn, what)
	for _ = 1, seconds * 6 do
		if fn() then return end
		run(1 / 6)
	end
	error("never: " .. what, 2)
end

local function snap() return Trip.Snapshot() end

local function settled()
	until_(120, function() return snap().path and not Engine.Status() end, "a line")
	run(1)
end

local function modes()
	local plan = Engine.Plan()
	local list = {}
	for i, leg in ipairs(plan and plan.legs or {}) do list[i] = leg.mode end
	return table.concat(list, " ")
end

-- the height the line is drawn at beside the player
local function lineHeight()
	local path
	for i = 1, 100 do
		local name, value = debug.getupvalue(Navi.Line.Draw, i)
		if name == "path" then path = value end
		if not name then break end
	end
	local x, y, best, height = client.player.x, client.player.y, nil, nil
	for i = path.lo, path.hi do
		local d = (path.x[i] - x) ^ 2 + (path.y[i] - y) ^ 2
		if not best or d < best then best, height = d, path.ground[i] end
	end
	return height
end

local GOAL = { map = 1, x = 6289.5029, y = 463.8621 }
local DECK = 16.29

local function onDeck(when)
	close(snap().path[1].z, DECK, 1, when .. ", first point:")
	close(Navi.Line.feet, DECK, 1, when .. ", line feet:")
	close(lineHeight(), Navi.Line.feet, 1, when .. ", line at the player:")
end

local function walk(yards)
	local path, gone = snap().path, 0
	client.player.speed = 7
	for i = 2, #path do
		local a, b = path[i - 1], path[i]
		local d = math.sqrt((b.x - a.x) ^ 2 + (b.y - a.y) ^ 2)
		for s = 1, math.ceil(d) do
			local t = s / math.ceil(d)
			place(a.map, a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t)
			run(1 / 7)
			gone = gone + d / math.ceil(d)
			if gone >= yards then client.player.speed = 0 return end
		end
	end
end

local function fly(from, to, seconds)
	client.taxi = true
	for s = 1, seconds do
		local t = s / seconds
		place(1, from.x + (to.x - from.x) * t, from.y + (to.y - from.y) * t)
		run(1)
	end
end

local function getOff()
	client.taxi = false
	run(3)
	until_(120, function() return snap().path ~= nil or snap().state == "waiting" end, "a plan on landing")
	run(0.1)
end

-- the owner's trip: from Rut'theran's side of the sea, by flight to Auberdine
local function planned()
	start()
	for _, id in ipairs({ 26, 27, 28 }) do ns.SetTaxiKnown(id, true) end
	local from = ns.TaxiNodes[28]
	place(1, from.x + 30, from.y)
	Trip.Start(GOAL)
	until_(120, function() return modes():find("flight") and not Engine.Status() end, "a flight in the plan")
	run(3)
	place(1, from.x + 3, from.y)
	run(3)
	return from
end

local AUBERDINE = 26

case("landing where the plan flies keeps its walk, on the deck, and a replan stays there", function()
	local from = planned()
	fly(from, ns.TaxiNodes[AUBERDINE], 20)
	getOff()
	is(restarts, 0, "planned again:")
	is(modes():find("flight") and Engine.Plan().legs[select(2, Engine.Plan())].mode or modes(), "walk", "the step:")
	close(Engine.Feet(1, client.player.x, client.player.y), DECK, 1, "feet at once:")
	onDeck("on landing")
	walk(15)
	run(1)
	Engine.Restart()
	settled()
	onDeck("after a replan")
end)

case("another flight than the plan's plans again", function()
	local from = planned()
	fly(from, ns.TaxiNodes[27], 20)
	getOff()
	assert(restarts > 0, "kept the plan")
end)

case("landing somewhere else plans again, from the floor there", function()
	start()
	local from = ns.TaxiNodes[28]
	place(1, from.x + 3, from.y)
	Trip.Start(GOAL)
	settled()
	fly(from, ns.TaxiNodes[AUBERDINE], 20)
	getOff()
	is(restarts, 1, "plans:")
	settled()
	onDeck("on landing")
end)

local function reloaded(when, between)
	case("a reload " .. when .. " ends on the deck", function()
		local from = planned()
		between(from, ns.TaxiNodes[AUBERDINE])
		settled()
		onDeck("after the reload")
		walk(15)
		Engine.Restart()
		settled()
		onDeck("after a replan")
	end)
end

reloaded("in the air", function(from, to)
	fly(from, to, 10)
	reload()
	run(3)
	fly(from, to, 10)
	getOff()
end)

reloaded("just after landing", function(from, to)
	fly(from, to, 20)
	getOff()
	run(1)
	reload()
end)

reloaded("that ends after the landing", function(from, to)
	fly(from, to, 10)
	place(1, to.x, to.y)
	client.taxi = false
	reload()
end)

case("every flight point off the ground: the line starts on its floor", function()
	start()
	Engine.LoadMaps()
	local ids = {}
	for id, node in pairs(ns.TaxiNodes) do
		local ground = (node.map == 0 or node.map == 1) and Navi.Terrain.Height(node.map, node.x, node.y)
		if ground and math.abs(node.z - ground) > 4 then ids[#ids + 1] = id end
	end
	table.sort(ids)
	local wrong = {}
	for _, id in ipairs(ids) do
		start()
		local node = ns.TaxiNodes[id]
		place(node.map, node.x + 150, node.y)
		client.taxi = true
		Trip.Start({ map = node.map, x = node.x + 100, y = node.y + 100 })
		run(2)
		place(node.map, node.x, node.y)
		run(1)
		client.taxi = false
		local found = pcall(until_, 60, function() return snap().path ~= nil end, "a line")
		local z = found and snap().path[1].z
		if not (z and math.abs(z - node.z) <= 3) then
			wrong[#wrong + 1] = ("%d %s: node %.1f, line %s"):format(id, node.name, node.z, tostring(z))
		end
		Trip.Cancel()
	end
	print(("     %d flight points, %d wrong"):format(#ids, #wrong))
	is(#wrong, 0, "\n" .. table.concat(wrong, "\n") .. "\n")
end)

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

local PIER = 6

local function ahead()
	local plan, index = Engine.Plan()
	local leg = plan and plan.legs[index]
	if leg and leg.mode == "walk" then leg = plan.legs[index + 1] end
	return leg
end

-- waits at the stop for the plan's boat or zeppelin, rides it, and gets off
local function ride(leg)
	local route = ns.Routes[leg.route]
	local anchor = { epoch = ns.NowMs() - (leg.boarding.depart - 20000), seen = GetServerTime() }
	ns.db.anchors = { [leg.route] = anchor }
	ns.Timetable.Sighted(leg.route, anchor)
	local departs = anchor.epoch + leg.boarding.depart
	local across = (leg.alighting.arrive - leg.boarding.depart) % route.period
	until_(600, function()
		local gone = ns.NowMs() - departs
		if gone >= 0 then place(along(route, (leg.boarding.depart + math.min(gone, across)) % route.period)) end
		return gone >= across
	end, "the crossing")
	place(leg.to.map, leg.to.x, leg.to.y)
	until_(60, function() return snap().state == "walking" and snap().path ~= nil end, "a line on getting off")
	run(5)
end

local PIER = 6

local function sailToStormwind()
	start()
	place(1, 6341, 557)
	Trip.Start({ map = 0, x = -8850, y = 650 })
	settled()
	walk(10000)
	local leg = ahead()
	is(leg.mode, "boat", "the step:")
	ride(leg)
end

local function onPier(when, floor)
	-- the height of the floor itself; the walking map, which has 6 for all of it, is a yard and a half off on the landing
	close(snap().path[1].z, floor or PIER, 1, when .. ", first point:")
	for _, p in ipairs(snap().path) do assert(not p.z or p.z > 0, when .. ": swims at " .. p.x .. "," .. p.y) end
	close(Navi.Line.feet, floor or PIER, 1, when .. ", line feet:")
end

case("off the boat at Stormwind, the line stays on the pier, through replans, on the line or beside it", function()
	local pier = { { -8657, 1333 }, { -8641, 1317 }, { -8600, 1250 } }
	for _, beside in ipairs({ 0, 18 }) do
		sailToStormwind()
		onPier("getting off")
		for i = 2, #pier do
			local a, b = pier[i - 1], pier[i]
			for s = 1, 40 do
				place(0, a[1] + (b[1] - a[1]) * s / 40 + beside, a[2] + (b[2] - a[2]) * s / 40 + beside / 2)
				run(.25)
			end
			Engine.Restart()
			settled()
			-- 18 yd beside the last point is a lower landing, at 4.43 by the game's models
			onPier(("%d yd beside, at point %d"):format(beside, i), beside > 0 and i == 3 and 4.43)
		end
	end
end)

-- the nearest flight master a little way from a stop
local function beyond(point)
	local best, nearest
	for _, node in pairs(ns.TaxiNodes) do
		local d = (node.x - point.x) ^ 2 + (node.y - point.y) ^ 2
		if node.map == point.map and d > 80 ^ 2 and (not nearest or d < nearest) then best, nearest = node, d end
	end
	return best
end

-- The ledge on the face of Stonewrought Dam, 12 yards under its deck, has no way off it. The walking map's cells there
-- have the deck too: a line went straight up the wall to it.
case("on the ledge of Stonewrought Dam no line goes up to the deck", function()
	start()
	for id in pairs({ [7] = true, [14] = true, [6] = true }) do ns.charDB.taxi[id] = true end
	place(0, -4722.4, -3358)
	client.ground = function() return 298.6 end
	Trip.Start({ map = 0, x = -712.69, y = -1675.95 })
	for _ = 1, 60 do
		run(0.25)
		local path = Trip.Snapshot().path
		assert(not path, "a line that starts at " .. tostring(path and (path[1].z or path[1].ground)))
	end
	-- on the deck itself there is a way
	place(0, -4745, -3354.3)
	client.ground = function() return 310.3 end
	Trip.Start({ map = 0, x = -712.69, y = -1675.95 })
	run(15)
	close(Trip.Snapshot().path[1].z or Trip.Snapshot().path[1].ground, 310, 2, "the line from the deck")
end)

case("every boat and zeppelin stop: the line starts on its height", function()
	start()
	local stops = {}
	for id, route in pairs(ns.Routes) do
		if route.kind == "boat" or route.kind == "zeppelin" then
			for i, stop in ipairs(route.stops) do
				stops[#stops + 1] = { route = id, kind = route.kind, dock = stop.dock,
					other = route.stops[i % #route.stops + 1].dock }
			end
		end
	end
	table.sort(stops, function(a, b) return a.dock < b.dock or a.dock == b.dock and a.route < b.route end)
	local checked, wrong, unplanned, deckless = 0, {}, {}, {}
	for _, stop in ipairs(stops) do
		local name = ("%s %d from %d"):format(stop.kind, stop.dock, stop.other)
		local leg
		for _, faction in ipairs({ "Alliance", "Horde" }) do
			start()
			if faction == "Horde" then client.faction, client.race, client.raceID = "Horde", "Orc", 2 end
			local from, to = ns.DockPoint(stop.other), ns.DockPoint(stop.dock)
			place(from.map, from.x, from.y)
			local town = beyond(to) or { map = to.map, x = to.x + 150, y = to.y } -- a walk on, so that getting off is not arriving
			Trip.Start({ map = town.map, x = town.x, y = town.y })
			pcall(until_, 60, function() return snap().path ~= nil or snap().state == "waiting" end, "a plan")
			run(3)
			leg = ahead()
			if leg and leg.route == stop.route and leg.to.id == stop.dock then break end
			leg = nil
		end
		local found, problem, to
		if leg then
			to = leg.to
			found, problem = pcall(ride, leg)
		else
			-- the planner never takes you there this way: you got on of your own accord and got off at the stop
			unplanned[#unplanned + 1] = name
			start()
			to = ns.DockPoint(stop.dock)
			place(to.map, to.x, to.y)
			Trip.Start({ map = to.map, x = to.x + 100, y = to.y + 100 })
			run(2)
			Navi.Ride.Restore({ mode = stop.kind, route = stop.route, from = ns.DockPoint(stop.other), to = to })
			found, problem = pcall(until_, 60, function() return restarts > 0 and snap().path ~= nil end, "a line")
		end
		checked = checked + 1
		local z = found and snap().path[1].z
		if not (z and math.abs(z - to.z) <= 1) then
			local line = ("%s: stop %.1f, line %s"):format(name, to.z, tostring(z or problem))
			-- with no deck at its height in the walking map, a search made there can only start on the ground
			Engine.LoadMaps()
			local floor
			until_(10, function()
				local h, pending = Engine.Floor(to.map, to.x, to.y, to.z, 4)
				floor = h
				return not pending
			end, "the map at the stop")
			if floor and math.abs(floor - to.z) <= 4 then
				wrong[#wrong + 1] = line
			else
				deckless[#deckless + 1] = line
			end
		end
	end
	print(("     %d stops checked, %d wrong"):format(checked, #wrong))
	print("     ridden to by hand: " .. table.concat(unplanned, "; "))
	print("     no deck in the walking map: " .. table.concat(deckless, "; "))
	assert(#deckless <= 1, "more stops without a deck")
	is(#wrong, 0, "\n" .. table.concat(wrong, "\n") .. "\n")
	is(checked, #stops, "checked:")
end)

if #failures > 0 then
	print(#failures .. " failed")
	os.exit(1)
end

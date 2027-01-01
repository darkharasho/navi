-- Trips with more than walking in them: flight points and flights, boats, zeppelins, the tram, the Hearthstone, and
-- what a reload, a dungeon or a death does to a trip. The whole addon, with a pretend player carried about.
jit.off() -- the game's Lua has no compiler, and the planning budget is timed

local ASK = "Open any flight master's map once so I can use your flights"
local RUN = 7

local client, Navi, ns, Engine, Trip, Camera, Flights
local told, flashes, taken, chosen, printed
local disk -- the saved files: as the last logout or /reload wrote them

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

---------------------------------------------------------------- the game
local function record(s)
	local line = s.state .. (s.text and ": " .. s.text or "") .. (s.sub and " / " .. s.sub or "")
	if told[#told] ~= line then told[#told + 1] = line end
end

local function copy(t)
	if type(t) ~= "table" then return t end
	local c = {}
	for k, v in pairs(t) do c[k] = copy(v) end
	return c
end

-- saved: what the client has on disk; before: run between loading the client and logging in
local function start(saved, before)
	client = dofile("tests/client.lua")
	disk, taken = saved or {}, {}
	OpenMapAPI, OpenMapCharDB, Questie, TaxiFrame = nil, nil, nil, nil
	if saved then
		NaviDB, NaviCharDB = copy(saved.NaviDB), copy(saved.NaviCharDB)
		NaviEngineDB, NaviEngineCharDB = copy(saved.NaviEngineDB), copy(saved.NaviEngineCharDB)
	end
	if before then before() end
	Navi = client.login()
	ns, Engine, Trip, Camera, Flights = NaviPathData.ns, Navi.Engine, Navi.Trip, Navi.Camera, Navi.Flights
	client.useZones(ns.Zones)
	-- a flight may only be bought with a proven plan and nothing being searched
	client.onTake = function(slot)
		local plan = Engine.Plan()
		if Engine.Goal() then
			assert(plan and not plan.provisional and not Engine.Status(), "bought on an unproven plan")
		end
		taken[#taken + 1] = slot
	end
	told, flashes = {}, {}
	Trip.OnChange(record)
	local flash = Navi.Prompt.Flash
	Navi.Prompt.Flash = function(text, seconds)
		flashes[#flashes + 1] = text
		return flash(text, seconds)
	end
end

local function run(seconds)
	for _ = 1, math.floor(seconds * 60 + 0.5) do client.step(1) end
end

local function place(map, x, y)
	client.player.map, client.player.x, client.player.y = map, x, y
end

local function begin(from, to)
	place(from[1], from[2], from[3])
	Trip.Start({ map = to[1], x = to[2], y = to[3] })
end

local function snap() return Trip.Snapshot() end

local function until_(seconds, fn, what)
	for _ = 1, seconds * 6 do
		if fn() then return end
		run(1 / 6)
	end
	error("never: " .. what .. "\n" .. table.concat(told, "\n"), 2)
end

local function routed()
	until_(120, function() return snap().path ~= nil or snap().state == "waiting" end, "a route")
end

local function legNow()
	local plan, index = Engine.Plan()
	return plan and plan.legs[index], index
end

local function modes()
	local plan = Engine.Plan()
	local list = {}
	for i, leg in ipairs(plan and plan.legs or {}) do list[i] = leg.mode end
	return table.concat(list, " ")
end

local function said(...)
	local i = 1
	for _, want in ipairs({ ... }) do
		while told[i] and told[i] ~= want do i = i + 1 end
		assert(told[i], "never said, or out of order: " .. want .. "\n" .. table.concat(told, "\n"))
	end
end

local function neverSaid(pattern)
	for _, line in ipairs(told) do assert(not line:find(pattern, 1, true), "said: " .. line) end
end

-- 7 yd/s along the drawn path, as long as there is one
local function walkPath(yards)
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

local function sail()
	local carry, leg = board()
	carry()
	place(leg.to.map, leg.to.x, leg.to.y)
	run(5)
end

local AUBERDINE, THERAMORE = { 1, 6341, 557 }, { 1, -3825, -4516 }
local STORMWIND, GOLDSHIRE = { 0, -8833, 628 }, { 0, -9464, 62 }
local WESTFALL = { 0, -10629, 1037 }

---------------------------------------------------------------- flight points
local function openMap(extra)
	local db = { worldmap = {
		flightsKnownV = 2,
		flightsKnown = { ["Ironforge, Dun Morogh"] = true, ["Stormwind, Elwynn"] = true },
	} }
	for k, v in pairs(extra or {}) do db.worldmap.flightsKnown[k] = v end
	return db
end

local function same(a, b)
	if type(a) ~= "table" or type(b) ~= "table" then return a == b end
	for k, v in pairs(a) do if not same(v, b[k]) then return false end end
	for k in pairs(b) do if a[k] == nil then return false end end
	return true
end

local function known()
	local ids = {}
	for id in pairs(NaviEngineCharDB.taxi) do ids[#ids + 1] = id end
	table.sort(ids)
	return table.concat(ids, " ")
end

case("OpenMap's saved flight points are imported at login, and its table is left alone", function()
	local theirs
	start(nil, function()
		OpenMapCharDB = openMap()
		theirs = copy(OpenMapCharDB)
	end)
	is(known(), "2 6")
	assert(same(OpenMapCharDB, theirs), "OpenMap's table was changed")
	is(Flights.Import(), 0, "added twice:")
end)

case("import answers with the points added, in either layout", function()
	start()
	OpenMapCharDB = openMap()
	is(Flights.Import(), 2)
	start()
	OpenMapCharDB = { flightsKnown = { ["Ironforge, Dun Morogh"] = true, ["Stormwind, Elwynn"] = true } }
	is(Flights.Import(), 2)
	is(known(), "2 6")
end)

case("names that match no point, the other faction's, and anything not a table are ignored", function()
	start()
	for _, bad in ipairs({ 7, "x", true, { flightsKnown = 3 }, { worldmap = 5 }, { worldmap = { flightsKnown = "x" } } }) do
		OpenMapCharDB = bad
		is(Flights.Import(), 0)
	end
	OpenMapCharDB = nil
	is(Flights.Import(), 0)
	OpenMapCharDB = { worldmap = { flightsKnownV = 2, flightsKnown = {
		["Nowhere, Azeroth"] = true, [7] = true, ["Orgrimmar, Durotar"] = true,
		["Ironforge, Dun Morogh"] = false, ["Stormwind, Elwynn"] = "yes",
	} } }
	is(Flights.Import(), 0)
	is(known(), "")
end)

case("what an old OpenMap saved, unlearned points and all, is left out", function()
	start()
	OpenMapCharDB = openMap()
	OpenMapCharDB.worldmap.flightsKnownV = nil
	is(Flights.Import(), 0, "no version:")
	start()
	OpenMapCharDB = openMap()
	OpenMapCharDB.worldmap.flightsKnownV = 1
	is(Flights.Import(), 0, "version 1:")
end)

local function asked()
	local n = 0
	for _, text in ipairs(flashes) do if text == ASK then n = n + 1 end end
	return n
end

case("no flights known and over 3 minutes on foot: said once a login", function()
	start()
	begin(STORMWIND, WESTFALL)
	routed()
	run(5)
	is(asked(), 1)
	Trip.Cancel()
	run(6)
	begin(STORMWIND, WESTFALL)
	routed()
	run(5)
	is(asked(), 1, "said again:")
end)

case("a short walk, or flights already known, asks nothing", function()
	start()
	begin(STORMWIND, GOLDSHIRE)
	routed()
	run(5)
	is(asked(), 0)
	start(nil, function() OpenMapCharDB = openMap() end)
	begin(STORMWIND, WESTFALL)
	routed()
	run(5)
	is(asked(), 0)
end)

---------------------------------------------------------------- the flight master
-- slots: { nodeID, type } in the flight map's order, the one you stand at marked CURRENT
local function flightMap(slots)
	TaxiFrame = CreateFrame("Frame")
	TaxiFrame:Hide()
	function NumTaxiNodes() return #slots end
	function TaxiNodeGetType(i) return slots[i] and slots[i][2] or "NONE" end
	function TaxiNodeName(i) return ns.TaxiNodes[slots[i][1]].name end
	function GetTaxiMapID() return 1414 end
	function GetNumRoutes() return 0 end
	function DrawOneHopLines() end
	local STATE = { CURRENT = 0, REACHABLE = 1, DISTANT = 2 }
	C_TaxiMap.GetAllTaxiNodes = function()
		local nodes = {}
		for i, slot in ipairs(slots) do
			nodes[i] = { nodeID = slot[1], slotIndex = i, state = STATE[slot[2]], name = TaxiNodeName(i) }
		end
		return nodes
	end
end

local function openFlightMap(slots)
	flightMap(slots)
	TaxiFrame:Show()
	client.fire("TAXIMAP_OPENED", 0)
end

local function closeFlightMap()
	TaxiFrame:Hide()
	client.fire("TAXIMAP_CLOSED")
end

local function gossip()
	chosen = {}
	C_GossipInfo = {
		GetOptions = function()
			return { { gossipOptionID = 11, icon = 132053 }, { gossipOptionID = 22, icon = 132057 } }
		end,
		SelectOption = function(id) chosen[#chosen + 1] = id end,
	}
	client.fire("GOSSIP_SHOW")
end

-- Kalimdor: Astranaar 28, Talrendis Point 64, Theramore 32. Astranaar to Theramore goes through Talrendis, unbroken.
local AT_ASTRANAAR = { { 64, "REACHABLE" }, { 28, "CURRENT" }, { 32, "REACHABLE" } }
local BEYOND = { 1, -3625, -4440 } -- a walk on from Theramore's flight master

local function atAstranaar()
	local master = ns.TaxiNodes[28]
	begin({ 1, master.x + 10, master.y }, BEYOND)
end

local function flightTrip()
	start()
	for _, slot in ipairs(AT_ASTRANAAR) do ns.SetTaxiKnown(slot[1], true) end
	atAstranaar()
	until_(120, function()
		local plan = Engine.Plan()
		return plan and modes():find("flight") and not plan.provisional and not Engine.Status()
	end, "a flight in the plan")
	for _, leg in ipairs(Engine.Plan().legs) do
		if leg.mode == "flight" then return leg end
	end
end

local function slotOf(id)
	for i, slot in ipairs(AT_ASTRANAAR) do if slot[1] == id then return i end end
end

case("next leg a flight: the flight master's gossip is chosen, then the flight taken, once", function()
	local leg = flightTrip()
	is(#leg.hops, 2, "not a chain of two hops:")
	gossip()
	is(table.concat(chosen, " "), "22")
	openFlightMap(AT_ASTRANAAR)
	client.fire("TAXI_NODE_STATUS_CHANGED")
	client.fire("TAXIMAP_OPENED", 0)
	run(2)
	is(#taken, 1, "flights:")
	-- a chain of hops is one flight, taken to where the trip leaves it
	is(taken[1], slotOf(leg.to.id), "slot:")
	closeFlightMap()
	openFlightMap(AT_ASTRANAAR)
	is(#taken, 2, "the next visit:")
end)

case("Shift held: nothing is chosen, at the gossip or at the map", function()
	flightTrip()
	client.keys.shift = true
	gossip()
	openFlightMap(AT_ASTRANAAR)
	is(#chosen, 0)
	is(#taken, 0)
	-- held for the right-click and let go before the flight map shows
	closeFlightMap()
	gossip()
	client.keys.shift = false
	openFlightMap(AT_ASTRANAAR)
	is(#taken, 0, "taken after a Shift click:")
	closeFlightMap()
	gossip()
	openFlightMap(AT_ASTRANAAR)
	is(#taken, 1, "the next visit without Shift:")
end)

case("no trip, or a trip given up: nothing is chosen", function()
	start()
	gossip()
	openFlightMap(AT_ASTRANAAR)
	is(#chosen + #taken, 0)
	flightTrip()
	Trip.Cancel()
	gossip()
	openFlightMap(AT_ASTRANAAR)
	is(#chosen + #taken, 0, "after /navi:")
end)

case("next leg not a flight: nothing is chosen", function()
	start()
	for _, slot in ipairs(AT_ASTRANAAR) do ns.SetTaxiKnown(slot[1], true) end
	begin(STORMWIND, GOLDSHIRE)
	routed()
	gossip()
	openFlightMap(AT_ASTRANAAR)
	is(#chosen + #taken, 0)
end)

-- The one rule about money: a flight is bought only with a trip under way, a proven plan with nothing being searched,
-- the flight next, and Shift not held at any point of the visit. Both kinds of flight master.
local function talk(kind)
	client.npc = "flightmaster"
	if kind == "gossip" then
		gossip()
		client.fire("GOSSIP_CLOSED", false)
	end
	openFlightMap(AT_ASTRANAAR)
end

local function again()
	client.fire("TAXI_NODE_STATUS_CHANGED")
	client.fire("TAXIMAP_OPENED", 0)
	run(3)
end

local function shift(down) client.key("shift", down) end

for _, kind in ipairs({ "gossip", "direct" }) do
	case("Shift at the " .. kind .. " flight master's opening, then let go: never bought that visit", function()
		flightTrip()
		shift(true)
		talk(kind)
		shift(false)
		run(2)
		again()
		is(#taken, 0, "bought after a Shift click:")
		closeFlightMap()
		run(2)
		talk(kind)
		run(1)
		is(#taken, 1, "the next visit:")
	end)

	case("Shift let go just before the " .. kind .. " flight map shows: not bought", function()
		flightTrip()
		shift(true)
		run(0.2)
		shift(false)
		run(0.2)
		talk(kind)
		run(2)
		again()
		is(#taken, 0)
	end)

	case("Shift pressed while the " .. kind .. " flight map is open, before the plan is proven: not bought", function()
		start()
		for _, slot in ipairs(AT_ASTRANAAR) do ns.SetTaxiKnown(slot[1], true) end
		atAstranaar()
		talk(kind)
		shift(true)
		run(0.2)
		shift(false)
		run(60)
		is(#taken, 0)
	end)

	case("a " .. kind .. " flight map opened before the plan is proven: bought once it is, and once", function()
		start()
		for _, slot in ipairs(AT_ASTRANAAR) do ns.SetTaxiKnown(slot[1], true) end
		atAstranaar()
		talk(kind)
		is(#taken, 0, "at once:")
		again()
		until_(60, function() return #taken > 0 end, "the flight")
		again()
		is(#taken, 1)
	end)

	case("a " .. kind .. " flight map closed, or its trip given up, before the proof: nothing bought", function()
		for _, how in ipairs({ "closed", "given up" }) do
			start()
			for _, slot in ipairs(AT_ASTRANAAR) do ns.SetTaxiKnown(slot[1], true) end
			atAstranaar()
			talk(kind)
			if how == "closed" then closeFlightMap() else Trip.Cancel() end
			run(60)
			client.fire("TAXI_NODE_STATUS_CHANGED")
			is(#taken, 0, how .. ":")
		end
	end)
end

case("a flight map opened on the first plan with the flight in it: not bought while the search still runs", function()
	start()
	for _, slot in ipairs(AT_ASTRANAAR) do ns.SetTaxiKnown(slot[1], true) end
	-- how long the proof takes is the machine's affair: the search is held as running until the spec lets it go
	local status, busy = ns.JourneyStatus, true
	ns.JourneyStatus = function()
		local pending, round, problem, loading, timing, replanning = status()
		return busy or pending, round, problem, loading, timing, replanning
	end
	atAstranaar()
	until_(60, function() return modes():find("flight") end, "a flight in the plan")
	openFlightMap(AT_ASTRANAAR)
	again()
	is(#taken, 0, "while searching:")
	busy = false
	until_(10, function() return #taken > 0 end, "the flight")
	is(#taken, 1)
end)

case("Shift tapped between the gossip and a slow flight map: not bought", function()
	flightTrip()
	client.npc = "flightmaster"
	gossip()
	shift(true)
	shift(false)
	client.fire("GOSSIP_CLOSED", false)
	run(3)
	openFlightMap(AT_ASTRANAAR)
	run(1)
	again()
	is(#taken, 0)
end)

case("Shift tapped before a slow flight map, with the flight master's identity withheld: not bought", function()
	flightTrip()
	client.npc = nil
	gossip()
	shift(true)
	shift(false)
	client.fire("GOSSIP_CLOSED", false)
	run(3)
	openFlightMap(AT_ASTRANAAR)
	run(1)
	again()
	is(#taken, 0)
end)

-- A click asks for one flight, now: the map left open buys nothing later.
local function unlearned()
	return { { 64, "DISTANT" }, { 28, "CURRENT" }, { 32, "DISTANT" } }
end

local function learn(slots)
	for i, slot in ipairs(slots) do
		if slot[2] == "DISTANT" then slot[2] = "REACHABLE" end
		ns.SetTaxiKnown(AT_ASTRANAAR[i][1], true)
	end
end

-- Shadowfang Keep from Westfall: everything from flights to Moonglade and boats has to be weighed, which takes long.
local KEEP = { 0, -240.5, 1538.1 }
local WESTFALL_FLIGHTS = { { 2, "REACHABLE" }, { 4, "CURRENT" }, { 5, "REACHABLE" }, { 6, "REACHABLE" }, { 12, "REACHABLE" } }

local function druid()
	start()
	client.level, client.class, client.raceID = 25, "DRUID", 4
	local function knows(id) return id == 18960 end
	C_SpellBook.IsSpellKnown, C_Spell.IsSpellUsable = knows, knows
	client.fire("SPELLS_CHANGED")
	for _, id in ipairs({ 33, 26, 27, 28, 4, 49, 19, 2, 6, 12, 5 }) do ns.SetTaxiKnown(id, true) end
	ns.TravelPolicyChanged()
end

local function settled()
	local plan = Engine.Plan()
	return plan and not plan.provisional and not Engine.Status()
end

case("the flight map opened while a long way is still being weighed: the flight is bought in good time", function()
	druid()
	local usual = ns.Path.budget / 3 -- a game that draws 20 frames a second and not 60
	ns.Path.budget = usual
	local master = ns.TaxiNodes[4]
	begin({ 0, master.x + 10, master.y }, KEEP)
	routed()
	assert(not settled(), "settled before the map was opened")
	is(ns.Path.budget, usual, "on the way, a frame:")
	openFlightMap(WESTFALL_FLIGHTS)
	until_(30, function() return #taken > 0 end, "the flight")
	run(1)
	is(ns.Path.budget, usual, "once bought, a frame:")
	closeFlightMap()
	openFlightMap(WESTFALL_FLIGHTS)
	closeFlightMap()
	is(ns.Path.budget, usual, "with the map closed, a frame:")
end)

-- With 2.4 ms a frame it took 11 s, and far longer in a game that draws fewer frames.
case("a long way: the first line is there within 5 s, in a hurry only until then and not in a fight", function()
	druid()
	local usual = ns.Path.budget
	begin({ 0, -8872.3, 641.1 }, KEEP)
	run(0.5)
	assert(not Engine.Plan(), "a plan at once")
	assert(ns.Path.budget > usual, "no hurry")
	client.combat = true
	run(0.1)
	is(ns.Path.budget, usual, "in a fight, a frame:")
	client.combat = false
	client.fire("PLAYER_REGEN_ENABLED")
	until_(5, function() return Engine.Plan() end, "the first way")
	run(0.1)
	is(ns.Path.budget, usual, "with a way, a frame:")
	begin({ 0, -8872.3, 641.1 }, KEEP)
	Trip.Cancel()
	run(0.1)
	is(ns.Path.budget, usual, "given up, a frame:")
end)

-- By the tram's door the tram and a flight from Ironforge are two minutes quicker than one flight from Stormwind.
case("one flight all the way is taken over a tram and a flight, unless those save the minutes asked for", function()
	local SOUTHSHORE = { 0, -673.2, -498.4 }
	druid()
	for _, id in ipairs({ 14, 7 }) do ns.SetTaxiKnown(id, true) end
	local function way(minutes)
		Navi.Settings.Set("convenience", minutes)
		run(1)
		until_(150, settled, "a settled plan")
		return modes()
	end
	begin({ 0, -8354, 524 }, SOUTHSHORE)
	is(way(5), "walk flight walk")
	local simple = Engine.Plan().arrive
	assert(way(0):find("tram"), "the quickest: " .. modes())
	local saved = (simple - Engine.Plan().arrive) / 60000
	assert(saved > 1 and saved < 5, "saved " .. saved)
	assert(way(1):find("tram"), "a minute asked for: " .. modes())
	is(way(5), "walk flight walk", "back again:")
end)

-- Most of it a swim up the coast, where nothing is ever out of sight: it took 150 s, and a trip waited for it.
case("the whole way from Stormwind to Silverpine on foot is found in seconds", function()
	start()
	assert(Engine.LoadMaps())
	run(5)
	local function at(x, y) return { map = 0, x = x, y = y, z = Navi.Terrain.Height(0, x, y) } end
	local from, to = at(-8354, 524), at(KEEP[2], KEEP[3])
	local began = os.clock()
	local path = ns.Path.FindSync(0, from, to, nil, ns.Hazards.Profile(from, to))
	local took = os.clock() - began
	assert(path and #path > 100, "no way")
	assert(took < 30, ("took %.0f s"):format(took))
end)

-- A teleport that saves a minute would only turn you round, on a way already begun.
case("a class teleport has to save five minutes, as the Hearthstone does", function()
	druid()
	begin({ 0, -11326, 1668 }, KEEP)
	until_(150, settled, "a settled plan")
	assert(not modes():find("teleport"), modes())
	assert(modes():find("^walk flight"), modes())
	Trip.Cancel()
	run(1)
	begin({ 0, -11326, 1668 }, { 1, 7794, -2403 })
	until_(150, settled, "a settled plan")
	assert(modes():find("^teleport"), "to Moonglade itself: " .. modes())
end)

case("the first settled answer is the last: a flight that turns up later is not bought", function()
	for _, later in ipairs({ 5, 120 }) do
		start()
		atAstranaar()
		routed()
		local slots = unlearned()
		openFlightMap(slots)
		run(later)
		learn(slots)
		until_(60, function() return modes():find("flight") and not Engine.Status() end, "the flight in the plan")
		run(5)
		is(#taken, 0, "after " .. later .. " s:")
	end
end)

-- after a login the way may take a while to be settled
case("the way is settled 30 s after the map opened: the flight is bought", function()
	start()
	for _, slot in ipairs(AT_ASTRANAAR) do ns.SetTaxiKnown(slot[1], true) end
	client.combat = true -- nothing is planned in a fight
	atAstranaar()
	openFlightMap(AT_ASTRANAAR)
	run(30)
	is(#taken, 0, "unsettled:")
	client.combat = false
	client.fire("PLAYER_REGEN_ENABLED")
	until_(15, function() return #taken > 0 end, "the flight")
	again()
	is(#taken, 1)
end)

case("no settled answer within 45 s of the map opening: nothing is bought after", function()
	start()
	for _, slot in ipairs(AT_ASTRANAAR) do ns.SetTaxiKnown(slot[1], true) end
	client.combat = true -- nothing is planned in a fight
	atAstranaar()
	openFlightMap(AT_ASTRANAAR)
	run(50)
	client.combat = false
	client.fire("PLAYER_REGEN_ENABLED")
	until_(120, function() return modes():find("flight") and not Engine.Status() end, "the flight in the plan")
	run(5)
	is(#taken, 0)
end)

case("points this very map teaches are planned with, and the flight bought", function()
	start()
	atAstranaar()
	routed()
	openFlightMap(AT_ASTRANAAR)
	until_(15, function() return #taken > 0 end, "the flight")
	again()
	is(#taken, 1)
end)

case("a new trip while the map is open is one more wish", function()
	start()
	for _, slot in ipairs(AT_ASTRANAAR) do ns.SetTaxiKnown(slot[1], true) end
	local master = ns.TaxiNodes[28]
	begin({ 1, master.x + 10, master.y }, { 1, master.x + 200, master.y })
	routed()
	openFlightMap(AT_ASTRANAAR)
	run(60)
	is(#taken, 0)
	Trip.Start({ map = BEYOND[1], x = BEYOND[2], y = BEYOND[3] })
	until_(15, function() return #taken > 0 end, "the flight")
	again()
	is(#taken, 1)
end)

case("a Shift-click on someone else does not stop the next flight master", function()
	flightTrip()
	client.npc = "innkeeper"
	shift(true)
	gossip()
	shift(false)
	client.fire("GOSSIP_CLOSED", false)
	run(5)
	client.npc = "flightmaster"
	openFlightMap(AT_ASTRANAAR)
	run(1)
	is(#taken, 1)
end)

case("a flight you pick yourself is named as the client tells it, and otherwise only as flying", function()
	local leg = flightTrip()
	client.taxi = true
	run(2)
	is(snap().text, "Flying", "nothing told:")
	client.taxi = false
	run(3)
	openFlightMap(AT_ASTRANAAR)
	closeFlightMap()
	TakeTaxiNode(slotOf(64))
	client.taxi = true
	run(2)
	is(snap().text, "Flying to " .. ns.TaxiNodes[64].name:match("^[^,]*"))
	assert(leg.to.id ~= 64)
end)

case("opening a flight map learns the points, plans again with them, and ends the asking", function()
	start()
	atAstranaar()
	routed()
	until_(120, function() return asked() == 1 end, "the asking")
	assert(not modes():find("flight"), modes())
	openFlightMap(AT_ASTRANAAR)
	closeFlightMap()
	until_(60, function() return modes():find("flight") end, "a flight once the points are known")
	is(known(), "28 32 64")
	Trip.Cancel()
	run(6)
	begin(STORMWIND, WESTFALL)
	routed()
	run(5)
	is(asked(), 1, "asked again:")
end)

---------------------------------------------------------------- boats
local function paths()
	-- no walking line may ever be drawn while being carried, once Navi has noticed
	local wrong = 0
	return function(gone)
		if gone > 8000 and (snap().path or snap().state ~= "riding") then wrong = wrong + 1 end
	end, function() is(wrong, 0, "frames walking from the ship:") end
end

case("Auberdine to Theramore: the line to the dock, the boat, the crossing, the line again, arrival", function()
	start()
	begin(AUBERDINE, THERAMORE)
	routed()
	assert(snap().path, "no line to the dock")
	walkPath()
	for _, to in ipairs({ "Menethil Harbor", "Theramore" }) do
		is(snap().state, "waiting")
		is(snap().text, "Take the boat to " .. to)
		local carry, leg = board()
		told = {}
		local each, check = paths()
		carry(nil, each)
		check()
		said("riding: Sailing to " .. to)
		-- neither the prompt nor the next sailing outlasts boarding
		local riding
		for i, line in ipairs(told) do
			if line:find("riding", 1, true) then riding = riding or i end
			assert(not line:find("about 5 min", 1, true), "the next sailing flashed: " .. line)
			assert(not (riding and line:find("Take the boat", 1, true)), "said after boarding: " .. line)
		end
		place(leg.to.map, leg.to.x, leg.to.y)
		local landed = client.clock
		until_(30, function() return snap().path ~= nil end, "the line on landing")
		print(string.format("     line %.1f s after landing at %s", client.clock - landed, to))
		is(snap().state ~= "riding", true)
		run(2)
		assert(snap().path, "the line went again")
		walkPath()
	end
	until_(30, function() return snap().state == "idle" end, "arrival")
	said("arrived", "idle")
	is(#Engine.errors, 0, Engine.errors[1])
end)

case("a crossing within one continent: the boat is behind you on landing", function()
	start()
	-- as on a shared lane: the engine never learns that you ride, so Navi has to take its plan past the boat
	ns.CurrentRide = function() end
	local rutheran = ns.TaxiNodes[27]
	begin(AUBERDINE, { 1, rutheran.x + 60, rutheran.y })
	routed()
	walkPath()
	local carry, leg = board()
	is(snap().state, "waiting")
	is(leg.from.map, leg.to.map, "not within one continent:")
	carry()
	-- 4 to 6 s, as the planning goes
	until_(10, function() return legNow() and legNow().mode == "walk" and snap().path end, "the walk on landing")
	local now = legNow()
	is(now and now.mode, "walk", "the step on landing:")
	assert(snap().path, "no line on landing: " .. tostring(snap().text))
	place(leg.to.map, leg.to.x, leg.to.y)
	run(1)
	walkPath()
	until_(30, function() return snap().state == "idle" end, "arrival")
	said("arrived", "idle")
end)

local function toDock()
	start()
	begin(AUBERDINE, THERAMORE)
	routed()
	walkPath()
	is(snap().text, "Take the boat to Menethil Harbor")
end

case("missing the boat: no riding, no flash of the next sailing, which is offered a little later", function()
	toDock()
	local _, leg = board()
	-- the ship has just left: its next call is a whole round away, and is not said yet
	is(Engine.Departs(leg), nil, "at once:")
	told = {}
	run(18)
	neverSaid("about 5 min")
	is(Engine.Departs(leg), nil, "after 18 s:")
	run(5)
	assert(Engine.Departs(leg) and Engine.Departs(leg) > 200, "not offered: " .. tostring(Engine.Departs(leg)))
	run(20)
	neverSaid("riding")
	is(snap().text, "Take the boat to Menethil Harbor")
end)

case("getting off early: the trip is planned again from there", function()
	toDock()
	local carry = board()
	carry(60000)
	is(snap().text, "Sailing to Menethil Harbor")
	local before = Engine.Plan()
	-- over the side: swimming off the way the ship went
	client.player.speed = 4.7
	for _ = 1, 30 * 6 do
		client.player.y = client.player.y - 4.7 / 6
		run(1 / 6)
		if snap().state ~= "riding" then break end
	end
	client.player.speed = 0
	assert(snap().state ~= "riding", "still sailing")
	until_(60, function()
		local plan = Engine.Plan()
		return plan and plan ~= before and not Engine.Status()
	end, "a new plan")
	assert(Trip.Active() and Engine.Goal().x == THERAMORE[2], "the trip was lost")
	run(3)
	assert(snap().state ~= "riding", "sailing again")
end)

-- six runs up and down a stretch of the boat's own path, stopping at each end
local function pierLaps()
	local leg = legNow()
	local route = ns.Routes[leg.route]
	sight(leg, 100)
	-- two spots on the path the boat takes, some 40 yards apart
	local map, ax, ay = along(route, leg.boarding.depart + 5000)
	local _, bx, by = along(route, leg.boarding.depart + 10000)
	local steps = math.ceil(math.sqrt((bx - ax) ^ 2 + (by - ay) ^ 2) / (RUN / 6))
	for lap = 1, 6 do
		client.player.speed = RUN
		for i = 0, steps do
			local t = lap % 2 == 1 and i / steps or 1 - i / steps
			place(map, ax + (bx - ax) * t, ay + (by - ay) * t)
			run(1 / 6)
		end
		client.player.speed = 0
		run(3)
	end
	neverSaid("riding")
end

case("walking and then stopping on a pier beside the lane is not boarding", function()
	toDock()
	pierLaps()
end)

case("a speed the game withholds: running beside the lane is not boarding, and the boat still is", function()
	toDock()
	client.secret("speed")
	local dock = legNow().from
	pierLaps()
	place(dock.map, dock.x, dock.y)
	until_(30, function() return legNow().mode == "boat" end, "the boat again")
	local carry = board()
	carry(30000)
	is(snap().text, "Sailing to Menethil Harbor")
end)

case("a zeppelin says it is flying, and the trip does not flicker back to walking after it", function()
	start(nil, function() end)
	client.faction, client.race, client.raceID = "Horde", "Orc", 2
	begin({ 1, 1677, -4315 }, { 0, 1568, 268 })
	routed()
	walkPath()
	local carry, leg = board(75)
	told = {}
	local each, check = paths()
	carry(nil, each)
	check()
	said("riding: Flying to Undercity")
	local n = 0
	for i, line in ipairs(told) do
		if i > 1 and told[i - 1]:find("riding", 1, true) and not line:find("riding", 1, true) then n = n + 1 end
	end
	assert(n <= 0, "left the ship on the way:\n" .. table.concat(told, "\n"))
	-- still on the deck: the engine knows this ride, and its walk from the tower is kept, not made again
	local restart, restarts = Engine.Restart, 0
	Engine.Restart = function()
		restarts = restarts + 1
		return restart()
	end
	until_(30, function() return snap().path ~= nil end, "the walk to the lift")
	is(restarts, 0, "planned again:")
	run(5)
	assert(snap().state ~= "riding", "still aboard on the tower")
end)

case("the Deeprun Tram: into it, riding, and out, with no pause in the tunnel", function()
	start()
	begin({ 0, -8440, 440 }, { 0, -4880, -1290 })
	routed()
	assert(modes():find("tram"), "no tram: " .. modes())
	until_(60, function() return snap().path ~= nil end, "a line")
	walkPath()
	said("waiting: Go into the Deeprun Tram")
	local passage = legNow()
	client.instance, client.instanceID = true, 369
	place(369, passage.to.x, passage.to.y)
	-- the tunnel's walking map is not the spec's business: straight to the platform the trip boards at
	local platform
	until_(60, function()
		for _, l in ipairs(Engine.Plan() and Engine.Plan().legs or {}) do
			if l.mode == "tram" then platform = l.from end
		end
		return platform
	end, "the platform")
	place(369, platform.x, platform.y)
	until_(60, function() return snap().text == "Take the tram to Ironforge" end, "the tram")
	neverSaid("paused")
	local carry, leg = board()
	carry()
	said("riding: Riding to Ironforge")
	neverSaid("paused")
	place(leg.to.map, leg.to.x, leg.to.y)
	run(5)
	assert(snap().state ~= "riding", "still on the tram")
	neverSaid("paused")
end)

-- the tram has no map: no line can be drawn in it, so the words have to lead you through
case("inside the Deeprun Tram: told to take the tram, then to leave, never to follow a map", function()
	start()
	begin({ 0, -8369, 541 }, { 0, -4880, -1290 })
	routed()
	walkPath()
	said("waiting: Go into the Deeprun Tram")
	local passage = legNow()
	client.instance, client.instanceID = true, 369
	place(369, passage.to.x, passage.to.y)
	run(10)
	is(snap().text, "Take the tram to Ironforge", "in the entrance tunnel:")
	is(snap().sub, "straight ahead, on the platform")
	is(snap().path, nil)
	local tram
	for _, l in ipairs(Engine.Plan().legs) do
		if l.mode == "tram" then tram = l end
	end
	place(369, tram.from.x, tram.from.y)
	run(3)
	is(snap().text, "Take the tram to Ironforge", "on the platform:")
	local carry, leg = board()
	carry()
	said("riding: Riding to Ironforge")
	place(leg.to.map, leg.to.x, leg.to.y)
	for _ = 1, 30 do -- 19 s before walks kept off what is too steep, 20 since
		if snap().text == "Go through to Ironforge" then break end
		run(1)
	end
	is(snap().text, "Go through to Ironforge", "off the tram:")
	is(snap().sub, "back up the tunnel")
	neverSaid("follow the map")
end)

-- Stormwind is built over ground at 60 and its tram's hall has a roof; over Ironforge's there is a mountain
case("the whole tram ride, both ways: out at the other end on the right floor, the line with it", function()
	for _, ride in ipairs({
		{ from = { 0, -8440, 440 }, to = { 0, -4900, -960 }, city = "Ironforge", height = 501.9, low = 480, high = 530 },
		{ from = { 0, -4880, -1290 }, to = { 0, -8817.30, 701.87 }, city = "Stormwind", height = 91.8, low = 80, high = 120 },
	}) do
		start()
		begin(ride.from, ride.to)
		routed()
		assert(modes():find("tram"), "no tram: " .. modes())
		until_(60, function() return snap().path ~= nil end, "a line")
		walkPath()
		said("waiting: Go into the Deeprun Tram")
		local passage = legNow()
		client.instance, client.instanceID = true, 369
		place(369, passage.to.x, passage.to.y)
		client.fire("PLAYER_ENTERING_WORLD")
		run(5)
		local platform
		for _, l in ipairs(Engine.Plan().legs) do
			if l.mode == "tram" then platform = l.from end
		end
		place(369, platform.x, platform.y)
		until_(60, function()
			return snap().text == "Take the tram to " .. ride.city and legNow() and legNow().mode == "tram"
		end, "the tram")
		local carry, leg = board()
		carry()
		place(leg.to.map, leg.to.x, leg.to.y)
		until_(30, function() return snap().text == "Go through to " .. ride.city end, "the way out")
		local out
		for _, way in ipairs(ns.Portals) do
			if way.name == "Passage to " .. ride.city then out = way.to end
		end
		client.instance, client.instanceID = false, 0
		place(0, out.x, out.y)
		client.fire("PLAYER_ENTERING_WORLD")
		local seen
		for _ = 1, 60 * 10 do
			client.step(1)
			local floor, feet = Engine.Feet(0, out.x, out.y), snap().path and Navi.Line.feet
			assert(not floor or math.abs(floor - ride.height) <= 4, ("%s: the floor is taken for %s"):format(ride.city, tostring(floor)))
			assert(not feet or math.abs(feet - ride.height) <= 4, ("%s: the feet are at %s"):format(ride.city, tostring(feet)))
			seen = seen or floor and feet
		end
		assert(seen, ride.city .. ": no line, or the floor never known")
		for _, p in ipairs(snap().path) do
			assert(p.z >= ride.low and p.z <= ride.high, ("%s: the line is at %.1f"):format(ride.city, p.z))
		end
	end
end)

---------------------------------------------------------------- at the stop
-- Stormwind Harbor: where the boat to Auberdine is taken, and spots on its deck as offsets from one of them
local HARBOR, DECK = { -8656.7, 1333.3 }, { -8646.8, 1344.1 }
local SPOTS = { { 0, 0 }, { -5, 8 }, { 5, 8 }, { -10, 15 }, { 8, -4 }, { -20, 5 }, { 0, 15 } }
local AUBERDINE_FLIGHT = { 1, 6289.5, 463.9 }

local function noLine(words, when)
	is(snap().state, "waiting", when .. ": state:")
	is(snap().path, nil, when .. ": a line:")
	is(snap().text, words, when .. ": words:")
end

local function replanned()
	Engine.Restart()
	run(1)
	until_(60, function() return not Engine.Status() end, "the new plan")
	run(3)
end

-- walks to the stop, then stands about it, replanned at every spot; then off, and back
local function atStop(words, map, spots, away)
	is(snap().text, words, "on reaching the stop:")
	local replans, replan = 0, Engine.Replan
	Engine.Replan = function()
		replans = replans + 1
		return replan()
	end
	for _, at in ipairs(spots) do
		place(map, at[1], at[2])
		run(2)
		noLine(words, ("at %.0f,%.0f"):format(at[1], at[2]))
		replanned()
		noLine(words, ("replanned at %.0f,%.0f"):format(at[1], at[2]))
	end
	is(replans, 0, "replans for straying:")
	Engine.Replan = replan
	place(map, away[1], away[2])
	replanned()
	until_(60, function() return snap().path ~= nil end, "the line again, off the stop")
end

local function deckSpots()
	local spots = {}
	for i, o in ipairs(SPOTS) do spots[i] = { DECK[1] + o[1], DECK[2] + o[2] } end
	return spots
end

local function toHarbor()
	start()
	begin({ 0, -8585, 1206 }, AUBERDINE_FLIGHT)
	routed()
	walkPath()
end

case("on the boat still docked, wherever on deck and replanned: the words, and no line off it", function()
	toHarbor()
	atStop("Take the boat to Auberdine", 0, deckSpots(), { -8600, 1250 })
	walkPath()
	noLine("Take the boat to Auberdine", "back at the stop")
	place(0, DECK[1], DECK[2] + 8)
	replanned()
	local leg
	for _, l in ipairs(Engine.Plan().legs) do if l.mode == "boat" then leg = l end end
	local route = ns.Routes[leg.route]
	local anchor = sight(leg, 10)
	local departs = anchor.epoch + leg.boarding.depart
	until_(300, function()
		local gone = ns.NowMs() - departs
		if gone >= 0 then place(along(route, (leg.boarding.depart + gone) % route.period)) end
		return gone >= 30000
	end, "out at sea")
	is(snap().state, "riding")
	is(snap().text, "Sailing to Auberdine")
end)

case("a trip started aboard at the dock: no line that swims or drops off the deck, the pier's still drawn", function()
	for i, at in ipairs(deckSpots()) do
		start()
		begin({ 0, at[1], at[2] }, AUBERDINE_FLIGHT)
		until_(60, function() return snap().path or snap().state == "waiting" end, "an answer")
		until_(60, function() return not Engine.Status() end, "the plan")
		run(3)
		is(snap().text, "Take the boat to Auberdine", "spot " .. i .. ":")
		local path = snap().path
		for _, p in ipairs(path or {}) do
			assert(p.z > 3, ("spot %d: the line goes off the deck at %.0f,%.0f,%.0f"):format(i, p.x, p.y, p.z))
		end
	end
	start()
	begin({ 0, -8635, 1310 }, AUBERDINE_FLIGHT)
	routed()
	run(3)
	local path = assert(snap().path, "no line along the pier")
	local last = path[#path]
	assert((last.x - HARBOR[1]) ^ 2 + (last.y - HARBOR[2]) ^ 2 < 15 ^ 2, "not to the stop")
end)

case("walking about the docked boat in bursts, with real speeds, is not sailing", function()
	toHarbor()
	-- runs 6 yd and stands, in time with the looks, so that every look finds you standing somewhere else
	for phase = 0, 5 do
		place(0, DECK[1], DECK[2])
		run(2 + phase / 6)
		for burst = 1, 12 do
			client.player.speed = RUN
			local way = (burst - 1) % 4 < 2 and 1 or -1
			for _ = 1, 48 do
				client.player.y = client.player.y + way * RUN / 60
				run(1 / 60)
			end
			client.player.speed = 0
			run(12 / 60)
		end
	end
	neverSaid("riding")
end)

case("a zeppelin tower: replanned about the stop, the words and no line", function()
	start()
	client.faction, client.race, client.raceID = "Horde", "Orc", 2
	begin({ 1, 1677, -4315 }, { 0, 1568, 268 })
	routed()
	walkPath()
	local leg = legNow()
	local at = leg.from
	atStop("Take the zeppelin to Undercity", at.map,
		{ { at.x, at.y }, { at.x + 20, at.y }, { at.x, at.y + 20 }, { at.x - 30, at.y - 25 } }, { 1677, -4315 })
end)

case("the tram platform: replanned about the stop, the words and no line", function()
	start()
	begin({ 0, -8440, 440 }, { 0, -4880, -1290 })
	routed()
	walkPath()
	local passage = legNow()
	client.instance, client.instanceID = true, 369
	place(369, passage.to.x, passage.to.y)
	local platform
	until_(60, function()
		for _, l in ipairs(Engine.Plan() and Engine.Plan().legs or {}) do
			if l.mode == "tram" then platform = l.from end
		end
		return platform
	end, "the platform")
	place(369, platform.x, platform.y)
	until_(60, function() return snap().text == "Take the tram to Ironforge" end, "the tram")
	for _, o in ipairs({ { 0, 0 }, { 10, 0 }, { 0, 25 }, { -30, -20 } }) do
		place(369, platform.x + o[1], platform.y + o[2])
		replanned()
		noLine("Take the tram to Ironforge", ("platform %+d %+d"):format(o[1], o[2]))
	end
end)

---------------------------------------------------------------- the card
local function card()
	local l = Navi.Prompt.look
	return l.icon.file:match("Icon(%w+)$"), l.distance:IsShown() and l.distance.text:match("%d+ yd") or nil
end

-- the card's icon, and its distance against the stop's
local function cardShows(kind, icon, stop, when)
	is(snap().info.kind, kind, when .. ": kind:")
	local art, yards = card()
	is(art, icon, when .. ": icon:")
	if not stop then return is(yards, nil, when .. ": distance:") end
	local away = math.sqrt((client.player.x - stop.x) ^ 2 + (client.player.y - stop.y) ^ 2)
	assert(yards, when .. ": no distance at " .. away)
	assert(math.abs(tonumber(yards:match("%d+")) - away) <= 3, when .. ": " .. yards .. " at " .. away)
end

local function stepOff(stop, yards)
	place(stop.map, stop.x + yards, stop.y)
	run(1.5)
end

case("the card for the boat: its icon, the yards to the dock, none on it, and sailing", function()
	start()
	begin(AUBERDINE, THERAMORE)
	routed()
	walkPath()
	local dock = snap().info.place
	stepOff(dock, 25)
	cardShows("boat", "Boat", dock, "by the dock")
	stepOff(dock, 3)
	cardShows("boat", "Boat", nil, "on it")
	local carry = board()
	carry(30000)
	is(snap().state, "riding")
	is(snap().info.kind, "boat")
	is(card(), "Boat")
end)

case("the card for a flight: the wing, and the yards to the flight master", function()
	flightTrip()
	run(2)
	local master = snap().info.place
	stepOff(master, 30)
	cardShows("flight", "Flight", master, "by the flight master")
	client.taxi = true
	run(1.5)
	is(snap().info.kind, "flight", "flying:")
	is(card(), "Flight")
end)

case("the card through the tram: the way in with its yards, none inside", function()
	start()
	begin({ 0, -8440, 440 }, { 0, -4880, -1290 })
	routed()
	until_(60, function() return snap().path ~= nil end, "a line")
	walkPath()
	local passage = legNow()
	local way = passage.from
	stepOff(way, 20)
	cardShows("passage", "Passage", way, "at the way in")
	client.instance, client.instanceID = true, 369
	place(369, passage.to.x, passage.to.y)
	run(10)
	is(snap().text, "Take the tram to Ironforge")
	cardShows("tram", "Tram", nil, "inside")
end)

case("the card for a portal: its icon and the yards to it", function()
	start()
	begin({ 1, 9940, 2600 }, { 1, 8700, 900 })
	routed()
	until_(120, function() return snap().info and snap().info.kind == "portal" end, "the portal's words")
	local portal = snap().info.place
	stepOff(portal, 20)
	assert(snap().text:find("Use the portal to", 1, true), snap().text)
	cardShows("portal", "Portal", portal, "by the portal")
end)

case("what comes after, and when it leaves", function()
	start()
	begin(AUBERDINE, THERAMORE)
	routed()
	walkPath()
	is(snap().text, "Take the boat to Menethil Harbor")
	is(snap().info.leaves, nil, "no departure seen:")
	-- a few steps between the two docks of Menethil are not worth a line of their own
	is(snap().info.next, "Then: take the boat to Theramore")
	local carry, leg = board(75)
	is(snap().info.next, "Then: take the boat to Theramore", "aboard:")
	carry()
	place(leg.to.map, leg.to.x, leg.to.y)
	run(10)
	walkPath()
	is(snap().text, "Take the boat to Theramore")
	assert(snap().info.next:find("^Then: walk "), tostring(snap().info.next))
	sight(legNow(), 90)
	run(2)
	local info = snap().info
	assert(info.leaves, "no departure")
	assert(math.abs(info.leaves - client.clock - 88) < 3, "leaves in " .. (info.leaves - client.clock))
	assert(info.period > 100, "no round")
	local same = info
	run(5)
	is(snap().info, same, "told again every second:")
end)

case("before the flight: fly, then the walk that ends the trip", function()
	flightTrip()
	run(2)
	assert(snap().info.next:find("^Then: walk "), tostring(snap().info.next))
end)

---------------------------------------------------------------- the Hearthstone
case("the Hearthstone counts only once its place is learned, and casting it moves the trip on", function()
	start()
	local bound
	C_Item.GetItemCount = function(id) return id == 6948 and 1 or 0 end
	GetBindLocation = function() return bound end
	client.fire("BAG_UPDATE_DELAYED")
	ns.TravelPolicyChanged()
	begin(WESTFALL, GOLDSHIRE)
	routed()
	run(3)
	is(modes(), "walk")
	Trip.Cancel()
	run(1)
	-- bound at the inn in Goldshire
	place(GOLDSHIRE[1], GOLDSHIRE[2], GOLDSHIRE[3])
	bound = "Goldshire"
	client.fire("HEARTHSTONE_BOUND")
	begin(BEYOND, GOLDSHIRE)
	until_(60, function() return modes():find("teleport") end, "the Hearthstone in the plan")
	until_(10, function() return snap().text == "Use your Hearthstone" end, "the words")
	local _, at = legNow()
	client.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "cast", 8690)
	run(1)
	place(GOLDSHIRE[1], GOLDSHIRE[2] + 40, GOLDSHIRE[3])
	until_(20, function()
		local leg, index = legNow()
		return not leg or leg.mode ~= "teleport" and (index > at or leg.mode == "walk")
	end, "the next leg")
	until_(20, function() return snap().text ~= "Use your Hearthstone" end, "the words gone")
end)

-- It takes an hour to be ready again, so what it is used for has to be worth that.
case("the Hearthstone is not spent on crossing a city or on coming in from just outside it", function()
	start()
	C_Item.GetItemCount = function(id) return id == 6948 and 1 or 0 end
	GetBindLocation = function() return "Stormwind City" end
	client.fire("BAG_UPDATE_DELAYED")
	ns.charDB.bind = { name = "Stormwind City", map = 0, x = -8867.5, y = 673.4 }
	ns.TravelPolicyChanged()
	local MAGE_QUARTER = { 0, -8999.4, 801.7 }
	for name, from in pairs({ ["Dwarven District"] = { 0, -8480, 557 }, ["Old Town"] = { 0, -8760, 390 }, bridge = { 0, -9010, 480 } }) do
		begin(from, MAGE_QUARTER)
		routed()
		run(12)
		assert(not modes():find("teleport"), name .. ": " .. modes())
		Trip.Cancel()
		run(1)
	end
	begin(BEYOND, MAGE_QUARTER)
	until_(60, function() return modes():find("teleport") end, "the Hearthstone from another continent")
end)

---------------------------------------------------------------- reloading
local function ownWaypoint()
	C_Map.SetUserWaypoint(UiMapPoint.CreateFromCoordinates(1429, 0.21, 0.34))
	C_SuperTrack.SetSuperTrackedUserWaypoint(true)
end

local function restored()
	local point = C_Map.GetUserWaypoint()
	assert(point, "the player's waypoint is gone")
	assert(point.uiMapID == 1429 and math.abs(point.position.x - 0.21) < 1e-9 and math.abs(point.position.y - 0.34) < 1e-9,
		"not the player's waypoint: " .. point.uiMapID .. " " .. point.position.x .. " " .. point.position.y)
	is(client.tracked, true, "tracked:")
end

local function restart()
	local was = client
	start(disk, function()
		client.clock = was.clock
		client.player, client.camera = was.player, was.camera
		client.waypoint, client.tracked = was.waypoint, was.tracked
		client.instance, client.instanceID, client.taxi = was.instance, was.instanceID, was.taxi
		client.faction, client.race, client.raceID = was.faction, was.race, was.raceID
	end)
end

-- /reload or a logout and login: the saved files are written, the addon starts again, and the game keeps its
-- waypoint, clock and player
local function reload()
	client.fire("PLAYER_LOGOUT")
	disk = copy({ NaviDB = NaviDB, NaviCharDB = NaviCharDB, NaviEngineDB = NaviEngineDB,
		NaviEngineCharDB = NaviEngineCharDB })
	restart()
end

-- a crash or disconnect: nothing is written, so what comes back is what the last logout wrote
local function crash() restart() end

case("reload while walking: same goal, the line, the marker, and /navi still cancels", function()
	start()
	ownWaypoint()
	begin(STORMWIND, GOLDSHIRE)
	routed()
	walkPath(50)
	local goal = Engine.Goal()
	reload()
	restored()
	run(1)
	is(Trip.Active(), false, "before the engine resumes:")
	until_(20, function() return snap().path ~= nil end, "the line again")
	is(Trip.Active(), true)
	is(snap().goal.x, goal.x)
	is(snap().goal.y, goal.y)
	is(C_AddOns.IsAddOnLoaded("Navi_Maps"), true, "Navi_Maps:")
	run(2)
	assert(snap().path and #snap().path > 2, "not a measured walk")
	is(Camera.Owns(), true, "the camera:")
	is(Navi.Map.marker ~= nil, true)
	client.openMap(1429)
	run(0.5)
	is(Navi.Map.marker:IsShown(), true, "marker:")
	client.closeMap()
	SlashCmdList.NAVI("")
	run(2)
	is(Trip.Active(), false)
	is(Engine.Goal(), nil)
	restored()
end)

case("reload twice, then a cancel: still the player's own waypoint", function()
	start()
	ownWaypoint()
	begin(STORMWIND, GOLDSHIRE)
	routed()
	for _ = 1, 2 do
		run(3)
		reload()
		until_(20, function() return snap().path ~= nil end, "the line again")
	end
	run(3)
	Trip.Cancel()
	run(1)
	restored()
end)

case("reload with no waypoint of your own leaves none behind", function()
	start()
	begin(STORMWIND, GOLDSHIRE)
	routed()
	run(3)
	reload()
	is(C_Map.HasUserWaypoint(), false, "Navi's pin after the reload:")
	until_(20, function() return snap().path ~= nil end, "the line again")
	run(3)
	Trip.Cancel()
	run(1)
	is(C_Map.HasUserWaypoint(), false, "Navi's pin after the cancel:")
end)

local function ownAt(x, y)
	C_Map.SetUserWaypoint(UiMapPoint.CreateFromCoordinates(1429, x, y))
	C_SuperTrack.SetSuperTrackedUserWaypoint(true)
end

local function at_(x, y, message)
	local point = C_Map.GetUserWaypoint()
	assert(point, message .. ": no waypoint")
	is(("%.3f %.3f"):format(point.position.x, point.position.y), ("%.3f %.3f"):format(x, y), message)
end

local function tripWithPin()
	begin(STORMWIND, GOLDSHIRE)
	routed()
	until_(20, function() return Camera.Owns() end, "Navi's pin")
end

case("logout mid-trip, then a crash: the waypoint you set since is not overwritten", function()
	start()
	ownWaypoint()
	tripWithPin()
	reload()
	Trip.Cancel() -- before the engine brings the trip back
	ownAt(0.6, 0.6)
	crash()
	at_(0.6, 0.6, "yours")
end)

case("a crash mid-trip: Navi's pin is never taken for your waypoint", function()
	start()
	reload() -- a saved file from before the trip
	tripWithPin()
	crash()
	is(C_Map.HasUserWaypoint(), false, "Navi's pin left behind:")
end)

case("a logout, then a crash in the trip it resumed: your waypoint comes back, not Navi's later pin", function()
	start()
	ownWaypoint()
	tripWithPin()
	reload()
	until_(20, function() return Camera.Owns() and snap().path ~= nil end, "Navi's pin again")
	walkPath(150)
	crash()
	restored()
	until_(20, function() return Camera.Owns() end, "Navi's pin once more")
	Trip.Cancel()
	run(1)
	restored()
end)

case("no waypoint of your own: a logout and then a crash leave none", function()
	start()
	tripWithPin()
	reload()
	until_(20, function() return Camera.Owns() and snap().path ~= nil end, "Navi's pin again")
	walkPath(150)
	crash()
	is(C_Map.HasUserWaypoint(), false)
	until_(20, function() return Camera.Owns() end, "Navi's pin once more")
	Trip.Cancel()
	run(1)
	is(C_Map.HasUserWaypoint(), false, "after the cancel:")
end)

case("a restart that fails is noted, and the trip is still planned", function()
	start()
	begin(STORMWIND, GOLDSHIRE)
	routed()
	local clear = ns.ClearJourney
	ns.ClearJourney = function() error("boom") end
	Engine.Restart()
	ns.ClearJourney = clear
	assert(table.concat(Engine.errors, "\n"):find("boom"), "not noted: " .. table.concat(Engine.errors, "\n"))
	until_(30, function() return snap().path ~= nil end, "the line")
end)

case("a cancelled trip does not come back after a reload", function()
	start()
	begin(STORMWIND, GOLDSHIRE)
	routed()
	Trip.Cancel()
	run(1)
	reload()
	run(10)
	is(Trip.Active(), false)
end)

case("reload on a boat: the riding words first, then the landing and the rest of the way", function()
	toDock()
	local carry, leg = board()
	carry(70000)
	is(snap().text, "Sailing to Menethil Harbor")
	local goal = Engine.Goal()
	local route, boarding = leg.route and ns.Routes[leg.route], leg.boarding
	local to = leg.to
	local ride = (leg.alighting.arrive - boarding.depart) % route.period
	local departs = ns.db.anchors[leg.route].epoch + boarding.depart
	reload()
	told = {}
	until_(20, function() return Trip.Active() end, "the trip back")
	until_(2, function() return #told > 0 end, "words")
	is(told[1], "riding: Sailing to Menethil Harbor")
	is(snap().goal.x, goal.x)
	until_(600, function()
		local gone = ns.NowMs() - departs
		if gone >= ride then return true end
		place(along(route, (boarding.depart + gone) % route.period))
		assert(snap().state == "riding" and not snap().path, "left the ship: " .. table.concat(told, "\n"))
		return false
	end, "the arrival")
	place(to.map, to.x, to.y)
	until_(60, function() return snap().path ~= nil end, "the line in Menethil")
	run(3)
	assert(modes():find("boat"), "the second crossing was lost: " .. modes())
	neverSaid("failed")
end)

case("two reloads in quick succession on a boat: still aboard", function()
	toDock()
	local carry = board()
	carry(70000)
	reload()
	run(0.5)
	reload()
	told = {}
	until_(20, function() return Trip.Active() end, "the trip back")
	until_(2, function() return #told > 0 end, "words")
	is(told[1], "riding: Sailing to Menethil Harbor")
end)

case("reload on a flight: the riding words first, then the line on landing", function()
	local leg = flightTrip()
	local goal = Engine.Goal()
	openFlightMap(AT_ASTRANAAR)
	closeFlightMap()
	client.taxi = true
	local a, b = ns.TaxiNodes[28], ns.TaxiNodes[leg.to.id]
	local function fly(t) place(1, a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t) end
	for i = 1, 20 do fly(i / 100) run(0.5) end
	local words = "riding: Flying to " .. Engine.PlaceName(leg)
	is("riding: " .. tostring(snap().text), words)
	reload()
	until_(20, function() return Trip.Active() end, "the trip back")
	until_(2, function() return #told > 0 end, "words")
	is(told[1], words)
	is(snap().goal.x, goal.x)
	for i = 20, 100 do
		fly(i / 100)
		run(0.5)
		assert(not snap().path, "a line from the air")
	end
	client.taxi = false
	until_(60, function() return snap().path ~= nil end, "the line on landing")
	neverSaid("failed")
end)

---------------------------------------------------------------- dungeons and dying
case("a dungeon pauses the trip, and leaving resumes it", function()
	start()
	ownWaypoint()
	begin(STORMWIND, GOLDSHIRE)
	routed()
	run(3)
	client.instance, client.instanceID = true, 36
	run(2)
	is(snap().state, "paused")
	is(snap().path, nil)
	restored()
	client.instance, client.instanceID = false, 0
	until_(20, function() return snap().path ~= nil end, "the line again")
end)

case("dying hides it, and releasing and reviving bring it back", function()
	start()
	local dead = false
	function UnitIsDeadOrGhost() return dead end
	begin(STORMWIND, GOLDSHIRE)
	routed()
	dead = true
	run(2)
	is(snap().state, "paused")
	-- released to the graveyard, and walking back as a ghost
	place(0, -9150, 250)
	run(5)
	is(snap().state, "paused")
	dead = false
	until_(20, function() return snap().path ~= nil and Trip.Active() end, "the line again")
	neverSaid("failed")
end)

assert(#failures == 0, #failures .. " cases failed")

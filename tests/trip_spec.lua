-- The trip as one snapshot, and the line of text. First against a scripted engine whose legs are copied from real
-- plans, then real trips through the real engine, ridden by a pretend player.
jit.off() -- the game's Lua has no compiler, and the planning budget is timed

local client, Navi, ns, Engine, Trip, Prompt

local function start(faction)
	client = dofile("tests/client.lua")
	if faction == "Horde" then client.faction, client.race, client.raceID = "Horde", "Orc", 2 end
	Navi = client.login()
	ns, Engine, Trip, Prompt = NaviPathData.ns, Navi.Engine, Navi.Trip, Navi.Prompt
	client.useZones(ns.Zones)
end

local function run(seconds)
	for _ = 1, math.floor(seconds * 60 + 0.5) do client.step(1) end
end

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

---------------------------------------------------------------- the scripted engine
start()

local dead, taxiing = false, false
function UnitIsDeadOrGhost() return dead end
function UnitOnTaxi() return taxiing end
local SPELLS = { [18960] = "Teleport: Moonglade", [556] = "Astral Recall" }
C_Spell.GetSpellName = function(id) return SPELLS[id] end

local script = {}
local listener
Engine.OnChange = function(fn) listener = fn end
Engine.LoadMaps = function()
	script.loads = script.loads + 1
	return true
end
Engine.Go = function(point) script.goal = point end
Engine.Clear = function()
	script.cleared = script.cleared + 1
	local had = script.goal
	script.goal, script.legs = nil, nil
	if had and listener then listener("cleared") end
end
Engine.Goal = function() return script.goal end
Engine.Plan = function()
	if script.goal and script.legs then return { legs = script.legs }, script.index end
	return nil, 1
end
Engine.Status = function()
	if not script.goal then return false end
	if script.searching then return true end
	return false, script.problem
end
Engine.Riding = function() return script.riding end

local changes = {}
Trip.OnChange(function(s) changes[#changes + 1] = s end)

local function reset()
	Trip.Cancel()
	run(6)
	script = { loads = 0, cleared = 0, index = 1 }
	dead, taxiing, client.instance = false, false, false
	ns.db.anchors = {}
	changes = {}
end

local function at(map, x, y) client.player.map, client.player.x, client.player.y = map, x, y end

-- the engine reports from inside its own work, so Trip looks on the next frame
local function report(reason)
	listener(reason or "times")
	run(1 / 60)
end

local GOAL = { map = 1, x = -3825, y = -4516 }
local CANNOT = "I can't draw the line here, follow the map"

local function go(legs, goal)
	script.legs = legs
	Trip.Start(goal or GOAL)
	report("route")
end

local function snap() return Trip.Snapshot() end

local function shows(state, text, sub)
	local s = snap()
	is(s.state, state, "state:")
	is(s.text, text, "text:")
	is(s.sub, sub, "sub:")
end

-- copied from the engine's Auberdine to Theramore and Orgrimmar to Undercity plans
local function point(map, x, y, extra)
	local p = { map = map, x = x, y = y }
	for k, v in pairs(extra or {}) do p[k] = v end
	return p
end
local function dock(id, map, x, y) return point(map, x, y, { kind = "dock", id = id, z = 6 }) end
local function taxi(id, map, x, y) return point(map, x, y, { kind = "taxi", id = id }) end

local DOCK5, DOCK6 = dock(5, 0, -3896.5, -593), dock(6, 1, -4008, -4732.3)

local function walk(from, to, extra)
	local leg = {
		mode = "walk", from = from, to = to, measured = true, walkDrawn = true,
		walkPoints = { point(from.map, from.x, from.y, { z = 10 }), point(to.map, to.x, to.y, { z = 6 }) },
	}
	for k, v in pairs(extra or {}) do leg[k] = v end
	return leg
end

local function boat(extra)
	local leg = {
		mode = "boat", route = 292, from = DOCK5, to = DOCK6, estimated = true,
		boarding = { arrive = 54297, depart = 114325, dock = 5 },
		alighting = { arrive = 217967, depart = 277995, dock = 6 },
	}
	for k, v in pairs(extra or {}) do leg[k] = v end
	return leg
end

-- walks to the boat's dock from n yards north of it, then sails
local function toBoat(yards)
	local from = point(0, DOCK5.x + yards, DOCK5.y, { kind = "start" })
	at(0, from.x, from.y)
	return { walk(from, DOCK5), boat() }
end

-- the sighting that has the boat leave `seconds` from now
local function sight(leg, seconds)
	ns.db.anchors[leg.route] =
		{ epoch = ns.NowMs() - (leg.boarding.depart - seconds * 1000), seen = GetServerTime() }
end

---------------------------------------------------------------- walking and waiting
case("idle before any trip", function()
	reset()
	is(Trip.Active(), false)
	shows("idle")
	is(snap().path, nil)
	is(snap().goal, nil)
end)

case("start loads the maps and goes", function()
	reset()
	go(toBoat(200))
	is(script.loads, 1)
	is(script.goal, GOAL)
	is(snap().goal, GOAL)
	is(Trip.Active(), true)
end)

case("walking, next ride 41 yd away: no text", function()
	reset()
	go(toBoat(41))
	shows("walking")
	is(snap().path, script.legs[1].walkPoints)
end)

case("within 40 yd of the dock with a sighting", function()
	reset()
	local legs = toBoat(40)
	sight(legs[2], 120)
	go(legs)
	shows("waiting", "Take the boat to Theramore", "leaves in about 2 min")
	is(snap().path, legs[1].walkPoints, "the line to the dock stays:")
end)

case("walking into the 40 yd is noticed without an engine report", function()
	reset()
	go(toBoat(41))
	at(0, DOCK5.x + 30, DOCK5.y)
	run(1.1)
	shows("waiting", "Take the boat to Theramore")
end)

case("same, no sighting: no time", function()
	reset()
	go(toBoat(40))
	shows("waiting", "Take the boat to Theramore")
end)

case("on the dock's own leg", function()
	reset()
	local legs = toBoat(10)
	sight(legs[2], 120)
	script.index = 2
	go(legs)
	shows("waiting", "Take the boat to Theramore", "leaves in about 2 min")
	is(snap().path, nil)
end)

case("waits are worded in minutes, and refresh as they pass", function()
	for _, wait in ipairs({
		{ 20, "leaves in under a minute" }, { 44, "leaves in under a minute" }, { 46, "leaves in about 1 min" },
		{ 89, "leaves in about 1 min" }, { 91, "leaves in about 2 min" }, { 270.5, "leaves in about 5 min" },
	}) do
		reset()
		local legs = toBoat(10)
		sight(legs[2], wait[1])
		go(legs)
		is(snap().sub, wait[2], wait[1] .. " s:")
	end
	run(62)
	is(snap().sub, "leaves in about 3 min", "after a minute:")
end)

case("zeppelin, tram, lift", function()
	reset()
	at(1, 1318.1, -4658)
	go({ {
		mode = "zeppelin", route = 302, from = dock(13, 1, 1318.1, -4658), to = dock(14, 0, 2062.4, 293),
		boarding = { arrive = 49775, depart = 109793, dock = 13 },
	} })
	shows("waiting", "Take the zeppelin to Undercity")
	reset()
	at(369, -20, 2501)
	go({ { mode = "tram", route = 176080, from = dock(1102, 369, -20, 2501), to = dock(1101, 369, -20, 19) } })
	shows("waiting", "Take the tram to Ironforge")
	reset()
	at(0, 1596, 291)
	go({ {
		mode = "lift", route = 206491, from = dock(1009, 0, 1596.15, 291.8), to = dock(1010, 0, 1596.15, 291.8),
		boarding = { arrive = 10333, depart = 15167, dock = 1009 },
	} })
	shows("waiting", "Take the lift")
end)

case("portal and passage", function()
	reset()
	at(1, 8799, 969)
	go({ {
		mode = "portal", from = point(1, 8799.41, 969.787, { kind = "portal" }),
		to = point(1, 9946.25, 2612.97, { kind = "portal", label = "Darnassus" }),
	} })
	shows("waiting", "Use the portal to Darnassus")
	reset()
	at(1, 7000, -2000)
	go({ {
		mode = "passage", from = point(1, 7000, -2000, { kind = "portal" }),
		to = point(1, 7991, -2679, { kind = "portal", label = "Moonglade" }),
	} })
	shows("waiting", "Go through to Moonglade")
end)

local function toFlight(yards)
	local master, there = taxi(26, 1, 6341, 557), taxi(25, 1, -437, -2596)
	at(1, master.x + yards, master.y)
	return {
		walk(point(1, master.x + yards, master.y, { kind = "start" }), master),
		{ mode = "flight", from = master, to = there },
	}
end

case("within 40 yd of a flight master", function()
	reset()
	go(toFlight(41))
	shows("walking")
	reset()
	go(toFlight(39))
	shows("waiting", "Right-click the flight master", "flying to Crossroads")
	script.index = 2
	report("leg")
	shows("waiting", "Right-click the flight master", "flying to Crossroads")
end)

case("Hearthstone and class teleports", function()
	reset()
	go({ { mode = "teleport", teleport = { spell = 8690, item = 6948, bind = true }, from = point(1, 0, 0),
		to = point(1, 100, 100, { kind = "teleport" }) } })
	shows("waiting", "Use your Hearthstone")
	reset()
	go({ { mode = "teleport", teleport = { spell = 18960 }, from = point(1, 0, 0),
		to = point(1, 7991.88, -2679.84, { kind = "teleport" }) } })
	shows("waiting", "Cast Teleport: Moonglade")
end)

---------------------------------------------------------------- riding
case("on the flight or boat", function()
	reset()
	local legs = toFlight(10)
	script.index = 2
	go(legs)
	Navi.Ride.Bound("Crossroads") -- the client told where, as the flight was bought
	taxiing = true
	run(1.1)
	shows("riding", "Flying to Crossroads")
	is(snap().path, nil)

	reset()
	legs = toBoat(10)
	sight(legs[2], 30)
	script.index = 2
	go(legs)
	script.riding = 292
	report("leg")
	shows("riding", "Sailing to Theramore")
	is(snap().path, nil)

	reset()
	script.index = 1
	go({ boat({ aboard = true }) })
	shows("riding", "Sailing to Theramore")
end)

case("aboard before the ride is recognised: no time for the next sailing", function()
	reset()
	local legs = toBoat(10)
	sight(legs[2], 120)
	script.index = 2
	go(legs)
	at(0, DOCK5.x + 300, DOCK5.y)
	run(1.1)
	shows("waiting", "Take the boat to Theramore")
end)

---------------------------------------------------------------- planning and failing
case("a search over 1 s with no route says so", function()
	reset()
	script.searching = true
	go(nil)
	shows("planning")
	run(0.9)
	shows("planning")
	run(0.2)
	shows("planning", "Finding the way...")
	script.searching, script.legs = false, toBoat(200)
	report("route")
	shows("walking")
end)

case("a search for a named place says its name, and the next trip forgets it", function()
	reset()
	script.searching = true
	script.legs = nil
	Trip.Start(GOAL, "Deadmines")
	report("route")
	run(1.1)
	shows("planning", "Finding the way to Deadmines...")
	Trip.Cancel()
	reset()
	script.searching = true
	go(nil)
	run(1.1)
	shows("planning", "Finding the way...")
end)

case("a search under 1 s says nothing", function()
	reset()
	script.searching = true
	go(nil)
	run(0.5)
	script.searching, script.legs = false, toBoat(200)
	report("route")
	run(2)
	for _, s in ipairs(changes) do is(s.text, nil, "text:") end
end)

case("no route: said for 5 s, then idle", function()
	reset()
	script.problem = "no way there"
	go(nil)
	shows("failed", "I can't find a way there")
	is(snap().path, nil)
	is(script.goal, nil, "the engine was not stopped:")
	run(4.8)
	shows("failed", "I can't find a way there")
	run(0.4)
	shows("idle")
	is(Trip.Active(), false)
end)

case("a new trip during the failure text is not ended by it", function()
	reset()
	script.problem = "no way there"
	go(nil)
	script.problem = nil
	go(toBoat(200))
	run(6)
	shows("walking")
end)

case("an error while starting fails the trip and is passed on", function()
	for _, name in ipairs({ "Go", "LoadMaps" }) do
		reset()
		local real, handler, passed = Engine[name], geterrorhandler, {}
		geterrorhandler = function() return function(message) passed[#passed + 1] = message end end
		Engine[name] = function() error("engine broke") end
		local ok, problem = pcall(go, toBoat(200))
		Engine[name], geterrorhandler = real, handler
		assert(ok, problem)
		is(#passed, 1, "errors passed on:")
		assert(tostring(passed[1]):find("engine broke"), passed[1])
		shows("failed", "I can't find a way there")
		is(Trip.Active(), false)
		run(5.2)
		shows("idle")
		go(toBoat(200))
		shows("walking")
	end
end)

---------------------------------------------------------------- steady words
case("the instruction shows within 40 yd and goes only beyond 45", function()
	reset()
	go(toBoat(50))
	local function from(yards)
		at(0, DOCK5.x + yards, DOCK5.y)
		report()
	end
	from(43)
	shows("walking")
	from(38)
	shows("waiting", "Take the boat to Theramore")
	changes = {}
	for _ = 1, 30 do
		from(43)
		run(0.08)
		from(38)
		run(0.08)
	end
	is(#changes, 0, "flickered:")
	from(46)
	shows("walking")
	from(43)
	shows("walking")
end)

case("the departure time goes only beyond 45 yd", function()
	reset()
	local legs = toBoat(38)
	sight(legs[2], 120)
	script.index = 2
	go(legs)
	run(1.1)
	at(0, DOCK5.x + 43, DOCK5.y)
	run(1.1)
	shows("waiting", "Take the boat to Theramore", "leaves in about 2 min")
	at(0, DOCK5.x + 46, DOCK5.y)
	run(1.1)
	shows("waiting", "Take the boat to Theramore")
end)

case("words change at most once a second within a state, and a held change arrives", function()
	reset()
	local legs = toBoat(10)
	sight(legs[2], 120)
	go(legs)
	run(1.5)
	changes = {}
	sight(legs[2], 20)
	report()
	shows("waiting", "Take the boat to Theramore", "leaves in under a minute")
	sight(legs[2], 270)
	report()
	sight(legs[2], 200)
	report()
	shows("waiting", "Take the boat to Theramore", "leaves in under a minute")
	is(#changes, 1, "changes:")
	run(1.05)
	shows("waiting", "Take the boat to Theramore", "leaves in about 3 min")
	is(#changes, 2, "changes:")
	-- a change of state does not wait
	script.index, script.riding = 2, 292
	report("leg")
	shows("riding", "Sailing to Theramore")
end)

---------------------------------------------------------------- the path and its revision
case("the revision changes only when the path does", function()
	reset()
	local legs = toBoat(200)
	go(legs)
	local revision, path = snap().revision, snap().path
	for _ = 1, 3 do
		legs[1].depart, legs[1].arrive = ns.NowMs(), ns.NowMs() + 60000
		report("times")
		run(1.1)
	end
	is(snap().revision, revision, "times only:")
	-- the same walk in new tables, as a replan may hand back
	script.legs = toBoat(200)
	report("route")
	is(snap().revision, revision, "same walk:")
	is(snap().path, path)
	local points = script.legs[1].walkPoints
	points[#points].z = 7
	report("route")
	is(snap().revision, revision + 1, "changed in place:")
	script.legs = toBoat(300)
	report("route")
	is(snap().revision, revision + 2, "another walk:")
	is(snap().path, script.legs[1].walkPoints)
end)

case("the old path stays while a replacement is searched", function()
	reset()
	go(toBoat(200))
	local revision, path = snap().revision, snap().path
	script.searching, script.legs = true, nil
	report("route")
	run(3)
	shows("walking")
	is(snap().path, path)
	is(snap().revision, revision)
	-- nor does the rough walk that comes first replace it
	script.legs = toBoat(250)
	script.legs[1].measured, script.legs[1].walkPlaceholder = false, true
	report("route")
	is(snap().path, path)
	is(snap().revision, revision)
end)

case("the path to one place is not shown for a trip to another", function()
	reset()
	go(toBoat(200))
	script.searching, script.legs = true, nil
	Trip.Start({ map = 1, x = 0, y = 0 })
	is(snap().path, nil)
	report("route")
	run(0.5)
	is(snap().path, nil)
	-- nor once the rough walk is there
	script.legs = toBoat(250)
	script.legs[1].measured, script.legs[1].walkPlaceholder = false, true
	report("route")
	is(snap().path, nil)
	script.searching, script.legs = false, toBoat(250)
	report("route")
	shows("walking")
	is(snap().path, script.legs[1].walkPoints)
end)

case("a placeholder or unmeasured walk is not given to the line", function()
	for _, flags in ipairs({ { measured = false }, { walkPlaceholder = true }, { walkPoints = {} } }) do
		reset()
		local legs = toBoat(200)
		for k, v in pairs(flags) do legs[1][k] = v end
		script.searching = true
		go(legs)
		is(snap().path, nil)
		run(1.1)
		shows("planning", "Finding the way...")
		script.searching = false
		report("route")
		is(snap().path, nil)
		shows("walking")
		run(1.8)
		shows("walking")
		run(0.3)
		shows("walking", CANNOT)
		-- the engine searching again, as its replans do, does not take the words away
		script.searching = true
		report("route")
		run(1.5)
		shows("walking", CANNOT)
		script.searching, script.legs = false, toBoat(200)
		report("route")
		shows("walking")
		is(snap().path, script.legs[1].walkPoints)
	end
end)

case("a walk undrawable for under 2 s says nothing", function()
	reset()
	local legs = toBoat(200)
	legs[1].measured = false
	go(legs)
	run(1.5)
	script.legs = toBoat(200)
	report("route")
	run(2)
	for _, s in ipairs(changes) do is(s.text, nil, "text:") end
end)

case("an undrawable walk still gives way to the dock's instruction", function()
	reset()
	local legs = toBoat(200)
	legs[1].measured = false
	go(legs)
	run(2.1)
	at(0, DOCK5.x + 30, DOCK5.y)
	run(1.1)
	shows("waiting", "Take the boat to Theramore")
end)

---------------------------------------------------------------- ending
case("arrived lasts one change, then idle", function()
	reset()
	go(toBoat(200))
	changes = {}
	script.goal, script.legs = nil, nil
	listener("arrived")
	is(snap().state, "arrived")
	is(snap().path, nil)
	is(Trip.Active(), false)
	run(2)
	is(#changes, 2, "changes:")
	is(changes[1].state, "arrived")
	is(changes[2].state, "idle")
end)

case("a trip started from the arrived change is not ended by it", function()
	reset()
	local again = false
	Trip.OnChange(function(s)
		if s.state == "arrived" and again then
			again = false
			go(toBoat(200))
		end
	end)
	go(toBoat(200))
	again = true
	script.goal, script.legs = nil, nil
	listener("arrived")
	run(2)
	shows("walking")
	is(Trip.Active(), true)
end)

case("every listener gets every change, in order", function()
	reset()
	local first, later, again = {}, {}, true
	local watching = true
	Trip.OnChange(function(s)
		if not watching then return end
		first[#first + 1] = s.state
		if s.state == "arrived" and again then
			again = false
			go(toBoat(200))
		end
	end)
	Trip.OnChange(function(s)
		if watching then later[#later + 1] = s.state end
	end)
	go(toBoat(200))
	script.goal, script.legs = nil, nil
	listener("arrived")
	run(2)
	watching = false
	is(table.concat(later, " "), table.concat(first, " "))
	assert(table.concat(later, " "):find("walking arrived "), table.concat(later, " "))
	shows("walking")
end)

case("a listener's error reaches the handler and nothing else is lost", function()
	reset()
	local handler, passed, broken, seen = geterrorhandler, 0, true, nil
	geterrorhandler = function() return function() passed = passed + 1 end end
	Trip.OnChange(function() if broken then error("listener broke") end end)
	Trip.OnChange(function(s) if broken then seen = s.state end end)
	local ok, problem = pcall(go, toBoat(200))
	broken, geterrorhandler = false, handler
	assert(ok, problem)
	assert(passed > 0, "not passed on")
	is(seen, "walking")
end)

case("cancel, and a trip cleared from outside", function()
	reset()
	go(toBoat(200))
	Trip.Cancel()
	shows("idle")
	is(snap().path, nil)
	is(script.goal, nil)
	is(Trip.Active(), false)
	reset()
	go(toBoat(200))
	script.goal, script.legs = nil, nil
	changes = {}
	report("cleared")
	shows("idle")
	is(#changes, 1, "changes:")
	is(Trip.Active(), false)
end)

case("dead, ghost or inside an instance: paused", function()
	for _, how in ipairs({ "dead", "instance" }) do
		reset()
		go(toBoat(10))
		if how == "dead" then dead = true else client.instance = true end
		run(1.1)
		shows("paused")
		is(snap().path, nil)
		is(Trip.Active(), true)
		dead, client.instance = false, false
		run(1.1)
		shows("waiting", "Take the boat to Theramore")
	end
end)

case("no timer runs without a trip", function()
	reset()
	go(toBoat(200))
	Trip.Cancel()
	local asked = 0
	local plan = Engine.Plan
	Engine.Plan = function() asked = asked + 1 return plan() end
	run(5)
	Engine.Plan = plan
	is(asked, 0)
end)

---------------------------------------------------------------- the line of text
-- the frame that fades and moves, and the words of the style in use
local function promptFrame()
	return Prompt.frame, Prompt.look and Prompt.look.title, Prompt.look and Prompt.look.detail
end

case("the text line", function()
	local frame = promptFrame()
	assert(frame, "no prompt frame")
	is(frame.point[1], "TOP")
	assert(frame.point[#frame.point] >= -30, "low: " .. frame.point[#frame.point])
	assert(not frame.mouse, "it takes clicks")
	is(frame:IsShown(), false)
	Prompt.Show("Take the lift")
	local _, title, sub = promptFrame()
	is(sub.font, "GameFontHighlight")
	is(frame:IsShown(), true)
	is(title.text, "Take the lift")
	assert(not sub:IsShown(), "an empty second line")
	run(0.17)
	assert(frame.alpha > 0.3 and frame.alpha < 0.7, "not fading in: " .. frame.alpha)
	run(0.25)
	is(frame.alpha, 1)
	is(frame.scripts.OnUpdate, nil)
	Prompt.Show("Take the boat to Theramore", "leaves in about 2 min")
	is(sub.text, "leaves in about 2 min")
	is(sub:IsShown(), true)
	is(frame.alpha, 1, "new words fade again:")
	Prompt.Hide()
	run(0.1)
	assert(frame:IsShown() and frame.alpha < 0.7, "not fading out")
	run(0.2)
	is(frame:IsShown(), false)
	is(frame.scripts.OnUpdate, nil)
end)

case("a flash shows for its seconds, then the standing line returns", function()
	Prompt.Show("Take the lift")
	local frame, title = promptFrame()
	Prompt.Flash("I can't draw the line here, follow the map", 3)
	is(title.text, "I can't draw the line here, follow the map")
	Prompt.Show("Take the lift")
	run(2.8)
	is(title.text, "I can't draw the line here, follow the map")
	run(0.4)
	is(title.text, "Take the lift")
	Prompt.Hide()
	Prompt.Flash("One", 1)
	Prompt.Flash("Two", 3)
	run(1.5)
	is(title.text, "Two", "the first flash's end cut the second short:")
	run(2)
	is(frame:IsShown(), false)
	Prompt.Show(nil)
	run(1)
	is(frame:IsShown(), false)
end)

---------------------------------------------------------------- real trips
local told -- every line the player is shown, in order
local function record(s)
	local line = s.state .. (s.text and ": " .. s.text or "") .. (s.sub and " / " .. s.sub or "")
	if told[#told] ~= line then told[#told + 1] = line end
end

local function place(map, x, y) at(map, x, y) end

-- 7 yd/s along the drawn path, as long as there is one
local function walkPath()
	local path = Trip.Snapshot().path
	assert(path, "no path to walk")
	client.player.speed = 7
	for i = 2, #path do
		local a, b = path[i - 1], path[i]
		local d = math.sqrt((b.x - a.x) ^ 2 + (b.y - a.y) ^ 2)
		for step = 7 / 6, d + 7 / 6, 7 / 6 do
			local t = d > 0 and math.min(1, step / d) or 1
			place(a.map, a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t)
			run(1 / 6)
			local state = Trip.Snapshot().state
			if state ~= "walking" and state ~= "waiting" then
				client.player.speed = 0
				return
			end
		end
	end
	client.player.speed = 0
end

local function until_(seconds, fn, what)
	for _ = 1, seconds * 6 do
		if fn() then return end
		run(1 / 6)
	end
	error("never: " .. what .. "\n" .. table.concat(told, "\n"), 2)
end

local function legNow()
	local plan, index = Engine.Plan()
	return plan and plan.legs[index], index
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

-- waits on the dock for a sighted departure, sails, and steps off at the far side
local function sail()
	local leg = legNow()
	local route = ns.Routes[leg.route]
	sight(leg, 75)
	ns.Timetable.Sighted(leg.route, ns.db.anchors[leg.route])
	local anchor = ns.db.anchors[leg.route]
	local to, boarding, alighting = leg.to, leg.boarding, leg.alighting
	run(2)
	local began = ns.NowMs()
	local ride = (alighting.arrive - boarding.depart) % route.period
	local departs = anchor.epoch + boarding.depart
	until_(120, function() return ns.NowMs() >= departs end, "the departure")
	until_(600, function()
		local gone = ns.NowMs() - departs
		if gone >= ride then return true end
		place(along(route, (boarding.depart + gone) % route.period))
		return false
	end, "the arrival")
	place(to.map, to.x, to.y)
	run(3)
	return began
end

local function begin(from, to, anchors)
	told = {}
	ns.db.anchors = anchors or {}
	place(from[1], from[2], from[3])
	Trip.Start({ map = to[1], x = to[2], y = to[3] })
	until_(120, function()
		local s = Trip.Snapshot()
		return s.path ~= nil or s.state == "waiting"
	end, "a route")
end

local function printed(name)
	print("     " .. name .. ":")
	for _, line in ipairs(told) do print("       " .. line) end
end

local function said(...)
	local i = 1
	for _, want in ipairs({ ... }) do
		while told[i] and told[i] ~= want do i = i + 1 end
		assert(told[i], "never said, or out of order: " .. want)
	end
end

case("a real trip: Auberdine to Theramore", function()
	start()
	Trip.OnChange(record)
	begin({ 1, 6341, 557 }, { 1, -3825, -4516 })
	local revision = Trip.Snapshot().revision
	run(12)
	is(Trip.Snapshot().revision, revision, "standing still redrew the line:")
	walkPath()
	sail()
	until_(30, function() return Trip.Snapshot().path ~= nil end, "the walk across Menethil")
	walkPath()
	sail()
	until_(30, function() return Trip.Snapshot().path ~= nil end, "the walk in Theramore")
	walkPath()
	until_(30, function() return Trip.Snapshot().state == "idle" end, "arrival")
	printed("Auberdine to Theramore")
	said("walking", "waiting: Take the boat to Menethil Harbor / leaves in about 1 min",
		"riding: Sailing to Menethil Harbor", "walking",
		"waiting: Take the boat to Theramore / leaves in about 1 min", "riding: Sailing to Theramore", "walking",
		"arrived", "idle")
	is(#Engine.errors, 0, Engine.errors[1])
end)

case("a real trip: Orgrimmar to Undercity", function()
	start("Horde")
	Trip.OnChange(record)
	begin({ 1, 1677, -4315 }, { 0, 1568, 268 })
	walkPath()
	sail()
	until_(30, function() return Trip.Snapshot().path ~= nil end, "the walk to the lift")
	walkPath()
	local leg = legNow()
	is(leg.mode, "lift")
	place(leg.from.map, leg.from.x, leg.from.y)
	run(20)
	-- the engine takes the lift as ridden once you step away from the bottom of the shaft
	local yards = 0
	until_(30, function()
		if Trip.Snapshot().path then return true end
		yards = math.min(yards + 1, 20)
		place(leg.to.map, leg.to.x, leg.to.y - yards)
		return false
	end, "the walk off the lift")
	walkPath()
	until_(30, function() return Trip.Snapshot().state == "idle" end, "arrival")
	printed("Orgrimmar to Undercity")
	said("walking", "waiting: Take the zeppelin to Undercity", "riding: Flying to Undercity", "walking",
		"waiting: Take the lift", "walking",
		"arrived", "idle")
	is(#Engine.errors, 0, Engine.errors[1])
end)

assert(#failures == 0, #failures .. " cases failed")

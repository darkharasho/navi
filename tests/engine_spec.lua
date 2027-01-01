-- The imported route engine, on the real walking maps.
jit.off() -- the game's Lua has no compiler, and the planning budget is timed

local client, Navi, ns, Engine, reasons, chat
local globalsBefore, newGlobals = {}, {}

local function memory()
	collectgarbage("collect")
	collectgarbage("collect")
	return collectgarbage("count") / 1024
end

local function allowed(name)
	return name == "NaviDB" or name == "NaviCharDB" or name == "NaviEngineDB" or name == "NaviEngineCharDB"
		or name == "NaviPathData" or name == "NaviHost" or name:match("^NaviEngine") or name:match("^NAVI")
		or name:match("^SLASH_NAVI")
		or name == "LibDBIcon10_Navi" -- the settings button, named as button gatherers look for
end

-- saved: the character's saved data from the last session
local function start(saved)
	client = dofile("tests/client.lua")
	NaviEngineCharDB = saved
	if not next(globalsBefore) then
		for name in pairs(_G) do globalsBefore[name] = true end
	end
	Navi = client.login()
	ns, Engine = NaviPathData.ns, Navi.Engine
	client.useZones(ns.Zones)
	reasons = {}
	Engine.OnChange(function(reason) reasons[#reasons + 1] = reason end)
end

local function check(ok, message)
	if not ok then error(message, 2) end
end

local times = {} -- real ms of each frame spent planning
local hurried = {} -- the same, before there is a way to follow

local function place(point)
	client.player.map, client.player.x, client.player.y = point[1], point[2], point[3]
end

local function settled()
	local loading = Engine.Status()
	local pending = ns.JourneyStatus()
	local plan = Engine.Plan()
	return not loading and not pending and not (plan and plan.provisional)
end

-- starts a journey and runs frames until it is planned; returns the plan and the simulated seconds it took
local function go(from, to, limit)
	Engine.Clear()
	client.step(2)
	place(from)
	local began = debugprofilestop()
	Engine.Go({ map = to[1], x = to[2], y = to[3] })
	times[#times + 1] = debugprofilestop() - began
	local frames = 0
	repeat
		client.step(1)
		frames = frames + 1
		-- with nothing to follow yet it plans in a hurry
		local list = Engine.Plan() and times or hurried
		list[#list + 1] = client.frameMs
	until settled() or frames >= (limit or 120) * 60
	check(settled(), "still planning after " .. frames .. " frames")
	client.step(30) -- not counted: idle frames would flatter the budget
	check(#Engine.errors == 0, "engine error: " .. tostring(Engine.errors[1]))
	return Engine.Plan(), frames / 60
end

local function modes(plan)
	local list = {}
	for _, leg in ipairs(plan.legs) do list[#list + 1] = leg.mode end
	return table.concat(list, " ")
end

local function length(plan)
	local yards = 0
	for _, leg in ipairs(plan.legs) do
		local points = leg.mode == "walk" and leg.walkPoints or {}
		for i = 2, #points do
			yards = yards + math.sqrt((points[i].x - points[i - 1].x) ^ 2 + (points[i].y - points[i - 1].y) ^ 2)
		end
	end
	return yards
end

-- calls fn(map, x, y) every 8 yards along the plan's walks
local function along(plan, fn)
	for _, leg in ipairs(plan.legs) do
		local points = leg.mode == "walk" and leg.walkPoints or {}
		for i = 2, #points do
			local a, b = points[i - 1], points[i]
			local d = math.sqrt((b.x - a.x) ^ 2 + (b.y - a.y) ^ 2)
			for s = 0, d, 8 do
				local t = d > 0 and s / d or 0
				fn(a.map, a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t)
			end
		end
	end
end

local function yardsIn(plan, zone)
	local yards = 0
	along(plan, function(map, x, y)
		if ns.Hazards.ZoneAt(map, x, y) == zone then yards = yards + 8 end
	end)
	return yards
end

local GOLDSHIRE = { 0, -9464, 62 }
local GATES = { 0, -9050, 440 }

---------------------------------------------------------------- loading
local print = print
local printed = {}
_G.print = function(...) printed[#printed + 1] = { ... } end

local base = memory()
start()
local atLogin = memory()

---------------------------------------------------------------- before the maps
local plan = go(GATES, GOLDSHIRE, 5)
check(plan and modes(plan) == "walk", "no placeholder walk before the maps load")
check(not plan.legs[1].measured and #(plan.legs[1].walkPoints or {}) == 0, "a walk was measured without maps")
check(select(2, Engine.Status()) == nil, "an error before the maps load")
check(Engine.Goal().x == GOLDSHIRE[2], "the goal was lost")

-- the same trip, begun before the load, gets its walk when the maps arrive
local mapless = memory()
check(Engine.LoadMaps() == true, "maps did not load")
local withMaps = memory()
check(Engine.LoadMaps() == true, "a second load failed")
for _ = 1, 600 do client.step(1) end
plan = Engine.Plan()
check(plan and plan.legs[1].measured and #plan.legs[1].walkPoints > 2, "the trip begun before the load was not replanned")
check(Engine.Goal().x == GOLDSHIRE[2], "the goal was lost by the load")
for _, reason in ipairs(reasons) do check(reason ~= "cleared", "loading the maps reported the trip cleared") end

---------------------------------------------------------------- same zone
plan = go(GATES, GOLDSHIRE)
check(modes(plan) == "walk", "Stormwind gates to Goldshire: " .. modes(plan))
local yards = length(plan)
check(yards >= 500 and yards <= 900, "Stormwind gates to Goldshire: " .. yards .. " yd")
for i, point in ipairs(plan.legs[1].walkPoints) do check(point.z, "point " .. i .. " has no z") end

-- Navi moves the waypoint all the time: that never starts, ends or alters a trip
local goal, legs = Engine.Goal(), Engine.Plan()
C_Map.SetUserWaypoint(UiMapPoint.CreateFromCoordinates(1429, 0.2, 0.2))
C_SuperTrack.SetSuperTrackedUserWaypoint(true)
client.step(10)
C_Map.ClearUserWaypoint()
client.step(10)
check(Engine.Goal() == goal and Engine.Plan().legs[1].to == legs.legs[1].to, "a waypoint change altered the trip")
C_Map.SetUserWaypoint(UiMapPoint.CreateFromCoordinates(1429, 0.2, 0.2))
Engine.Clear()
check(client.waypoint ~= nil, "the engine took the waypoint")
C_Map.ClearUserWaypoint()

---------------------------------------------------------------- the reports
reasons = {}
plan = go(GATES, GOLDSHIRE)
local seen = {}
for _, reason in ipairs(reasons) do seen[reason] = true end
check(seen.route, "no route report")
reasons = {}
place(GOLDSHIRE)
for _ = 1, 120 do client.step(1) end
local arrived = 0
for _, reason in ipairs(reasons) do
	if reason == "arrived" then arrived = arrived + 1 end
end
check(arrived == 1 and reasons[#reasons] == "arrived", "arrival: " .. table.concat(reasons, " "))
check(not Engine.Goal() and not Engine.Plan(), "the trip outlived its arrival")
go(GATES, GOLDSHIRE)
reasons = {}
Engine.Clear()
check(table.concat(reasons, " ") == "cleared", "clear: " .. table.concat(reasons, " "))

---------------------------------------------------------------- the rest of the interface
local map, wx, wy = Engine.MapPoint(1429, 0.5, 0.5)
check(map == 0, "MapPoint continent")
local mx, my = Engine.Project({ map = map, x = wx, y = wy }, 1429)
check(math.abs(mx - 0.5) < 1e-6 and math.abs(my - 0.5) < 1e-6, "Project does not invert MapPoint")
go(GOLDSHIRE, GATES)
for _ = 1, 60 do client.step(1) end
local z = Engine.Feet(0, GOLDSHIRE[2], GOLDSHIRE[3])
check(z and z > 45 and z < 70, "height at Goldshire: " .. tostring(z))
check(Engine.Riding() == nil, "riding while on foot")

---------------------------------------------------------------- danger
local WESTFALL, DARKSHIRE = { 0, -10629, 1037 }, { 0, -10515, -1262 }
local DUSKWOOD = 1431
client.level = 10
ns.db.avoidHighZones = false
local plain = go(WESTFALL, DARKSHIRE)
local plainYards, plainDanger = length(plain), yardsIn(plain, DUSKWOOD)
ns.db.avoidHighZones = true
local safe = go(WESTFALL, DARKSHIRE)
check(length(safe) > plainYards + 200, "not a longer way: " .. length(safe) .. " against " .. plainYards)
check(yardsIn(safe, DUSKWOOD) < plainDanger / 2, "still through Duskwood: " .. yardsIn(safe, DUSKWOOD))
along(safe, function(m, x, y)
	local zone = ns.Hazards.ZoneAt(m, x, y)
	local data = zone and zone ~= DUSKWOOD and ns.Zones[zone]
	check(not (data and data.low and data.low - client.level > 4), "through a high zone " .. tostring(zone))
end)
client.level = 60

---------------------------------------------------------------- hostile town
local ORGRIMMAR = 1454
local SOUTH, NORTH = { 1, 1300, -4900 }, { 1, 2300, -3500 } -- either side of Orgrimmar, 1677,-4315
client.faction = "Horde"
check(yardsIn(go(SOUTH, NORTH), ORGRIMMAR) > 500, "the Horde's way does not cross Orgrimmar: the spec checks nothing")
client.faction = "Alliance"
local round = go(SOUTH, NORTH)
check(modes(round) == "walk" and length(round) > 1500, "no walk past Orgrimmar")
check(yardsIn(round, ORGRIMMAR) == 0, "walked " .. yardsIn(round, ORGRIMMAR) .. " yd through Orgrimmar")

---------------------------------------------------------------- travel
plan = go({ 1, 6341, 557 }, { 1, -3825, -4516 })
check(modes(plan) == "walk boat walk boat walk", "Auberdine to Theramore: " .. modes(plan))

local STORMWIND, IRONFORGE = { 0, -8840, 490 }, { 0, -4821, -1152 }
ns.charDB.taxi[2], ns.charDB.taxi[6] = true, true
ns.TravelPolicyChanged()
plan = go(STORMWIND, IRONFORGE)
check(modes(plan):find("flight") or modes(plan):find("tram"), "Stormwind to Ironforge: " .. modes(plan))
for _, leg in ipairs(plan.legs) do
	if leg.mode == "flight" then
		check(ns.charDB.taxi[leg.from.id] and ns.charDB.taxi[leg.to.id], "an unknown flight")
	end
end

---------------------------------------------------------------- nowhere to go
for _, sea in ipairs({ { 0, -11000, 2500 }, { 0, -9000, 9000 } }) do
	plan = go(GOLDSHIRE, sea, 5)
	local _, problem = Engine.Status()
	check(problem or (plan and plan.legs[#plan.legs].measured), "open sea: neither a way nor an error")
end

---------------------------------------------------------------- Horde
start() -- the engine reads your faction's towns once a session
client.faction, client.race, client.raceID = "Horde", "Orc", 2
check(Engine.LoadMaps(), "maps did not load")
plan = go({ 1, 1677, -4315 }, { 0, 1568, 268 })
check(modes(plan):find("zeppelin"), "Orgrimmar to Undercity: " .. modes(plan))

local atEnd = memory() -- before the sessions below start afresh

---------------------------------------------------------------- trips that follow one another
local failures = {}
local function case(name, fn)
	local ok, problem = pcall(fn)
	if not ok then
		failures[#failures + 1] = name
		print("FAIL " .. name .. ": " .. tostring(problem))
	end
end

local ELWYNN = { 0, -9300, 180 } -- on the road between the gates and Goldshire

local function point(p) return { map = p[1], x = p[2], y = p[3] } end

local function run(seconds)
	for _ = 1, seconds * 60 do client.step(1) end
end

local function measured()
	local plan = Engine.Plan()
	return plan ~= nil and plan.legs[#plan.legs].measured == true
end

local function session(saved, maps)
	start(saved)
	place(GATES)
	if maps ~= false then check(Engine.LoadMaps(), "maps did not load") end
end

local function heads(plan, goal)
	local to = plan.legs[#plan.legs].to
	return to.x == goal.x and to.y == goal.y
end

-- the game's Lua answers nil outside a coroutine; luajit may answer with the main thread and true
local function inCoroutine()
	local thread, main = coroutine.running()
	return thread ~= nil and not main
end

-- on the first report of `reason`, starts a trip to B; the player then walks there
local function chain(reason, first, finish)
	local chained, inPlanner, arrived = false, false, 0
	Engine.OnChange(function(r)
		if r == "arrived" then arrived = arrived + 1 end
		if r == "arrived" or r == "cleared" then inPlanner = inPlanner or inCoroutine() end
		if r == reason and not chained then
			chained = true
			Engine.Go(point(ELWYNN))
		end
	end)
	Engine.Go(point(first))
	run(3)
	finish()
	run(3)
	check(chained, "no " .. reason .. " report")
	check(Engine.Goal() and Engine.Goal().x == ELWYNN[2], "the chained trip has no goal")
	check(ns.IsJourneyGuided(), "the chained trip is not being followed")
	check(measured() and heads(Engine.Plan(), Engine.Goal()), "the chained trip was not planned")
	local before = arrived
	place(ELWYNN)
	run(3)
	check(not Engine.Goal() and arrived == before + 1, "the chained trip never arrived")
	check(not inPlanner, "the end was reported from inside the planner")
	check(#Engine.errors == 0, "engine error: " .. tostring(Engine.errors[1]))
end

case("a trip chained from arrived", function()
	session()
	chain("arrived", GOLDSHIRE, function() place(GOLDSHIRE) end)
end)

case("a trip chained from arriving on the spot", function()
	session()
	chain("arrived", GATES, function() end)
end)

case("a trip chained from cleared", function()
	session()
	chain("cleared", GOLDSHIRE, function() Engine.Clear() end)
end)

case("a trip chained from cleared is kept for a reload", function()
	session()
	Engine.OnChange(function(r)
		if r == "cleared" and not Engine.Goal() then Engine.Go(point(ELWYNN)) end
	end)
	Engine.Go(point(GOLDSHIRE))
	run(3)
	Engine.Clear()
	run(3)
	check(Engine.Goal() and Engine.Goal().x == ELWYNN[2], "the chained trip did not start")
	check(ns.charDB.journey and ns.charDB.journey.x == ELWYNN[2], "the chained trip is not saved")
end)

case("an arrival overtaken by another trip is not reported", function()
	session()
	run(1)
	reasons = {}
	Engine.Go(point(GATES))
	for _ = 1, 600 do
		if not Engine.Goal() then break end
		client.step(1)
	end
	check(not Engine.Goal(), "never arrived on the spot")
	check(not table.concat(reasons, " "):find("arrived"), "reported at once: the case checks nothing")
	Engine.Go(point(GOLDSHIRE))
	Engine.Clear()
	run(3)
	check(not table.concat(reasons, " "):find("arrived"), "stale report: " .. table.concat(reasons, " "))
end)

case("no report pairs a new goal with the old legs", function()
	session()
	local wrong, reports = 0, 0
	Engine.OnChange(function()
		reports = reports + 1
		local plan, goal = Engine.Plan(), Engine.Goal()
		if plan and goal and not heads(plan, goal) then wrong = wrong + 1 end
	end)
	Engine.Go(point(GOLDSHIRE))
	run(3)
	reports = 0
	Engine.Go(point(ELWYNN))
	check(reports > 0, "no report of the new trip")
	run(3)
	check(wrong == 0, wrong .. " reports had the old trip's legs")
	check(measured() and heads(Engine.Plan(), Engine.Goal()), "the new trip was not planned")
end)

case("the old plan stays while the same goal replans", function()
	session(nil, false)
	Engine.Go(point(GOLDSHIRE))
	run(3)
	check(Engine.Plan(), "no plan")
	Engine.Go(point(GOLDSHIRE))
	check(Engine.Plan(), "the plan was dropped by going there again")
	run(1)
	check(Engine.LoadMaps(), "maps did not load")
	for _ = 1, 600 do
		check(Engine.Plan() and heads(Engine.Plan(), Engine.Goal()), "the plan was dropped while the maps were read")
		client.step(1)
	end
	check(measured(), "not replanned on the maps")
end)

local KEPT = { journey = { map = 0, x = GOLDSHIRE[2], y = GOLDSHIRE[3] } }
local function kept() return { journey = { map = KEPT.journey.map, x = KEPT.journey.x, y = KEPT.journey.y } } end

case("a kept trip comes back", function()
	session(kept())
	run(5)
	check(Engine.Goal() and Engine.Goal().x == GOLDSHIRE[2], "the kept trip did not start: the next case checks nothing")
end)

case("clear drops the kept trip", function()
	session(kept())
	run(1)
	Engine.Clear()
	check(ns.charDB.journey == nil, "the trip is still saved")
	run(5)
	check(Engine.Goal() == nil, "the kept trip started after clear")
end)

for _, answer in ipairs({ "false", "nil" }) do
	case("maps that answer " .. answer, function()
		session(nil, false)
		local load = C_AddOns.LoadAddOn
		C_AddOns.LoadAddOn = function()
			if answer == "false" then return false, "DISABLED" end
			return nil, "MISSING"
		end
		Engine.Go(point(GOLDSHIRE))
		check(Engine.LoadMaps() == false, "reported as loaded")
		run(3)
		check(Engine.Goal() and Engine.Plan(), "the trip was lost")
		C_AddOns.LoadAddOn = load
		check(Engine.LoadMaps() == true, "no second try")
		run(5)
		check(measured(), "not replanned on the maps")
		check(#Engine.errors == 0, "engine error: " .. tostring(Engine.errors[1]))
	end)
end

local function combat(on)
	client.combat = on
	client.fire(on and "PLAYER_REGEN_DISABLED" or "PLAYER_REGEN_ENABLED")
end

local function counted()
	local calls, load = { 0 }, C_AddOns.LoadAddOn
	C_AddOns.LoadAddOn = function(...)
		calls[1] = calls[1] + 1
		return load(...)
	end
	return calls
end

case("maps asked for in combat load when it ends", function()
	session(nil, false)
	local calls = counted()
	Engine.Go(point(GOLDSHIRE))
	run(1)
	combat(true)
	check(Engine.LoadMaps() == false and Engine.LoadMaps() == false, "loaded in combat")
	run(3)
	check(calls[1] == 0, "loaded in combat")
	combat(false)
	check(calls[1] == 1, "loaded " .. calls[1] .. " times when combat ended")
	run(5)
	check(measured(), "the trip did not get the maps")
end)

case("maps asked for in combat with no trip stay unloaded", function()
	session(nil, false)
	local calls = counted()
	combat(true)
	check(Engine.LoadMaps() == false, "loaded in combat")
	combat(false)
	check(calls[1] == 0, "loaded with no trip")
	check(Engine.LoadMaps() == true and calls[1] == 1, "not loaded on asking again")
end)

case("start, replace and cancel in quick succession", function()
	session()
	reasons = {}
	Engine.Go(point(GOLDSHIRE))
	Engine.Go(point(ELWYNN))
	Engine.Clear()
	run(3)
	check(not Engine.Goal() and not Engine.Plan() and not ns.IsJourneyGuided(), "something outlived the cancel")
	check(reasons[#reasons] == "cleared", "last report " .. tostring(reasons[#reasons]))
	Engine.Go(point(GOLDSHIRE))
	client.step(1)
	Engine.Clear()
	Engine.Go(point(GOLDSHIRE))
	client.step(1)
	Engine.Go(point(ELWYNN))
	run(5)
	check(Engine.Goal().x == ELWYNN[2] and measured() and heads(Engine.Plan(), Engine.Goal()), "the last trip was not planned")
	place(ELWYNN)
	run(3)
	check(not Engine.Goal() and reasons[#reasons] == "arrived", "the last trip never arrived")
	check(#Engine.errors == 0, "engine error: " .. tostring(Engine.errors[1]))
end)

case("a trip started in combat", function()
	session()
	combat(true)
	Engine.Go(point(GOLDSHIRE))
	check(Engine.Goal(), "no goal")
	run(5)
	check(not measured() and Engine.Status() == true, "planned in combat")
	combat(false)
	run(5)
	check(measured() and Engine.Status() == false, "not planned after combat")
	place(GOLDSHIRE)
	run(3)
	check(not Engine.Goal(), "never arrived")
	check(#Engine.errors == 0, "engine error: " .. tostring(Engine.errors[1]))
end)

---------------------------------------------------------------- budget, silence and globals
table.sort(times)
local p95, worst = times[math.ceil(#times * 0.95)], times[#times]
table.sort(hurried)
local most = hurried[math.ceil(#hurried * 0.95)]
check(most <= 12, "planning the first way takes " .. most .. " ms a frame at the 95th percentile")
check(p95 <= 3, "planning takes " .. p95 .. " ms a frame at the 95th percentile")

_G.print = print
check(#printed == 0, "the engine wrote to chat: " .. tostring(printed[1] and printed[1][1]))
for name in pairs(_G) do
	if type(name) == "string" and not globalsBefore[name] then newGlobals[#newGlobals + 1] = name end
end
table.sort(newGlobals)
for _, name in ipairs(newGlobals) do
	check(allowed(name), "global " .. name)
	check(not name:find("ShortestPathForever"), "global " .. name)
end

check(#failures == 0, #failures .. " cases failed")
print(string.format("engine: planning p95 %.2f ms, worst %.1f ms a frame over %d frames; memory %.1f MB at login"
	.. " (%.1f MB over the client), maps add %.1f MB, %.1f MB after the trips",
	p95, worst, #times, atLogin, atLogin - base, withMaps - mapless, atEnd))

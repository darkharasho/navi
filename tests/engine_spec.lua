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
end

local function start()
	client = dofile("tests/client.lua")
	for name in pairs(_G) do globalsBefore[name] = true end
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
		times[#times + 1] = client.frameMs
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

---------------------------------------------------------------- budget, silence and globals
table.sort(times)
local p95, worst = times[math.ceil(#times * 0.95)], times[#times]
check(p95 <= 3, "planning takes " .. p95 .. " ms a frame at the 95th percentile")

local atEnd = memory()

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

print(string.format("engine: planning p95 %.2f ms, worst %.1f ms a frame over %d frames; memory %.1f MB at login"
	.. " (%.1f MB over the client), maps add %.1f MB, %.1f MB after the trips",
	p95, worst, #times, atLogin, atLogin - base, withMaps - mapless, atEnd))

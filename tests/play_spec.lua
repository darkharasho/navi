-- The whole addon: an Alt-click on the map, then a pretend player walking the drawn line over the real maps.
jit.off() -- the game's Lua has no compiler, and the planning budget is timed

local atan2, sqrt, pi, max, min = math.atan2, math.sqrt, math.pi, math.max, math.min

local CANNOT = "I can't draw the line here, follow the map"
local COMBAT = "I'll find the way after this fight"
local INSTRUCTION = "Hold Alt and click a spot on your map, then follow the line."
local RUN = 7 / 60 -- yards a frame
local ELWYNN = 1429
local STORMWIND, GOLDSHIRE = { -8833, 628 }, { -9464, 62 }

local client, Navi, ns, Engine, Trip, Map, Camera
local states, printed, flashes
local say = print

local function is(got, want, message)
	if got ~= want then
		error((message or "") .. " wanted " .. tostring(want) .. ", got " .. tostring(got), 2)
	end
end

local failures = {}
local function case(name, fn)
	local ok, problem = pcall(fn)
	print = say
	if not ok then
		failures[#failures + 1] = name
		say("FAIL " .. name .. ": " .. tostring(problem))
	else
		say("ok   " .. name)
	end
end

---------------------------------------------------------------- the game
local function start()
	client = dofile("tests/client.lua")
	OpenMapAPI, Questie = nil, nil
	Navi = client.login()
	ns, Engine, Trip, Map, Camera = NaviPathData.ns, Navi.Engine, Navi.Trip, Navi.Map, Navi.Camera
	client.useZones(ns.Zones)
	client.player.map, client.player.x, client.player.y = 0, STORMWIND[1], STORMWIND[2]
	client.player.facing, client.camera.yaw = 4, 4
	states, printed, flashes = {}, {}, {}
	Trip.OnChange(function(s) states[#states + 1] = s.state end)
	local flash = Navi.Prompt.Flash
	Navi.Prompt.Flash = function(text, seconds)
		flashes[#flashes + 1] = text
		return flash(text, seconds)
	end
	print = function(text) printed[#printed + 1] = text end
end

local function run(seconds)
	for _ = 1, math.floor(seconds * 60 + 0.5) do client.step(1) end
end

local function altClick(x, y)
	local zone = ns.Zones[ELWYNN]
	client.openMap(ELWYNN)
	client.point((zone.maxY - y) / (zone.maxY - zone.minY), (zone.maxX - x) / (zone.maxX - zone.minX))
	client.keys.alt = true
	client.click()
	client.keys.alt = false
	client.closeMap()
end

local function prompt()
	for _, frame in ipairs(client.frames) do
		local strings = frame.strings
		if strings and strings[1].font == "GameFontNormalLarge" then
			if frame:IsShown() then return strings[1].text end
			return
		end
	end
end

local function lineFrame()
	for _, frame in ipairs(client.frames) do
		if frame.parent == Camera.overlay then return frame end
	end
end

local function quads()
	if not Camera.overlay:IsShown() then return 0 end
	local n = 0
	for _, t in ipairs(lineFrame().textures or {}) do
		if t.shown then n = n + 1 end
	end
	return n
end

local function updating()
	local n = 0
	for _, frame in ipairs(client.frames) do
		if frame.scripts.OnUpdate and frame:IsVisible() then n = n + 1 end
	end
	return n
end

---------------------------------------------------------------- the walker
local function nearestSegment(path)
	local p, best, least = client.player, 1, math.huge
	for i = 1, #path - 1 do
		local a, b = path[i], path[i + 1]
		local dx, dy = b.x - a.x, b.y - a.y
		local span = dx * dx + dy * dy
		local t = span > 0 and max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / span)) or 0
		local d = sqrt((p.x - a.x - t * dx) ^ 2 + (p.y - a.y - t * dy) ^ 2)
		if d < least then best, least = i, d end
	end
	return best, least
end

local followed, heading
-- runs one frame along the drawn path, the camera swinging round behind
local function stride()
	local path = Trip.Snapshot().path
	if path then
		local p = client.player
		if followed ~= path then
			followed = path
			heading = nearestSegment(path) + 1
		end
		local left = RUN
		while left > 0 and path[heading] do
			local q = path[heading]
			local dx, dy = q.x - p.x, q.y - p.y
			local d = sqrt(dx * dx + dy * dy)
			if d > 1e-6 then
				local turn = (atan2(dy, dx) - client.camera.yaw + pi) % (2 * pi) - pi
				client.camera.yaw = client.camera.yaw + max(-0.05, min(0.05, turn))
				p.facing = client.camera.yaw
			end
			if d <= left then
				p.x, p.y, left, heading = q.x, q.y, left - d, heading + 1
			else
				p.x, p.y, left = p.x + dx / d * left, p.y + dy / d * left, 0
			end
		end
	end
	client.mouse.right = true
	client.step(1)
end

local function walk(seconds)
	for _ = 1, math.floor(seconds * 60 + 0.5) do stride() end
end

-- walks until the line is drawn and the walker is on the open road
local function setOff(yards)
	altClick(GOLDSHIRE[1], GOLDSHIRE[2])
	followed = nil
	for _ = 1, 1200 do
		if Trip.Snapshot().path and quads() > 0 then break end
		client.step(1)
	end
	assert(quads() > 0, "no line: " .. Trip.Snapshot().state .. " " .. Camera.status)
	walk((yards or 100) / 7)
	assert(quads() > 0, "no line on the way: " .. Camera.status)
end

-- the player's own waypoint, which has to be there again afterwards
local function ownWaypoint()
	C_Map.SetUserWaypoint(UiMapPoint.CreateFromCoordinates(ELWYNN, 0.21, 0.34))
	C_SuperTrack.SetSuperTrackedUserWaypoint(true)
end

local function restored()
	local point = C_Map.GetUserWaypoint()
	assert(point, "the player's waypoint is gone")
	is(point.uiMapID, ELWYNN)
	assert(math.abs(point.position.x - 0.21) < 1e-9 and math.abs(point.position.y - 0.34) < 1e-9,
		"not the player's waypoint: " .. point.position.x .. " " .. point.position.y)
	is(client.tracked, true, "tracked:")
end

-- moves the player sideways from the path
local function sidestep(yards)
	local path = Trip.Snapshot().path
	local i = nearestSegment(path)
	local a, b = path[i], path[i + 1]
	local dx, dy = b.x - a.x, b.y - a.y
	local d = sqrt(dx * dx + dy * dy)
	client.player.x, client.player.y = client.player.x - dy / d * yards, client.player.y + dx / d * yards
end

---------------------------------------------------------------- the cases
case("idle: no OnUpdate on any frame, and the walking maps are not loaded", function()
	start()
	run(10)
	is(updating(), 0, "frames updating:")
	is(C_AddOns.IsAddOnLoaded("Navi_Maps"), false, "Navi_Maps:")
	is(client.waypoint, nil)
end)

case("Alt-click Goldshire from Stormwind: walked to the end, and everything put back", function()
	start()
	ownWaypoint()
	local arrived
	Trip.OnChange(function(s)
		if s.state == "arrived" then
			local goal = s.goal
			arrived = sqrt((client.player.x - goal.x) ^ 2 + (client.player.y - goal.y) ^ 2)
		end
	end)
	altClick(GOLDSHIRE[1], GOLDSHIRE[2])
	is(Trip.Active(), true)
	is(C_AddOns.IsAddOnLoaded("Navi_Maps"), true, "Navi_Maps:")
	followed = nil
	local drawn, frames, alpha = 0, 0, 1
	for _ = 1, 400 * 60 do
		stride()
		if arrived then break end
		if Trip.Snapshot().path then
			frames = frames + 1
			if quads() > 0 then drawn = drawn + 1 end
		end
	end
	assert(arrived, "never arrived: " .. Trip.Snapshot().state .. " " .. client.player.x .. " " .. client.player.y)
	assert(arrived <= 8, "arrived " .. arrived .. " yd out")
	assert(drawn / frames > 0.95, "line drawn in " .. drawn .. " of " .. frames)
	assert(#states > 0 and states[1] == "planning" or states[1] == "walking", states[1])
	walk(0.3)
	alpha = lineFrame().alpha
	assert(quads() > 0 and alpha > 0.2 and alpha < 0.8, "not fading: " .. quads() .. " quads at " .. alpha)
	walk(0.6)
	is(quads(), 0, "quads left:")
	client.openMap(ELWYNN)
	is(Map.marker:IsShown(), false, "marker:")
	client.closeMap()
	restored()
	is(updating(), 0, "frames updating:")

	local report = NaviDB.report
	is(report.result, "arrived")
	is(report.legs, "walk")
	assert(report.frames > 1000, "frames " .. report.frames)
	assert(report.solved > 0.95 and report.solved <= 1, "solved " .. report.solved)
	assert(report.drawMs > 0 and report.planMs > 0, "times " .. report.drawMs .. " " .. report.planMs)
	assert(report.seconds > 60, "seconds " .. report.seconds)
	for key, value in pairs(report) do
		assert(type(value) == "number" or type(value) == "string" and #value < 200, key)
	end
	is(NaviDB.errors and #NaviDB.errors or 0, 0, NaviDB.errors and NaviDB.errors[1])
end)

case("20 yd off the route: a new route within 3 s, the old line drawn until then", function()
	start()
	setOff(250)
	local revision = Trip.Snapshot().revision
	sidestep(20)
	local took
	for frame = 1, 180 do
		client.step(1)
		assert(quads() > 0, "no line at frame " .. frame)
		local s = Trip.Snapshot()
		if s.revision ~= revision and s.path and select(2, nearestSegment(s.path)) < 5 then
			took = frame / 60
			break
		end
	end
	assert(took, "no new route in 3 s")
	say(string.format("     new route after %.2f s", took))
	walk(3)
	assert(quads() > 0, "no line after")
end)

case("16 yd off for a moment does not blank the line", function()
	start()
	setOff(250)
	local revision = Trip.Snapshot().revision
	local x, y = client.player.x, client.player.y
	sidestep(16)
	for frame = 1, 30 do
		client.step(1)
		assert(quads() > 0, "no line at frame " .. frame)
	end
	client.player.x, client.player.y = x, y
	for frame = 1, 240 do
		client.step(1)
		assert(quads() > 0, "no line back at frame " .. frame)
	end
	is(Trip.Snapshot().revision, revision, "planned again:")
end)

case("/navi cancels a trip, and says how when there is none", function()
	start()
	is(SLASH_NAVI1, "/navi")
	SlashCmdList.NAVI("")
	is(printed[1], INSTRUCTION)
	ownWaypoint()
	setOff()
	SlashCmdList.NAVI("")
	is(#printed, 1, "printed while cancelling:")
	is(Trip.Active(), false)
	run(1)
	is(quads(), 0)
	is(updating(), 0, "frames updating:")
	restored()
	is(NaviDB.report.result, "cancelled")
	SlashCmdList.NAVI("")
	is(printed[2], INSTRUCTION)
end)

case("Alt-click on the marker cancels, and another replaces the trip", function()
	start()
	ownWaypoint()
	setOff()
	altClick(-9250, 80)
	run(2)
	is(Trip.Active(), true)
	is(NaviDB.report.result, "walking")
	Trip.Cancel()
	run(1)
	restored()
end)

case("a click in combat waits for the end of the fight", function()
	start()
	client.combat = true
	altClick(GOLDSHIRE[1], GOLDSHIRE[2])
	is(prompt(), COMBAT)
	run(8)
	is(prompt(), COMBAT)
	is(Trip.Active(), true)
	is(quads(), 0, "a line in combat:")
	is(C_AddOns.IsAddOnLoaded("Navi_Maps"), false, "Navi_Maps:")
	client.combat = false
	client.fire("PLAYER_REGEN_ENABLED")
	run(10)
	is(C_AddOns.IsAddOnLoaded("Navi_Maps"), true, "Navi_Maps:")
	assert(Trip.Snapshot().path and quads() > 0, "no line: " .. Trip.Snapshot().state .. " " .. Camera.status)
	assert(prompt() ~= COMBAT, "still waiting")
end)

local function hide(how)
	if how == "lost" then
		client.markerHidden = true
		client.step(1)
	else
		-- another addon takes the waypoint every frame
		C_Map.SetUserWaypoint(UiMapPoint.CreateFromCoordinates(ELWYNN, 0.5, 0.5))
		client.step(1)
	end
end

for _, how in ipairs({ "lost", "blocked" }) do
	case("camera " .. how .. " for 5 s: said once a trip", function()
		start()
		setOff()
		local function spell(seconds)
			for _ = 1, seconds * 60 do hide(how) end
		end
		spell(4)
		is(Camera.status, how)
		is(#flashes, 0, "said too soon:")
		spell(2)
		is(#flashes, 1, "flashes:")
		is(flashes[1], CANNOT)
		is(prompt(), CANNOT)
		spell(6)
		client.markerHidden = false
		run(8)
		is(Camera.status, "ok")
		spell(10)
		is(#flashes, 1, "again in the same trip:")
		client.markerHidden = false
		run(8)
		Trip.Cancel()
		setOff()
		spell(8)
		is(#flashes, 2, "the next trip:")
	end)
end

case("the cannot-draw words from the trip are not flashed over", function()
	start()
	setOff()
	local status, plan = Engine.Status, Engine.Plan
	Engine.Status = function() return false end
	Engine.Plan = function()
		local p, i = plan()
		return { legs = { { mode = "walk", from = p.legs[i].from, to = p.legs[i].to } } }, 1
	end
	run(5)
	is(prompt(), CANNOT)
	client.markerHidden = true
	run(8)
	is(#flashes, 0, "flashes:")
	Engine.Status, Engine.Plan = status, plan
end)

local BROKEN = {
	{ "the camera", function() return Camera, "Update" end },
	{ "the line", function() return Navi.Line, "Draw" end },
	{ "the text", function() return Navi.Prompt, "Hide" end },
	{ "the trip's look at the engine", function() return Engine, "Plan" end },
	{ "the map", function() return Engine, "Project" end, true },
}

for _, broken in ipairs(BROKEN) do
	case("an error in " .. broken[1] .. ": recorded, trip cancelled, waypoint back, once", function()
		start()
		ownWaypoint()
		setOff()
		if broken[3] then client.openMap(ELWYNN) end
		local part, name = broken[2]()
		local real, calls = part[name], 0
		part[name] = function()
			calls = calls + 1
			error("broke " .. broken[1])
		end
		local handled, handler = 0, geterrorhandler
		geterrorhandler = function() return function() handled = handled + 1 end end
		-- a new leg of the same trip, so that every part has something to do
		if broken[1] == "the text" then SlashCmdList.NAVI("") end
		-- the map redraws only when something has changed
		if broken[3] then client.zoom(2) end
		run(5)
		geterrorhandler, part[name] = handler, real
		is(Trip.Active(), false)
		assert(calls >= 1 and calls <= 4, "called " .. calls .. " times")
		is(handled, 0, "sent to the game's error window:")
		local found = 0
		for _, message in ipairs(NaviDB.errors or {}) do
			if message:find("broke " .. broken[1], 1, true) then found = found + 1 end
		end
		assert(found >= 1 and found <= 2, "recorded " .. found .. " times")
		client.closeMap()
		restored()
		is(quads(), 0)
		is(updating(), 0, "frames updating:")
		-- and the next trip works
		setOff()
	end)
end

case("an error while starting is recorded and the waypoint kept", function()
	start()
	ownWaypoint()
	local go, handler = Engine.Go, geterrorhandler
	geterrorhandler = function() return function() end end
	Engine.Go = function() error("no start") end
	altClick(GOLDSHIRE[1], GOLDSHIRE[2])
	Engine.Go, geterrorhandler = go, handler
	run(7)
	assert((NaviDB.errors[1] or ""):find("no start", 1, true), NaviDB.errors[1])
	restored()
	is(updating(), 0, "frames updating:")
end)

case("the engine's caught errors are recorded, the last 20 kept", function()
	start()
	NaviDB.errors = { "from last time" }
	setOff()
	for i = 1, 25 do Engine.errors[#Engine.errors + 1] = "engine " .. i end
	run(1)
	is(#NaviDB.errors, 20)
	is(NaviDB.errors[1], "engine 6")
	is(NaviDB.errors[20], "engine 25")
	is(Trip.Active(), true, "an error the engine caught ends nothing:")
end)

assert(#failures == 0, #failures .. " cases failed")

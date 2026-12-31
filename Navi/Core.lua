-- Connects the parts: a trip starts the camera and draws the line, and everything is put back when it ends.
local _, Navi = ...

local Engine, Trip, Prompt, Line, Camera, Map = Navi.Engine, Navi.Trip, Navi.Prompt, Navi.Line, Navi.Camera, Navi.Map
local Flights, Marker, Air = Navi.Flights, Navi.Marker, Navi.Air

local INSTRUCTION = "Hold Alt and click a spot on your map, then follow the line."
local NOT_STARTED = "Navi couldn't start. Type /reload to try again."
local CANNOT = "I can't draw the line here, follow the map"
local CANNOT_AFTER, CANNOT_FOR = 5, 5 -- seconds the camera fails before saying so, and the words stay
local STRAY, STRAYED_FOR, REPLAN_APART = 15, 1, 3 -- yards off the line, and seconds
local ERRORS_KEPT, MESSAGE_LENGTH = 20, 300

local driver = CreateFrame("Frame")
local running, fading, failing
local paused -- dead or in a dungeon: everything is hidden and the waypoint given back
local goal -- of the trip being driven
local applied -- revision of the path the line has
local report -- of the trip under way; it lives in NaviDB, so a reload keeps it
local began, frames, solved, planned, settled
local undrawn, said, strayed, replanned = 0, false, 0, nil
local copied = 0 -- the engine's errors already recorded

---------------------------------------------------------------- what is recorded
local function Record(message)
	if type(NaviDB) ~= "table" then NaviDB = {} end
	if type(NaviDB.errors) ~= "table" then NaviDB.errors = {} end
	local errors = NaviDB.errors
	message = tostring(message):sub(1, MESSAGE_LENGTH)
	if errors[#errors] == message then return end
	errors[#errors + 1] = message
	while #errors > ERRORS_KEPT do table.remove(errors, 1) end
end
Navi.Record = Record

local function CopyEngineErrors()
	while copied < #Engine.errors do
		copied = copied + 1
		Record(Engine.errors[copied])
	end
end

local function Done(result)
	if not report then return end
	report.result, report.seconds = result, math.floor(GetTime() - began + 0.5)
	report = nil
end

local function ToBody() return goal ~= nil and goal.corpse == true end

local function Legs()
	if not report or settled or ToBody() then return end
	local plan = Engine.Plan()
	if not plan then return end
	local modes = {}
	for i, leg in ipairs(plan.legs) do modes[i] = leg.mode end
	report.legs = table.concat(modes, " "):sub(1, 100)
	settled = not Engine.Status()
end

local function Round(value, places)
	local k = 10 ^ places
	return math.floor(value * k + 0.5) / k
end

-- The seconds the line to a body was drawn, and those it was not by what kept it away: one of combat, nomarker, invalid,
-- away, height, unsolved and line. In carried, those drawn from a camera that was not read but carried on, by why.
-- For the reports of a line that is on the maps and not on the screen.
local spent, carrying = {}, {} -- the same, not rounded

local function Whole(map, x, y) return { map = map, x = Round(x, 0), y = Round(y, 0) } end

-- the record goes on for the same body, through a reload too
local function Reasons(to, was)
	local why, body = type(was) == "table" and was.why, Whole(to.map, to.x, to.y)
	local old = type(why) == "table" and why.body
	if not (type(old) == "table" and old.map == body.map and old.x == body.x and old.y == body.y) then why = {} end
	why.body = body
	if type(why.carried) ~= "table" then why.carried = nil end
	wipe(spent)
	wipe(carrying)
	return why
end

local function Add(sums, record, reason, dt)
	if not sums[reason] then sums[reason] = type(record[reason]) == "number" and record[reason] or 0 end
	sums[reason] = sums[reason] + dt
	record[reason] = Round(sums[reason], 1)
end

-- The height the marker is read by, where it came from and how near it stays unsure; and, at a few moments spread over
-- the walk, the game's own distance to the body beside the flat one: told true rather than flat, it would give the height.
local MOMENTS = 5
local FROM = { died = 1, floor = 2, terrain = 3, between = 4 } -- numbers: the record holds no words
local function Tell(why)
	if goal.from and goal.height then
		why.z, why.from, why.unsure = Round(goal.height, 1), FROM[goal.from], Round(goal.unsure, 0)
	end
	if Camera.Marker() ~= "corpse" or not C_Navigation.GetDistance then return end
	local map, x, y = Camera.Player()
	if map ~= goal.map then return end
	local flat = math.sqrt((x - goal.x) ^ 2 + (y - goal.y) ^ 2)
	local far = type(why.far) == "table" and why.far or nil
	local n, first = far and #far or 0, far and far[1] and tonumber(far[1].flat)
	if n >= MOMENTS or first and flat > first * (1 - n / MOMENTS) then return end
	local told = C_Navigation.GetDistance()
	if not (told ~= nil and (not canaccessvalue or canaccessvalue(told)) and type(told) == "number" and told > 0) then return end
	far = far or {}
	far[#far + 1] = { flat = Round(flat, 1), told = Round(told, 1) }
	why.far = far
end

local function Explain(s, dt, usable)
	local why = report and report.why
	if not (why and s.path) then return end
	local unread, kind, state, carried = Camera.Unread()
	local reason = unread
	if Camera.overlay:GetAlpha() == 0 then
		reason = "combat"
	elseif usable and not Line.empty then
		reason = "drawn"
		if carried then
			why.carried = why.carried or {}
			Add(carrying, why.carried, unread, dt)
		end
	elseif carried or not unread then
		reason = "line"
	end
	Add(spent, why, reason, dt)
	why.kind, why.state = kind, state or why.state
	if unread == "height" and goal.distance then
		why.unsure, why.distance = Round(goal.unsure, 0), Round(goal.distance, 0)
	end
	Tell(why)
	if type(why.ghost) ~= "table" then
		local map, x, y = Camera.Player()
		if x then why.ghost = Whole(map, x, y) end
	end
end
local Why = Navi.Extra("why")
local Looking = Navi.Extra("look")

---------------------------------------------------------------- ending
local function Try(label, fn, ...)
	local ok, problem = pcall(fn, ...)
	if not ok then pcall(Record, label .. ": " .. tostring(problem)) end
end

local Pin = Navi.Extra("minimap", Navi.Minimap.Uncover)

-- takes everything down and gives the waypoint back; each step runs whatever became of the others
local function Stop(result)
	Done(result)
	running, fading, paused, goal, applied = false, false, false, nil, nil
	driver:SetScript("OnUpdate", nil)
	Try("line", Line.SetPath)
	Try("marker", Marker.Hide)
	Try("camera", Camera.Stop)
	Pin(Navi.Minimap.Cover)
	Try("text", Prompt.Unflash, CANNOT)
	CopyEngineErrors()
end

local Sign = Navi.Extra("sign", Marker.Hide)
local Reminder = Navi.Extra("reminder")

-- An error in what a trip cannot do without ends it, once: nothing that failed is left running to fail again.
function Navi.Fail(label, problem)
	pcall(Record, label .. ": " .. tostring(problem))
	if failing then return end
	failing = true
	print(Trip.ENDED_BADLY)
	Done("error")
	Try("corpse", Navi.Corpse.Dismiss)
	Try("trip", Trip.Cancel)
	Stop("error")
	Try("text", Prompt.Hide)
	failing = false
end

---------------------------------------------------------------- every frame of a trip
-- the yards the player is off the line, when it can be drawn
local function DrawLine(s, usable)
	-- the new path goes in here, so that no frame is left between the old line and the new
	if not fading and s.revision ~= applied then
		Line.SetPath(s.path, s.revision)
		applied = s.revision
	end
	if usable then
		local map, x, y = Camera.Player()
		if x then
			-- how high one glides nobody knows, so nothing on the ground can be drawn until they are down
			local now = GetTime()
			local gliding = Air.Gliding(map, x, y, now)
			local walk = Engine.Feet(map, x, y)
			local off = Line.Draw(x, y, walk, now, gliding)
			if gliding then
				Sign(Marker.Hide)
			else
				Sign(Marker.Draw, map, x, y, walk, off ~= nil, fading)
			end
			return off
		end
	end
	Line.Hide()
	Sign(Marker.Hide)
end

local function Watch(s, dt, off)
	local status = Camera.status
	if s.path and not fading and (status == "blocked" or status == "lost") then
		undrawn = undrawn + dt
		if undrawn >= CANNOT_AFTER and not said then
			said = true
			Prompt.Flash(CANNOT, CANNOT_FOR)
		end
	else
		undrawn = 0
	end
	-- the engine looks for a walk left behind only every few seconds; Corpse.lua sees to its own
	if off and not ToBody() and off > STRAY and s.path and not fading and not InCombatLockdown() then
		strayed = strayed + dt
		local now = GetTime()
		if strayed >= STRAYED_FOR and (not replanned or now - replanned >= REPLAN_APART) then
			replanned = now
			Engine.Replan()
		end
	else
		strayed = 0
	end
end

local SLOW = 5 -- ms of planning in a frame that are more than there should be
local held, was = 0, nil -- MB of memory, and the path, at the last frame
local since = 0 -- frames since the longest one: what it planned is drawn in the next
local function Measure(s, usable, drawing)
	local planning = Engine.PlanningTime()
	local spent = planning - planned
	planned = planning
	local piece, kind = Engine.LongestPiece()
	local memory = collectgarbage("count") / 1024
	local freed = held - memory
	held = memory
	local moved = s.path ~= was
	was = s.path
	if not report then return end
	-- what the longest frame was: one piece that did not pause, or the collector, which gives memory back
	if spent > SLOW and spent > report.planMs then
		local map, x, y = Engine.Position()
		report.slow = ("piece %.1f %s, freed %.1f of %.0f MB, after %.0f s, at %s %.0f %.0f"):format(piece, kind or "?", freed,
			memory + freed, GetTime() - began, tostring(map), x or 0, y or 0)
		since = 0
	end
	since = since + 1
	if moved and report.slow and since <= 3 and not report.slow:find("changed", 1, true) then
		report.slow = report.slow .. ", the line changed"
	end
	report.planMs = math.max(report.planMs, Round(spent, 2))
	report.drawMs = math.max(report.drawMs, Round(drawing, 2))
	if ToBody() then report.marker = Camera.Marker() end
	if s.path then
		frames = frames + 1
		if usable then solved = solved + 1 end
		report.frames, report.solved = frames, Round(solved / frames, 3)
	end
end

local function Keep(s, dt, off, usable, drawing)
	CopyEngineErrors()
	Watch(s, dt, off)
	if not ToBody() then Reminder(Flights.Remind) end
	Measure(s, usable, drawing)
	if ToBody() then Why(Explain, s, dt, usable) end
	Looking(Navi.Look.Frame)
end

local function Frame(_, dt)
	local s = Trip.Snapshot()
	local start = debugprofilestop()
	local ok, usable = pcall(Camera.Update, dt)
	if not ok then return Navi.Fail("camera", usable) end
	local off
	ok, off = pcall(DrawLine, s, usable)
	if not ok then return Navi.Fail("line", off) end
	-- after the camera, which may have moved the pin in this frame
	Pin(Navi.Minimap.Cover)
	local problem
	ok, problem = pcall(Keep, s, dt, off, usable, debugprofilestop() - start)
	if not ok then Navi.Fail("trip", problem) end
end

---------------------------------------------------------------- the trip
local function Begin(to)
	Done("replaced")
	if fading then
		fading = false
		Line.SetPath()
	end
	Sign(Marker.Hide)
	Prompt.Unflash(CANNOT)
	goal, applied, paused = to, nil, false
	undrawn, said, strayed, replanned = 0, false, 0, nil
	began, frames, solved, planned, settled = GetTime(), 0, 0, Engine.PlanningTime(), false
	if type(NaviDB) ~= "table" then NaviDB = {} end
	report = { result = "walking", legs = "", seconds = 0, frames = 0, solved = 0, planMs = 0, drawMs = 0 }
	-- the walk to a body has its own, which the trip after it leaves standing
	if to.corpse then report.why = Reasons(to, NaviDB.corpse) end
	NaviDB[to.corpse and "corpse" or "report"] = report
	Line.sure = false -- the floor the feet are on is a guess again
	Camera.Start()
	Camera.Corpse(to.corpse and to or nil)
	running = true
	driver:SetScript("OnUpdate", Frame)
end

-- While dead and not yet on the way back to the body, or in a dungeon, the camera stops altogether.
local function Pause()
	paused = true
	driver:SetScript("OnUpdate", nil)
	Line.SetPath()
	Sign(Marker.Hide)
	Camera.Stop()
	Pin(Navi.Minimap.Cover)
end

local function Resume()
	paused, applied = false, nil
	undrawn, strayed, replanned, planned = 0, 0, nil, Engine.PlanningTime()
	Camera.Start()
	driver:SetScript("OnUpdate", Frame)
end

local function Faded()
	if fading then Stop("arrived") end
end

local ENDED = { idle = true, arrived = true, failed = true }

local function Changed(s)
	if s.text then Prompt.Show(s.text, s.sub, s.info) else Prompt.Hide() end
	if s.text == CANNOT then said = true end
	if not ENDED[s.state] then
		if not running or s.goal ~= goal then Begin(s.goal) end
		if s.state == "paused" then
			if not paused then Pause() end
		elseif paused then
			Resume()
		end
		Legs()
	elseif s.state == "arrived" then
		if running then
			Done("arrived")
			fading = true
			Line.FadeOut(Faded)
		end
	elseif s.state == "failed" then
		Stop("failed")
	elseif running and not fading then
		-- idle follows arrival at once, while the line is still fading
		Stop("cancelled")
	end
end

Trip.OnChange(function(s)
	local ok, problem = pcall(Changed, s)
	if not ok then Navi.Fail("trip", problem) end
end)

---------------------------------------------------------------- the player
SLASH_NAVI1 = "/navi"
SlashCmdList.NAVI = function(message)
	if (message or ""):lower():match("^%s*settings%s*$") then return Navi.Settings.Open() end
	local ran, place = pcall(function() return Navi.Coords.Go(message or "") end)
	if not ran then return Navi.Fail("coordinates", place) end
	if place then return end
	if Navi.Corpse.Dismiss() then return end
	if not Trip.Active() then return print(INSTRUCTION) end
	local ok, problem = pcall(function()
		if not Navi.Quests.Cancel() then Trip.Cancel() end
	end)
	if not ok then Navi.Fail("cancel", problem) end
end

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_LOGIN")
events:RegisterEvent("PLAYER_ENTERING_WORLD")
events:RegisterEvent("PLAYER_LOGOUT")
events:SetScript("OnEvent", function(_, event)
	if event == "PLAYER_LOGOUT" then
		-- the waypoint set now is ours, and would be taken for the player's after a reload
		if type(NaviCharDB) ~= "table" then NaviCharDB = {} end
		NaviCharDB.waypoint = Camera.Saved()
		-- with no trip yet, what was kept is still waiting for the engine to bring its trip back
		if Trip.Active() then NaviCharDB.ride = Trip.Saved() end
		return CopyEngineErrors()
	end
	if type(NaviDB) ~= "table" then NaviDB = {} end
	if type(NaviCharDB) ~= "table" then NaviCharDB = {} end
	if event == "PLAYER_ENTERING_WORLD" then
		-- before any trip starts the camera again, which would save what it finds
		local saved = NaviCharDB.waypoint
		NaviCharDB.waypoint = nil
		Try("waypoint", Camera.Restore, saved)
		return
	end
	Try("flights", Flights.Import)
	local ok, problem = pcall(Map.Init)
	if not ok then
		Record("map: " .. tostring(problem))
		print(NOT_STARTED)
	end
end)

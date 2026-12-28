-- The trip as the views see it: one snapshot of what the engine is doing and the words for anything the player has
-- to do besides walking.
local _, Navi = ...

local Engine = Navi.Engine

local NEAR = 40 -- yards from a dock or flight master where its instruction shows
local TICK = 1 -- seconds between looks of our own, for what the engine does not report
local PATIENCE = 1 -- seconds of searching with nothing to show before saying so
local FAILED_FOR = 5
local HEARTHSTONE = 6948

local Trip = {}
Navi.Trip = Trip

local listeners = {}
local shown = { state = "idle", revision = 0 }
local drawn -- a copy of the path's points, to tell a new path from the same one
local active, goal, ticker, queued, starting
local searching -- set while there is nothing to draw yet
local trips = 0 -- so that a timer left by an earlier trip does nothing

function Trip.OnChange(fn)
	listeners[#listeners + 1] = fn
end

function Trip.Active()
	return active == true
end

function Trip.Snapshot()
	return shown
end

local function Usable(v) return v ~= nil and (not canaccessvalue or canaccessvalue(v)) end

local function Same(points)
	if not (points and drawn) then return points == drawn end
	if #points ~= #drawn then return false end
	for i, p in ipairs(points) do
		local d = drawn[i]
		if p.x ~= d.x or p.y ~= d.y or p.z ~= d.z or p.map ~= d.map then return false end
	end
	return true
end

local function Publish(state, path, text, sub)
	local revision = shown.revision
	if Same(path) then
		path = shown.path
	else
		revision = revision + 1
		drawn = nil
		if path then
			drawn = {}
			for i, p in ipairs(path) do drawn[i] = { map = p.map, x = p.x, y = p.y, z = p.z } end
		end
	end
	if state == shown.state and revision == shown.revision and text == shown.text and sub == shown.sub
		and goal == shown.goal then
		return
	end
	shown = { state = state, path = path, revision = revision, goal = goal, text = text, sub = sub }
	for _, fn in ipairs(listeners) do fn(shown) end
end

local function Idle()
	goal = nil
	Publish("idle")
end

local function Stop()
	active, starting, searching = false, false, nil
	trips = trips + 1
	if ticker then ticker:Cancel() end
	ticker = nil
end

-- the trip is over; `state` is said, and gives way to idle after `seconds`
local function Finish(state, text, seconds)
	Stop()
	local trip = trips
	Publish(state, nil, text)
	C_Timer.After(seconds, function()
		if trip == trips then Idle() end
	end)
end

local function Paused()
	local dead, instance = UnitIsDeadOrGhost("player"), IsInInstance()
	return (Usable(dead) and dead) or (Usable(instance) and instance)
end

local function Near(point)
	local map, x, y = Engine.Position()
	return map == point.map and (x - point.x) ^ 2 + (y - point.y) ^ 2 <= NEAR ^ 2
end

local function Riding(leg)
	if leg.mode == "flight" then
		local flying = UnitOnTaxi("player")
		return Usable(flying) and flying
	end
	return leg.route ~= nil and (leg.aboard or Engine.Riding() == leg.route)
end

local function Wait(seconds)
	if seconds < 45 then return "leaves in under a minute" end
	return ("leaves in about %d min"):format(math.floor(seconds / 60 + 0.5))
end

-- what to do to get onto a leg that is not walked
local function Instruction(leg)
	local mode = leg.mode
	if mode == "flight" then
		return "Right-click the flight master", "flying to " .. Engine.PlaceName(leg)
	elseif mode == "teleport" then
		if leg.teleport.item == HEARTHSTONE then return "Use your Hearthstone" end
		return Engine.TeleportAction(leg)
	elseif mode == "portal" then
		return "Use the portal to " .. Engine.PlaceName(leg)
	elseif mode == "passage" then
		return "Go through to " .. Engine.PlaceName(leg)
	end
	local text = mode == "lift" and "Take the lift" or ("Take the %s to %s"):format(mode, Engine.PlaceName(leg))
	-- away from the stop you may be aboard already, and the next departure is not yours
	local departs = Near(leg.from) and Engine.Departs(leg)
	return text, departs and Wait(departs) or nil
end

local function Drawable(leg)
	return leg.measured and not leg.walkPlaceholder and leg.walkPoints and #leg.walkPoints > 1
end

local function Look()
	if Paused() then return "paused" end
	local plan, index = Engine.Plan()
	local busy, problem = Engine.Status()
	local leg = plan and plan.legs[index]
	if not leg then
		if problem then return "failed" end
		-- the path being replaced stays until its replacement can be drawn
		if shown.path then return "walking", shown.path end
		return "planning"
	end
	if leg.mode ~= "walk" then
		if Riding(leg) then
			local text
			if leg.mode == "flight" then
				text = "Flying to " .. Engine.PlaceName(leg)
			elseif leg.mode == "boat" then
				text = "Sailing to " .. Engine.PlaceName(leg)
			end
			return "riding", nil, text
		end
		return "waiting", nil, Instruction(leg)
	end
	local path
	if Drawable(leg) then
		path = leg.walkPoints
	elseif busy then
		path = shown.path
	end
	local ride = plan.legs[index + 1]
	if ride and ride.mode ~= "walk" and Near(ride.from) then
		return "waiting", path, Instruction(ride)
	end
	if busy and not path then return "planning" end
	return "walking", path
end

local function Refresh()
	if not active or starting then return end
	local state, path, text, sub = Look()
	if state == "failed" then
		active = false -- so that the engine's own report of this is not taken for another's
		Engine.Clear()
		return Finish("failed", "I can't find a way there", FAILED_FOR)
	end
	if state ~= "planning" then
		searching = nil
	elseif not searching then
		local search = {}
		searching = search
		C_Timer.After(PATIENCE, function()
			if searching == search then
				search.long = true
				Refresh()
			end
		end)
	elseif searching.long then
		text = "Finding the way..."
	end
	Publish(state, path, text, sub)
end

-- The engine reports from inside its own work, some of it halfway through: look once it is done.
local function OnEngine(reason)
	if not active then return end
	if reason == "arrived" then
		Finish("arrived", nil, 0)
	elseif reason == "cleared" then
		Stop()
		Idle()
	elseif not queued then
		queued = true
		C_Timer.After(0, function()
			queued = false
			Refresh()
		end)
	end
end

local listening

function Trip.Start(point)
	if not listening then
		listening = true
		Engine.OnChange(OnEngine)
	end
	starting = true
	Engine.LoadMaps()
	goal, active, searching = point, true, nil
	trips = trips + 1
	ticker = ticker or C_Timer.NewTicker(TICK, Refresh)
	Engine.Go(point) -- arriving on the spot ends the trip before this returns
	starting = false
	Refresh()
end

function Trip.Cancel()
	local was = active
	Stop()
	if was then Engine.Clear() end
	Idle()
end

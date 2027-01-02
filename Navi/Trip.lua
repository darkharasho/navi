-- The trip as the views see it: one snapshot of what the engine is doing and the words for anything the player has
-- to do besides walking.
local _, Navi = ...

local Engine, Ride = Navi.Engine, Navi.Ride
local Usable = Engine.Usable

local NEAR, AWAY = 40, 45 -- yards from a stop where its words appear, and beyond which they go again
local TICK = 1 -- seconds between looks of our own, for what the engine does not report
local PATIENCE = 1 -- seconds of searching with nothing to show before saying so
local FAILED_FOR = 5
local REWORD = 1 -- seconds the words stand before others may replace them in the same state
local LOST_AFTER = 2 -- seconds a walk cannot be drawn, with no search for it, before saying so
local IN_COMBAT = "I'll find the way after this fight"
local HEARTHSTONE = 6948
local TRAM = 369 -- the Deeprun Tram's own map: an instance, but part of the road
local IN_TRAM = { tram = "straight ahead, on the platform", passage = "back up the tunnel" } -- where to look for each
local UNDER_WAY = { flight = "Flying", boat = "Sailing", zeppelin = "Flying", tram = "Riding" }
local SHIPS = { boat = true, zeppelin = true, tram = true } -- transports you wait for at a stop, and walk about on
local DECK = 3 -- yards under a stop that are still its pier or deck

local Trip = { ENDED_BADLY = "Navi: something went wrong, so this trip has ended." }
Navi.Trip = Trip

local listeners = {}
local shown = { state = "idle", revision = 0 }
local drawn -- a copy of the path's points, to tell a new path from the same one
local active, goal, ticker, queued, starting
local searching -- set while there is nothing to draw yet
local named -- the name the trip's place was typed as (/navi deadmines), said while searching
local lost -- set while a walk cannot be drawn
local fighting -- set by a pick made in combat, or by living again in one, until the fight ends
local waited -- you have been dead since the trip was last under way
local stop -- the dock or flight master you came near and have not yet left
local docked -- the boat, zeppelin or tram step whose stop you have reached and not yet left
local held -- set while the words are too new to change
local landing -- set between getting off and planning from there
local body -- the way back to your body, shown in place of all else: goal, path, text
local trips = 0 -- so that a timer left by an earlier trip does nothing

function Trip.OnChange(fn)
	listeners[#listeners + 1] = fn
end

function Trip.Active()
	return active == true
end

-- the destination of the trip under way, the very table it was started with
function Trip.Goal()
	return active and goal or nil
end

function Trip.Snapshot()
	return shown
end

local function Same(points)
	if not (points and drawn) then return points == drawn end
	if #points ~= #drawn then return false end
	for i, p in ipairs(points) do
		local d = drawn[i]
		if p.x ~= d.x or p.y ~= d.y or p.z ~= d.z or p.map ~= d.map then return false end
	end
	return true
end

local queue, telling = {}, false

-- a listener may change the trip: every listener still gets every change, in order
local function Tell(snapshot)
	queue[#queue + 1] = snapshot
	if telling then return end
	telling = true
	while queue[1] do
		local news = table.remove(queue, 1)
		for _, fn in ipairs(listeners) do
			local ok, problem = pcall(fn, news)
			if not ok then geterrorhandler()(problem) end
		end
	end
	telling = false
end

local Refresh

local function SameInfo(a, b)
	if not (a and b) then return a == b end
	local p, q = a.place, b.place
	if a.kind ~= b.kind or a.next ~= b.next then return false end
	-- the same departure, told a second later, differs only by rounding
	if (a.leaves and b.leaves) then
		if math.abs(a.leaves - b.leaves) > 1 then return false end
	elseif a.leaves ~= b.leaves then
		return false
	end
	if not (p and q) then return p == q end
	return p.map == q.map and p.x == q.x and p.y == q.y
end

local function Publish(state, path, text, sub, info)
	local goal = goal
	if body then
		goal, state, path, text, sub, info = body.goal, "walking", body.path, body.text, nil, nil
	elseif held and state == shown.state and goal == shown.goal then
		text, sub, info = shown.text, shown.sub, shown.info
	end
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
		and goal == shown.goal and SameInfo(info, shown.info) then
		return
	end
	if text ~= shown.text or sub ~= shown.sub then
		local words = {}
		held = words
		C_Timer.After(REWORD, function()
			if held == words then
				held = nil
				Refresh()
			end
		end)
	end
	shown = { state = state, path = path, revision = revision, goal = goal, text = text, sub = sub, info = info }
	Tell(shown)
end

local function Idle()
	goal = nil
	Publish("idle")
end

local function Stop()
	active, starting, searching, lost, stop, fighting, landing = false, false, nil, nil, nil, nil, nil
	docked = nil
	Ride.Reset()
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

-- A goal marked `quiet` ends without the words when no way is found: they have been said from there already.
local function NoWay()
	return Finish("failed", not (goal and goal.quiet) and "I can't find a way there" or nil, FAILED_FOR)
end

local function Paused()
	return Engine.Down() or Engine.Inside()
end

local function Near(point)
	local map, x, y = Engine.Position()
	local same = stop and stop.map == point.map and stop.x == point.x and stop.y == point.y
	local near = map == point.map and (x - point.x) ^ 2 + (y - point.y) ^ 2 <= (same and AWAY or NEAR) ^ 2
	if near then
		stop = point
	elseif same then
		stop = nil
	end
	return near
end

local function Within(point, yards)
	local map, x, y = Engine.Position()
	return map == point.map and (x - point.x) ^ 2 + (y - point.y) ^ 2 <= yards ^ 2
end

-- a walk to the stop that swims, or sets out on its deck and drops off it: from aboard, that is no way to it
local function Overboard(path, from)
	if Engine.Swims(path) then return true end
	if not (from.z and path[1].z and path[1].z >= from.z - DECK) then return false end
	for _, p in ipairs(path) do
		if p.z and p.z < from.z - DECK then return true end
	end
	return false
end

local function Wait(seconds)
	if seconds < 45 then return "leaves in under a minute" end
	return ("leaves in about %d min"):format(math.floor(seconds / 60 + 0.5))
end

Trip.Wait = Wait

-- the walk that leads to a leg of the plan
local function WalkTo(plan, leg)
	for i, other in ipairs(plan and plan.legs or {}) do
		if other == leg then
			local before = plan.legs[i - 1]
			return before and before.mode == "walk" and before or nil
		end
	end
end

local FEW = 200 -- yards of walking between two rides that are not worth saying
local TRANSPORT = { boat = true, zeppelin = true, tram = true }

-- "%s" with the name of where the leg ends, or nothing when it has none
local function To(words, leg)
	local name = Engine.PlaceName(leg)
	if name and name ~= "" and name ~= UNKNOWN then return words:format(name) end
end

-- yards along a walk's way, once it has one
local function Length(leg)
	local points = leg.walkPoints
	if leg.walkPlaceholder or not (points and #points > 1) then return end
	local total = 0
	for i = 2, #points do
		total = total + math.sqrt((points[i].x - points[i - 1].x) ^ 2 + (points[i].y - points[i - 1].y) ^ 2)
	end
	return total
end

local function Short(walk)
	local from, to = walk.from, walk.to
	return from.map == to.map and (from.x - to.x) ^ 2 + (from.y - to.y) ^ 2 < FEW ^ 2
end

-- the words for the step of the plan after `leg`, when there is one
local function Then(plan, leg)
	local legs = plan and plan.legs or {}
	local at
	for i, other in ipairs(legs) do
		if other == leg then at = i end
	end
	local after = at and legs[at + 1]
	if not after then return end
	if after.mode == "walk" and legs[at + 2] and Short(after) then after = legs[at + 2] end
	local mode, words = after.mode, nil
	if mode == "walk" then
		local yards = not legs[at + 2] and Length(after)
		if yards and yards >= 10 then
			words = ("walk %d yd"):format(10 * math.floor(yards / 10 + 0.5))
		else
			words = To("walk to %s", after)
		end
	elseif mode == "flight" then
		words = To("fly to %s", after)
	elseif TRANSPORT[mode] then
		words = To("take the " .. mode .. " to %s", after)
	elseif mode == "lift" then
		words = "take the lift"
	elseif mode == "portal" then
		words = To("use the portal to %s", after)
	elseif mode == "passage" then
		words = after.to.map == TRAM and "go into the Deeprun Tram" or To("go through to %s", after)
	elseif mode == "teleport" then
		words = after.teleport.item == HEARTHSTONE and "use your Hearthstone" or Engine.TeleportAction(after)
	end
	return words and "Then: " .. words
end

-- the plan's step for the ride you are on
local function Riding(plan, index, ride)
	for i = index or 1, plan and #plan.legs or 0 do
		local leg = plan.legs[i]
		if ride.mode == "flight" and leg.mode == "flight" or ride.route and leg.route == ride.route then return leg end
	end
end

-- what to do to get onto a leg that is not walked, its second line, and what the message shows with them: the kind of
-- thing, the place it is done at, what comes after and when it leaves
local function Instruction(leg, plan)
	local mode = leg.mode
	if mode == "teleport" then
		local text = leg.teleport.item == HEARTHSTONE and "Use your Hearthstone" or Engine.TeleportAction(leg)
		return text, nil, { kind = mode, next = Then(plan, leg) }
	end
	local info = { kind = mode, place = Engine.WaitingSpot(leg, WalkTo(plan, leg)), next = Then(plan, leg) }
	if mode == "flight" then
		return "Right-click the flight master", "flying to " .. Engine.PlaceName(leg), info
	elseif mode == "portal" then
		return "Use the portal to " .. Engine.PlaceName(leg), nil, info
	elseif mode == "passage" then
		if leg.to.map == TRAM then return "Go into the Deeprun Tram", nil, info end
		return "Go through to " .. Engine.PlaceName(leg), nil, info
	end
	local text = mode == "lift" and "Take the lift" or ("Take the %s to %s"):format(mode, Engine.PlaceName(leg))
	-- away from the stop you may be aboard already, and the next departure is not yours
	local departs, period
	if Near(leg.from) then departs, period = Engine.Departs(leg) end
	if departs then info.leaves, info.period = GetTime() + departs, period end
	return text, departs and Wait(departs) or nil, info
end

local function Drawable(leg)
	return leg.measured and not leg.walkPlaceholder and leg.walkPoints and #leg.walkPoints > 1
end

-- You are off a transport: take the plan past it, or make a new one from here. Done outside the look that noticed,
-- since either may end the trip.
local function Land(was, how)
	landing = true
	local trip = trips
	C_Timer.After(0, function()
		if trip ~= trips then return end
		landing = nil
		local ok, problem = pcall(function()
			local flown = was.mode == "flight"
			-- the height landed at, which the ground or water under a pier or tower is not
			local floor
			if flown then floor = Engine.FlightMaster() elseif how == "arrived" then floor = was.to end
			if floor then Engine.StandOn(floor) end
			local past = how == "arrived" and (flown and Engine.PastFlight(was.to) or was.route and Engine.PastRide(was.route))
			if not past then Engine.Restart() end
		end)
		if not ok then return Navi.Fail("landing", problem) end
		Refresh()
	end)
end

local function Look()
	if Paused() then
		Ride.Reset()
		if Engine.Down() then waited = true end
		return "paused"
	end
	if waited then waited, fighting = nil, InCombatLockdown() end
	local plan, index = Engine.Plan()
	local flying = UnitOnTaxi("player")
	local ride, was, how = Ride.Update(plan, index, Usable(flying) and flying)
	if was then Land(was, how) end
	-- no walking line is drawn from a transport, whatever the engine makes of where you are
	if ride then
		lost, fighting, docked = nil, nil, nil
		local text = ride.place and ("%s to %s"):format(UNDER_WAY[ride.mode], ride.place)
		local on = Riding(plan, index, ride)
		return "riding", nil, text or UNDER_WAY[ride.mode], nil,
			{ kind = ride.mode, place = ride.to, next = on and Then(plan, on) }
	end
	if landing then return "planning" end
	if fighting then
		-- nothing is planned in combat, so whatever the engine has to show is no answer yet
		if InCombatLockdown() then return "planning", nil, IN_COMBAT end
		fighting = nil
	end
	local busy, problem = Engine.Status()
	local old = shown.goal == goal and shown.path or nil -- one to somewhere else is never shown for this trip
	local leg = plan and plan.legs[index]
	-- once at the stop, you may walk about it or the deck: whatever is planned from there, no line leads off it
	if leg and SHIPS[leg.mode] and Within(leg.from, AWAY) then
		docked = leg
	elseif docked and not Within(docked.from, AWAY) then
		docked = nil
	end
	if docked then
		lost = nil
		return "waiting", nil, Instruction(docked, plan)
	end
	if not leg then
		if problem then return "failed" end
		-- the path being replaced stays until its replacement can be drawn
		if old then return "walking", old end
		return "planning"
	end
	if leg.mode ~= "walk" then
		lost = nil
		if leg.mode == "lift" and (leg.aboard or Engine.Riding() == leg.route) then return "riding" end
		return "waiting", nil, Instruction(leg, plan)
	end
	local path
	if Drawable(leg) then
		path, lost = leg.walkPoints, nil
	elseif busy then
		path = old
	end
	local ride = plan.legs[index + 1]
	-- with no stop reached, as when the trip starts aboard, only the walk itself tells
	if path and ride and SHIPS[ride.mode] and Within(ride.from, AWAY) and Overboard(path, ride.from) then
		return "waiting", nil, Instruction(ride, plan)
	end
	if ride and ride.mode ~= "walk" and Near(ride.from) then
		return "waiting", path, Instruction(ride, plan)
	end
	-- the tram has no map to walk or draw by, and none for you to follow: only words lead through it
	if ride and ride.mode ~= "walk" and not path and ride.from.map == TRAM and Engine.Position() == TRAM then
		lost = nil
		local text, _, info = Instruction(ride, plan)
		return "waiting", nil, text, IN_TRAM[ride.mode], info
	end
	if busy then
		-- once said, it stays through the searches that follow, until a walk can be drawn
		if lost and not lost.long then lost = nil end
		if not path and not lost then return "planning" end
	elseif not path and not lost then
		local walk = {}
		lost = walk
		C_Timer.After(LOST_AFTER, function()
			if lost == walk then
				walk.long = true
				Refresh()
			end
		end)
	end
	return "walking", path, not path and lost and lost.long and "I can't draw the line here, follow the map" or nil
end

local function Update()
	if not active or starting then return end
	local state, path, text, sub, info = Look()
	if state == "failed" then
		active = false -- so that the engine's own report of this is not taken for another's
		Engine.Clear()
		return NoWay()
	end
	if state ~= "planning" or text then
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
		text = named and ("Finding the way to " .. named .. "...") or "Finding the way..."
	end
	Publish(state, path, text, sub, info)
end

function Refresh()
	local ok, problem = pcall(Update)
	if not ok then Navi.Fail("trip", problem) end
end

-- Shows the way back to your body, or a change to it, over whatever trip waits; nil ends it.
function Trip.Lead(way)
	body = way
	if body then
		Publish()
	elseif active then
		Refresh()
	else
		Idle()
	end
end

-- the legs being shown and the one under way: the walk to your body, else the engine's plan
function Trip.Plan()
	if not body then return Engine.Plan() end
	if not body.plan or body.plan.legs[1].walkPoints ~= body.path then
		body.plan = { legs = { { mode = "walk", from = body.path[1], to = body.goal, walkPoints = body.path, measured = true } } }
	end
	return body.plan, 1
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

-- kept: the engine has brought the trip back after a reload, and is already going there
local function Begin(point, kept)
	if type(NaviCharDB) ~= "table" then NaviCharDB = {} end
	local saved = NaviCharDB.ride
	NaviCharDB.ride = nil
	landing = nil
	local to = type(saved) == "table" and saved.goal
	if kept and type(to) == "table" and to.map == point.map and to.x == point.x and to.y == point.y then
		Ride.Restore(saved.ride)
	end
	Engine.LoadMaps()
	goal, active, searching, lost, stop, docked = point, true, nil, nil, nil, nil
	fighting = InCombatLockdown()
	trips = trips + 1
	ticker = ticker or C_Timer.NewTicker(TICK, Refresh)
	if not kept then
		Engine.Go(point) -- arriving on the spot ends the trip before this returns
	end
end

local function Start(point, kept, name)
	named = name
	if not listening then
		listening = true
		Engine.OnChange(OnEngine)
	end
	starting = true
	local ok, problem = pcall(Begin, point, kept)
	starting = false
	if ok then return Refresh() end
	goal, active = point, false -- inactive, so that clearing the engine is not heard as another's doing
	pcall(Engine.Clear)
	Navi.Record("trip: " .. tostring(problem))
	NoWay()
	print(Trip.ENDED_BADLY)
	geterrorhandler()(problem)
end

-- name: what the place is called, when it was asked for by name
function Trip.Start(point, name)
	Start(point, nil, name)
end

Engine.OnResume(function()
	-- on the next frame: the engine is still starting it
	C_Timer.After(0, function()
		local point = Engine.Goal()
		if point and not active then Start(point, true) end -- the name is not kept over a reload
	end)
end)

-- what a reload needs besides the goal the engine keeps: the transport you are on
function Trip.Saved()
	local ride = active and Ride.Saved()
	if ride then return { goal = { map = goal.map, x = goal.x, y = goal.y }, ride = ride } end
end

function Trip.Cancel()
	local was = active
	if NaviCharDB then NaviCharDB.ride = nil end -- a ride kept for a trip not yet brought back
	Stop()
	if was then Engine.Clear() end
	Idle()
end

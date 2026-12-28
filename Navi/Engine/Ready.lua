-- Loaded after the imported files: the choices made for Navi, the parts of the interface the engine still calls,
-- and Navi.Engine, which is all the rest of Navi uses.
local _, Navi = ...

local ns = NaviPathData.ns
local Engine = Navi.Engine

-- Upstream plans 2.5 ms a slice and up to 12 while there is no route yet; Navi keeps a frame under 3 ms.
ns.Path.budget = 2

local CHOICES = {
	journey = true,
	autoTaxi = true,
	arrivalDistance = 8,
	offPathTolerance = 15,
	taxiRoute = false, -- no line on the flight map
	mapPinRoutes = false,
	focusedQuest = false,
	tomtom = false,
	tomtomFollow = false,
	tomtomArrow = false,
	restedxp = false,
	guidelime = false,
	openxp = false,
	dugi = false,
	zygor = false,
	fojjicore = false,
	mountbound = false,
}

-- A yard off the road costs as much as three on it, the most the engine offers.
local ROAD_DETOUR = 200

local function FollowRoads(on)
	ns.db.followRoads = on
	if on then ns.db.roadDetour = ROAD_DETOUR end
end

ns.Init(function()
	for key, value in pairs(CHOICES) do
		ns.db[key] = value
	end
	FollowRoads(not (NaviDB and NaviDB.preferRoads == false))
end)

---------------------------------------------------------------- what the dropped files defined
local function Nothing() end

ns.Print, ns.Notice = Nothing, Nothing -- the engine says nothing to the player
ns.PointGuideArrow = Nothing
ns.ItineraryChanged = Nothing
ns.AnnounceUnsyncedFlightPoints = Nothing
ns.RefreshCompass = Nothing

function ns.UnsyncedFlightPointRows() return {} end
function ns.InstanceEntrance(point) return point end
function ns.DockPierName(dockID) return ns.DockZone(dockID) end
function ns.JourneyOwner() return nil end -- every journey is the player's
function ns.IsPlayerJourney() return true end

---------------------------------------------------------------- Navi.Engine
local listeners = {}
local leg -- the step last reported
local ended -- why the trip just ended, until it can be reported
local changes = 0 -- trips started and ended so far

local function Changed(reason)
	for _, fn in ipairs(listeners) do
		ns.core.SafeCall("engine listener", fn, reason)
	end
end

hooksecurefunc(ns, "SetJourneyRoute", function(goal)
	if goal then Changed("route") end
end)

hooksecurefunc(ns, "JourneyReplanned", function() Changed("route") end)

-- A listener may start the next trip, so an end is reported only once the engine is done with the old one.
local function Ended()
	local reason = ended
	ended = nil
	-- the last thing upstream does to end a trip may have been part of planning it, which yields between frames
	local thread, main = coroutine.running()
	if thread and not main then
		local seen = changes
		C_Timer.After(0, function()
			if changes == seen then Changed(reason) end
		end)
	else
		Changed(reason)
	end
end

hooksecurefunc(ns, "RefreshTracker", function()
	if not ns.JourneyGoal() then
		if ended then Ended() end
		return
	end
	local _, index = ns.JourneyPlan()
	local reason = index == leg and "times" or "leg"
	leg = index
	Changed(reason)
end)

hooksecurefunc(ns, "JourneyChanged", function(goal, reason)
	leg, changes = 1, changes + 1
	ended = not goal and (reason == "arrived" and "arrived" or "cleared") or nil
end)

-- not from JourneyChanged: at that point the plan is still the old trip's
hooksecurefunc(ns, "StartJourney", function()
	if ns.JourneyGoal() then Changed("route") end
end)

function Engine.OnChange(fn)
	listeners[#listeners + 1] = fn
end

-- kept between sessions; a trip under way is planned again
function Engine.PreferRoads(on)
	NaviDB = NaviDB or {}
	NaviDB.preferRoads = on and true or false
	FollowRoads(NaviDB.preferRoads)
	ns.TravelPolicyChanged()
end

function Engine.Go(point)
	ns.StartJourney({ map = point.map, x = point.x, y = point.y, z = point.z, label = point.label })
end

function Engine.Clear()
	-- a trip saved before a reload may still be waiting to start
	ns.ForgetKeptJourney()
	-- before the end is reported: a listener may start the next trip, which is saved here
	if ns.charDB then ns.charDB.journey = nil end
	if ns.JourneyGoal() then ns.ClearJourney() end
end

function Engine.Goal()
	return ns.JourneyGoal()
end

function Engine.Plan()
	local plan, index = ns.JourneyPlan()
	-- a walk's end asked for without a height carries the ground's beside it; the line wants it as z
	for _, walk in ipairs(plan and plan.legs or {}) do
		local points = walk.walkPoints
		if points and #points > 0 then
			local first, last = points[1], points[#points]
			first.z, last.z = first.z or first.ground, last.z or last.ground
		end
	end
	return plan, index
end

function Engine.Status()
	if not ns.JourneyGoal() then return false end
	local pending, _, costError, loading = ns.JourneyStatus()
	-- nothing can be searched from a position the game is withholding
	if pending or loading or not ns.JourneyPosition() then return true end
	if ns.JourneyPlan() then return false end
	return false, costError or "no way there"
end

function Engine.Feet(map, x, y)
	return ns.Floor.Height(map, x, y)
end

function Engine.Riding()
	return ns.CurrentRide()
end

local function Usable(v) return v ~= nil and (not canaccessvalue or canaccessvalue(v)) end
Engine.Usable = Usable

-- Searches again now if the walk under way has been left, rather than at the engine's next timed look.
function Engine.Replan()
	if not ns.JourneyGoal() then return end
	local flying = UnitOnTaxi("player")
	ns.JourneySearch.Replan(ns.CurrentRide(), Usable(flying) and flying, false, false)
end

-- the milliseconds spent planning, in all
function Engine.PlanningTime()
	return ns.Path.work.cpu
end

function Engine.MapPoint(uiMapID, x, y)
	local map, position = C_Map.GetWorldPosFromMapPos(uiMapID, CreateVector2D(x, y))
	if not (Usable(map) and Usable(position)) then return end
	local wx, wy = position:GetXY()
	if Usable(wx) and Usable(wy) then return map, wx, wy end
end

function Engine.Project(point, uiMapID)
	return ns.ProjectToMap(point, uiMapID)
end

-- the player's spot; nothing while the game withholds it
function Engine.Position()
	local x, y, _, map = ns.JourneyPosition()
	if x then return map, x, y end
end

-- A boat or zeppelin stop has no name of its own: the flight master beside it names the town. Farther than this
-- from every one, the zone does.
local TOWN = 600

local function Town(dock)
	local best, nearest = nil, TOWN ^ 2
	for id, node in pairs(ns.TaxiNodes) do
		local d = (node.x - dock.x) ^ 2 + (node.y - dock.y) ^ 2
		if node.map == dock.map and not node.class and d <= nearest then
			best, nearest = id, d
		end
	end
	return best and ns.TaxiName(best)
end

-- where a leg ends, as the player would say it
function Engine.PlaceName(leg)
	local to, name = leg.to, nil
	if to.kind == "dock" then
		name = ns.Docks[to.id].name or Town(ns.Docks[to.id]) or ns.DockZone(to.id)
	else
		name = ns.PlaceLabel(to)
	end
	return name:match("^[^,]*")
end

-- seconds until the leg's transport leaves, only when its times have really been seen
function Engine.Departs(leg)
	if not (leg.route and leg.boarding) then return end
	local _, _, departIn = ns.Timetable.Visit(leg.route, leg.boarding, ns.NowMs())
	return departIn and departIn / 1000
end

-- "Cast Teleport: Moonglade", "Use <item>"
function Engine.TeleportAction(leg)
	return (ns.TeleportAction(leg.teleport))
end

local mapsLoaded
local afterCombat -- waits to load the maps asked for in combat

local function Load()
	if not C_AddOns.LoadAddOn("Navi_Maps") then return false end
	mapsLoaded = true
	-- a journey planned without the maps keeps the walks it had to guess, unless its search starts over
	local goal = ns.JourneyGoal()
	if goal then
		ns.JourneySearch.Reset()
		ns.StartJourney(goal)
	end
	return true
end

-- Loading the maps stalls the game for a moment, so it waits out combat: false then, and they load when it ends
-- if a trip is on.
function Engine.LoadMaps()
	if mapsLoaded then return true end
	if not InCombatLockdown() then return Load() end
	if not afterCombat then
		afterCombat = CreateFrame("Frame")
		afterCombat:SetScript("OnEvent", function(self)
			self:UnregisterAllEvents()
			if not mapsLoaded and ns.JourneyGoal() then Load() end
		end)
	end
	afterCombat:RegisterEvent("PLAYER_REGEN_ENABLED")
	return false
end

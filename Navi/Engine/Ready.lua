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

ns.Init(function()
	for key, value in pairs(CHOICES) do
		ns.db[key] = value
	end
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

local function Changed(reason)
	for _, fn in ipairs(listeners) do
		ns.core.SafeCall("engine listener", fn, reason)
	end
end

hooksecurefunc(ns, "SetJourneyRoute", function(goal)
	if goal then Changed("route") end
end)

hooksecurefunc(ns, "JourneyReplanned", function() Changed("route") end)

hooksecurefunc(ns, "RefreshTracker", function()
	if not ns.JourneyGoal() then return end
	local _, index = ns.JourneyPlan()
	local reason = index == leg and "times" or "leg"
	leg = index
	Changed(reason)
end)

hooksecurefunc(ns, "JourneyChanged", function(goal, reason)
	leg = 1
	if goal then
		Changed("route")
	else
		Changed(reason == "arrived" and "arrived" or "cleared")
	end
end)

function Engine.OnChange(fn)
	listeners[#listeners + 1] = fn
end

function Engine.Go(point)
	ns.StartJourney({ map = point.map, x = point.x, y = point.y, z = point.z, label = point.label })
end

function Engine.Clear()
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

function Engine.MapPoint(uiMapID, x, y)
	local map, position = C_Map.GetWorldPosFromMapPos(uiMapID, CreateVector2D(x, y))
	if not (Usable(map) and Usable(position)) then return end
	local wx, wy = position:GetXY()
	if Usable(wx) and Usable(wy) then return map, wx, wy end
end

function Engine.Project(point, uiMapID)
	return ns.ProjectToMap(point, uiMapID)
end

local mapsLoaded

function Engine.LoadMaps()
	if mapsLoaded then return true end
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

-- Loaded after the imported files: the choices made for Navi, the parts of the interface the engine still calls,
-- and Navi.Engine, which is all the rest of Navi uses.
local _, Navi = ...

local ns = NaviPathData.ns
local Engine = Navi.Engine

-- Upstream plans 2.5 ms a slice and up to 12 while there is no route yet; Navi keeps a frame under 3 ms.
ns.Path.budget = 2

local CHOICES = {
	journey = true,
	autoTaxi = false, -- the gossip line only; Flights.lua turns it on while there is a trip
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
local restarting -- between ending a trip and starting it again, which is nobody's business
local ours = setmetatable({}, { __mode = "k" }) -- goals Navi gave
local resumed = {} -- listeners for a trip the engine starts of its own accord

local function Changed(reason)
	if restarting then return end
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
	local goal = ns.JourneyGoal()
	if not goal then return end
	-- Journey/Resume.lua, bringing back the trip from before a reload
	if not ours[goal] then
		ours[goal] = true
		for _, fn in ipairs(resumed) do
			ns.core.SafeCall("resume listener", fn)
		end
	end
	Changed("route")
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

function Engine.OnResume(fn)
	resumed[#resumed + 1] = fn
end

function Engine.Go(point)
	local goal = { map = point.map, x = point.x, y = point.y, z = point.z, label = point.label }
	ours[goal] = true
	ns.StartJourney(goal)
end

-- Plans the same trip afresh from where you stand, keeping nothing of the old plan.
function Engine.Restart()
	local goal = ns.JourneyGoal()
	if not goal then return end
	restarting = true
	local ok, problem = pcall(ns.ClearJourney)
	restarting = false
	if not ok then Engine.Record("restart", problem) end
	ns.StartJourney(goal)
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

local LEVEL = 2 -- yards between cells of a floor that is level, as fine as the walking map tells heights

local asked = {} -- clusters of the walking map asked for: the job that decodes each

-- the height of the floor in one cell of the walking map nearest near, nil where it has none or the cell is still to
-- be decoded, which the second value then says, and asks for
local function Surface(map, st, gx, gy, near)
	if gx < 0 or gy < 0 or gx >= st.GX or gy >= st.GY then return nil end
	local C = st.C
	local k = math.floor(gx / C) * st.ny + math.floor(gy / C)
	if st.val[k] == nil then
		-- one job each: decoding waits out combat, and jobs asked for again meanwhile would pile up
		local key = map * 1e7 + k
		if not asked[key] or asked[key].done then asked[key] = ns.Path.Decode(map, { k }, Nothing) end
		return nil, true
	end
	if st.val[k] then
		local node = ns.PathGrid.surface(st, k, (gx % C) * C + gy % C, -1, near)
		return node and st.z[k][node + 1] or nil
	end
end

-- The walking map's floor at (x, y) on map that goes on from the height near: evened out between its cells, which
-- are 8 yards apart. The cell the spot is in says which floor, and its neighbours count where theirs is the same,
-- each up to twice within apart, which is as far as a slope goes from one cell to the next. Nil where there is none.
-- Only cells already decoded are read: the second value is true when some are still to come. The third is what the
-- floor rises between the cells counted: none on a level floor.
function Engine.Floor(map, x, y, near, within)
	local st = ns.PathGrid and ns.PathGrid.State(map)
	if not st then return nil end
	local u, v = (x - st.x0) / st.cs - 0.5, (y - st.y0) / st.cs - 0.5
	local left, low = math.floor(u), math.floor(v)
	local under, pending = Surface(map, st, math.floor(u + 0.5), math.floor(v + 0.5), near)
	local about = under and math.abs(under - near) <= 2 * within and under or near
	local sum, weight, lowest, highest = 0, 0, math.huge, -math.huge
	-- A floor level on one side of a cell and far off on the other is a step there, the edge of a deck, and not a
	-- slope to even out: the spot's own cell holds up to it.
	local cx, cy = math.floor(u + 0.5), math.floor(v + 0.5)
	local own = under and about == under
	local function Stepped(px, py, ox, oy)
		if not own then return false end
		local partner, coming = Surface(map, st, px, py, about)
		local opposite, too = Surface(map, st, ox, oy, about)
		pending = pending or coming or too
		return partner and opposite and math.abs(partner - about) > within and math.abs(opposite - about) <= LEVEL
	end
	local px, py = cx == left and left + 1 or left, cy == low and low + 1 or low
	local stepX, stepY = Stepped(px, cy, 2 * cx - px, cy), Stepped(cx, py, cx, 2 * cy - py)
	for gx = left, left + 1 do
		for gy = low, low + 1 do
			local z, coming = Surface(map, st, stepX and cx or gx, stepY and cy or gy, about)
			pending = pending or coming
			if z and math.abs(z - about) <= 2 * within then
				local part = (gx == left and 1 - u + left or u - left) * (gy == low and 1 - v + low or v - low)
				sum, weight = sum + z * part, weight + part
				lowest, highest = math.min(lowest, z), math.max(highest, z)
			end
		end
	end
	return weight > 0 and sum / weight or nil, pending or false, weight > 0 and highest - lowest or 0
end

function Engine.Riding()
	return ns.CurrentRide()
end

-- whether a spot is one the transport of this route passes while under way
function Engine.OnPath(route, map, x, y)
	local path = ns.Routes[route]
	return path ~= nil and #ns.Model.Phases(path, map, x, y) > 0
end

-- You have ridden `route`: takes the plan past it. False when the plan cannot be, and needs making again.
function Engine.PastRide(route)
	local plan, index = ns.JourneyPlan()
	if not plan then return false end
	local legs, ride = plan.legs, nil
	if index > 1 and legs[index - 1].route == route then return true end
	if legs[index] and legs[index].route == route then
		ride = index
	elseif legs[index + 1] and legs[index + 1].route == route then
		ride = index + 1
	end
	if not ride then return false end
	while select(2, ns.JourneyPlan()) <= ride do
		if not ns.SkipJourneyStep() then return false end
	end
	return true
end

function Engine.KnowsFlights()
	return next(ns.KnownTaxiNodes()) ~= nil
end

-- names: { ["Stormwind, Elwynn"] = true }. Returns how many flight points this adds.
function Engine.LearnFlights(names)
	local added = 0
	for id, node in pairs(ns.TaxiNodes) do
		if names[node.name] == true and not ns.charDB.taxi[id] and ns.SetTaxiKnown(id, true) then
			added = added + 1
		end
	end
	return added
end

function Engine.AutoTaxi(on)
	ns.db.autoTaxi = on
end

-- A flight costs money, so upstream is never told where to fly: the flight is bought here and nowhere else.
local destinationAt = ns.TaxiDestination
function ns.TaxiDestination() return nil end

-- Buys the trip's flight at the open flight map, if the plan is proven, nothing is being searched and the next leg is
-- that flight. True once bought, false when the settled plan has no flight to buy here, nothing while it is unsettled.
-- Who may ask, and when, is Flights.lua's business.
function Engine.TakeFlight()
	local plan, index = ns.JourneyPlan()
	if not plan or plan.provisional then return end
	local pending, _, _, loading, _, replanning = ns.JourneyStatus()
	if pending or loading or replanning then return end
	local uiMap = GetTaxiMapID and GetTaxiMapID()
	local nodes = uiMap and C_TaxiMap.GetAllTaxiNodes(uiMap) or {}
	local origin
	for _, node in ipairs(nodes) do
		if node.state == Enum.FlightPathState.Current then
			if origin or not node.slotIndex or TaxiNodeGetType(node.slotIndex) ~= "CURRENT" then return false end
			origin = node.nodeID
		end
	end
	local destination = origin and destinationAt({ plan.legs[index], plan.legs[index + 1] }, origin)
	for _, node in ipairs(nodes) do
		local slot = node.slotIndex
		if destination and node.nodeID == destination and node.state == Enum.FlightPathState.Reachable
			and slot and slot >= 1 and slot <= NumTaxiNodes() and TaxiNodeGetType(slot) == "REACHABLE" then
			TakeTaxiNode(slot)
			return true
		end
	end
	return false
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

-- for this long after a departure the next one is not news: you are likely aboard the one that left
local JUST_LEFT = 20000

-- seconds until the leg's transport leaves, only when its times have really been seen
function Engine.Departs(leg)
	if not (leg.route and leg.boarding) then return end
	local _, _, departIn = ns.Timetable.Visit(leg.route, leg.boarding, ns.NowMs())
	if not departIn then return end
	local period = ns.Timetable.Anchor(leg.route).period or ns.Routes[leg.route].period
	if period - departIn < JUST_LEFT then return end
	return departIn / 1000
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

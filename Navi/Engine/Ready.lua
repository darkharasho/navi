-- Loaded after the imported files: the choices made for Navi, the parts of the interface the engine still calls,
-- and Navi.Engine, which is all the rest of Navi uses.
local _, Navi = ...

local ns = NaviPathData.ns
local Engine = Navi.Engine

-- Upstream plans 2.5 ms a slice and up to 12 while there is no route yet; Navi keeps a frame under 3 ms,
-- with or without one. Upstream's own 2.5 would be read as leaving the choice to it.
ns.Path.budget = 2.4
local HURRY = 10 -- ms a frame while the player stands waiting for the answer
local usual

-- Plans faster for as long as anyone asks for it: it costs frames. why: who asks, "flight" unless said.
local hurried = {}
function Engine.Hurry(on, why)
	hurried[why or "flight"] = on and true or nil
	if next(hurried) then
		usual = usual or ns.Path.budget
		ns.Path.budget = HURRY
	elseif usual then
		if ns.Path.budget == HURRY then ns.Path.budget = usual end
		usual = nil
	end
end

-- Nothing to follow yet: the first way is looked for in a hurry, and then better ones at the usual pace. Not in a
-- fight, and not for ever: where there is no way the search goes through everything. Runs only until there is a way.
local USUAL, FIRST = ns.Path.budget, 20 -- ms a frame; seconds
local since
local first = CreateFrame("Frame")
first:Hide()
first:SetScript("OnUpdate", function(self)
	local waiting = ns.JourneyGoal() and not ns.JourneyPlan() and not ns.Corpse.Active() -- dead, it waits
	local fighting = InCombatLockdown()
	since = not fighting and (since or GetTime()) or nil
	if not waiting or since and GetTime() - since > FIRST then
		self:Hide()
		return Engine.Hurry(false, "first")
	end
	local on = not fighting
	if on ~= (hurried.first or false) and (not on or ns.Path.budget == USUAL) then Engine.Hurry(on, "first") end
end)

hooksecurefunc(ns, "StartJourney", function()
	since = nil
	if ns.JourneyGoal() and not ns.JourneyPlan() then first:Show() end
end)

-- Entrance graphs kept decoded, in KB, while a trip is searched for; upstream keeps 16384. A walk round a mountain range
-- searches so much of the map that the clusters pushed each other out, and were decoded 20 times each.
ns.Path.graphKB = 24576

-- The height of the open ground, for a place given without one. Terrain.lua is loaded after this.
function ns.GroundHeight(map, x, y)
	return Navi.Terrain and Navi.Terrain.Height(map, x, y)
end

-- Nobody stands higher than the highest floor there really is at their spot. The walking map's cells are 8 yards wide: on
-- a ledge under the edge of a deck it has the deck there too, and the way began up on it. Where the floors are known,
-- what is higher is left out of the heights a search may start from.
local HIGH, ASIDE = 5000, 1.5 -- yards: over everything; round the spot
local SAME, NEAR, FAR = 2, 3.5, 7 -- yards: a floor of the walking map is the highest one; over it, with such a floor; without
local function Off(fn, unit) -- also when the game keeps it to itself
	if not fn then return false end
	local is = fn(unit)
	return not canaccessvalue(is) or is == true
end
local function Highest(map, x, y)
	local Floor = Navi.Terrain and Navi.Terrain.Floor
	if not Floor or Off(IsFalling) or Off(IsSwimming) or Off(IsFlying) or Off(UnitOnTaxi, "player") then return end
	local top, _, own = Floor(map, x, y, HIGH, 0)
	if not (top and own) then return end -- the ground alone: a floor the data lacks may be over it
	for _, off in ipairs({ { ASIDE, 0 }, { -ASIDE, 0 }, { 0, ASIDE }, { 0, -ASIDE } }) do
		top = math.max(top, Floor(map, x + off[1], y + off[2], HIGH, 0) or top)
	end
	return top
end

local held = ns.Floor.Band
function ns.Floor.Band(map, x, y)
	local band = held(map, x, y)
	local top = Highest(map, x, y)
	if not top then return band end
	local high = top + FAR
	for _, z in ipairs(Engine.Floors(map, x, y) or {}) do
		if math.abs(z - top) <= SAME then high = top + NEAR end
	end
	if band and band.hi <= high then return band end
	local low = band and band.lo <= top and band.lo or -HIGH
	return { map = map, lo = low, hi = high, anchors = {} }
end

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
	-- Seconds the Hearthstone must save before it is spent: it takes an hour to be ready again. The engine's own 20 had
	-- players use it to cross the city they stood in.
	hearthMinimumSavings = 300,
	-- And a class teleport: the whole way is weighed only after the first line is up, and one that saves less than this
	-- would turn the player round on a way already begun.
	teleportMinimumSavings = 300,
}

-- A yard off the road costs as much as three on it, the most the engine offers.
local ROAD_DETOUR = 200

local function FollowRoads(on)
	ns.db.followRoads = on
	if on then ns.db.roadDetour = ROAD_DETOUR end
end

-- Upstream prices a swim by its time, about 1.5 of land, and so sends you down a coast to save seconds. 3 is the most its
-- walking map takes. A walk's planned time counts its water at this price too.
-- Engine.LongSwims gives the engine's own price back.
local SWIM = 3
local swimCost, longSwims = ns.PlanContext.SwimCost, false
function ns.PlanContext.SwimCost() return longSwims and swimCost() or math.max(SWIM, swimCost()) end
function ns.LongSwimming() return longSwims end

ns.Init(function()
	if type(NaviDB) ~= "table" then NaviDB = nil end -- a damaged save: everything falls back to its default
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

---------------------------------------------------------------- dying
local TRAM = 369 -- the Deeprun Tram's own map: an instance, but part of the road
local down = false -- dead or a ghost, as last noticed
local held = false -- alive again, but in a dungeon, from where nothing can be planned

local function Dead()
	local dead = UnitIsDeadOrGhost("player")
	if not canaccessvalue(dead) then return down end
	return dead and true or false
end

-- Upstream's name for its own walk to the corpse, behind which a journey waits: it neither moves on nor arrives, and
-- one started meanwhile is kept for later. Navi's walk is Corpse.lua's; the journey waits as long as you are dead.
ns.Corpse = { Active = function() return down or held or Dead() end, Steer = Nothing, Info = Nothing, Point = Nothing }

local MOVED = 3 -- yards from where you came back to life that count as being under way again
local risen -- that spot, until then

-- A trip that ends where you came back to life has not been walked to its end.
local canReach = ns.CanReachJourneyStop
function ns.CanReachJourneyStop()
	if risen then
		local x, y, _, map = ns.JourneyPosition()
		if not x or map == risen.map and (x - risen.x) ^ 2 + (y - risen.y) ^ 2 < MOVED ^ 2 then return false end
		risen = nil
	end
	return canReach()
end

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
	ours[goal], risen = true, nil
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

-- in a dungeon, a battleground or the like, where no line is drawn
function Engine.Inside()
	local instance = IsInInstance()
	if not (instance ~= nil and canaccessvalue(instance) and instance) then return false end
	local id = select(8, GetInstanceInfo())
	return not (canaccessvalue(id) and id == TRAM)
end

-- Whether you are dead or a ghost. Noticing that you live again plans the trip that waited from where you are, once
-- you are outdoors.
function Engine.Down()
	local dead = Dead()
	if dead and not down then ns.SuspendJourney() end
	held = not dead and (down or held)
	down = dead
	if held and not Engine.Inside() then
		held = false
		if ns.JourneyGoal() then
			local x, y, _, map = ns.JourneyPosition()
			risen = x and { map = map, x = x, y = y } or nil
			Engine.Restart()
		end
	end
	return down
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

local SLOPE = 4 -- yards a slope rises from one cell to the next at most
local WATER = 2 -- the walking map's mark for it

local asked = {} -- clusters of the walking map asked for: the job that decodes each

-- the cluster of the walking map one of its cells is in, and where in it; nil where there is none or it is still to be
-- decoded, which the third value then says, and asks for
local function Cell(map, st, gx, gy)
	if gx < 0 or gy < 0 or gx >= st.GX or gy >= st.GY then return nil end
	local C = st.C
	local k = math.floor(gx / C) * st.ny + math.floor(gy / C)
	if st.val[k] == nil then
		-- one job each: decoding waits out combat, and jobs asked for again meanwhile would pile up
		local key = map * 1e7 + k
		if not asked[key] or asked[key].done then asked[key] = ns.Path.Decode(map, { k }, Nothing) end
		return nil, nil, true
	end
	if st.val[k] then return k, (gx % C) * C + gy % C end
end

-- the height of the floor in one cell nearest near, nil where it has none or, as the second value says, not yet
local function Surface(map, st, gx, gy, near)
	local k, cell, pending = Cell(map, st, gx, gy)
	if not k then return nil, pending end
	local node = ns.PathGrid.surface(st, k, cell, -1, near)
	return node and st.z[k][node + 1] or nil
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

-- The heights of all the walking map's floors at a spot, whether some of it is still to be decoded, and whether there is
-- water there.
function Engine.Floors(map, x, y)
	local st = ns.PathGrid and ns.PathGrid.State(map)
	if not st then return {}, false, false end
	local k, cell, pending = Cell(map, st, math.floor((x - st.x0) / st.cs), math.floor((y - st.y0) / st.cs))
	if not k then return {}, pending or false, false end
	local floors, wet, layer = {}, false, 0
	repeat
		local node = ns.PathGrid.surface(st, k, cell, layer)
		if node then
			local z = st.z[k][node + 1]
			local even, coming = Engine.Floor(map, x, y, z, SLOPE)
			floors[#floors + 1] = even or z
			pending = pending or coming
			wet = wet or st.val[k][node + 1] == WATER
		end
		layer = layer + 1
	until not node and layer > 1 -- the ground, layer 0, may be missing under a floor
	return floors, pending or false, wet
end

-- Whether the walking map's floor at this height is water; nil where it has none there, or is still being decoded.
function Engine.OnWater(map, x, y, height)
	local st = ns.PathGrid and ns.PathGrid.State(map)
	if not st then return nil end
	local k, cell = Cell(map, st, math.floor((x - st.x0) / st.cs), math.floor((y - st.y0) / st.cs))
	local layer = 0
	while k do
		local node = ns.PathGrid.surface(st, k, cell, layer)
		if node and math.abs(st.z[k][node + 1] - height) < 1 then return st.val[k][node + 1] == WATER end
		layer = layer + 1
		if not node and layer > 1 then return nil end
	end
end

-- Follows the floor you are on, which a trip under way does by itself.
function Engine.Follow()
	local map, x, y = Engine.Position()
	if map then ns.Floor.Sample(map, x, y) end
end

-- The shortest walk from here for a ghost: it runs on water, and nothing attacks it. fn hears the points, or nothing
-- when there is no way. Returns what CancelWalk takes, or nothing when it cannot be searched for yet.
function Engine.GhostWalk(to, fn)
	local map, x, y = Engine.Position()
	if map ~= to.map or not ns.Path.HasData(map) then return end
	local from = { map = map, x = x, y = y, z = ns.Floor.Height(map, x, y) }
	return ns.Path.Find(map, from, to, function(points)
		if points and #points > 1 then
			local first, last = points[1], points[#points]
			first.z, last.z = first.z or first.ground, last.z or last.ground
			fn(points)
		else
			fn()
		end
	end, 1, nil, "blocked")
end

function Engine.CancelWalk(walk)
	ns.Path.Cancel(walk)
end

-- whether you are within so many yards of a walk
function Engine.OnWalk(points, yards)
	local map, x, y = Engine.Position()
	return map ~= nil and ns.OnWalk(points, { map = map, x = x, y = y }, yards) ~= nil
end

-- the door of a dungeon or raid, by its map
function Engine.Entrance(instance)
	return ns.Entrances[instance]
end

-- where a creature that stands still stands on a map: its first recorded spawn, in whole yards
function Engine.Spawn(map, creature)
	local spawns = ns.IdleSpawns and ns.IdleSpawns[map] and ns.IdleSpawns[map][creature]
	if type(spawns) ~= "string" then return nil end
	local x, y, z = spawns:match("^%s*(%-?%d+)%s+(%-?%d+)%s+(%-?%d+)")
	if x then return tonumber(x), tonumber(y), tonumber(z) end
end

-- a flight master's spot, by its node
function Engine.TaxiSpot(node)
	local n = ns.TaxiNodes[node]
	if n then return n.map, n.x, n.y, n.z end
end

function Engine.Riding()
	return ns.CurrentRide()
end

-- whether a spot is one the transport of this route passes while under way
function Engine.OnPath(route, map, x, y)
	local path = ns.Routes[route]
	return path ~= nil and #ns.Model.Phases(path, map, x, y) > 0
end

local function Past(ride)
	while select(2, ns.JourneyPlan()) <= ride do
		if not ns.SkipJourneyStep() then return false end
	end
	return true
end

-- whether any point of a walk is in water, on the walking map as far as it is decoded
function Engine.Swims(points)
	for _, p in ipairs(points) do
		local st = ns.PathGrid and ns.PathGrid.State(p.map)
		if st then
			local k, cell = ns.PathGrid.locate(st, p.x, p.y)
			local node = k and st.val[k] and ns.PathGrid.snap(st, k, cell, p.x, p.y, p.z)
			if node and st.val[k][node + 1] == 2 then return true end
		end
	end
	return false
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
	return ride ~= nil and Past(ride)
end

local AT_MASTER = 60 -- yards around a flight master that are still where its flight sets you down

local function By(map, x, y, point)
	return point.map == map and (point.x - x) ^ 2 + (point.y - y) ^ 2 <= AT_MASTER ^ 2
end

-- The same after a flight that was to go to `to`. The engine may have planned again from the landing already: that
-- plan is kept too, when its walk starts on the flight master's floor. False when you have landed anywhere else.
function Engine.PastFlight(to)
	local plan, index = ns.JourneyPlan()
	local map, x, y = Engine.Position()
	if not (plan and map and to and By(map, x, y, to)) then return false end
	for i = math.max(index - 1, 1), index + 1 do
		local flight = plan.legs[i]
		if flight and flight.mode == "flight" and By(map, x, y, flight.to) then return Past(i) end
	end
	local leg, node = plan.legs[index], Engine.FlightMaster()
	local first = leg and leg.mode == "walk" and leg.walkPoints and leg.walkPoints[1]
	return first and node and first.z and By(map, x, y, first) and math.abs(first.z - node.z) <= 3 or false
end

-- the flight point you stand at, if any
function Engine.FlightMaster()
	local map, x, y = Engine.Position()
	local best, nearest
	for _, node in pairs(ns.TaxiNodes) do
		if map and By(map, x, y, node) then
			local d = (node.x - x) ^ 2 + (node.y - y) ^ 2
			if not nearest or d < nearest then best, nearest = node, d end
		end
	end
	return best
end

-- You got off at `stop`, on a floor the walking map cannot tell from the ground or water under it: follow that one
-- from here. It is taken at the stop itself, since you may still be aboard, and then followed to where you are.
-- Floor.lua takes such a record, saved at a logout, for its first sample after forgetting.
function Engine.StandOn(stop, tries)
	local map, x, y = Engine.Position()
	if not (map == stop.map and stop.z and ns.charDB and By(map, x, y, stop)) then return end
	local record = { map = map, x = stop.x, y = stop.y, z = stop.z, nav = ns.NavVersion and ns.NavVersion() }
	ns.Floor.Forget()
	ns.charDB.floor = record
	ns.Floor.Sample(map, stop.x, stop.y)
	if ns.charDB.floor ~= record then
		-- in steps: a ship may still be coming in, farther out than Floor.lua follows in one
		local steps = math.ceil(math.sqrt((x - stop.x) ^ 2 + (y - stop.y) ^ 2) / 8)
		for i = 1, steps do
			ns.Floor.Sample(map, stop.x + (x - stop.x) * i / steps, stop.y + (y - stop.y) * i / steps)
		end
	elseif (tries or 20) > 0 then
		-- the walking map there is still being decoded
		C_Timer.After(0.1, function() Engine.StandOn(stop, (tries or 20) - 1) end)
	end
end

-- Portals, the ways out of the tram and teleports set you down at one spot each, whose height is known where the walking
-- map has several floors: a hall and its roof, a city and the mountain over it.
local SET_DOWN = 10 -- yards around that spot
local function Arrive(tries)
	local map, x, y = Engine.Position()
	if not map then
		if tries > 0 then C_Timer.After(0.1, function() Arrive(tries - 1) end) end
		return
	end
	if map == TRAM then return end -- one floor, and no walking map to tell it by
	local best, nearest
	for _, list in ipairs({ ns.Portals, ns.Teleports }) do
		for _, way in ipairs(list) do
			local to = way.to
			if to and to.map == map and to.z then
				local d = (to.x - x) ^ 2 + (to.y - y) ^ 2
				if d <= (nearest or SET_DOWN ^ 2) then best, nearest = to, d end
			end
		end
	end
	if not best then return end
	Engine.StandOn(best)
	-- the plan was made for the other side, and would stand for up to 5 s more
	Engine.Restart()
end
local loads = CreateFrame("Frame")
loads:RegisterEvent("PLAYER_ENTERING_WORLD")
local loggedIn
loads:SetScript("OnEvent", function()
	-- The first one is the login's or the reload's, which keeps the floor saved at the logout. The engine forgets the
	-- floor at the others, maybe after this.
	if loggedIn then C_Timer.After(0, function() Arrive(20) end) end
	loggedIn = true
end)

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

-- a trip under way is planned again
function Engine.LongSwims(on)
	on = on and true or false
	if on == longSwims then return end
	longSwims = on
	ns.TravelPolicyChanged()
end

local convenience = 0 -- ms
function ns.Convenience() return convenience end

-- How many minutes a trip with more to change between has to save over one flight all the way. 0: only time counts.
function Engine.Convenience(minutes)
	if minutes * 60000 == convenience then return end
	convenience = minutes * 60000
	ns.TravelPolicyChanged()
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

-- the longest a piece of planning took without a pause since this was last asked, and what it was
function Engine.LongestPiece()
	local work = ns.Path.work
	local took, kind = work.longest, work.kind
	work.longest, work.kind = 0, nil
	return took, kind
end

function Engine.MapPoint(uiMapID, x, y)
	local map, position = C_Map.GetWorldPosFromMapPos(uiMapID, CreateVector2D(x, y))
	if not (Usable(map) and Usable(position)) then return end
	local wx, wy = position:GetXY()
	if Usable(wx) and Usable(wy) then return map, wx, wy end
end

-- the zones there are, by map ID
function Engine.ZoneMaps() return ns.Zones end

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

-- the zone a leg ends in, where the engine has one
function Engine.ZoneName(leg)
	local to = leg.to
	if to.kind == "taxi" then return ns.TaxiNodes[to.id].name:match(", (.+)$") end
	local zone
	if to.kind == "dock" then
		zone = ns.DockZone(to.id)
	else
		local location = ns.Locate(to)
		zone = location and location.zone
	end
	if zone ~= UNKNOWN then return zone end
end

local UNDER = 18 -- yards an airship lies over the deck you wait for it on
local OFF = 6 -- yards the deck may be from that
local ASIDE = 25 -- yards the deck may be to the side of the ship
local decks = {} -- by dock, the spot found, kept and brought up to date in place
local SLOPPY = 1 -- yards a flight master's own height may be from the ground before the ground is taken
local masters = {} -- by flight point, the same

-- the ground at a flight master: its own height is a few yards out at some
local function Master(from)
	local spot = masters[from.id]
	if not spot then
		spot = { kind = "taxi", map = from.map, x = from.x, y = from.y }
		masters[from.id] = spot
	end
	local ground = Engine.Floor(from.map, from.x, from.y, from.z, 4)
	local terrain = Navi.Terrain.Height(from.map, from.x, from.y)
	-- as for the line, the terrain is the finer of the two where they are the same floor
	if terrain and (not ground or math.abs(terrain - ground) <= 4) then ground = terrain end
	local off = ground and math.abs(ground - from.z)
	spot.z = off and off > SLOPPY and off <= 4 and ground or from.z
	return spot
end

-- Where you wait for a ride. That is where it leaves from, on the ground there for a flight master, except where an airship's stop is the ship itself, up in
-- the air: then it is the last point on the deck of the walk that leads there, else the walking map's floor under
-- the stop.
function Engine.WaitingSpot(leg, walk)
	local from = leg.from
	if from.kind == "taxi" and from.z then return Master(from) end
	local dock = from.kind == "dock" and ns.Docks[from.id]
	if not dock or dock.walk then return from end
	local spot = decks[from.id]
	if not spot then
		spot = { kind = "dock", map = dock.map, x = dock.x, y = dock.y }
		decks[from.id] = spot
	end
	if spot.walked then return spot end
	local deck = dock.z - UNDER
	local points = walk and walk.walkPoints
	local last = points and points[#points - 1]
	if last and last.z and last.map == dock.map and math.abs(last.z - deck) <= OFF
		and (last.x - dock.x) ^ 2 + (last.y - dock.y) ^ 2 <= ASIDE ^ 2 then
		spot.x, spot.y, spot.z, spot.walked = last.x, last.y, last.z, true
	else
		spot.z = Engine.Floor(dock.map, dock.x, dock.y, deck, OFF) or deck
	end
	return spot
end

-- for this long after a departure the next one is not news: you are likely aboard the one that left
local JUST_LEFT = 20000

-- seconds until the leg's transport leaves, and those of its round; only when its times have really been seen
function Engine.Departs(leg)
	if not (leg.route and leg.boarding) then return end
	local _, _, departIn = ns.Timetable.Visit(leg.route, leg.boarding, ns.NowMs())
	if not departIn then return end
	local period = ns.Timetable.Anchor(leg.route).period or ns.Routes[leg.route].period
	if period - departIn < JUST_LEFT then return end
	return departIn / 1000, period / 1000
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

-- The engine searches again within a moment of touching down, before the trip has noticed: its first look at your
-- floor after a taxi starts on the flight master's.
local sample, flew = ns.Floor.Sample, false
function ns.Floor.Sample(map, x, y, followOnly)
	local flying = UnitOnTaxi("player")
	if Usable(flying) and flying then
		flew = true
	elseif flew then
		flew = false
		local node = Engine.FlightMaster()
		if node then Engine.StandOn(node) end
	end
	return sample(map, x, y, followOnly)
end

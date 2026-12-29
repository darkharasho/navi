-- Which transport you are on. The engine takes half a minute to tell, and never tells apart two boats that share a
-- lane, so this watches for being carried along the path the trip was to take. It is kept through a reload.
local _, Navi = ...

local Engine = Navi.Engine
local Usable = Engine.Usable

local SAMPLE, GAP = 0.9, 3 -- seconds between looks at where you are; after a longer gap, nothing is judged
local CARRIED = 4 -- yd/s faster than you move yourself
local FAST = 16 -- yd/s that nothing on foot or mounted reaches
local BOARDED = 2 -- looks in a row that find you carried
local ARRIVED, LEFT = 2, 10 -- looks in a row without, at a stop or off the path, and anywhere
local ASTRAY = 10 -- looks in a row carried off the path: another transport
local DOCK = 60 -- yards around a stop
local ABOUT = 30 -- yards from the stop you may walk on a docked boat or tower
local REMEMBERED = 60 -- seconds a ride the plan has dropped may still be the one you board
local FORGET = 30 -- seconds the engine goes on saying you ride after you are off

local Ride = {}
Navi.Ride = Ride

local aboard -- { mode, route, place, from, to }
local planned, plannedAt -- the next ride the plan had
local last -- where you were at the last look
local carried, still, off = 0, 0, 0
local ended, endedAt
local dropped, droppedAt -- the ride there was as its trip ended
local bound, boundAt -- where the flight just bought goes
local BOUND = 30 -- seconds it takes at most to be in the air, so that a flight nobody bought borrows no name

local function Spot(point)
	return { map = point.map, x = point.x, y = point.y, z = point.z }
end

local function Near(point, yards)
	local map, x, y = Engine.Position()
	return map == point.map and (x - point.x) ^ 2 + (y - point.y) ^ 2 <= (yards or DOCK) ^ 2
end

local function OnPath()
	local map, x, y = Engine.Position()
	return map ~= nil and Engine.OnPath(aboard and aboard.route or planned.route, map, x, y)
end

-- "carried", "still", or nothing when there is no telling; then whether that was faster than you can run
local function Look()
	local now = GetTime()
	if last and now - last.at < SAMPLE then return end
	local map, x, y = Engine.Position()
	if not map then return end
	local own, run = GetUnitSpeed("player")
	local before = last
	last = { at = now, map = map, x = x, y = y }
	if not before or before.map ~= map or now - before.at > GAP then return end
	local speed = math.sqrt((x - before.x) ^ 2 + (y - before.y) ^ 2) / (now - before.at)
	-- with your own speed withheld, only what no one on foot reaches counts
	local outrun = speed > FAST or Usable(run) and speed > run + 1
	return (speed > FAST or Usable(own) and speed - own > CARRIED) and "carried" or "still", outrun
end

local function Board(leg)
	aboard = { mode = leg.mode, route = leg.route, place = Engine.PlaceName(leg), from = Spot(leg.from),
		to = Spot(leg.to) }
	carried, still, off = 0, 0, 0
end

local function Land(how)
	local was = aboard
	aboard, planned = nil, nil
	ended, endedAt = was.route, GetTime()
	carried, still, off = 0, 0, 0
	return nil, was, how
end

-- leg: the plan's step at take off, which says where this flight was meant to go
local function Fly(leg)
	if not (aboard and aboard.mode == "flight") then
		aboard = { mode = "flight" }
	end
	if leg and leg.mode == "flight" then aboard.to = Spot(leg.to) end
	if bound and GetTime() - boundAt < BOUND then aboard.place = bound end
	bound = nil
	planned, last = nil, nil
	return aboard
end

-- A flight has been bought to here; nil when the client would not say.
function Ride.Bound(place)
	bound, boundAt = place, GetTime()
end

-- The plan and the step it is at, and whether you are on a taxi. Returns the ride you are on; once, when it ends,
-- nothing, that ride, and "arrived" or "left".
function Ride.Update(plan, index, flying)
	local leg = plan and plan.legs[index]
	if leg and leg.mode == "walk" then leg = plan.legs[index + 1] end
	if flying then return Fly(leg) end
	if aboard and aboard.mode == "flight" then return Land("arrived") end

	if leg and leg.route and leg.mode ~= "lift" then
		planned, plannedAt = leg, GetTime()
	elseif planned and GetTime() - plannedAt > REMEMBERED then
		planned = nil
	end

	-- the engine's own word for it, once it has one
	if not aboard and planned and (planned.aboard or Engine.Riding() == planned.route)
		and not (planned.route == ended and GetTime() - endedAt < FORGET) then
		Board(planned)
	end

	local seen, outrun = Look()
	if not seen then return aboard end
	-- A trip begun again at sea, as a quest's is that was out of the log for a moment, may not plan the ride it is on.
	if not aboard and dropped then
		local map, x, y = Engine.Position()
		if GetTime() - droppedAt > REMEMBERED then
			dropped = nil
		elseif seen == "carried" and map and Engine.OnPath(dropped.route, map, x, y) then
			aboard, dropped = dropped, nil
			carried, still, off = 0, 0, 0
		end
	end
	if not aboard then
		carried = seen == "carried" and planned and OnPath() and carried + 1 or 0
		-- Walking about a docked boat in bursts can read as carried, your speed being 0 at each look. It is neither
		-- faster than you run nor far from the stop, and a boat that has left is soon one of the two.
		if carried >= BOARDED and (outrun or not Near(planned.from, ABOUT)) then Board(planned) end
	elseif seen == "carried" then
		still = 0
		off = OnPath() and 0 or off + 1
		if off >= ASTRAY then return Land("left") end
	else
		still = still + 1
		local home = Near(aboard.to)
		if still >= LEFT or still >= ARRIVED and (home or Near(aboard.from) or not OnPath()) then
			return Land(home and "arrived" or "left")
		end
	end
	return aboard
end

-- for a reload; nothing when you are on foot
function Ride.Saved()
	return aboard
end

function Ride.Restore(saved)
	if type(saved) ~= "table" or type(saved.mode) ~= "string" then return end
	if saved.mode ~= "flight" and not (saved.route and saved.from and saved.to) then return end
	aboard = saved
	carried, still, off, last = 0, 0, 0, nil
end

function Ride.Reset()
	if aboard and aboard.route then dropped, droppedAt = aboard, GetTime() end
	aboard, planned, last, ended, endedAt = nil, nil, nil, nil, nil
	carried, still, off = 0, 0, 0
end

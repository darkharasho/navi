-- The client gives no height, so which storey you are on is known only while the engine follows you over the walking
-- map, and it does that for a trip. Under the ground it is followed on from a trip's end with no trip, so that the next
-- one starts on the floor you are on and not on the hill overhead. What it cannot follow it drops itself: a fall it did
-- not see, a jump across the map, a loading screen, a taxi.
local _, Navi = ...

local Engine, Trip = Navi.Engine, Navi.Trip

local EVERY = 0.2 -- seconds between looks: a mount goes 3 yd
local DEEP = 8 -- yards under the terrain that are under the ground
-- Yards to stop at, from where you were first found out in the open since you were last under the ground. With a floor
-- to say so, OUT: the follower can name the floor overhead for 120 yd of a cave before it knows better. With your floor
-- unknown, LOST from where you were last under it: the next search then starts the follower afresh, which does better
-- than one that has lost you.
local OUT, LOST = 150, 200
local LEAP = 30 -- yards between two looks that are no walking

local ticker
local under -- where you were last under the ground, or could have gone under it: nothing is followed without it
local last -- where you were at the look before
local open -- where you were first found out in the open since you were last under the ground

local function Apart(a, map, x, y, yards)
	return a.map ~= map or (a.x - x) ^ 2 + (a.y - y) ^ 2 > yards ^ 2
end

local function Deep(map, x, y, z)
	local ground = z and Navi.Terrain.Height(map, x, y) -- (loaded after this)
	return ground and ground - z > DEEP
end

local function Stop()
	if ticker then ticker:Cancel() end
	ticker, under, last, open = nil, nil, nil, nil
end

-- kept for a login or a reload, when there may be no maps yet to judge the saved floor by
local function Keep()
	if type(NaviCharDB) == "table" then NaviCharDB.under = under ~= nil or nil end
end

local function Look()
	local map, x, y = Engine.Position()
	if not map then return end
	local trip = Trip.Active()
	if last and Apart(last, map, x, y, LEAP) then under = nil end
	last = { map = map, x = x, y = y }
	-- a way often ends at a cave's mouth, short of any depth; and a hole in the terrain, as at a mouth and over the
	-- Undercity, has no height to be under
	local way = trip or Navi.Terrain.Hole(map, x, y)
	if not (under or way) then
		Keep()
		return Stop()
	end
	-- a trip under way follows you itself
	if not trip then Engine.Follow() end
	local feet = Engine.Feet(map, x, y)
	local deep = Deep(map, x, y, feet)
	if way or deep then
		under, open = last, nil
	elseif feet then
		open = open or last
		if Apart(open, map, x, y, OUT) then under = nil end
	elseif Apart(under, map, x, y, LOST) then
		under = nil
	end
	Keep()
	if not (under or trip) then Stop() end
end

local function Watch()
	ticker = ticker or C_Timer.NewTicker(EVERY, function()
		local ok, problem = pcall(Look)
		if not ok then
			Stop()
			Navi.Record("storey: " .. tostring(problem))
		end
	end)
end

-- after a login or a reload under the ground, the floor the engine saved is followed from the start
local function Resume()
	local saved = NaviPathData and NaviPathData.ns.charDB
	saved = saved and saved.floor
	local map, x, y = Engine.Position()
	local was = type(NaviCharDB) == "table" and NaviCharDB.under
	if not (was and saved and map and saved.map == map and Engine.LoadMaps()) then return end
	Engine.Follow()
	under = { map = map, x = x, y = y }
end

Trip.OnChange(function()
	if Trip.Active() then Watch() end
end)

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_ENTERING_WORLD")
events:SetScript("OnEvent", function()
	Stop()
	-- on the next frame: the engine has its own to hear of this first
	C_Timer.After(0, function()
		local ok, problem = pcall(Resume)
		if not ok then Navi.Record("storey: " .. tostring(problem)) end
		if under or Trip.Active() then Watch() end
	end)
end)

-- The client gives no height, so which storey you are on is known only while the engine follows you over the walking
-- map, and it does that for a trip. Under the ground it is followed on when the trip is over, so that the next one
-- starts on the floor you are on and not on the hill overhead. What it cannot follow it drops itself: a fall it did not
-- see, a jump across the map, a loading screen, a taxi.
local _, Navi = ...

local Engine, Trip = Navi.Engine, Navi.Trip

local EVERY = 0.2 -- seconds between looks: a mount goes 3 yd
local DEEP = 8 -- yards under the terrain that are under the ground
local OUT, LOST = 60, 200 -- yards from where you were last under it, out in the open or your floor unknown, to stop at
local LEAP = 30 -- yards between two looks that are no walking

local ticker
local under -- where you were last known to be under the ground: nothing is followed without it
local last -- where you were at the look before

local function Apart(a, map, x, y, yards)
	return a.map ~= map or (a.x - x) ^ 2 + (a.y - y) ^ 2 > yards ^ 2
end

local function Deep(map, x, y, z)
	local ground = z and Navi.Terrain.Height(map, x, y) -- (loaded after this)
	return ground and ground - z > DEEP
end

local function Stop()
	if ticker then ticker:Cancel() end
	ticker, under, last = nil, nil, nil
end

local function Look()
	local map, x, y = Engine.Position()
	if not map then return end
	-- a trip under way follows you itself
	if under and not Trip.Active() then Engine.Follow() end
	local feet = Engine.Feet(map, x, y)
	if last and Apart(last, map, x, y, LEAP) then under = nil end
	last = { map = map, x = x, y = y }
	if Deep(map, x, y, feet) then
		under = last
	elseif under and Apart(under, map, x, y, feet and OUT or LOST) then
		under = nil
	end
	if not under and not Trip.Active() then Stop() end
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

Trip.OnChange(function()
	if Trip.Active() then Watch() end
end)

-- after a login or a reload under the ground, the floor the engine saved is followed from the start
local function Resume()
	local saved = NaviPathData and NaviPathData.ns.charDB
	saved = saved and saved.floor
	local map, x, y = Engine.Position()
	if not (saved and map and saved.map == map and Deep(map, x, y, saved.z) and Engine.LoadMaps()) then return end
	Engine.Follow()
	under = { map = map, x = x, y = y }
	Watch()
end

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_ENTERING_WORLD")
events:SetScript("OnEvent", function()
	Stop()
	-- on the next frame: the engine has its own to hear of this first
	C_Timer.After(0, function()
		local ok, problem = pcall(Resume)
		if not ok then Navi.Record("storey: " .. tostring(problem)) end
		if Trip.Active() then Watch() end
	end)
end)

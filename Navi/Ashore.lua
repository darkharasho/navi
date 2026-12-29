-- Getting off a transport the trip did not plan. The engine follows the water a ship goes over, or the ground under a
-- zeppelin, and the walking map has no way up from there to the pier or the tower one steps off on to: it is told.
local _, Navi = ...

local abs, sqrt = math.abs, math.sqrt
local Engine, Air, Terrain = Navi.Engine, Navi.Air, Navi.Terrain

local HOLD = 0.7 -- seconds all of it must hold: one who jumps in is not said to swim at once
local APART = 0.3 -- seconds between looks from which a speed is taken
local GAP = 3 -- seconds after which one look says nothing of the next
local CARRIED, FAST, JUMP = 4, 16, 60 -- yd/s: faster than one's own speed, than anyone runs, and than any transport
local AFTER = 120 -- seconds a ride counts as just over
local STOP = 60 -- yards around a zeppelin's stop
local DEEP = 1.4 -- yards of water one must swim in; the terrain's data says no more than 1.5
local ROOM = 1.7 -- yards over the water a floor must be for one to be under it
local HIGH = 40 -- yards over the water a floor is looked for
local SAME = 3 -- yards two heights of one floor may be apart, as the engine has it
local NEAR = 60 -- yards from where they last stood that they may be back on that floor
local AGAIN = 2 -- seconds before a floor the engine did not take is tried again
local WALKERS = { "Water Walking", "Levitate" }

local last -- where they were at the last look a speed was taken from
local ridden -- when they were last carried faster than anyone runs
local wet = false -- whether the engine has them on water
local stood -- the last floor it had them on that was none
local since -- since when they have been on another floor than it says
local tried -- when it was last told
local owed -- the height it was told, until the trip is planned from there
local busy = false

local function Flag(ask, unit)
	if not ask then return false end
	local v = ask(unit)
	if canaccessvalue and not canaccessvalue(v) then return nil end
	return v and true or false
end

local function WalksOnWater()
	local ask = C_UnitAuras and C_UnitAuras.GetAuraDataBySpellName
	for _, name in ipairs(ask and WALKERS or {}) do
		local ok, data = pcall(ask, "player", name, "HELPFUL")
		if not ok or data ~= nil then return true end
	end
	return false
end

-- whether something carries them, as far as their speed tells
local function Moved(map, x, y, now)
	local before = last
	if before and before.map == map and now >= before.at and now - before.at < APART then return before.carried end
	last = { map = map, x = x, y = y, at = now }
	if not before or before.map ~= map or now < before.at or now - before.at > GAP then
		since = nil
		return false
	end
	local speed = sqrt((x - before.x) ^ 2 + (y - before.y) ^ 2) / (now - before.at)
	local own = GetUnitSpeed("player")
	if canaccessvalue and not canaccessvalue(own) then own = nil end
	if speed > JUMP then
		ridden, stood = nil, nil
	elseif speed > FAST then
		ridden = now
	end
	last.carried = speed > FAST or own ~= nil and speed - own > CARRIED
	return last.carried
end

-- The floor over deep water at a spot: the one they last stood on near there, else the lowest, since that is what one
-- comes to from a ship. Nil where there is none known, or one so low that it is a boat's.
local function Over(map, x, y, water)
	local lowest
	local back = stood and stood.map == map and (stood.x - x) ^ 2 + (stood.y - y) ^ 2 <= NEAR ^ 2 and stood.z
	for near = water, water + HIGH do
		local z, _, own = Terrain.Floor(map, x, y, near, 0)
		if own and z > water - DEEP then
			if z < water + ROOM then return end
			if back and abs(z - back) <= SAME then return z end
			lowest = lowest or z
			if not back then break end
		end
	end
	return lowest
end

local function Tower(map, x, y, height)
	for _, dock in pairs(NaviPathData.ns.Docks) do
		local walk = dock.walk
		if walk and dock.map == map and dock.z > ROOM and abs(walk.z - height) > SAME
			and (walk.x - x) ^ 2 + (walk.y - y) ^ 2 <= STOP ^ 2 then
			local z, _, own = Terrain.Floor(map, x, y, walk.z, SAME)
			if own and abs(z - walk.z) <= SAME then return z end
		end
	end
end

-- the floor they must be on where it is not the engine's
local function Real(map, x, y, now)
	local height = Engine.Feet(map, x, y)
	if not height then return end
	local on = Engine.OnWater(map, x, y, height)
	if on ~= nil then wet = on end
	if on == false then stood = { map = map, x = x, y = y, z = height } end
	if wet then
		local ground = Terrain.Height(map, x, y)
		if ground and ground <= height - DEEP and not WalksOnWater() then return Over(map, x, y, height) end
	elseif ridden and now >= ridden and now - ridden < AFTER then
		return Tower(map, x, y, height)
	end
end

local function Look(map, x, y)
	local now = GetTime()
	local carried = Moved(map, x, y, now)
	-- withheld is no answer, and none of these stands on a floor
	if Flag(IsSwimming) ~= false or Air.Falling() or Air.Aloft() or Air.Carried()
		or Flag(UnitIsDeadOrGhost, "player") ~= false then
		since, ridden, owed = nil, nil, nil
		return
	end
	if carried then
		since = nil
		return
	end
	local z = Real(map, x, y, now)
	if not z then
		since = nil
		local height = owed and Engine.Feet(map, x, y)
		if height and abs(height - owed) <= SAME then
			owed = nil
			C_Timer.After(0, Engine.Restart)
		end
		return
	end
	since = since and now >= since and since or now
	if now - since < HOLD or tried and now >= tried and now - tried < AGAIN then return end
	tried, owed = now, z
	Engine.StandOn({ map = map, x = x, y = y, z = z })
end

local Floor = NaviPathData.ns.Floor
local sample = Floor.Sample
function Floor.Sample(map, x, y, ...)
	sample(map, x, y, ...)
	if busy then return end
	busy = true
	local ok, problem = pcall(Look, map, x, y)
	busy = false
	if not ok then Engine.Record("ashore", problem) end
end

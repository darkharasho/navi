-- When you die: the way from where your ghost stands to your body. It is shown in place of any trip, which waits
-- behind it, and goes the moment you live again.
local _, Navi = ...

local Engine, Trip, Line, Terrain, Air = Navi.Engine, Navi.Trip, Navi.Line, Navi.Terrain, Navi.Air
local Usable = Engine.Usable

local WORDS, SAID_FOR = "Follow the line to your body", 5
local TICK = 0.25 -- seconds between looks while dead
local REACH, LEAVE = 38, 45 -- yards from the body at which the game lets you rise, and beyond which the line is back
local DOOR, LEFT_DOOR = 5, 15 -- the same for a dungeon's door, which has to be walked through
local SAME = 2 -- yards the game may move the body's place on telling it again
local STRAY, AGAIN = 15, 3 -- yards off the walk that call for another, and seconds between searches
local ELSEWHERE = 30 -- yards from where no way was found before looking again
local FLOOR = 4 -- yards the walking floor may be from the terrain and still be the ground
local CLOSE = 60 -- yards from the body within which a wrong height for it puts the line far off the ground
-- Yards from it, for each the height may be wrong by, within which its marker is not read for the tilt: further off that
-- is out by 8 degrees at most. A larger number carries an old tilt for longer, which on a walk recorded in the game was
-- further out than the height ever made it.
local PER_YARD = 7
local DIED = 5 -- yards between where you died and the body's place as told, for the height there to be its own
local NEARBY = 4 -- yards a floor at the body may be from the height you died at
local FRESH = 0.5 -- seconds the height the line was drawn from stays that of your feet
local FELL = 2 -- seconds after being seen off the ground in which the height is not to be had
local OVER = 4 -- yards a floor may be over the walking map's height for it
local APART = 3 -- yards between the floors where it lies from which it cannot be told which it lies on

local Corpse = {}
Navi.Corpse = Corpse

local on = true
local ticker
local way -- to the body: goal, path once found, text; Trip shows it as it is
local shown = false -- Trip has it
local near = false -- within reach of the body
local inReach = false -- the game has said so
local walk, searchedAt, failedAt -- the search under way, when it began, and where the last found nothing
local said, dismissed = false, false -- for this death

local Check, End

-- an error puts away the way to this body, and nothing else
local function Guarded(fn, ...)
	local ok, problem = pcall(fn, ...)
	if ok then return end
	Navi.Record("corpse: " .. tostring(problem))
	dismissed = true
	if ticker then ticker:Cancel() end
	ticker = nil
	pcall(End)
end

---------------------------------------------------------------- where the body is
-- on the map you are on, or a larger one round it, which knows of a body in the next zone
local function Told()
	local uiMap = C_Map.GetBestMapForUnit("player")
	while Usable(uiMap) do
		local position = C_DeathInfo.GetCorpseMapPosition(uiMap)
		if Usable(position) then
			local x, y = position:GetXY()
			if Usable(x) and Usable(y) and (x ~= 0 or y ~= 0) then return Engine.MapPoint(uiMap, x, y) end
		end
		local info = C_Map.GetMapInfo(uiMap)
		if not (info and info.mapType > Enum.UIMapType.Continent and info.parentMapID ~= 0) then return end
		uiMap = info.parentMapID
	end
end

-- The height you die at, where Navi knows your feet: the line was drawn from them here a moment ago, and since it began
-- they have passed a spot with one floor, or which of several they are on is a guess (Line.sure). Off the ground or in
-- water the body comes to lie elsewhere. The game tells no height, so without all that there is none to keep.
local function Remember()
	if type(NaviCharDB) ~= "table" then NaviCharDB = {} end
	NaviCharDB.died = nil
	local map, x, y = Engine.Position()
	local now = GetTime()
	if not map or Air.Carried() or Air.Falling() or Air.Aloft() or Line.fellAt and now - Line.fellAt < FELL then return end
	local z = Line.sure and Line.fedAt and now - Line.fedAt <= FRESH and Line.fedMap == map
		and (Line.fedX - x) ^ 2 + (Line.fedY - y) ^ 2 <= DIED ^ 2 and Line.feet
	if z then NaviCharDB.died = { map = map, x = x, y = y, z = z } end
end

local function DiedAt(goal)
	local died = type(NaviCharDB) == "table" and NaviCharDB.died
	if type(died) == "table" and died.map == goal.map and not goal.door
		and (died.x - goal.x) ^ 2 + (died.y - goal.y) ^ 2 <= DIED ^ 2 then
		return died.z
	end
end

-- The floors at a spot: the lowest and highest height there may be there, the floor of a building where Navi has one, the
-- terrain and the walking map's floors, whether those are yet to load and in water; and, with a height died at, the one
-- of them that is near it.
local function Floors(map, x, y, died)
	local floors, pending, wet = Engine.Floors(map, x, y)
	local terrain, built, own = Terrain.Height(map, x, y), nil, nil
	local low, high = terrain or math.huge, terrain or -math.huge
	local function Level(z)
		if not z then return end
		low, high = math.min(low, z), math.max(high, z)
		if died and math.abs(z - died) <= NEARBY and not (own and math.abs(own - died) <= math.abs(z - died)) then own = z end
	end
	Level(terrain)
	for _, z in ipairs(floors) do
		-- the floors of buildings, where Navi has them, are finer than the walking map
		local fine, known
		if Terrain.Floor then fine, known = Terrain.Floor(map, x, y, z, OVER) end
		if known then z, built = fine, fine end
		Level(z)
	end
	if Terrain.Levels then
		local least, most = Terrain.Levels(map, x, y)
		Level(least)
		Level(most)
		-- the one you died on may be neither
		local mine, _, real = nil, nil, nil
		if died and Terrain.Floor then mine, _, real = Terrain.Floor(map, x, y, died, NEARBY) end
		if real then Level(mine) end
	end
	return low, high, built, terrain, floors, pending, wet, own
end

-- whether there is but one floor at a spot, and these feet on it
function Corpse.OneFloor(map, x, y, feet)
	local low, high, _, _, _, pending = Floors(map, x, y)
	return not pending and high - low <= APART and feet >= low - APART and feet <= high + APART
end

-- The height the body lies at, as far as known, and the yards from it within which that is not sure enough: the game
-- tells its place on the map only, so there may be another floor over or under it, and in water it may lie on the bed.
-- goal.from says what the height is: "died", that of the floor you died on; "floor", "terrain", or "between" floors.
local function Height(goal)
	if goal.settled then return goal.height, goal.unsure end
	local low, high, built, terrain, floors, pending, wet, own = Floors(goal.map, goal.x, goal.y, DiedAt(goal))
	if own then
		goal.height, goal.unsure, goal.from, goal.sure = own, 0, "died", not wet
	elseif high - low <= APART then
		goal.height, goal.from = built or terrain or floors[1], built and "floor" or "terrain"
		local off = goal.height and math.max(high - goal.height, goal.height - low) or 0
		goal.unsure = math.max((pending or wet) and CLOSE or 0, PER_YARD * off)
		-- one floor, and nothing that may put it elsewhere
		goal.sure = goal.height ~= nil and not (pending or wet)
	else
		-- half way, it is out by the least it can be
		goal.height, goal.from = (low + high) / 2, "between"
		goal.unsure = math.max(CLOSE, PER_YARD * (high - low) / 2)
		goal.sure = false
	end
	-- the models' floors may be yet to load
	goal.settled = not pending and NaviPathData ~= nil and NaviPathData.floors ~= nil
	goal.sure = goal.sure and goal.settled
	return goal.height, goal.unsure
end

-- The height of the body over the feet of a ghost at a spot, or nothing and a guess where it is not known well enough to
-- draw by from there; the third value is true where the body's height is sure. The line knows the feet best, off the
-- ground too, while it is drawn.
local function Rise(goal, map, x, y)
	local body, unsure = Height(goal)
	goal.distance = math.sqrt((x - goal.x) ^ 2 + (y - goal.y) ^ 2)
	local terrain, floor = Terrain.Height(map, x, y), Engine.Feet(map, x, y)
	if not (body and (terrain or floor)) then return end
	local feet = floor and not (terrain and math.abs(floor - terrain) <= FLOOR) and floor or terrain
	if Line.feet and math.abs(Line.feet - feet) <= FLOOR then feet = Line.feet end
	if goal.distance < unsure then return nil, body - feet end
	return body - feet, nil, goal.sure
end

local function Goal(map, x, y, door)
	local goal = { map = map, x = x, y = y, label = "Your body", corpse = true, door = door }
	goal.Rise = function(...) return Rise(goal, ...) end
	return goal
end

-- A ghost's body, or the door of the dungeon it is in. Inside anywhere there is nothing to lead by, and in a
-- battleground nothing to lead to.
local function Find()
	local ghost = UnitIsGhost("player")
	ghost = Usable(ghost) and ghost
	local instance, kind = IsInInstance()
	if not Usable(instance) then return end
	if instance then
		local id = select(8, GetInstanceInfo())
		NaviCharDB.diedIn = (kind == "party" or kind == "raid") and Usable(id) and id or nil
		return
	end
	if not ghost then
		NaviCharDB.diedIn = nil
		return
	end
	local door = NaviCharDB.diedIn and Engine.Entrance(NaviCharDB.diedIn)
	if door then return Goal(door.map, door.x, door.y, true) end
	local map, x, y = Told()
	if map then return Goal(map, x, y) end
end

---------------------------------------------------------------- the line
local function Show()
	if not said then
		said = true
		local this = way
		way.text = WORDS
		C_Timer.After(SAID_FOR, function()
			this.text = nil
			if way == this and shown then Guarded(Trip.Lead, way) end
		end)
	end
	shown = true
	Trip.Lead(way)
end

local function Hide()
	if not shown then return end
	shown = false
	Trip.Lead(nil)
end

local function CancelSearch()
	if walk then Engine.CancelWalk(walk) end
	walk = nil
end

function End()
	CancelSearch()
	way, near, searchedAt, failedAt = nil, false, nil, nil
	Hide()
end

local function Search()
	CancelSearch()
	Engine.LoadMaps()
	local this, map, x, y = way, Engine.Position()
	searchedAt = GetTime()
	local job
	job = Engine.GhostWalk(way.goal, function(path)
		if way ~= this or walk ~= job then return end
		walk = nil
		failedAt = not path and { map = map, x = x, y = y } or nil
		-- the walk found before stays when there is none from here
		if not path then return end
		way.path = path
		if not near then Guarded(Show) end
	end)
	walk = job
end

local function Follow()
	local map, x, y = Engine.Position()
	if not map then return end
	Engine.Follow()
	local goal = way.goal
	local reach = goal.door and (near and LEFT_DOOR or DOOR) or near and LEAVE or REACH
	near = not goal.door and inReach or map == goal.map and (x - goal.x) ^ 2 + (y - goal.y) ^ 2 <= reach ^ 2
	if near then return Hide() end
	local astray = not way.path or not Engine.OnWalk(way.path, STRAY)
	local due = not searchedAt or GetTime() - searchedAt >= AGAIN
	local hopeless = failedAt and failedAt.map == map and (x - failedAt.x) ^ 2 + (y - failedAt.y) ^ 2 < ELSEWHERE ^ 2
	if astray and due and not walk and not hopeless then Search() end
	if way.path and not shown then Show() end
end

---------------------------------------------------------------- dying and living
local function Alive()
	if ticker then ticker:Cancel() end
	ticker, said, dismissed, inReach = nil, false, false, false
	NaviCharDB.diedIn, NaviCharDB.died = nil, nil
	End()
end

function Check()
	if type(NaviCharDB) ~= "table" then NaviCharDB = {} end
	if not Engine.Down() then return Alive() end
	ticker = ticker or C_Timer.NewTicker(TICK, function() Guarded(Check) end)
	local goal = Find()
	if not (goal and on and not dismissed) then return End() end
	local was = way and way.goal
	if not (was and was.map == goal.map and (was.x - goal.x) ^ 2 + (was.y - goal.y) ^ 2 <= SAME ^ 2) then
		End()
		way = { goal = goal }
	end
	Follow()
end

-- Puts the line away until the next death. False when there is none to speak of; within reach of the body, where it is
-- only out of sight, nothing is done.
function Corpse.Dismiss()
	if way and near then return true end
	if not shown then return false end
	dismissed = true
	End()
	return true
end

function Corpse.SetOn(wanted)
	on = wanted
	if ticker then Guarded(Check) end
end

local events = CreateFrame("Frame")
for _, event in ipairs({ "PLAYER_ENTERING_WORLD", "PLAYER_DEAD", "PLAYER_ALIVE", "PLAYER_UNGHOST", "CORPSE_IN_RANGE",
	"CORPSE_OUT_OF_RANGE" }) do
	events:RegisterEvent(event)
end
events:SetScript("OnEvent", function(_, event)
	if event == "PLAYER_DEAD" then
		local ok, problem = pcall(Remember)
		if not ok then Navi.Record("corpse: " .. tostring(problem)) end
	end
	-- after a loading screen which floor you are on is a guess again
	if event == "PLAYER_ENTERING_WORLD" then Line.sure = false end
	if event == "CORPSE_IN_RANGE" then
		inReach = true
	elseif event == "CORPSE_OUT_OF_RANGE" then
		inReach = false
	end
	Guarded(Check)
end)

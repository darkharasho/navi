-- Caves the walking maps end in: past a point inside there is no floor in them, only the hill overhead. Navi.Caves can
-- find nothing under a spot there, so it would be led to on the hilltop. What lives in such a cave is led to where its
-- map ends instead, as a dungeon's own are to its door.
-- Found by laying all of Questie's spots over the game's own building floors: these are the caves with more than a
-- spot or two on a floor that the walking maps have not got.
local _, Navi = ...

local LIVES = 0.8 -- of all a monster's spots in the cave, from which it is one of the cave's
local CHUNK = 100 -- spots gone through between looks at the clock
local DOOR = 60 -- yards from where the map ends within which a dungeon's door is one past it

-- cave: the box all its own live in; past: the part of it the maps have not got; x, y, z: the last floor before that.
-- Boxes are south, north, east, west.
local CAVES = {
	-- Blackfathom Deeps, outside the dungeon: the bottom of the pool, by the tunnel
	{ map = 1, x = 4151, y = 896, z = -17, cave = { 4100, 4370, 640, 1010 }, past = { 4166, 4370, 640, 1010 } },
	-- Shadow Hold in Felwood: the foot of the ramp down
	{ map = 1, x = 5260, y = -656, z = 259, cave = { 4900, 5450, -760, -380 }, past = { 5261, 5450, -760, -400 } },
	-- the Sunken Temple, outside the dungeon: the pool at the bottom of the way in
	{ map = 0, x = -10404, y = -3836, z = -41, cave = { -10420, -10270, -4080, -3835 },
		past = { -10400, -10270, -4080, -3838 } },
	-- the back of the cave at the top of Jintha'Alor
	{ map = 0, x = -738, y = -3779, z = 234, cave = { -775, -740, -3800, -3770 }, past = { -775, -740, -3800, -3770 } },
}

local Unmapped = {}
Navi.Unmapped = Unmapped

local function In(box, x, y) return x >= box[1] and x <= box[2] and y >= box[3] and y <= box[4] end

-- The cave that one monster or object lives in, by its spots, if some of them are past where the map of it ends.
-- `pause` is called where the rest may be put off to the next frame.
function Unmapped.WayIn(spots, pause)
	for _, cave in ipairs(CAVES) do
		local inside, past = 0, false
		for i, spot in ipairs(spots) do
			if i % CHUNK == 0 then pause() end
			if spot.map == cave.map and In(cave.cave, spot.x, spot.y) then
				inside = inside + 1
				past = past or In(cave.past, spot.x, spot.y)
			end
		end
		if past and inside >= LIVES * #spots then return cave end
	end
end

-- whether a spot of a cave's own is past where its map ends
function Unmapped.Past(cave, map, x, y) return map == cave.map and In(cave.past, x, y) end

-- the cave whose map ends short of this dungeon's door
function Unmapped.Door(map, x, y)
	for _, cave in ipairs(CAVES) do
		if map == cave.map and (x - cave.x) ^ 2 + (y - cave.y) ^ 2 <= DOOR ^ 2 then return cave end
	end
end

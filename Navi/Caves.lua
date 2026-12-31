-- Which quest spots are under the ground. Questie says where a spot is but not how high, and the walk to a point with no
-- height ends on whichever storey is cheapest to reach, so a spot in a cave is led to on the hill over it. For most spots
-- with another floor over or under them the engine's data has the height they really have (ns.SpawnHeights, Navi.Heights). Any other gets
-- a floor to be led to on evidence only, taken one monster or object at a time:
--   it is surely below when a walkable floor lies deep under the terrain and nothing can be walked on at the top;
--   with both, it is below when nearly all of the monster's spots about it lie over a floor too, as they do in a mine
--   under a gentle hill, and the monster is one of the cave: a good part of all its spots lie over floors;
--   or when a spot near it that is below already is on the same floor.
-- Any other keeps no height, so what is really on the surface over a cave stays there.
local _, Navi = ...

local Engine, Terrain = Navi.Engine, Navi.Terrain

local DEEP = 8 -- yards under the terrain that are a cave and not a cellar step or a dip in the data
local TOP = 4 -- yards under the terrain still counted as the top: the ground, and anything built over it
local NEAR = 100 -- yards between two spots of one monster in the same cave
local STEP = 15 -- yards their floors may differ in height
local ABOUT, FEW, MOST = 60, 5, 0.8 -- yards about a spot, how many spots it takes there, and the share over floors
local SPREAD = 25 -- yards in height that floors about a spot may differ by and be one cave's
local LIVES = 0.4 -- of all a monster's spots over floors, below which it roams the surface
local SLICE = 0.4 -- ms of decoding the walking maps in a frame
local WAITED = 2 -- the same while a line waits for it: within what the engine itself takes to search for a way
local WATER = 2 -- the walking map's value for swimming
local MOSTLY = 0.8 -- of a goal's spots in a cave, at which those outside it are left out
local BESIDE = 150 -- yards from a spot in the cave within which they are; farther off is a camp of its own

local Caves = {}
Navi.Caves = Caves

local judged = {} -- by a monster's spots, their floors
local looked = {} -- by place key: false with no floor deep under it, else whether the top is walked and the floors below
local grounds = {} -- by place key, the ground over a floor deep under it, or false

-- the ground over a floor deep under this spot, if there is one
local function Deep(map, x, y)
	local ground = Terrain.Height(map, x, y)
	if not ground then return end
	for _, off in ipairs({ { 0, 0 }, { 4, 0 }, { -4, 0 }, { 0, 4 }, { 0, -4 } }) do
		local floor = Terrain.Floor(map, x + off[1], y + off[2], ground - DEEP, 0)
		if floor and floor <= ground - DEEP then return ground end
	end
end

local noted, taken = {}, {} -- the heights the data has: by map and whole yards; which clusters were taken in

local function Spot(map, x, y) return (map * 1e5 + x + 5e4) * 1e5 + y + 5e4 end

local function Take(map, list)
	for i = 1, #list, 3 do noted[Spot(map, list[i], list[i + 1])] = list[i + 2] end
end

-- the height a spot is known to have; the walking maps must be loaded
local function Height(place)
	local map, grid = place.map, NaviPathData.ns.PathGrid
	local st = grid.State(map)
	if not st then return end
	if not taken[map] then
		taken[map] = {}
		Take(map, Navi.Heights[map] or {})
	end
	local heights = NaviPathData.ns.SpawnHeights[map]
	local x, y = math.floor(place.x + 0.5), math.floor(place.y + 0.5)
	local best, least
	for dx = -1, 1 do -- one either way for the rounding, which may also put it in the next cluster
		for dy = -1, 1 do
			local k = grid.locate(st, x + dx, y + dy)
			if k and not taken[map][k] then
				taken[map][k] = true
				local list = {}
				for v in (heights and heights[k + 1] or ""):gmatch("%S+") do list[#list + 1] = tonumber(v) end
				Take(map, list)
			end
			local z = noted[Spot(map, x + dx, y + dy)]
			local off = math.abs(x + dx - place.x) + math.abs(y + dy - place.y)
			if z and (not least or off < least) then best, least = z, off end
		end
	end
	return best
end

local function Ground(place)
	local key = Navi.QuestSources.Key(place)
	if grounds[key] == nil then
		if not Terrain.Has(place.map) then return end
		local ground = Deep(place.map, place.x, place.y)
		if not ground then
			local z = Height(place)
			ground = z and Terrain.Height(place.map, place.x, place.y)
			if ground and z > ground - DEEP then ground = nil end
		end
		grounds[key] = ground or false
	end
	return grounds[key] or nil
end

-- the cells at and beside a spot, the spot's own first
local function Cells(st, x, y)
	local grid, cells = NaviPathData.ns.PathGrid, {}
	for _, dx in ipairs({ 0, -1, 1 }) do
		for _, dy in ipairs({ 0, -1, 1 }) do
			local k, cell = grid.locate(st, x + dx * st.cs, y + dy * st.cs)
			if k then cells[#cells + 1] = { k = k, cell = cell } end
		end
	end
	return cells
end

-- What is walked on at a spot, from the clusters in `held`.
local function Look(st, held, x, y, ground)
	local seen = { top = false }
	for _, at in ipairs(Cells(st, x, y)) do
		local cluster = held[at.k]
		if cluster then
			local values, heights, floors = cluster.values, cluster.heights, cluster.floors
			local node = at.cell
			while node do
				if values[node + 1] ~= 0 then
					local z = heights[node + 1]
					if z >= ground - TOP then
						seen.top = true
					elseif z <= ground - DEEP and values[node + 1] ~= WATER then
						seen[#seen + 1] = z
					end
				end
				if node == at.cell then node = floors[-(at.cell + 1)] else node = node + 1 end
				if node and floors[node + 1] ~= at.cell then node = nil end
			end
		end
	end
	return seen
end

-- One cluster of the walking maps, decoded a slice a frame. The engine's decoder slices only when a deadline is set, so
-- it is run in a thread of its own with one set for exactly as long as it runs: nothing else can then be made to yield.
local function Cluster(grid, st, k, slice)
	local decoding = coroutine.create(grid.grid)
	while true do
		grid.Deadline(debugprofilestop() + slice)
		local ok, values = coroutine.resume(decoding, st, k)
		grid.Deadline(math.huge)
		if not ok then error(values, 0) end
		if coroutine.status(decoding) == "dead" then
			-- taken hold of at once: the engine may drop it again
			return values and { values = values, heights = st.z[k], floors = st.at[k] }
		end
		coroutine.yield()
	end
end

-- Looks at what is walked on at each spot, decoding the clusters it lies in.
local function Walked(map, spots, pause, slice)
	local grid = NaviPathData.ns.PathGrid
	local st = grid.State(map)
	if not st or not coroutine.running() then return end
	local held = {}
	for _, spot in ipairs(spots) do
		for _, at in ipairs(Cells(st, spot.x, spot.y)) do
			if held[at.k] == nil then held[at.k] = Cluster(grid, st, at.k, slice) or false end
		end
		looked[spot.key] = Look(st, held, spot.x, spot.y, spot.ground)
		pause()
	end
end

-- the floor of `seen` closest to the spot that is level enough with another to be the same cave's
local function Level(seen, z)
	for _, floor in ipairs(seen) do
		if math.abs(floor - z) <= STEP then return floor end
	end
end

-- the spots in squares, to find those near one without going through them all
local function Index(spots, pause)
	local squares = {}
	for _, place in ipairs(spots) do
		local key = place.map .. ":" .. math.floor(place.x / NEAR) .. ":" .. math.floor(place.y / NEAR)
		squares[key] = squares[key] or {}
		table.insert(squares[key], place)
		pause()
	end
	-- calls fn for each spot within `yards`; one it returns true for is taken out
	return function(from, yards, fn)
		local cx, cy = math.floor(from.x / NEAR), math.floor(from.y / NEAR)
		for x = cx - 1, cx + 1 do
			for y = cy - 1, cy + 1 do
				local square = squares[from.map .. ":" .. x .. ":" .. y] or {}
				for i = #square, 1, -1 do
					local place = square[i]
					if (place.x - from.x) ^ 2 + (place.y - from.y) ^ 2 <= yards ^ 2 and fn(place) then
						square[i] = square[#square]
						square[#square] = nil
					end
					pause()
				end
			end
		end
	end
end

-- the floor under a spot that nearly all the spots about it have too
local function Shared(near, place, seen, top)
	local count, others = 0, {}
	near(place, ABOUT, function(other)
		count = count + 1
		local key = Navi.QuestSources.Key(other)
		others[#others + 1] = not top[key] and looked[key] or nil
	end)
	if count < FEW then return end
	for _, floor in ipairs(seen) do
		local over = 0
		for _, other in ipairs(others) do
			for _, z in ipairs(other) do
				if math.abs(z - floor) <= SPREAD then
					over = over + 1
					break
				end
			end
		end
		if over >= MOST * count then return floor end
	end
end

-- the floors of one monster's or object's spots, by place key
local function Judge(spots, pause)
	local floors, below, open, waiting = {}, {}, {}, {}
	local top = {} -- those known to be on the ground
	local function Below(place, z)
		floors[Navi.QuestSources.Key(place)] = z
		below[#below + 1] = place
	end
	local over = 0
	for _, place in ipairs(spots) do
		local key = Navi.QuestSources.Key(place)
		local seen = looked[key]
		local z = seen and Height(place)
		if z and z > grounds[key] - DEEP then
			top[key] = true
		else
			if z then Below(place, z) end
			if seen and (z or seen[1]) then over = over + 1 end
		end
		pause()
	end
	local near = over >= LIVES * #spots and Index(spots, pause) -- none for a monster that roams the surface
	for _, place in ipairs(spots) do
		local key = Navi.QuestSources.Key(place)
		local seen = looked[key]
		if seen and seen[1] and not floors[key] and not top[key] then
			local z = not seen.top and seen[1] or near and Shared(near, place, seen, top)
			if z then
				Below(place, z)
			else
				open[key], waiting[#waiting + 1] = seen, place
			end
		end
		pause()
	end
	-- from each spot below to those still waiting, which thin out as they are taken
	local left, rest = #waiting, Index(waiting, pause)
	local i = 1
	while below[i] and left > 0 do
		local z = floors[Navi.QuestSources.Key(below[i])]
		rest(below[i], NEAR, function(place)
			local key = Navi.QuestSources.Key(place)
			local level = open[key] and Level(open[key], z)
			if not level then return floors[key] ~= nil end
			open[key], left = nil, left - 1
			Below(place, level)
			return true
		end)
		i = i + 1
	end
	return floors
end

-- what was found out is kept only while quests are followed
function Caves.Forget() judged, looked, grounds, noted, taken = {}, {}, {}, {}, {} end

-- what was seen at a spot, for the specs and sweeps
function Caves.Looked(key) return looked[key] end

-- whether a place has no floor deep under it, and so is led to without a height whatever the walking maps say
function Caves.Open(place)
	local seen = looked[Navi.QuestSources.Key(place)]
	if seen ~= nil then return seen == false end
	return not (Engine.LoadMaps() and Ground(place))
end

-- whether so many of a goal's spots have a floor deep under them that it may turn out to be a cave's (MOSTLY). Known
-- without reading the walking maps.
function Caves.MayHold(groups, pause)
	local all = 0
	for _, spots in ipairs(groups) do all = all + #spots end
	local open = 0
	for _, spots in ipairs(groups) do
		for _, place in ipairs(spots) do
			if Caves.Open(place) then open = open + 1 end
			if all - open < MOSTLY * all then return false end
			pause()
		end
	end
	return all > 0
end

-- Whether settling could leave out the open spot `near`, which a line to it must then wait for: a spot with a floor
-- deep under it is beside it, and so many have one that the goal may turn out to be a cave's.
function Caves.MayDrop(near, groups, pause)
	for _, spots in ipairs(groups) do
		for _, place in ipairs(spots) do
			if place.map == near.map and (place.x - near.x) ^ 2 + (place.y - near.y) ^ 2 <= BESIDE ^ 2
				and not Caves.Open(place) then
				return Caves.MayHold(groups, pause)
			end
			pause()
		end
	end
	return false
end

local function Beside(spot, spots)
	for _, other in ipairs(spots) do
		if other.map == spot.map and (other.x - spot.x) ^ 2 + (other.y - spot.y) ^ 2 <= BESIDE ^ 2 then return true end
	end
	return false
end

-- The places to go to once they are settled: where most of a goal's spots are in a cave, those just outside it are
-- left out, or the line is over at them, short of the way in. A dungeon's way in is no spot, and stays.
function Caves.Held(places, groups, pause)
	local rest, inside, all = {}, {}, 0
	for _, spots in ipairs(groups) do
		for _, place in ipairs(spots) do
			all = all + 1
			if place.z then inside[#inside + 1] = place else rest[#rest + 1] = place end
			pause()
		end
	end
	if #rest == 0 or #inside < MOSTLY * all then return places end
	local outside = {}
	for _, place in ipairs(rest) do
		if Beside(place, inside) then outside[place] = true end
		pause()
	end
	local held = {}
	-- (a goal kept from an earlier look may have a plain list, left by this)
	for _, cell in ipairs(places.cells or { places }) do
		for _, place in ipairs(cell) do
			if not outside[place] then held[#held + 1] = place end
			pause()
		end
	end
	return held
end

-- Gives the places that are in a cave their floor. `groups` holds the places of each monster or object apart. `waited`:
-- nothing is shown until this is done.
function Caves.Settle(groups, pause, waited)
	if not (groups[1] and Engine.LoadMaps()) then return end
	local wanted = {} -- by map, the spots still to be looked at
	for _, spots in ipairs(groups) do
		for _, place in ipairs(spots) do
			local key = Navi.QuestSources.Key(place)
			if looked[key] == nil then
				local ground = Ground(place)
				if ground then
					wanted[place.map] = wanted[place.map] or {}
					table.insert(wanted[place.map], { key = key, x = place.x, y = place.y, ground = ground })
				elseif Terrain.Has(place.map) then
					looked[key] = false
				end
			end
			pause()
		end
	end
	for map, spots in pairs(wanted) do Walked(map, spots, pause, waited and WAITED or SLICE) end
	for _, spots in ipairs(groups) do
		if spots[1] then
			-- the same monster's spots are asked about at every look: judged once
			local name = #spots .. " " .. Navi.QuestSources.Key(spots[1]) .. " " .. Navi.QuestSources.Key(spots[#spots])
			local floors = judged[name]
			if not floors then
				floors = Judge(spots, pause)
				local whole = true
				for _, place in ipairs(spots) do
					whole = whole and looked[Navi.QuestSources.Key(place)] ~= nil
					pause()
				end
				if whole then judged[name] = floors end
			end
			for _, place in ipairs(spots) do
				place.z = floors[Navi.QuestSources.Key(place)]
				pause()
			end
		end
	end
end

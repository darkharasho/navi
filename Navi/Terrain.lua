-- Ground heights from the game's terrain, between the points it has. The data is Navi_Maps/Terrain, written by
-- tools/import_terrain.py, which says how it is packed.
local _, Navi = ...

local floor, byte = math.floor, string.byte

local CELL = 1600 / 3 / 128 -- yards: a tile has 128 cells a side
local ORIGIN = 32 * 1600 / 3 -- world x and y of the north-west corner of the first tile
local STEP = 0.1 -- yards, the unit the data is in
local CHUNKS, BLOCKS = 256, 24 -- decoded ones kept, twice over

local Terrain = {}
Navi.Terrain = Terrain

-- The newest generation and the one before it: when the newest is full the older one is dropped, so what is near
-- the player stays and nothing has to be sorted.
function Terrain.Cache(limit)
	local new, old, count = {}, {}, 0
	local cache = {}
	function cache.get(key)
		local value = new[key]
		if value ~= nil then return value end
		value = old[key]
		if value ~= nil then cache.put(key, value) end
		return value
	end
	function cache.put(key, value)
		if count >= limit then new, old, count = {}, new, 0 end
		new[key], count = value, count + 1
	end
	return cache
end

local chunks, blocks = Terrain.Cache(CHUNKS), Terrain.Cache(BLOCKS)

local function Data(map)
	local all = NaviPathData and NaviPathData.terrain
	return all and all[map]
end

-- whether there are any heights for a continent
function Terrain.Has(map) return Data(map) ~= nil end

-- the squares of a chunk, a cell each, where the terrain is cut out for a way in: 8 bytes, a row of 8 bits each
local function Holes(map, row, column)
	local all = NaviPathData.holes
	return all and all[map] and all[map][row * 1024 + column]
end

local function Block(data, map, key)
	local id = map * 65536 + key
	local raw = blocks.get(id)
	if raw == nil then
		local packed = data[key]
		local bytes = packed and C_EncodingUtil.DecodeBase64(packed)
		raw = bytes and C_EncodingUtil.DecompressString(bytes, Enum.CompressionMethod.Zlib) or false
		blocks.put(id, raw)
	end
	return raw
end

local at -- the next byte of the block being unpacked

local function Difference(raw)
	local v = byte(raw, at)
	at = at + 1
	if v == 255 then
		local low, high = byte(raw, at, at + 1)
		v, at = low + high * 256, at + 2
	end
	if v % 2 == 0 then return v / 2 end
	return -(v + 1) / 2
end

-- 81 corners, row by row southwards, then 64 middles, in units of STEP
local function Unpack(raw, offset)
	local low, high = byte(raw, offset + 1, offset + 2)
	local t = { low + high * 256 - (high >= 128 and 65536 or 0) }
	at = offset + 3
	for i = 2, 81 do
		local guess
		if i <= 9 then
			guess = t[i - 1]
		elseif (i - 1) % 9 == 0 then
			guess = t[i - 9]
		else
			guess = t[i - 1] + t[i - 9] - t[i - 10]
		end
		t[i] = guess + Difference(raw)
	end
	for r = 0, 7 do
		for c = 0, 7 do
			local a = r * 9 + c + 1
			t[82 + r * 8 + c] = floor((t[a] + t[a + 1] + t[a + 9] + t[a + 10] + 2) / 4) + Difference(raw)
		end
	end
	return t
end

local function Chunk(map, row, column)
	local id = (map * 1024 + row) * 1024 + column
	local chunk = chunks.get(id)
	if chunk ~= nil then return chunk end
	local data = Data(map)
	if not data then return false end -- not remembered: the data may yet be loaded
	local raw = Block(data, map, floor(row / 4) * 256 + floor(column / 4))
	chunk = false
	if raw then
		local slot = (row % 4) * 4 + column % 4
		local low, high = byte(raw, slot * 2 + 1, slot * 2 + 2)
		local offset = low + high * 256
		if offset > 0 then
			chunk = Unpack(raw, offset)
			chunk.holes = Holes(map, row, column)
		end
	end
	chunks.put(id, chunk)
	return chunk
end

-- Whether the terrain is cut out at a spot, as at a way in. Read off the list of holes alone: no heights are unpacked.
function Terrain.Hole(map, x, y)
	local u, v = (ORIGIN - x) / CELL, (ORIGIN - y) / CELL
	if not (NaviPathData and u >= 0 and u < 8192 and v >= 0 and v < 8192) then return false end
	local i, j = floor(u), floor(v)
	local holes = Holes(map, floor(i / 8), floor(j / 8))
	return holes ~= nil and floor(byte(holes, i % 8 + 1) / 2 ^ (j % 8)) % 2 == 1
end

-- The height of the ground at a spot, in yards, or nil where there is none. Each cell is four triangles about its
-- middle point, as the game draws it.
function Terrain.Height(map, x, y)
	local u, v = (ORIGIN - x) / CELL, (ORIGIN - y) / CELL -- cells south and east
	if not (u >= 0 and u < 8192 and v >= 0 and v < 8192) then return end
	local i, j = floor(u), floor(v)
	local t = Chunk(map, floor(i / 8), floor(j / 8))
	if not t then return end
	local r, c = i % 8, j % 8
	if t.holes and floor(byte(t.holes, r + 1) / 2 ^ c) % 2 == 1 then return end
	local south, east = u - i, v - j
	local corner = r * 9 + c + 1
	local a, b, d, e, m = t[corner], t[corner + 1], t[corner + 9], t[corner + 10], t[82 + r * 8 + c]
	local height
	if south <= east then
		if south <= 1 - east then
			height = a + (b - a) * east + (2 * m - a - b) * south -- north
		else
			height = b + (e - b) * south + (2 * m - b - e) * (1 - east) -- east
		end
	elseif south <= 1 - east then
		height = a + (d - a) * south + (2 * m - a - d) * east -- west
	else
		height = d + (e - d) * east + (2 * m - d - e) * (1 - south) -- south
	end
	return height * STEP
end

local STRIDE = 3 -- yards between looks along a line of sight
local OVER = 0.75 -- yards the ground must stand above it
local CLIMB = 3.5 -- yards a floor may rise in a stride
local SIGHT = 400 -- yards: no line of sight to the line is longer, and floors are not read along one that is

-- The ground along a line of sight: the floor that goes on from the height followed, or the terrain where no floors
-- are known.
local function Under(map, x, y, followed)
	if followed then
		-- the highest within a stride's climb
		local height, known = Terrain.Floor(map, x, y, followed + CLIMB, 0, true)
		if known and height then return height, height end
	end
	local height = Terrain.Height(map, x, y)
	return height, followed and (height or followed)
end

-- Whether the ground hides the spot x, y, z from an eye at ex, ey, ez: two looks running find it in the way. The
-- yards nearest each end are left out, where the eye and the spot touch ground of their own.
function Terrain.Blocked(map, ex, ey, ez, x, y, z)
	local dx, dy, dz = x - ex, y - ey, z - ez
	local length = (dx * dx + dy * dy + dz * dz) ^ 0.5
	-- an eye under the ground is in a hollow of some kind, and would see nothing
	local followed, known
	local floors = Terrain.Floor ~= nil and length < SIGHT
	if floors then followed, known = Terrain.Floor(map, ex, ey, ez, 0, true) end
	local above = not known and Terrain.Height(map, ex, ey)
	if above and above > ez then return false end
	followed = floors and (followed or ez) or nil
	local found = false
	for d = STRIDE, length - STRIDE, STRIDE do
		local t = d / length
		local ground
		ground, followed = Under(map, ex + dx * t, ey + dy * t, followed)
		local over = ground ~= nil and ground - (ez + dz * t) > OVER
		if over and found then return true end
		found = over
	end
	return false
end

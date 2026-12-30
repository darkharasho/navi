-- Where a wall, or anything else one cannot walk through, stands in the way of somebody on foot. The data is
-- Navi_Maps/Walls, written by tools/import_walls.py, which says how it is packed.
local _, Navi = ...

local floor, byte = math.floor, string.byte
local Terrain = Navi.Terrain

local SPACE = 1600 / 3 / 512 -- yards a square
local ORIGIN = 32 * 1600 / 3 -- world x and y of the north-west corner of the first tile
local STOREY = 4 -- yards
local EDGE = 1.2 -- yards from the next storey within which what is known there counts as well
local LAYER = 2 + 32 * 16 -- bytes of a storey of a chunk
local RIM = 2 -- squares round a chunk that have a say in how near a wall is in it
local WIDE = 32 + 2 * RIM

local Walls = {}
Navi.Walls = Walls

local blocks, storeys = Terrain.Cache(12), Terrain.Cache(64)

-- a block's bytes and where each of its 16 chunks begins in them, 0 for one with nothing in the way
local function Block(data, map, key)
	local id = map * 65536 + key
	local block = blocks.get(id)
	if block == nil then
		local packed = data[key]
		local bytes = packed and C_EncodingUtil.DecodeBase64(packed)
		local raw = bytes and C_EncodingUtil.DecompressString(bytes, Enum.CompressionMethod.Zlib)
		block = false
		if raw then
			block = { raw = raw }
			for slot = 0, 15 do
				local a, b, c = byte(raw, slot * 4 + 1, slot * 4 + 3)
				block[slot] = a + b * 256 + c * 65536
			end
		end
		blocks.put(id, block)
	end
	return block
end

-- the bytes of a chunk's block, and where the chunk begins in them: 0 where nothing stands about it
local function Chunk(data, map, row, column)
	local block = Block(data, map, floor(row / 4) * 256 + floor(column / 4))
	if not block then return nil, 0 end
	return block.raw, block[row % 4 * 4 + column % 4]
end

local function Find(raw, at, storey)
	if at == 0 then return end
	local first = at + 2
	for _ = 1, byte(raw, at + 1) do
		local a, b = byte(raw, first, first + 1)
		local number = a + b * 256
		if number >= 32768 then number = number - 65536 end
		if number == storey then return first + 2 end
		if number > storey then return end
		first = first + LAYER
	end
end

-- A storey of a chunk as a byte a square: how near a wall is (Walls.Near), 4 more where one is on the way to the square
-- to the east, 8 more to the south. False where there is none in it or beside it.
local own, near, line = {}, {}, {}
local function Unpack(data, map, row, column, storey)
	local any = false
	for i = 0, WIDE * WIDE - 1 do own[i], near[i] = 0, 0 end
	for r = -1, 1 do
		for c = -1, 1 do
			local raw, at = Chunk(data, map, row + r, column + c)
			local first = Find(raw, at, storey)
			if first then
				any = true
				for u = r < 0 and 32 - RIM or 0, r > 0 and RIM - 1 or 31 do
					local to = (u + r * 32 + RIM) * WIDE + c * 32 + RIM
					for v = c < 0 and 32 - RIM or 0, c > 0 and RIM - 1 or 31, 2 do
						local two = byte(raw, first + u * 16 + v / 2)
						if two > 0 then own[to + v], own[to + v + 1] = two % 16, floor(two / 16) end
					end
				end
			end
		end
	end
	if not any then return false end
	-- a square's own wall, then the squares beside that or beside one between the two, then those about them
	for i = 0, WIDE * WIDE - 1 do
		local mark = own[i]
		if mark > 0 then
			local u, v = floor(i / WIDE), i % WIDE
			if mark % 2 == 1 then
				near[i] = 3
				if u > 0 and near[i - WIDE] < 2 then near[i - WIDE] = 2 end
				if v > 0 and near[i - 1] < 2 then near[i - 1] = 2 end
				if u < WIDE - 1 and near[i + WIDE] < 2 then near[i + WIDE] = 2 end
				if v < WIDE - 1 and near[i + 1] < 2 then near[i + 1] = 2 end
			end
			if mark % 4 >= 2 then
				if near[i] < 2 then near[i] = 2 end
				if v < WIDE - 1 and near[i + 1] < 2 then near[i + 1] = 2 end
			end
			if mark >= 4 then
				if near[i] < 2 then near[i] = 2 end
				if u < WIDE - 1 and near[i + WIDE] < 2 then near[i + WIDE] = 2 end
			end
		end
	end
	local rows = {}
	for u = 0, 31 do
		for v = 0, 31 do
			local i = (u + RIM) * WIDE + v + RIM
			local value = near[i]
			if value == 0 and (near[i - 1] >= 2 or near[i + 1] >= 2 or near[i - WIDE] >= 2 or near[i + WIDE] >= 2) then value = 1 end
			line[v + 1] = value + floor(own[i] / 2) * 4
		end
		rows[u + 1] = string.char(unpack(line, 1, 32))
	end
	return table.concat(rows)
end

-- one look after another is in the same storey
local lastData, lastId, lastStorey
local function Storey(data, map, row, column, storey)
	local id = ((map * 2048 + row) * 2048 + column) * 1024 + storey + 512
	if id == lastId and data == lastData then return lastStorey end
	local found = storeys.get(id)
	if found == nil then
		found = Unpack(data, map, row, column, storey)
		storeys.put(id, found)
	end
	lastData, lastId, lastStorey = data, id, found
	return found
end

local function Mark(data, map, u, v, h)
	local row, column = floor(u / 32), floor(v / 32)
	local square = u % 32 * 32 + v % 32 + 1
	local storey, part = floor(h / STOREY), h % STOREY
	local one = Storey(data, map, row, column, storey)
	local mark = one and byte(one, square) or 0
	if mark == 0 and (part < EDGE or part > STOREY - EDGE) then
		local other = Storey(data, map, row, column, part < EDGE and storey - 1 or storey + 1)
		mark = other and byte(other, square) or 0
	end
	return mark
end

local function Data(map)
	local all = NaviPathData and NaviPathData.walls
	return all and all[map]
end

function Walls.Has(map) return Data(map) ~= nil end

-- Whether there may be any about a spot, at any height: most of the world has none.
local aboutData, aboutId, about
function Walls.About(map, x, y)
	local data = Data(map)
	if not data then return false end
	local row, column = floor((ORIGIN - x) / SPACE / 32), floor((ORIGIN - y) / SPACE / 32)
	local id = (map * 2048 + row) * 2048 + column
	if id ~= aboutId or data ~= aboutData then
		local _, at = Chunk(data, map, row, column)
		aboutData, aboutId, about = data, id, at ~= 0
	end
	return about
end

-- How near the nearest wall is to somebody standing at height h at a spot, to about half a yard: 0 over 2 yards, 1 under
-- 2, 2 under 1.1, 3 under 0.6.
function Walls.Near(map, x, y, h)
	local data = Data(map)
	return data and Mark(data, map, floor((ORIGIN - x) / SPACE), floor((ORIGIN - y) / SPACE), h) % 4 or 0
end

-- whether there is one between a square and the next to the east, or to the south
local function East(data, map, u, v, h) return Mark(data, map, u, v, h) % 8 >= 4 end
local function South(data, map, u, v, h) return Mark(data, map, u, v, h) >= 8 end

-- Whether there is one between two spots less than a yard apart, at heights h and h2: as between the middles of the
-- squares they are in. From one corner to another it is in the way when it is on both ways round.
function Walls.Between(map, x, y, h, x2, y2, h2)
	local data = Data(map)
	if not data then return false end
	local u, v = floor((ORIGIN - x) / SPACE), floor((ORIGIN - y) / SPACE)
	local u2, v2 = floor((ORIGIN - x2) / SPACE), floor((ORIGIN - y2) / SPACE)
	if u == u2 and v == v2 then return false end
	if u == u2 then
		if v2 < v then v, h = v2, h2 end
		return East(data, map, u, v, h)
	end
	if u2 < u then u, v, h, u2, v2, h2 = u2, v2, h2, u, v, h end -- u2 is the southern one
	if v == v2 then return South(data, map, u, v, h) end
	local west = v < v2 and v or v2
	return (East(data, map, u, west, h) or South(data, map, u, v2, h)) and (South(data, map, u, v, h) or East(data, map, u2, west, h2))
end

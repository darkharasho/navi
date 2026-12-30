-- The floors of buildings, bridges and docks, which the terrain leaves out. The data is Navi_Maps/Floors, written by
-- tools/import_floors.py, which says how it is packed.
local _, Navi = ...

local floor, byte, abs, huge = math.floor, string.byte, math.abs, math.huge
local min, max = math.min, math.max
local Terrain = Navi.Terrain

local SPACE = 1600 / 3 / 512 -- yards between the points heights are kept for
local ORIGIN = 32 * 1600 / 3 -- world x and y of the north-west corner of the first tile
local STEP = 0.1 -- yards, the unit the data is in
local SAME = 1.6 -- yards neighbouring points of one surface may differ by
local STAIR = 0.8 -- yards a floor and the terrain beside it may differ by and be walked between: more is a ledge
local REACH = 2 -- yards above the height asked about that a floor is still taken
local ROOM = 1.7 -- yards: surfaces closer over each other than this are one place to stand, on the upper
local LAYER = 1024 -- a decoded chunk: the height at point p of layer k is at p + k * LAYER

local chunks, blocks = Terrain.Cache(96), Terrain.Cache(12)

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

local function Unpack(raw, at)
	local chunk, last = { n = byte(raw, at) }, 0
	at = at + 1
	for layer = 0, chunk.n - 1 do
		local rows, base = at, layer * LAYER
		at = at + 128
		for r = 0, 31 do
			local a, b, c, d = byte(raw, rows + r * 4, rows + r * 4 + 3)
			local bits = a + b * 256 + c * 65536 + d * 16777216
			local col = 0
			while bits > 0 do
				if bits % 2 == 1 then
					local p = base + r * 32 + col + 1
					local west = col > 0 and chunk[p - 1]
					local north = r > 0 and chunk[p - 32]
					local both = col > 0 and r > 0 and chunk[p - 33]
					local guess = west and north and both and west + north - both or west or north or last
					local v = byte(raw, at)
					at = at + 1
					if v == 255 then
						local low, high = byte(raw, at, at + 1)
						v, at = low + high * 256, at + 2
					end
					last = guess + (v % 2 == 0 and v / 2 or -(v + 1) / 2)
					chunk[p] = last
					bits = bits - 1
				end
				bits, col = bits / 2, col + 1
			end
		end
	end
	return chunk
end

-- one look after another is in the same chunk
local lastData, lastId, lastChunk
local function Chunk(data, map, row, column)
	local id = (map * 2048 + row) * 2048 + column
	if id == lastId and data == lastData then return lastChunk end
	local chunk = chunks.get(id)
	if chunk ~= nil then
		lastData, lastId, lastChunk = data, id, chunk
		return chunk
	end
	local raw = Block(data, map, floor(row / 4) * 256 + floor(column / 4))
	chunk = false
	if raw then
		local slot = ((row % 4) * 4 + column % 4) * 4
		local a, b, c = byte(raw, slot + 1, slot + 3)
		local offset = a + b * 256 + c * 65536
		if offset > 0 then chunk = Unpack(raw, offset + 1) end
	end
	chunks.put(id, chunk)
	return chunk
end

-- the floor at point i, j nearest near and no higher than top, in units of STEP
local function At(data, map, i, j, near, top)
	local chunk = Chunk(data, map, floor(i / 32), floor(j / 32))
	if not chunk then return end
	local p = (i % 32) * 32 + j % 32 + 1
	local best = chunk[p]
	if not best or best > top then return end
	-- the floors of a point go up, so once one is further off the rest are too
	for q = p + LAYER, p + (chunk.n - 1) * LAYER, LAYER do
		local h = chunk[q]
		if not h or h > top then break end
		local off, least = abs(h - near), abs(best - near)
		if off > least then break end
		if off < least then best = h end
	end
	return best
end

-- whether something may stand about point i, j that the data has not got
local function Unknown(map, i, j)
	local all = NaviPathData.unknown
	local row, column = floor(i / 32), floor(j / 32)
	local mask = all and all[map] and all[map][floor(row / 4) * 256 + floor(column / 4)]
	return mask ~= nil and floor(mask / 2 ^ (row % 4 * 4 + column % 4)) % 2 == 1
end

-- A corner of the cell for a surface at about height ref: its own floor, or the terrain where that is the surface.
local function Corner(data, map, i, j, ref)
	local h = At(data, map, i, j, ref, ref + SAME / STEP)
	if h and abs(h - ref) <= SAME / STEP then return h end
	local ground = Terrain.Height(map, ORIGIN - i * SPACE, ORIGIN - j * SPACE)
	if ground and abs(ground / STEP - ref) <= STAIR / STEP then return ground / STEP end
end

-- The floor at a spot nearest the height near, taking in the terrain: nothing higher than near + reach, anything
-- below. The second value is true where that is all there is, false where it is the terrain and a floor may be missing
-- from the data; the third is true where the height is a floor's own. Nil where neither is known. With rough, the floor
-- is taken as at the point nearest the spot, which is enough for a look along a line of sight and costs less.
function Terrain.Floor(map, x, y, near, reach, rough)
	local all = NaviPathData and NaviPathData.floors
	local data = all and all[map]
	if not data then return end
	local u, v = (ORIGIN - x) / SPACE, (ORIGIN - y) / SPACE
	if not (u >= 0 and u < 32767 and v >= 0 and v < 32767) then return end
	local i, j = floor(u), floor(v)
	local south, east = u - i, v - j
	local top = near + (reach or REACH)
	local ri, rj = south < 0.5 and 0 or 1, east < 0.5 and 0 or 1
	local ref, height
	-- Nearly every spot is in the middle of a chunk, with no floor about it or with a single one whose points are all
	-- there: what follows comes to the same for those.
	local simple = i % 32 < 31 and j % 32 < 31
	if simple then
		local chunk = Chunk(data, map, floor(i / 32), floor(j / 32))
		if chunk then
			local p = i % 32 * 32 + j % 32 + 1
			local own = chunk[p + ri * 32 + rj]
			local along, across = chunk[p + (1 - ri) * 32 + rj], chunk[p + ri * 32 + 1 - rj]
			simple = own and along and across and own <= top / STEP and abs(along - own) <= SAME / STEP and abs(across - own) <= SAME / STEP
				and (chunk.n == 1 or not (chunk[p + ri * 32 + rj + LAYER] or chunk[p + (1 - ri) * 32 + rj + LAYER]
					or chunk[p + ri * 32 + 1 - rj + LAYER]))
			if simple then
				height = rough and own * STEP
					or (own + (along - own) * (1 - 2 * ri) * (south - ri) + (across - own) * (1 - 2 * rj) * (east - rj)) * STEP
			end
		end
	end
	if not simple then ref = At(data, map, i + ri, j + rj, near / STEP, top / STEP) end
	if not (simple or ref or rough) then
		local one = At(data, map, i + 1 - ri, j + rj, near / STEP, top / STEP)
		local two = At(data, map, i + ri, j + 1 - rj, near / STEP, top / STEP)
		local three = At(data, map, i + 1 - ri, j + 1 - rj, near / STEP, top / STEP)
		local beside = one or two or three
		if beside then
			local ground = Terrain.Height(map, ORIGIN - (i + ri) * SPACE, ORIGIN - (j + rj) * SPACE)
			if ground and abs(ground / STEP - beside) <= STAIR / STEP then
				-- a floor beginning at the terrain: the cell goes from one to the other, with no step half way
				ref = ground / STEP
			elseif one and (two or three) or two and three then
				-- a point on the seam between two triangles may have been missed: a floor at two others covers the cell
				ref = one or two
			end
		end
	end
	if ref and rough then
		height = ref * STEP
	elseif ref then
		local along = Corner(data, map, i + 1 - ri, j + rj, ref)
		local across = Corner(data, map, i + ri, j + 1 - rj, ref)
		local far = Corner(data, map, i + 1 - ri, j + 1 - rj, ref)
		-- what the cell rises each way, from whichever pair of its corners there is; none where there is neither
		local down = along and (along - ref) * (1 - 2 * ri) or far and across and (far - across) * (1 - 2 * ri) or 0
		local over = across and (across - ref) * (1 - 2 * rj) or far and along and (far - along) * (1 - 2 * rj) or 0
		height = (ref + down * (south - ri) + over * (east - rj)) * STEP
	end
	local ground = Terrain.Height(map, x, y)
	-- a stair leaves the terrain by inches, so of two that close the nearer would never let go of the terrain
	if ground and ground <= top and not (height and (abs(height - ground) < ROOM and height >= ground
		or abs(height - ground) >= ROOM and abs(ground - near) >= abs(height - near))) then
		return ground, rough or not Unknown(map, i, j), false
	end
	if height then return height, true, true end
end

local AROUND, EVEN = 3, 2 -- points each way, and in units of STEP how far off a floor there may be
local flats = Terrain.Cache(4096)

-- Whether a floor goes on as good as level for 2 yards and more on all sides of a spot, at the height h there. False
-- says nothing.
function Terrain.Flat(map, x, y, h)
	local all = NaviPathData and NaviPathData.floors
	local data = all and all[map]
	if not data then return false end
	local i, j = floor((ORIGIN - x) / SPACE), floor((ORIGIN - y) / SPACE)
	local row, column, r, c = floor(i / 32), floor(j / 32), i % 32, j % 32
	if r < AROUND or c < AROUND or r + 1 + AROUND > 31 or c + 1 + AROUND > 31 then return false end
	local chunk = Chunk(data, map, row, column)
	if not chunk then return false end
	local middle = r * 32 + c + 1
	for p = middle, middle + (chunk.n - 1) * LAYER, LAYER do
		local own = chunk[p]
		if not own or own > h / STEP + EVEN then return false end
		if abs(own - h / STEP) <= EVEN then
			local id = ((map * 2048 + row) * 2048 + column) * 65536 + p
			local flat = flats.get(id)
			if flat == nil then
				flat = true
				for a = -AROUND, AROUND + 1 do
					for q = p + a * 32 - AROUND, p + a * 32 + AROUND + 1 do
						local near = chunk[q]
						if not near or abs(near - own) > EVEN then
							flat = false
							break
						end
					end
					if not flat then break end
				end
				flats.put(id, flat)
			end
			return flat
		end
	end
	return false
end

-- The lowest and highest floor at a spot, of all the layers at the four points about it: the walking map knows of
-- neither roofs nor many upper floors. Nothing where there is no floor.
function Terrain.Levels(map, x, y)
	local all = NaviPathData and NaviPathData.floors
	local data = all and all[map]
	local u, v = (ORIGIN - x) / SPACE, (ORIGIN - y) / SPACE
	if not (data and u >= 0 and u < 32767 and v >= 0 and v < 32767) then return end
	local low, high = huge, -huge
	for i = floor(u), floor(u) + 1 do
		for j = floor(v), floor(v) + 1 do
			local chunk = Chunk(data, map, floor(i / 32), floor(j / 32))
			local p = i % 32 * 32 + j % 32 + 1
			for q = p, p + ((chunk and chunk.n or 0) - 1) * LAYER, LAYER do
				local h = chunk[q]
				if h then low, high = min(low, h), max(high, h) end
			end
		end
	end
	if low <= high then return low * STEP, high * STEP end
end

-- For what looks at many points at once (tools/climbs.lua, Climb.lua): every floor over a block of 32 by 32 points, or
-- nil, and whether floors may be missing about a point.
function Terrain.Surfaces(map, row, column)
	local all = NaviPathData and NaviPathData.floors
	local data = all and all[map]
	return data and Chunk(data, map, row, column) or nil
end
Terrain.Unknown = Unknown

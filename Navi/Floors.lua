-- The floors of buildings, bridges and docks, which the terrain leaves out. The data is Navi_Maps/Floors, written by
-- tools/import_floors.py, which says how it is packed.
local _, Navi = ...

local floor, byte, abs, huge = math.floor, string.byte, math.abs, math.huge
local Terrain = Navi.Terrain

local SPACE = 1600 / 3 / 512 -- yards between the points heights are kept for
local ORIGIN = 32 * 1600 / 3 -- world x and y of the north-west corner of the first tile
local STEP = 0.1 -- yards, the unit the data is in
local SAME = 1.6 -- yards neighbouring points of one surface may differ by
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

local function Chunk(data, map, row, column)
	local id = (map * 2048 + row) * 2048 + column
	local chunk = chunks.get(id)
	if chunk ~= nil then return chunk end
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

-- the floor at point i, j nearest near and no higher than top, in units of STEP, and whether the chunk has any floors
local function At(data, map, i, j, near, top)
	local chunk = Chunk(data, map, floor(i / 32), floor(j / 32))
	if not chunk then return nil, false end
	local p, best, least = (i % 32) * 32 + j % 32 + 1, nil, huge
	for layer = 0, chunk.n - 1 do
		local h = chunk[p + layer * LAYER]
		if not h or h > top then break end
		local off = abs(h - near)
		if off < least then best, least = h, off end
	end
	return best, true
end

-- A corner of the cell for a surface at about height ref: its own floor, or the terrain where that is the surface.
local function Corner(data, map, i, j, ref)
	local h = At(data, map, i, j, ref, ref + SAME / STEP)
	if h and abs(h - ref) <= SAME / STEP then return h end
	local ground = Terrain.Height(map, ORIGIN - i * SPACE, ORIGIN - j * SPACE)
	if ground and abs(ground / STEP - ref) <= SAME / STEP then return ground / STEP end
end

-- The floor at a spot nearest the height near, taking in the terrain: nothing higher than near + reach, anything
-- below. The second value is true where there are floors hereabouts, false where there are only the terrain's
-- heights to go by; the third is true where the height is a floor's own. Nil where neither is known. With rough, the
-- floor is taken as at the point nearest the spot, which is enough for a look along a line of sight and costs less.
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
	local ref, any = At(data, map, i + ri, j + rj, near / STEP, top / STEP)
	local height
	if not ref then
		-- a point on the seam between two triangles may have been missed: a floor at two other corners covers the cell
		local one = At(data, map, i + 1 - ri, j + rj, near / STEP, top / STEP)
		local two = At(data, map, i + ri, j + 1 - rj, near / STEP, top / STEP)
		local three = At(data, map, i + 1 - ri, j + 1 - rj, near / STEP, top / STEP)
		if one and (two or three) or two and three then ref = one or two end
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
	if ground and ground <= top then
		if not height then return ground, any, false end
		-- a stair leaves the terrain by inches, so the nearer of the two would never let go of the terrain
		if abs(height - ground) < ROOM then
			if ground > height then return ground, true, false end
		elseif abs(ground - near) < abs(height - near) then
			return ground, any, false
		end
	end
	if height then return height, true, true end
end

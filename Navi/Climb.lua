-- What a player can walk up. The walking maps join cells 8 yards wide in steps of 2 yards of height, and so send you up
-- cliffs, walls and the sides of stairs. This holds which of their steps cannot be climbed (Navi_Maps/Climbs, written
-- by tools/import_climbs.py) for the engine to price, and checks and mends the drawn line against the true ground.
--
-- A cluster's record: the number of nodes (2 bytes); a byte a node, its cell's steepness class 0-4, or 5 where it is on
-- ground too steep to stand on, which nobody gets to but by falling, and for a cell's first node 8 or 16 more where a
-- line over it has to be looked at (steep ground, a floor); a byte a cell with the directions in which nobody gets to
-- the next cell's first node, and one with those that are steep; then 5 bytes for each other such step: node, direction
-- (8 more where nobody gets there), the node it leads to.
local _, Navi = ...

local ns = NaviPathData.ns
local Terrain, Grid = Navi.Terrain, ns.PathGrid
local Walls = Navi.Walls -- not there when the roads are baked
local floor, sqrt, abs, min, max, byte = math.floor, math.sqrt, math.abs, math.min, math.max, string.byte
local locate, DX, DY = Grid.locate, Grid.DX, Grid.DY
local pause = ns.Path.Checkpoint -- hands the frame back once its share is used up

local Climb = {}
ns.Climb = Climb

-- What a yard of ground costs over a flat one, by its class, and in yards what a steep step costs and one that nobody
-- can take: that is only for where there is no other way.
Climb.CLASS = { [0] = 1, 1.3, 1.8, 3, 5, 5 }
Climb.STEEP, Climb.WALL = 60, 1500

local records = Terrain.Cache(24)
local learnt = {} -- steps no line could be drawn over, by map and cluster: node * 8 + direction -> node it leads to

local function Decode(map, k)
	local all = NaviPathData.climbs
	local packed = all and all[map] and all[map][k]
	if not packed then return end
	local raw = C_EncodingUtil.DecompressString(C_EncodingUtil.DecodeBase64(packed), Enum.CompressionMethod.Zlib)
	if not raw then error("a record of Navi_Maps/Climbs is broken") end
	local a, b = byte(raw, 1, 2)
	local n, cells = a + b * 256, NaviPathData[map].cells ^ 2
	local record = { raw = raw, n = n, cells = cells, links = {} }
	for at = n + 2 * cells + 3, #raw, 5 do
		local low, high, d, tlow, thigh = byte(raw, at, at + 4)
		local key = (low + high * 256) * 8 + d % 8
		local to = record.links[key] or {}
		record.links[key], to[tlow + thigh * 256] = to, d >= 8 and 2 or 1
	end
	return record
end

-- a record with what was learnt about its cluster
local function Learned(id, record)
	if not learnt[id] then return record end
	if not record then
		local cells = NaviPathData[floor(id / 65536)].cells ^ 2
		record = { raw = ("\0"):rep(2 + 3 * cells), n = cells, cells = cells, links = {} }
	end
	for key, to in pairs(learnt[id]) do
		record.links[key] = record.links[key] or {}
		for node in pairs(to) do record.links[key][node] = 2 end
	end
	return record
end

-- the record of a cluster, or false where every step in it is easy
function Climb.Of(map, k)
	local id = map * 65536 + k
	local record = records.get(id)
	if record == nil then
		record = Learned(id, Decode(map, k) or false)
		records.put(id, record)
	end
	return record
end

-- 2 for a step nobody can take, 1 for a steep one, 0 for any other: from node u to v in direction d, where v is in the
-- cluster of the record there, if that is another. Either may be false.
function Climb.Step(record, u, v, d, there)
	if there == nil then there = record end
	if there and (byte(there.raw, v + 3) or 0) % 8 == 5 then return 2 end
	if not record then return 0 end
	local to = record.links[u * 8 + d]
	if to and to[v] then return to[v] end
	if u >= record.cells or v >= record.cells then return 0 end
	local at, bit = record.n + 3 + u, 2 ^ d
	if floor(byte(record.raw, at) / bit) % 2 == 1 then return 2 end
	return floor(byte(record.raw, at + record.cells) / bit) % 2
end

-- what the ground at a node costs a yard
function Climb.Ground(record, node) return Climb.CLASS[(byte(record.raw, node + 3) or 0) % 8] or 1 end

local PRICE = { [0] = 0, Climb.STEEP, Climb.WALL }
function Climb.Price(record, u, v, d, there) return PRICE[Climb.Step(record, u, v, d, there)] end

-- true where this is news
local function Learn(map, k, u, v, d)
	local id, key = map * 65536 + k, u * 8 + d
	learnt[id] = learnt[id] or {}
	learnt[id][key] = learnt[id][key] or {}
	if learnt[id][key][v] then return false end
	learnt[id][key][v] = true
	local record = records.get(id)
	if record then
		record.links[key] = record.links[key] or {}
		record.links[key][v] = 2
	elseif record == false then
		records.put(id, Learned(id, false))
	end
	return true
end

local hopeless = {} -- places where leaving out the step there led nowhere better

-- Unlearns the steps of a list of Climb.Avoid's, which made nothing better: the walks over them are drawn as they were.
function Climb.Forget(list)
	for _, one in ipairs(list) do
		local id = one.map * 65536 + one.k
		learnt[id][one.key][one.v] = nil
		records.put(id, Learned(id, Decode(one.map, one.k) or false))
		hopeless[one.place] = true
	end
end

---------------------------------------------------------------- the ground under a line
local ORIGIN = 32 * 1600 / 3 -- world x and y of the north-west corner of the first tile
local FINE = 1600 / 3 / 512 -- yards between the points floors are known for
local LOOK = FINE * 0.6 -- yards between the points of a line that are looked at
local function tan(degrees) return math.tan(math.rad(degrees)) end
local STAND, RISE, STEEP = tan(50), tan(48.5), tan(34)
local STAIR, LIP, FALL = 1.6, 0.3, 14.57 -- as in tools/climbs.lua
local STRAY = 2.2 -- yards a line may be over what its walker stands on
local WITHIN = 8 -- yards from the walking map's height the terrain has to be to be what is walked on
local AFLOAT = 5 -- yards from every surface at which somebody stands on something that is not in the data
local MOST = 3 -- yards of steep ground a line may cross before another way over it is looked for

local function Slope(map, x, y, h)
	local a, b = Terrain.Height(map, x + 0.02, y) or h, Terrain.Height(map, x, y + 0.02) or h
	return sqrt((a - h) ^ 2 + (b - h) ^ 2) / 0.02
end

-- Whether a line over a spot has to be looked at: 0 no, 1 for the terrain, 2 for floors as well.
local lookMap, lookK, lookRecord
local function Look(st, x, y)
	local k, cell = locate(st, x, y)
	if not k then return 0 end
	if k ~= lookK or st.map ~= lookMap then lookMap, lookK, lookRecord = st.map, k, Climb.Of(st.map, k) end
	return lookRecord and floor((byte(lookRecord.raw, cell + 3) or 0) / 8) or 0
end

local function Wet(st, x, y)
	local k, cell = locate(st, x, y)
	local val = k and Grid.grid(st, k)
	return val and val[cell + 1] == 2
end

-- Somebody at height f goes length yards on to (x, y). Returns the height there, nil where there is nothing known to
-- stand on; whether that is impossible; and whether it is the terrain, steeply up.
local function Foot(map, x, y, f, length, look)
	local h, own
	if look == 2 then
		local _
		h, _, own = Terrain.Floor(map, x, y, f, STAIR)
	else
		h = Terrain.Height(map, x, y)
	end
	if not h or h < f - FALL then return end
	local rise = h - f
	if own then return h, rise > min(STAIR, 0.5 + 1.1 * length), false, true end
	if rise > max(LIP, RISE * length) then return h, true end
	if rise > -0.7 * length and Slope(map, x, y, h) > STAND + 0.02 then return h, true end
	return h, false, rise > STEEP * length
end

-- Whether a floor is the top of a rail or a wall there: narrow, and lower on both sides, to where one can stand on one.
local ACROSS, RAIL = 2.1, 0.45
local function Narrow(map, x, y, h)
	local function under(dx, dy)
		local side = Terrain.Floor(map, x + dx, y + dy, h, 2.5)
		return side and h - side or 0
	end
	for d = 0, 7, 2 do
		local far = d < 4 and ACROSS or ACROSS * 0.7
		local one = under(DX[d] * far, DY[d] * far)
		if one >= RAIL then
			local other = under(-DX[d] * far, -DY[d] * far)
			if other >= RAIL and min(one, other) <= 2 then return true end
		end
	end
	return false
end
-- a line is looked at again after each change to it, most of it as it was: what was found at a spot is kept by its x
local ridges, ridgesKept = {}, 0
local function Ridge(map, x, y, h)
	local known = ridges[x]
	if known and known[1] == map and known[2] == y and known[3] == h then return known[4] end
	if Terrain.Flat(map, x, y, h) then return false end
	if ridgesKept >= 4096 then ridges, ridgesKept = {}, 0 end
	if not known then ridgesKept = ridgesKept + 1 end
	local narrow = Narrow(map, x, y, h)
	ridges[x] = { map, y, h, narrow }
	return narrow
end

-- What can be wrong with a place on a line: nobody gets there, it is steep, there is no floor where there was one (a
-- wall, or a gap in what is known), it is a rail, the line ends on another floor than its goal is on, there is a wall
-- between it and the place before, one closer than somebody walking past would go, or one so close that they brush it.
-- All but the first are only gone round where that is easy: a door the data has shut is still a door.
local NO, STEEP_UP, GAP, RAILED, ASTRAY, WALLED, CLOSE, BRUSHED = 1, 2, 3, 4, 5, 6, 7, 8
local WEIGHT = { [NO] = 100, [STEEP_UP] = LOOK, [GAP] = 8, [RAILED] = 4, [ASTRAY] = 60, [WALLED] = 30,
	[CLOSE] = 1.2, [BRUSHED] = 3.5 }
-- What a yard costs more by how near a wall is (Walls.Near), and in yards what going through one does.
local BY_WALL = { [0] = 0, 0.4, 1.5, 3 }
local THROUGH = 15
local WADING, UPHILL = 4, 5 -- and what a yard of water costs, and of steep ground, more for a way round a wall

-- The floor a line's end is on, by its height, which may be the walking map's: up to a yard off. Nil where that is not clear.
local function Goal(map, point)
	local z = point.z or point.ground
	local g = z and Terrain.Floor(map, point.x, point.y, z, 1.2)
	return g and abs(g - z) <= 1.2 and g or nil
end

-- Follows somebody along the straight piece from a to b. state: what they stand on (f, nil where unknown), and how long
-- the line has been over it. seen(t, f) is told of every point looked at, bad(t, what) of every one with something wrong;
-- the walk goes on where the line is, unless bad returns true.
local function Follow(st, a, b, state, seen, bad, last)
	local map = st.map
	local az, bz = a.z or a.ground, b.z or b.ground
	local dx, dy = b.x - a.x, b.y - a.y
	local long = sqrt(dx * dx + dy * dy)
	local n, left = math.ceil(long / LOOK), nil -- left: where the line went over their head
	local walls = Walls and Walls.Has(map)
	local fromX, fromY, fromH = a.x, a.y, state.f or az
	for i = 1, n do
		local t = i / n
		local x, y = a.x + dx * t, a.y + dy * t
		local look = Look(st, x, y)
		if look == 0 then
			state.f, state.over, state.lost, state.plain = nil, 0, 0, true
		else
			local z = az and bz and az + (bz - az) * t
			if not state.f then
				-- off easy ground there is only the terrain to stand on, unless that is the top of a mountain one is in
				local near = state.plain and Terrain.Height(map, a.x + dx * (i - 1) / n, a.y + dy * (i - 1) / n) or z
				if near and z and near ~= z and abs(near - z) > AFLOAT then
					local g, _, own = Terrain.Floor(map, x, y, z, STAIR) -- a floor at the line's own height is what it is on
					if abs(near - z) > WITHIN or own and abs(g - z) <= 2.5 or Wet(st, x, y) then near = z end
				end
				local h = near and Terrain.Floor(map, x, y, near, STAIR)
				if h and abs(h - near) <= 4 then state.f = h end
				state.over, state.lost = 0, 0
			else
				local h, no, steep, own = Foot(map, x, y, state.f, long / n, look)
				if no then
					if bad(t, NO) then return true end
					state.f, state.over = h, 0
				elseif h then
					-- down what nobody can stand on it is one fall, however long it slides
					state.fallen = state.f - h > STAND * long / n and (state.fallen or 0) + state.f - h or 0
					if state.fallen > FALL then
						state.fallen = 0
						if bad(t, NO) then return true end
					end
					if steep and bad(t, STEEP_UP) then return true end
					if own and Ridge(map, x, y, h) and bad(t, RAILED) then return true end
					state.f, state.lost, state.own = h, 0, own
				else
					state.lost = state.lost + 1
					if state.lost == 3 and state.own and bad(t, GAP) then return true end
					if state.lost > 4 then state.f = nil end
				end
				-- the line goes on over their head, on another surface
				if state.f and z and look == 2 then
					local g = Terrain.Floor(map, x, y, z, 2)
					if g and abs(g - z) <= 4 and g - state.f > STRAY then
						state.over = state.over + 1
						if state.over == 1 then left = t end
					else
						state.over, left = 0, nil
					end
				end
			end
			state.plain = false
		end
		if walls and Walls.About(map, x, y) then
			local h = state.f or look == 0 and Terrain.Height(map, x, y) or az and bz and az + (bz - az) * t
			if h then
				if Walls.Between(map, fromX, fromY, fromH or h, x, y, h) and bad(t, WALLED) then return true end
				local near = Walls.Near(map, x, y, h)
				if near >= 2 and bad(t, near == 2 and CLOSE or BRUSHED) then return true end
			end
			fromH = h
		else
			fromH = nil
		end
		fromX, fromY = x, y
		if seen then seen(t, state.f) end
		if i % 8 == 0 then pause() end
	end
	-- They have to be where it is at its next point, whose height is one of the walking map's: up to 3 over a slope.
	if state.f and bz and abs(bz - state.f) > (left and state.over >= 4 and 3 or 4) then
		local g = Terrain.Floor(map, b.x, b.y, bz, 2)
		if g and last and abs(g - bz) > AFLOAT then return end -- it ends on something that is not known
		if bad(left or 1, NO) then return true end
		state.f, state.over = g and abs(g - bz) <= 4 and g or nil, 0
	end
	if last and state.f and bz then
		local g = Goal(map, b)
		if g and abs(state.f - g) > STAIR and abs(state.f - bz) > abs(g - bz) + 1 and bad(1, ASTRAY) then return true end
	end
end

-- Whether a line pulled straight between two points goes over what cannot be climbed, over much steep ground, or ends
-- on another floor than b.
function Climb.Refuses(st, a, b)
	if not Climb.Has(st.map) then return false end
	local state = { f = nil, over = 0, lost = 0 }
	local long, steep, before = sqrt((b.x - a.x) ^ 2 + (b.y - a.y) ^ 2), 0, 0
	local look = Look(st, a.x, a.y)
	if look > 0 and a.z then
		local h = Terrain.Floor(st.map, a.x, a.y, a.z, 2)
		if h and abs(h - a.z) <= 4 then state.f = h end
	end
	local step = long / max(1, math.ceil(long / LOOK))
	local last = state.f
	local no = Follow(st, a, b, state, function(_, f)
		-- over the rail of a stair, or the edge of a kerb
		if f and last and f - last > 1.25 * step + 0.35 then before = before + 1 end
		last = f
	end, function(_, what)
		if what == CLOSE or what == BRUSHED then return false end
		if what ~= STEEP_UP then return true end
		steep = steep + step
		return steep > MOST
	end)
	return no or before > 0 or state.f ~= nil and b.z ~= nil and b.z - state.f > 3.5
end

-- The height of a spot in the open: nil where there is a floor, or one may be missing.
function Climb.Open(map, x, y)
	if not Climb.Has(map) then return end
	local i, j = floor((ORIGIN - x) / FINE + 0.5), floor((ORIGIN - y) / FINE + 0.5)
	if Terrain.Unknown(map, i, j) then return end
	local block = Terrain.Surfaces(map, floor(i / 32), floor(j / 32))
	if block and block[i % 32 * 32 + j % 32 + 1] then return end
	return Terrain.Height(map, x, y)
end

function Climb.Has(map) return NaviPathData.climbs ~= nil and NaviPathData.climbs[map] ~= nil and Terrain.Has(map) end

---------------------------------------------------------------- mending
-- a small heap of keys and values
local function Push(heap, key, value)
	local keys, values = heap.keys, heap.values
	local i = heap.n + 1
	heap.n = i
	while i > 1 do
		local p = floor(i / 2)
		if keys[p] <= key then break end
		keys[i], values[i], i = keys[p], values[p], p
	end
	keys[i], values[i] = key, value
end
local function Pop(heap)
	local keys, values, n = heap.keys, heap.values, heap.n
	local top, key, value = values[1], keys[n], values[n]
	n = n - 1
	heap.n = n
	local i = 1
	while true do
		local c = i * 2
		if c > n then break end
		if c < n and keys[c + 1] < keys[c] then c = c + 1 end
		if keys[c] >= key then break end
		keys[i], values[i], i = keys[c], values[c], c
	end
	keys[i], values[i] = key, value
	return top
end

local function Along(line)
	local along = { 0 }
	for i = 2, #line do
		along[i] = along[i - 1] + sqrt((line[i].x - line[i - 1].x) ^ 2 + (line[i].y - line[i - 1].y) ^ 2)
	end
	return along
end

-- A line is followed again after each change to it, and most of it is as it was: what was found along a straight piece
-- is kept, by its ends and what they stood on at its start. An entry has the ends, the state before and after, and
-- { t, f } for every point looked at and { t, what } for every one with something wrong.
local STATE = { "f", "over", "lost", "own", "plain", "fallen" }
local pieces, piecesKept, piecesOf, piecesWalls = {}, 0, nil, nil
local PIECES = 1024

local function Piece(st, a, b, state, last)
	local floors, walls = NaviPathData.floors, NaviPathData.walls
	if piecesOf ~= floors or piecesWalls ~= walls then pieces, piecesKept, piecesOf, piecesWalls = {}, 0, floors, walls end
	local az, bz = a.z or a.ground or false, b.z or b.ground or false
	local key = a.x * 3 + b.x * 7 + a.y * 11 + b.y * 13 + (state.f or 0)
	local piece = pieces[key]
	if piece and piece.map == st.map and piece.ax == a.x and piece.ay == a.y and piece.az == az and piece.bx == b.x
		and piece.by == b.y and piece.bz == bz and piece.last == last then
		local same = true
		for i, name in ipairs(STATE) do same = same and piece.before[i] == (state[name] or false) end
		if same then
			for i, name in ipairs(STATE) do state[name] = piece.after[i] or nil end
			return piece
		end
	end
	piece = { map = st.map, ax = a.x, ay = a.y, az = az, bx = b.x, by = b.y, bz = bz, last = last,
		before = {}, after = {}, ts = {}, fs = {}, badT = {}, bad = {} }
	for i, name in ipairs(STATE) do piece.before[i] = state[name] or false end
	local ts, fs, badT, bad = piece.ts, piece.fs, piece.badT, piece.bad
	Follow(st, a, b, state, function(t, f) ts[#ts + 1], fs[#fs + 1] = t, f or false end,
		function(t, what) badT[#badT + 1], bad[#bad + 1] = t, what end, last)
	for i, name in ipairs(STATE) do piece.after[i] = state[name] or false end
	if piecesKept >= PIECES then pieces, piecesKept = {}, 0 end
	if not pieces[key] then piecesKept = piecesKept + 1 end
	pieces[key] = piece
	return piece
end

-- Every place where something is wrong with a line, as { d, what }: yards along it, and which of the above;
-- and what they stand on at the points looked at, as { d, height }.
function Climb.Check(st, line)
	local along, troubles, feet = Along(line), {}, {}
	local state = { f = line[1].z or line[1].ground, over = 0, lost = 0 }
	if state.f and Look(st, line[1].x, line[1].y) == 2 then
		-- where nothing is near its height they stand on something that is not known: a boat, a lift
		local h = Terrain.Floor(st.map, line[1].x, line[1].y, state.f, 2)
		state.f = h and abs(h - state.f) <= AFLOAT and h or nil
	else
		local h = Terrain.Height(st.map, line[1].x, line[1].y)
		if not h or not state.f or abs(h - state.f) <= AFLOAT then state.f = h or state.f
		elseif Wet(st, line[1].x, line[1].y) then state.f = nil
		elseif abs(h - state.f) <= WITHIN then state.f = h end
	end
	feet[1] = { 0, state.f or line[1].z or line[1].ground }
	for i = 2, #line do
		local a, b, base = line[i - 1], line[i], along[i - 1]
		local long = along[i] - base
		if a.jump then
			state.f = nil
		elseif long > 0.01 then
			local piece = Piece(st, a, b, state, i == #line)
			for j, t in ipairs(piece.ts) do feet[#feet + 1] = { base + long * t, piece.fs[j] or nil } end
			for j, t in ipairs(piece.badT) do troubles[#troubles + 1] = { base + long * t, piece.bad[j] } end
			pause()
		end
	end
	return troubles, feet, along
end

-- bare: walls are left out of it
local function Weigh(troubles, bare)
	local weight = 0
	for _, trouble in ipairs(troubles) do
		if not bare or trouble[2] < WALLED then weight = weight + WEIGHT[trouble[2]] end
	end
	return weight
end

-- how often a line goes where nobody can, and whether it ends on another floor than its goal's: with either, it does not
-- lead there
local function Lost(st, line)
	local lost, astray = 0, false
	for _, trouble in ipairs((Climb.Check(st, line))) do
		if trouble[2] == NO then lost = lost + 1 end
		astray = astray or trouble[2] == ASTRAY
	end
	return lost, astray
end

-- whether a line leads to its goal as well as the one it would take the place of
local function Leads(st, new, line)
	local lost, astray = Lost(st, new)
	local before, strayed = Lost(st, line)
	return lost <= before and (strayed or not astray)
end

-- Whether a line has no more wrong with it than another between the same places.
function Climb.AsGood(st, before, after)
	return not Climb.Has(st.map) or Weigh((Climb.Check(st, after))) <= Weigh((Climb.Check(st, before)))
end

local WADE = 2 -- yards of water one walks through
local WET = 2 -- what is said of ground under so much of it

-- Whether the walking map has ground at a height in the cell of a spot: it keeps a way found on the terrain out of
-- rocks, houses and deep water, which the terrain does not show.
local function Walkable(st, x, y, h, own)
	local k, cell = locate(st, x, y)
	local val = k and Grid.grid(st, k)
	if not val then return false end
	local node, z, at = cell, st.z[k], st.at[k]
	while node do
		local v = val[node + 1]
		if (v == 1 or v == 3) and abs(z[node + 1] - h) <= (own and 5.5 or 8) then return true end
		if v == 2 and abs(z[node + 1] - h) <= WADE then return WET end
		node = node == cell and at[-(cell + 1)] or node + 1
		if node and at[node + 1] ~= cell then node = nil end
	end
	return false
end

-- What is known about points is kept by rows of them: one table for all of a long walk takes several ms to grow.
local function Row(rows, i)
	local row = rows[i]
	if not row then
		row = {}
		rows[i] = row
	end
	return row
end

local NEAR = 8 -- yards beside the line that are as good as on it; twice as far costs a yard more a yard
local SURE = 0.8 -- yards: a surface that near a height is the nearest, as surfaces are at least ROOM (Floors.lua) apart

-- Whether there are no floors about a spot, at any height.
local function Bare(map, x, y)
	local i, j = floor((ORIGIN - x) / FINE), floor((ORIGIN - y) / FINE)
	for a = i, i + 1 do
		for b = j, j + 1 do
			local block = Terrain.Surfaces(map, floor(a / 32), floor(b / 32))
			if block and block[a % 32 * 32 + b % 32 + 1] then return false end
		end
	end
	return true
end

-- Terrain.Floor from height f at a point of the grid of half points, asked once for every surface. Of a point without
-- floors the ground is all there is to know: its height, or false, with false for a second surface.
local function Floor(map, heights, i, j, f)
	heights = Row(heights, i)
	local key = j * 4
	local first, second = heights[key], heights[key + 2]
	if second == false then
		if first and first - f <= STAIR then return first, false end
		return
	end
	if first and abs(first - f) <= SURE then return first, heights[key + 1] end
	if second and abs(second - f) <= SURE then return second, heights[key + 3] end
	local x, y = (i + 1) * FINE / 2, (j + 1) * FINE / 2
	if not first and Bare(map, x, y) then
		first = Terrain.Height(map, x, y) or false
		heights[key], heights[key + 2] = first, false
		if first and first - f <= STAIR then return first, false end
		return
	end
	local h, _, own = Terrain.Floor(map, x, y, f, STAIR)
	if h then
		local slot = heights[key] and key + 2 or key
		heights[slot], heights[slot + 1] = h, own
	end
	return h, own
end

-- The way on foot from one place to another, both { x, y, z }, inside a box: points a yard apart, or nil. It
-- keeps near the points first to last of the line, which may be on a road. bare: as where nothing is known of walls.
local function Way(st, from, to, lowX, highX, lowY, highY, known, line, first, last, most, wall, bare)
	local slopes, walkables, rails, heights = known.slopes, known.walkables, known.rails, known.heights
	local map = st.map
	local I, J = floor(lowX / FINE), floor(lowY / FINE)
	local across, down = math.ceil(highX / FINE) - I, math.ceil(highY / FINE) - J
	if across * down > 40000 then return end
	local function At(i, j) return (I + i + 0.5) * FINE, (J + j + 0.5) * FINE end
	local hazards = known.hazards
	if hazards and not hazards.Near(map, lowX, lowY, highX, highY) then hazards = nil end
	-- what a yard at a point costs more for being away from the line, or in a hostile town
	local aside, pieces, nearest = {}, {}, 1
	for n = first, last do
		local a, b = line[n - 1], line[n]
		local dx, dy = b.x - a.x, b.y - a.y
		pieces[#pieces + 1] = { a.x, a.y, dx, dy, dx * dx + dy * dy }
	end
	local function Aside(q, x, y)
		local more = aside[q]
		if more then return more end
		-- near one piece is enough, and mostly it is the one the last point was nearest to
		local least, at = math.huge, nearest
		for n = 0, #pieces do
			local piece = pieces[n == 0 and nearest or n]
			local ax, ay, dx, dy, long = piece[1], piece[2], piece[3], piece[4], piece[5]
			local t = long > 0 and max(0, min(1, ((x - ax) * dx + (y - ay) * dy) / long)) or 0
			local far = (ax + dx * t - x) ^ 2 + (ay + dy * t - y) ^ 2
			if far < least then
				least, at = far, n == 0 and nearest or n
				if far <= NEAR * NEAR then break end
			end
		end
		nearest = at
		more = max(0, sqrt(least) - NEAR) / NEAR + (hazards and hazards.Point(map, x, y) - 1 or 0)
		aside[q] = more
		return more
	end
	local walls = not bare and Walls and Walls.Has(map)
	-- a state is a point and the storey it is on
	local function State(q, h) return q * 64 + floor(h / 3) % 64 end
	local ti, tj = floor(to.x / FINE) - I, floor(to.y / FINE) - J
	local start = State((floor(from.x / FINE) - I) * down + floor(from.y / FINE) - J, from.z)
	local goal = ti * down + tj
	local heap = { keys = {}, values = {}, n = 0 }
	local cost, parent, done, high = { [start] = 0 }, {}, {}, { [start] = from.z }
	Push(heap, 0, start)
	local found
	local n = 0
	while heap.n > 0 do
		local u = Pop(heap)
		local q = floor(u / 64)
		if q == goal and abs(high[u] - to.z) <= 2 then
			found = u
			break
		end
		if not done[u] then
			done[u] = true
			n = n + 1
			if n > most then break end
			if n % 4 == 0 then pause() end
			local i, j, f, sofar = floor(q / down), q % down, high[u], cost[u]
			for d = 0, 7 do
				local a, b = i + DX[d], j + DY[d]
				if a >= 0 and b >= 0 and a < across and b < down then
					local row, key, h, own = heights[(I + a) * 2], (J + b) * 8, nil, false
					-- most is ground looked at before, with no floors
					if row and row[key + 2] == false then
						h = row[key]
						if not h or h - f > STAIR then h = nil end
					else
						h, own = Floor(map, heights, (I + a) * 2, (J + b) * 2, f)
					end
					local at = a * down + b
					local v = h and at * 64 + floor(h / 3) % 64
					if h and not done[v] and h - f > -3 then
						local x, y = (I + a + 0.5) * FINE, (J + b + 0.5) * FINE
						local length = d < 4 and FINE or 1.41422 * FINE
						local rise = h - f
						local steepness = slopes[I + a] or Row(slopes, I + a)
						local ground = steepness[J + b]
						if not own and not ground then
							ground = Slope(map, x, y, h)
							steepness[J + b] = ground
						end
						local id = (J + b) * 64 + floor(h / 3) % 64
						local footing = walkables[I + a] or Row(walkables, I + a)
						local walkable = footing[id]
						if walkable == nil then
							walkable = Walkable(st, x, y, h, own)
							footing[id] = walkable
						end
						if walkable and d >= 4 and rise <= 0.9 then
							-- the edge of a stair may lie between the two
							local between = Floor(map, heights, (I + a) * 2 - DX[d], (J + b) * 2 - DY[d], f)
							walkable = not between or between - f <= 1.05
						elseif walkable and own and rise > 0.9 then
							-- a slope, or one high step?
							local fromX, fromY = At(i, j)
							local last = f
							for part = 1, 3 do
								local now = Terrain.Floor(map, fromX + (x - fromX) * part / 3, fromY + (y - fromY) * part / 3, last, STAIR)
								if not now or now - last > 1.05 then
									walkable = false
									break
								end
								last = now
							end
						end
						if walkable and (own or rise <= max(LIP, RISE * length) and (ground <= STAND or rise < -0.7 * length)) then
							local more = max(0, abs(rise) - 1.1 * length - 0.2) * (rise < 0 and 15 or 6)
							if own then
								local rail = Row(rails, I + a)[id]
								if rail == nil then
									rail = Ridge(map, x, y, h)
									rails[I + a][id] = rail
								end
								if rail then more = more + 4 * length end
							else
								more = more + length * (rise > STEEP * length and (wall and 5 + UPHILL or 5) or ground > STEEP and 1 or ground > 0.5 and 0.3 or 0)
							end
							if wall and footing[id] == WET then more = more + WADING * length end
							if walls and Walls.About(map, x, y) then
								local fromX, fromY = At(i, j)
								local nears = Row(known.nears, I + a)
								local near = nears[id]
								if not near then
									near = Walls.Near(map, x, y, h)
									nears[id] = near
								end
								more = more + length * BY_WALL[near]
								if Walls.Between(map, fromX, fromY, f, x, y, h) then more = more + THROUGH end
							end
							local c = sofar + length * (1 + (aside[at] or Aside(at, x, y))) + more
							if not cost[v] or c < cost[v] then
								cost[v], parent[v], high[v] = c, u, h
								Push(heap, c + sqrt((a - ti) ^ 2 + (b - tj) ^ 2) * FINE, v)
							end
						end
					end
				end
			end
		end
	end
	known.spent = (known.spent or 0) + n
	if not found then return end
	local way, v = {}, found
	while v do
		local x, y = At(floor(floor(v / 64) / down), floor(v / 64) % down)
		table.insert(way, 1, { map = map, x = x, y = y, z = high[v] })
		v = parent[v]
	end
	way[1], way[#way] = from, to
	return way
end

local ROOM = 2 -- yards that are kept from a wall where there is room for it
local BROAD = 17 -- yards from a line to the edge of the widest pier or bridge it is kept to the middle of

-- yards from a spot of a floor to where it ends that way, nil past the widest, and whether that is at a wall: one that
-- the floor goes on behind, as a rail or a post is only the edge of a deck
local BEHIND = 2 -- yards
local function Reach(map, x, y, h, dx, dy, bare)
	local walls, wall = not bare and Walls and Walls.Has(map), nil
	for d = 1, BROAD do
		if walls and not wall and Walls.Between(map, x + dx * (d - 1), y + dy * (d - 1), h, x + dx * d, y + dy * d, h) then wall = d end
		if wall and d - wall > BEHIND then return wall - 0.5, true end
		local next_, _, own = Terrain.Floor(map, x + dx * d, y + dy * d, h, 1)
		if not own or h - next_ > 1 then return d - 0.5 end
		h = next_
	end
	if wall then return wall - 0.5, true end
end

-- The points, a yard or two apart, moved to the middle of the piers and bridges, and of the narrow streets of towns,
-- they are over: the real ones, as the walking map has them only by cells of 8 yards. The ends stay. Nil where
-- nothing moves.
local function Middled(st, points, apart, about, bare)
	local map, off, moves = st.map, {}, false
	local n, near = #points, floor(about / apart + 0.5)
	for i = 1, n, apart > 1.5 and 1 or 2 do
		local p, a, b = points[i], points[max(1, i - near)], points[min(n, i + near)]
		local h, own, _
		if p.z and Look(st, p.x, p.y) == 2 then h, _, own = Terrain.Floor(map, p.x, p.y, p.z, 2.5) end
		local dx, dy = b.x - a.x, b.y - a.y
		local long = sqrt(dx * dx + dy * dy)
		if own and abs(h - p.z) <= 2.5 and long > 4 then
			local nx, ny = -dy / long, dx / long
			local left, wall = Reach(map, p.x, p.y, h, nx, ny, bare)
			local right, other = Reach(map, p.x, p.y, h, -nx, -ny, bare)
			local by
			if left and right and not wall and not other then
				by = (left - right) / 2
			elseif left and right and left + right <= ROOM * 2 then
				by = (left - right) / 2
			elseif wall or other then
				-- beside a wall there is no need for the middle, only for room
				by = left and left < ROOM and left - ROOM or right and right < ROOM and ROOM - right or 0
			end
			if by then
				off[i] = { nx * by, ny * by, h }
				if abs(by) > 1 then moves = true end
			end
		end
		pause()
	end
	if not moves then return end
	local out = {}
	for i = 1, n do
		-- by the mean about it, less where only some of it is known, and less towards the ends
		local x, y, count, all = 0, 0, 0, 0
		for j = max(1, i - near), min(n, i + near), 1 do
			if off[j] then x, y, count = x + off[j][1], y + off[j][2], count + 1 end
			all = all + 1
		end
		local p = points[i]
		local share = min(1, min(i - 1, n - i) / near) * min(1, count * (apart > 1.5 and 1 or 2) / all)
		if count >= 3 and share > 0 then
			local qx, qy = p.x + x / count * share, p.y + y / count * share
			local h, _, own = Terrain.Floor(map, qx, qy, off[i] and off[i][3] or p.z, 1)
			-- past the end of a deck over the ground too: the line comes back bit by bit, not in one step aside
			if h and (own or not off[i]) and abs(h - p.z) <= 2.5 then p = { map = map, x = qx, y = qy, z = h, was = p.was or p } end
		end
		out[i] = p
		pause()
	end
	return out
end

local EVERY = 2 -- yards between the points of a line that are moved to the middle
local FLAT = 0.3 -- yards a point may be off the straight between its neighbours and be left out

local PASSES = 3 -- times a line is moved to the middle at most
local ABOUT = 14 -- yards before and after a point that its move is the mean over
local EVEN = 8 -- times each point is then moved towards the mean of its neighbours
local CLEAR = 6 -- yards from something wrong with the moved line in which it is not moved; as many more until it is wholly

-- The points a line needs: its own where it has not moved, and those of its new course that are not on a straight.
local function Needed(points)
	local new, from = {}, 1
	while from <= #points do
		local a = points[from]
		if a.was or not a.extra then new[#new + 1] = a end
		local to = from + 1
		if a.was then
			while to < #points and points[to].was and points[to + 1].was do
				local b, straight = points[to + 1], true
				local dx, dy = b.x - a.x, b.y - a.y
				local long = max(0.01, sqrt(dx * dx + dy * dy))
				for i = from + 1, to do
					local p = points[i]
					if abs((p.x - a.x) * dy - (p.y - a.y) * dx) / long > FLAT
						or abs(p.z - a.z - (b.z - a.z) * (i - from) / (to + 1 - from)) > 0.5 then
						straight = false
						break
					end
				end
				if not straight then break end
				to = to + 1
			end
		end
		from = to
		pause()
	end
	return new
end

-- a line with points of its own every few yards
local function Sampled(line)
	local points = {}
	for i = 1, #line do
		local a, b = line[i], line[i + 1]
		points[#points + 1] = a
		if b then
			local long = sqrt((b.x - a.x) ^ 2 + (b.y - a.y) ^ 2)
			local az, bz = a.z or a.ground, b.z or b.ground
			for s = 1, floor(long / EVERY) - 1 do
				local t = s / floor(long / EVERY)
				points[#points + 1] = { map = a.map, x = a.x + (b.x - a.x) * t, y = a.y + (b.y - a.y) * t,
					z = az and bz and az + (bz - az) * t, extra = true }
			end
		end
		pause()
	end
	return points
end

-- each point that is moved, some times over, moved towards the mean of its neighbours
local function Evened(points, times)
	for _ = 1, times do
		local even = {}
		for i, p in ipairs(points) do
			local a, b = points[i - 1], points[i + 1]
			if p.was and a and b and (a.was or i == 2) and (b.was or i == #points - 1) then
				even[i] = { map = p.map, x = (a.x + p.x * 2 + b.x) / 4, y = (a.y + p.y * 2 + b.y) / 4, z = p.z, was = p.was }
			else
				even[i] = p
			end
			if i % 32 == 0 then pause() end
		end
		points = even
	end
	return points
end

-- whether a real floor and not the ground is at a height of the walking maps, which are up to 4 yards out
function Climb.Decked(st, x, y, z)
	local h, _, own = Terrain.Floor(st.map, x, y, z, 4)
	return own and abs(h - z) <= 4
end

-- yards of a line on a real pier or bridge that are over 2 from its middle, and all of those on one
function Climb.Aside(st, line)
	local yards, all, points = 0, 0, Sampled(line)
	for i = 2, #points - 1 do
		local a, p, b = points[i - 1], points[i], points[i + 1]
		local z, h, own, _ = p.z or p.ground, nil, nil, nil
		if z then h, _, own = Terrain.Floor(st.map, p.x, p.y, z, 2.5) end
		local dx, dy = b.x - a.x, b.y - a.y
		local long = sqrt(dx * dx + dy * dy)
		if own and long > 0.1 then
			local left, wall = Reach(st.map, p.x, p.y, h, -dy / long, dx / long)
			local right, other = nil, nil
			if left and not wall then right, other = Reach(st.map, p.x, p.y, h, dy / long, -dx / long) end
			if right and not other and left + right <= BROAD * 2 then
				all = all + long / 2
				if abs(left - right) > 4 then yards = yards + long / 2 end
			end
		end
		pause()
	end
	return yards, all
end

-- The drawn line, over piers and bridges, moved to the middle of them where that puts nothing wrong with it.
function Climb.Middle(st, line)
	if not Climb.Has(st.map) then return line end
	for _, point in ipairs(line) do
		if point.jump then return line end
	end
	local points = Sampled(line)
	-- a line across a pier has its middle elsewhere once it runs along it
	local found = false
	for _ = 1, PASSES do
		local moved = Middled(st, points, EVERY, ABOUT)
		if not moved then break end
		points, found = moved, true
	end
	if not found then return line end
	points = Evened(points, EVEN) -- the posts and corners of a deck do not show in the line
	local before, moved = Weigh((Climb.Check(st, line))), {}
	for i, p in ipairs(points) do
		if p.was then moved[#moved + 1] = i end
	end
	for _ = 1, 3 do
		local new = Needed(points)
		local troubles, _, along = Climb.Check(st, new)
		if Weigh(troubles) <= before then return new end
		-- back to where it was about what is wrong
		local at, last = 2, nil
		for _, trouble in ipairs(troubles) do
			local d = trouble[1]
			if not last or d - last > 2 then
				last = d
				while at < #new and along[at] < d do at = at + 1 end
				local a, b = new[at - 1], new[at]
				local t = (d - along[at - 1]) / max(0.01, along[at] - along[at - 1])
				local x, y = a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t
				for _, i in ipairs(moved) do
					local p = points[i]
					local share = p.was and (sqrt((p.x - x) ^ 2 + (p.y - y) ^ 2) - CLEAR) / CLEAR or 1
					if share <= 0 then
						points[i] = p.was
					elseif share < 1 then
						local was = p.was
						points[i] = { map = p.map, x = was.x + (p.x - was.x) * share, y = was.y + (p.y - was.y) * share,
							z = was.z + (p.z - was.z) * share, was = was }
					end
				end
				pause()
			end
		end
		pause()
	end
	return line
end

-- a way pulled straight where that is as easy
local function Pulled(st, way, bare)
	local out, i, map = { way[1] }, 1, st.map
	local walls = not bare and Walls and Walls.Has(map)
	-- what walls make it cost to come from one point to the next, and along the way to each of its points
	local function Walled(x, y, h, x2, y2, h2, length)
		return length * BY_WALL[Walls.Near(map, x2, y2, h2)] + (Walls.Between(map, x, y, h, x2, y2, h2) and THROUGH or 0)
	end
	local spent = { 0 }
	for n = 2, walls and #way or 1 do
		local a, b = way[n - 1], way[n]
		local long = sqrt((b.x - a.x) ^ 2 + (b.y - a.y) ^ 2)
		local parts, more = max(1, math.ceil(long / LOOK)), 0
		local x, y, z = a.x, a.y, a.z
		for s = 1, parts do
			local x2, y2, z2 = a.x + (b.x - a.x) * s / parts, a.y + (b.y - a.y) * s / parts, a.z + (b.z - a.z) * s / parts
			more, x, y, z = more + Walled(x, y, z, x2, y2, z2, long / parts), x2, y2, z2
		end
		spent[n] = spent[n - 1] + more
	end
	-- whether it is as easy straight on from one point to another; the first look leaves out rails, which take longest
	local function Clear(from, to, rails)
		local a, b = way[from], way[to]
		local left = walls and spent[to] - spent[from] + 0.3
		local fromX, fromY = a.x, a.y
		local long = sqrt((b.x - a.x) ^ 2 + (b.y - a.y) ^ 2)
		local n, f = math.ceil(long / LOOK), a.z
		for s = 1, n do
			local x, y = a.x + (b.x - a.x) * s / n, a.y + (b.y - a.y) * s / n
			local h, no, steep, own = Foot(map, x, y, f, long / n, 2)
			if not h or no or steep or h < f - 1.6 or h - f > 1.25 * long / n + 0.35 or not rails and not Walkable(st, x, y, h, false)
				or rails and own and Ridge(map, x, y, h) then
				return false
			end
			if walls then
				left = left - Walled(fromX, fromY, f, x, y, h, long / n)
				if left < 0 then return false end
				fromX, fromY = x, y
			end
			f = h
			if s % 8 == 0 then pause() end
		end
		return abs(f - b.z) <= 1
	end
	while i < #way do
		local j, misses, clear = i + 1, 0, {}
		while j < #way and misses < 3 and j - i < 40 do
			j = j + 1
			if Clear(i, j, false) then clear[#clear + 1], misses = j, 0 else misses = misses + 1 end
			pause()
		end
		local far = clear[#clear] or i + 1
		if #clear > 0 and not Clear(i, far, true) then
			-- along a rail: one after the other, to where three in a row go over it
			local last, n = far, 1
			far, j, misses = i + 1, i + 1, 0
			while j < last - 1 and misses < 3 do
				j = j + 1
				while clear[n] < j do n = n + 1 end
				if clear[n] == j and Clear(i, j, true) then far, misses = j, 0 else misses = misses + 1 end
				pause()
			end
		end
		out[#out + 1] = way[far]
		i = far
	end
	return out
end

local ENOUGH = 6 -- what may be wrong with a way (WEIGHT) that is taken without looking at wider ones
local ENDS = 7 -- yards from the ends of a line within which another way leads over the same
-- A way found over the ground without its corners, as far as it is no worse to walk so; with steep, steep ground that
-- can be climbed is no worse.
local function Eased(st, way, steep, bare)
	local function Wrong(line)
		local weight = 0
		for _, trouble in ipairs((Climb.Check(st, line))) do
			if (not steep or trouble[2] ~= STEEP_UP) and (not bare or trouble[2] < WALLED) then weight = weight + WEIGHT[trouble[2]] end
		end
		return weight
	end
	local most = Wrong(way)
	local points = Sampled(way)
	for i = 2, #points - 1 do
		local p = points[i]
		points[i] = { map = p.map, x = p.x, y = p.y, z = p.z, was = p }
	end
	for _, times in ipairs({ EVEN, 3, 1 }) do
		local even = Evened(points, times)
		for i = 2, #even - 1 do
			local p = even[i]
			p.z = Terrain.Floor(st.map, p.x, p.y, p.z, STAIR) or p.z
		end
		local eased = Needed(even)
		if Wrong(eased) <= most then return eased end
		pause()
	end
	return way
end

-- What was found from one place to another, known.ways: by what the search goes by, the ends, how far it may go and the
-- line it keeps to. Found gives the way, its weight and whether it was looked for; Keep what is to be told next time.
local function Copied(way)
	local copy = {}
	for i, point in ipairs(way) do
		local own = {}
		for key, value in pairs(point) do own[key] = value end
		copy[i] = own
	end
	return copy
end

local function Found(known, line, first, last, ...)
	local ways, asked, n = known.ways or {}, { ... }, select("#", ...)
	known.ways = ways
	for i = first - 1, last do
		asked[n + 1], asked[n + 2] = line[i].x, line[i].y
		n = n + 2
	end
	local key = 0
	for i = 1, n do key = (key * 3 + asked[i]) % 1048576 end
	for _, one in ipairs(ways[key] or {}) do
		local same = #one.asked == n
		for i = 1, same and n or 0 do
			if one.asked[i] ~= asked[i] then
				same = false
				break
			end
		end
		if same then return one.way and Copied(one.way), one.weight, true end
	end
	ways[key] = ways[key] or {}
	known.asking = { asked = asked }
	table.insert(ways[key], known.asking)
end

local function Keep(known, way, weight)
	known.asking.way, known.asking.weight, known.asking = way and Copied(way), weight, nil
end

local PER = math.floor(4 / LOOK) -- of the points looked at, each of which the straight gets its height from
local EXTRA = 2 -- yards more of steep ground that a straight may take for it
local TOOTH = 2 -- yards a point may be beside the straight that takes its place
-- A way up steep ground goes a yard left and a yard right by turns, as every one of those steps is less steep than the
-- straight between them. Nobody walks so: the straight is taken wherever it stays that near, can be climbed and is
-- hardly steeper.
local function Untoothed(st, way, bare)
	local map, out, i, changed = st.map, { way[1] }, 1, nil
	local walls = not bare and Walls and Walls.Has(map)
	-- how many yards of the straight from a to b are steep, or nothing where it cannot be walked; and points for its heights
	local function Climbed(a, b)
		local dx, dy = b.x - a.x, b.y - a.y
		local long = sqrt(dx * dx + dy * dy)
		local n, f, steeps, points = max(1, math.ceil(long / LOOK)), a.z, 0, {}
		for s = 1, n do
			local x, y = a.x + dx * s / n, a.y + dy * s / n
			local h, no, steep, own = Foot(map, x, y, f, long / n, 2)
			if not h or no or h < f - 1.6 or not Walkable(st, x, y, h, false)
				or own then -- on floors a way goes down the middle
				return
			end
			if walls and (Walls.Near(map, x, y, h) >= 2
				or Walls.Between(map, x - dx / n, y - dy / n, f, x, y, h)) then return end -- it is round one that the way goes
			if steep or f - h > STEEP * long / n then steeps = steeps + long / n end
			f = h
			if s < n and s % PER == 0 then points[#points + 1] = { map = map, x = x, y = y, z = h } end
			if s % 8 == 0 then pause() end
		end
		if abs(f - b.z) <= 1 then return steeps, points end
	end
	while i < #way do
		local far, a, corners, misses, before, between = i + 1, way[i], 0, 0, Climbed(way[i], way[i + 1]) or 0, nil
		for j = i + 2, #way do
			local b, near = way[j], true
			local dx, dy = b.x - a.x, b.y - a.y
			local long = max(0.01, sqrt(dx * dx + dy * dy))
			for k = i + 1, j - 1 do
				local p = way[k]
				near = near and abs((p.x - a.x) * dy - (p.y - a.y) * dx) / long <= TOOTH
			end
			-- one bend is a bend, more are teeth
			local p, q, o = way[j - 1], way[j], way[j - 2]
			if (p.x - o.x) * (q.y - p.y) - (p.y - o.y) * (q.x - p.x) ~= 0 then corners = corners + 1 end
			before = before + (Climbed(p, q) or 0)
			local steeps, points
			if near and corners > 1 then steeps, points = Climbed(a, b) end
			if steeps and steeps <= before + EXTRA then far, misses, between = j, 0, points else misses = misses + 1 end
			if misses > 5 then break end
			pause()
		end
		changed = changed or between
		for _, point in ipairs(between or {}) do out[#out + 1] = point end
		out[#out + 1] = way[far]
		i = far
	end
	return changed and Eased(st, out, true, bare) or way
end

local SHORT = 40 -- yards a line may end before a goal nobody gets up to
local REST = 12 -- yards from a place to where it is known what they stand on
local REACHES = { 6, 12, 20, 32, 48 } -- yards before and after a bad place that are drawn again
-- points looked at for each of those: the most a way up a tower takes, and where there is none it would be all the ground
-- about
local MANY = { 8000, 4000, 6000, 8000, 9000 }
local BESIDE, LONGEST = 9, 30 -- yards between two places close to walls that are one, and that such a one is long
local SWERVE = 40 -- degrees more that a line may turn to keep off a wall it only comes close to
local OFF = 3 -- yards less of a bridge that another way may be on
local TURNED = 10 -- degrees that are as bad as 1 of WEIGHT
local AGAIN = 3000 -- the same for each when only looked at again: what is mended then never took more than 2,400
local ABOUT_STUCK = 60 -- yards
Climb.PLENTY = 15000 -- points looked at for one walk, a quarter of a second, after which the first way found has to do

-- degrees a line turns by
local function Turning(line)
	local turn, before = 0, nil
	for i = 2, #line do
		local dx, dy = line[i].x - line[i - 1].x, line[i].y - line[i - 1].y
		if dx * dx + dy * dy > 0.01 then
			local heading = math.atan2(dy, dx)
			if before then turn = turn + abs((heading - before + math.pi) % (2 * math.pi) - math.pi) end
			before = heading
		end
	end
	return math.deg(turn)
end

-- degrees a line turns by between two places along it, yards of it up steep ground, and yards off the middle of a pier
-- or bridge, and on one
local function Effort(st, line, along, from, to)
	local piece, steep = {}, 0
	for i, point in ipairs(line) do
		if along[i] >= from and along[i] <= to or along[i] < from and (along[i + 1] or 0) > from or along[i] > to and along[i - 1] < to then
			piece[#piece + 1] = point
		end
	end
	for _, trouble in ipairs((Climb.Check(st, line))) do
		if trouble[2] == STEEP_UP and trouble[1] > from - 1 and trouble[1] < to + 1 then steep = steep + LOOK end
	end
	return Turning(piece), steep, Climb.Aside(st, piece)
end

-- The mending itself, as Climb.Mend below has it. A stretch gone round for its walls may come back to the line on another
-- floor than that goes on from, which the next one often puts right; careful: no such stretch is taken.
local function Mended(st, line, known, about, careful)
	local stuck, bare = {}, known.bare
	known.slopes, known.walkables, known.rails = known.slopes or {}, known.walkables or {}, known.rails or {}
	known.heights, known.nears = known.heights or {}, known.nears or {}
	known.lost = known.lost or {}
	local troubles, feet, along = Climb.Check(st, line)
	local function spot(d)
		local low, high = 2, #line
		while low < high do
			local middle = floor((low + high) / 2)
			if along[middle] < d then low = middle + 1 else high = middle end
		end
		local a, b = line[low - 1], line[low]
		local az, bz = a.z or a.ground, b.z or b.ground
		local long = along[low] - along[low - 1]
		local t = long > 0 and max(0, min(1, (d - along[low - 1]) / long)) or 0
		return a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t, low, az and bz and az + (bz - az) * t
	end
	-- What they stand on at d or the nearest place on from there, where that is what the line goes over and not something
	-- under it; far from any, as on easy ground, the line's own height.
	local function foot(d, forward)
		if d >= along[#line] - 0.05 and Look(st, line[#line].x, line[#line].y) == 2 then
			local g = Goal(st.map, line[#line])
			if g then return { along[#line], g } end
		end
		local low, high = 1, #feet
		while low < high do
			local middle = floor((low + high) / 2)
			if feet[middle][1] < d then low = middle + 1 else high = middle end
		end
		if d <= 0 and Look(st, line[1].x, line[1].y) ~= 2 and feet[1][2] then return feet[1] end
		local step = forward and 1 or -1
		if not forward and feet[low][1] > d then low = low - 1 end
		local one = feet[low]
		while one and abs(one[1] - d) <= REST do
			if one[2] and (forward and one[1] >= d or not forward and one[1] <= d) then
				local _, _, _, z = spot(one[1])
				if not z or abs(z - one[2]) <= 2.5 then return one end
			end
			low = low + step
			one = feet[low]
		end
		local _, _, _, z = spot(d)
		return z and { d, z }
	end
	-- bad places near each other are one; steep ones only count where there is enough of them. Along a street there is a
	-- wall at every other house, which would make one of all of it, too long to be looked at: those are kept shorter
	local groups = {}
	for _, trouble in ipairs(troubles) do
		local last = groups[#groups]
		local wall = trouble[2] >= WALLED
		if not (wall and bare) and (not last or trouble[1] - last.to > (wall and last.wall and BESIDE or 14) or wall and last.wall and trouble[1] - last.from > LONGEST) then
			last = { from = trouble[1], to = trouble[1], weight = 0, bad = false, wall = wall, only = true }
			groups[#groups + 1] = last
		end
		if not (wall and bare) then
			last.to, last.weight = trouble[1], last.weight + WEIGHT[trouble[2]]
			last.wall, last.only, last.through = wall, last.only and wall, last.through or trouble[2] == WALLED
			last.near = last.near or wall
			last.astray = last.astray or trouble[2] == ASTRAY
			last.bad, last.gap = last.bad or trouble[2] == NO, last.gap or trouble[2] == GAP
		end
	end
	for g = #groups, 1, -1 do
		local group, mended = groups[g], false
		local x, y = spot(group.from)
		local lost = floor(x) * 65536 + floor(y) -- nothing better was found there before
		local asked = not about and (not bare or (group.bad or group.astray) and group.to > along[#line] - SHORT)
		for _, place in ipairs(about or {}) do
			asked = asked or (place.x - x) ^ 2 + (place.y - y) ^ 2 < ABOUT_STUCK ^ 2
		end
		if group.weight > MOST and asked and not known.lost[lost] then
			-- the best way so far: { way, from, to, weight }. One with little wrong with it is taken at once, and any
			-- where two wider ones were no better
			local best, vain = nil, 0
			local _, _, _, height = spot(group.from)
			local deck = height and Climb.Decked(st, x, y, height)
			for n = group.only and 2 or 1, group.bad and #REACHES or group.gap and 4
				or (group.only and not deck or not group.only and group.weight > 20) and 3 or 2 do
				local reach = REACHES[n]
				local a = foot(max(0, group.from - reach), false)
				local b = foot(min(along[#line], group.to + reach), true) or foot(along[#line], false)
				if a and b and b[1] > group.to - 0.1 then
					local ax, ay, ai = spot(a[1])
					local bx, by, bi = spot(b[1])
					local jumps = false
					local lowX, highX, lowY, highY = min(ax, bx), max(ax, bx), min(ay, by), max(ay, by)
					for i = ai, bi - 1 do
						lowX, highX = min(lowX, line[i].x), max(highX, line[i].x)
						lowY, highY = min(lowY, line[i].y), max(highY, line[i].y)
					end
					for i = ai - 1, bi - 1 do jumps = jumps or line[i].jump end
					if jumps then break end
					local room = reach * 0.8 + 4
					-- the next try at the walk, and its centred line, have most of the same bad places to go round
					local way, weight, asked = Found(known, line, ai, bi, ax, ay, a[2], bx, by, b[2], group.near and -reach or reach)
					if not asked then
						way = Way(st, { map = st.map, x = ax, y = ay, z = a[2] }, { map = st.map, x = bx, y = by, z = b[2] },
							lowX - room, highX + room, lowY - room, highY + room, known, line, ai, bi,
							(about or bare) and min(AGAIN, MANY[n]) or MANY[n], group.near, bare)
						if way then
							way = Eased(st, Pulled(st, Middled(st, way, 1, 6, bare) or way, bare), nil, bare)
							weight = Weigh((Climb.Check(st, way)), bare)
						end
						Keep(known, way, weight)
					end
					if way then
						-- of ways round a wall the one that turns least
						local score = weight + (group.only and Turning(way) / TURNED or 0)
						if not best or score < best[5] * (group.only and 1 or 0.7) then
							best, vain = { way, a[1], b[1], weight, score }, 0
						else
							vain = vain + 1
						end
						-- with a wall still in the way it is worth looking for longer
						local plenty = Climb.PLENTY * (best[4] >= WEIGHT[WALLED] and 2 or 1)
						if weight <= ENOUGH and not group.only or best[4] < WEIGHT[NO] and (vain == 2 or known.spent > plenty) then break end
					end
				end
			end
			-- near the end one round walls that does not lead there is no better, however few walls it meets: the line would be
			-- cut there (Climb.Short)
			local steps, astray = 0, false
			if best and group.near and group.to > along[#line] - SHORT then steps, astray = Lost(st, best[1]) end
			if best and best[4] < group.weight * 0.7 and steps == 0 and not astray then
				local way, from, to, new = Untoothed(st, best[1], bare), best[2], best[3], {}
				for i = 1, #line do
					if along[i] < from - 0.05 then new[#new + 1] = line[i] end
				end
				if from <= 0.05 then way[1] = line[1] end
				if to >= along[#line] - 0.05 then way[#way] = line[#line] end
				for _, point in ipairs(way) do new[#new + 1] = point end
				for i = 1, #line do
					if along[i] > to + 0.05 then new[#new + 1] = line[i] end
				end
				local after = Along(new)
				local leads = not careful or not group.near or Leads(st, new, line)
				local fair = leads and not group.only
				if leads and not fair then
					local turn, steep, aside, bridge = Effort(st, line, along, from - ENDS, to + ENDS)
					local turns, steeper, further, still = Effort(st, new, after, from - ENDS, to + ENDS + after[#new] - along[#line])
					-- off a bridge is no way round its railing, unless it is clear of all else; and what it only comes close to is not worth a detour
					fair = (still >= bridge - OFF or best[4] <= ENOUGH) and (group.through
						or turns <= turn + SWERVE and steeper <= steep + 1 and further <= aside + 1)
				end
				if fair then line, along = new, after end
				mended = fair and best[4] < WEIGHT[NO]
			end
			known.lost[lost] = not mended or nil
		end
		if (group.bad or group.astray) and asked and not mended then
			local at = foot(group.from, false)
			stuck[#stuck + 1] = { x = x, y = y, z = at and at[2],
				atEnd = group.to < ENDS or group.from > along[#line] - ENDS }
		end
	end
	return line, stuck
end

-- The line with every bad place drawn over ground that can be walked; and the places, { x, y, z }, where nothing was
-- found. With stand, the points over floors get the height of the floor that somebody walking the line stands on: the
-- walking map's are in steps of 2. known keeps what was found out about the ground from one call to the next, and, in
-- lost, the places where nothing better was found in this walk. known.hazards says what the search pays for hostile towns.
-- With about, a list of places, only what is wrong near those is mended. known.bare: as where nothing is known of walls, and
-- only where the line does not lead up to its end.
function Climb.Mend(st, line, stand, known, about)
	if not Climb.Has(st.map) then return line, {} end
	local new, stuck = Mended(st, line, known, about, false)
	if new ~= line and not known.bare and Walls and Walls.Has(st.map) and not Leads(st, new, line) then
		new, stuck = Mended(st, line, known, about, true)
	end
	line = new
	if stand then
		local _, feet, along = Climb.Check(st, line)
		local at = 1
		for i, point in ipairs(line) do
			while at < #feet and feet[at + 1][1] <= along[i] + 0.01 do at = at + 1 end
			local h = feet[at][2]
			if h and point.z and abs(feet[at][1] - along[i]) < 0.1 and abs(h - point.z) <= 5
				and Look(st, point.x, point.y) == 2 then
				point.z = h
			end
		end
	end
	return line, stuck
end

-- A line whose last yards go up what nobody can climb, to a goal on a rock or a wall: it ends at the foot of that.
function Climb.Short(st, line)
	if Walls and Walls.Has(st.map) then
		-- What keeps off the walls may go up a step nobody can, or be too long to get round. A wall in the way is no reason
		-- not to arrive: with nothing better found, the last yards are mended as where nothing is known of walls.
		line = Climb.Mend(st, line, true, { bare = true })
	end
	local troubles, feet, along = Climb.Check(st, line)
	local cut
	for i = #troubles, 1, -1 do
		if along[#line] - troubles[i][1] > SHORT then break end
		if troubles[i][2] == NO then cut = troubles[i][1] end
	end
	if not cut then return line end
	-- nor does it first drop off the floor the goal is up beside
	for i = 2, #feet do
		local a, b = feet[i - 1], feet[i]
		if b[1] >= cut then break end
		if along[#line] - a[1] < SHORT and a[2] and b[2] and a[2] - b[2] > 5 and b[1] - a[1] < 3 then
			cut = a[1] + LOOK + 0.01
			break
		end
	end
	local new, last = {}, nil
	for i = 1, #line do
		if along[i] >= cut - LOOK then break end
		new[i], last = line[i], i
	end
	if not last then return line end
	for i = #feet, 1, -1 do
		local d, h = feet[i][1], feet[i][2]
		if d < cut - LOOK and h then
			if d > along[last] + 0.5 then
				local a, b = line[last], line[last + 1]
				local t = (d - along[last]) / (along[last + 1] - along[last])
				new[last + 1] = { map = a.map, x = a.x + (b.x - a.x) * t, y = a.y + (b.y - a.y) * t, z = h }
			end
			break
		end
	end
	return #new > 1 and new or line
end

-- Remembers the step of the walk P that a stuck place belongs to as one nobody can take, and adds it to list. True where
-- that is news. Not at the walk's own ends, which every way to them has, nor where it has led nowhere before.
function Climb.Avoid(st, P, spot, list)
	local place = floor(spot.x / 8) * 65536 + floor(spot.y / 8)
	if spot.atEnd or hopeless[place] then return false end
	local best, at = math.huge, nil
	for i = 2, #P.x do
		if abs(P.x[i] - P.x[i - 1]) <= 1 and abs(P.y[i] - P.y[i - 1]) <= 1 then
			local ax, ay = st.x0 + P.sx[i - 1] * st.cs, st.y0 + P.sy[i - 1] * st.cs
			local bx, by = st.x0 + P.sx[i] * st.cs, st.y0 + P.sy[i] * st.cs
			local dx, dy = bx - ax, by - ay
			local long = dx * dx + dy * dy
			local t = long > 0 and max(0, min(1, ((spot.x - ax) * dx + (spot.y - ay) * dy) / long)) or 0
			local off = sqrt((ax + dx * t - spot.x) ^ 2 + (ay + dy * t - spot.y) ^ 2)
				+ (spot.z and abs(P.z[i - 1] - spot.z) * 0.5 or 0)
			if off < best then best, at = off, i end
		end
	end
	if not at or best > 12 then return false end
	local d = Grid.DIRECTION[(P.x[at] - P.x[at - 1] + 1) * 3 + P.y[at] - P.y[at - 1] + 1]
	if not d or not Learn(st.map, P.k[at - 1], P.n[at - 1], P.n[at], d) then return false end
	list[#list + 1] = { map = st.map, k = P.k[at - 1], key = P.n[at - 1] * 8 + d, v = P.n[at], place = place }
	return true
end

---------------------------------------------------------------- better than the entrances
local BIG = 1048576
-- cells of the walk before and after a step nobody can take that are walked another way; the wide one, which takes a while,
-- only until it finds nothing once
local WINDOWS = { 30, 80 }
local CELLS = { 1e9, 12000 } -- cells looked at for each, more than there was ever a way in
local CUT = 16 -- cells: a piece off the road no longer than this, between two on it, is looked at again
local TRIES = 1500 -- cells looked at for that before it is left

-- The entrances the engine searches between leave out many a way: round a step nobody can take, and along the road
-- where the walk cuts across from one bend of it to another. For a walk P: the same walk with such pieces walked the
-- best way cell by cell, as a list of clusters and one of nodes; nil where nothing changes. price(k, node) is what a
-- yard into a node costs beside the ground itself, road(k, node) whether it is on a road, nil where that is all one.
-- kept: pieces found to be the best before, and steps with no way round, for the next try at the same walk.
function Climb.Around(st, P, price, road, kept)
	if not Climb.Has(st.map) then return end
	local C, cs, ny, cellOf = st.C, st.cs, st.ny, Grid.cellOf
	local function Impossible(k, node, tk, target, d)
		return Climb.Step(Climb.Of(st.map, k), node, target, d, Climb.Of(st.map, tk)) == 2
	end
	local clusters, nodes, gx, gy = { unpack(P.k) }, { unpack(P.n) }, {}, {}
	local function Place()
		for i = 1, #clusters do
			local k, cell = clusters[i], cellOf(st, clusters[i], nodes[i])
			gx[i], gy[i] = floor(k / ny) * C + floor(cell / C), k % ny * C + cell % C
		end
	end
	local function Direction(i)
		return abs(gx[i] - gx[i - 1]) <= 1 and abs(gy[i] - gy[i - 1]) <= 1
			and Grid.DIRECTION[(gx[i] - gx[i - 1] + 1) * 3 + gy[i] - gy[i - 1] + 1]
	end
	local K, V, cost = {}, {}, {}
	-- The best walk from the a-th cell of this one to the b-th, no more than room cells outside what lies between them,
	-- put in the place of what is there. most: cells looked at before it is given up.
	local function Replace(a, b, room, most)
		local lowX, highX, lowY, highY = math.huge, -math.huge, math.huge, -math.huge
		for i = a, b do
			lowX, highX, lowY, highY = min(lowX, gx[i]), max(highX, gx[i]), min(lowY, gy[i]), max(highY, gy[i])
		end
		lowX, highX, lowY, highY = lowX - room, highX + room, lowY - room, highY + room
		local start, goal = clusters[a] * BIG + nodes[a], clusters[b] * BIG + nodes[b]
		local g, parent, done, heap = { [start] = 0 }, {}, {}, { keys = {}, values = {}, n = 0 }
		Push(heap, 0, start)
		while heap.n > 0 do
			local u = Pop(heap)
			if u == goal then
				local found, same = {}, true
				while u do
					found[#found + 1] = u
					u = parent[u]
				end
				same = #found == b - a + 1
				for i = 1, same and #found or 0 do
					same = same and found[i] == clusters[b + 1 - i] * BIG + nodes[b + 1 - i]
				end
				if same then return false end
				local newK, newN = {}, {}
				for i = 1, a - 1 do newK[i], newN[i] = clusters[i], nodes[i] end
				for i = #found, 1, -1 do newK[#newK + 1], newN[#newN + 1] = floor(found[i] / BIG), found[i] % BIG end
				local last = #newK
				for i = b + 1, #clusters do newK[#newK + 1], newN[#newN + 1] = clusters[i], nodes[i] end
				clusters, nodes = newK, newN
				Place()
				return last
			end
			if not done[u] then
				done[u] = true
				most = most - 1
				if most < 0 then return false end
				if most % 4 == 0 then pause() end
				local k, node = floor(u / BIG), u % BIG
				local cell = cellOf(st, k, node)
				local x, y = floor(k / ny) * C + floor(cell / C), k % ny * C + cell % C
				for d = 0, 7 do
					local tx, ty = x + DX[d], y + DY[d]
					if tx >= lowX and tx <= highX and ty >= lowY and ty <= highY then
						for e = 1, Grid.neighbours(st, k, node, x, y, DX[d], DY[d], true, K, V, cost) do
							local v = K[e] * BIG + V[e]
							local free = cost[e] == 0
							if not done[v] and not (free and Impossible(k, node, K[e], V[e], d)) then
								local yards = free and (d < 4 and 1 or 1.41422) * cs or cost[e]
								local here, there = Climb.Of(st.map, k), Climb.Of(st.map, K[e])
								local c = g[u] + yards * price(K[e], V[e]) * (there and Climb.Ground(there, V[e]) or 1)
									+ (free and Climb.Price(here, node, V[e], d, there) or 0)
								if not g[v] or c < g[v] then
									g[v], parent[v] = c, u
									local ox, oy = abs(tx - gx[b]), abs(ty - gy[b])
									Push(heap, c + (max(ox, oy) + 0.41421 * min(ox, oy)) * cs, v)
								end
							end
						end
					end
				end
			end
		end
		return false
	end
	Place()
	kept.left = kept.left or {}
	local changed, left, wide = false, kept.left, not kept.narrow
	for _ = 1, 16 do
		local first
		for i = 2, #clusters do
			local d = Direction(i)
			if d and not left[clusters[i - 1] * BIG + nodes[i - 1]] and Impossible(clusters[i - 1], nodes[i - 1], clusters[i], nodes[i], d) then
				first = i
				break
			end
		end
		if not first then break end
		local at, found = clusters[first - 1] * BIG + nodes[first - 1], false
		for w = 1, wide and 2 or 1 do
			local window = WINDOWS[w]
			found = Replace(max(1, first - window), min(#clusters, first + window), floor(window * 0.6) + 10, CELLS[w])
			if found then break end
			wide = w == 1
			kept.narrow = not wide or nil
		end
		if found then changed = true else left[at] = true end
	end
	if road then
		local i, last = 1, nil -- last: the last cell on the road
		while i <= #clusters do
			if road(clusters[i], nodes[i]) then
				if last and i - last > 3 and i - last <= CUT then
					local piece = clusters[last] * BIG + nodes[last] .. ">" .. clusters[i] * BIG + nodes[i] .. ">" .. i - last
					local to = not kept[piece] and Replace(last, i, CUT, TRIES)
					if to then i, changed = to, true else kept[piece] = true end
				end
				last = i
			end
			i = i + 1
		end
	end
	if changed then return clusters, nodes end
end

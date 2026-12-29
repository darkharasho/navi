-- For every step of the walking maps, whether a player can climb it, and how steep the ground of each cell is, from
-- the true ground (Navi_Maps/Terrain and Floors). Run by tools/import_climbs.py from the repository's root:
--   luajit tools/climbs.lua <map> <part> <parts> <out>
-- It writes, per cluster: its number, the length of what follows, and the record Navi/Climb.lua describes.
local map, part, parts, out = tonumber(arg[1]), tonumber(arg[2]), tonumber(arg[3]), arg[4]

local client = dofile("tests/client.lua")
local Navi = client.login()
local ns = NaviPathData.ns
ns.Climb = nil -- the maps are read as they were made
assert(Navi.Engine.LoadMaps(), "the maps did not load")
local T, G = Navi.Terrain, ns.PathGrid
ns.Path.cacheKB, ns.Path.clusters = 3e5, 400

local ffi = require("ffi")
local floor, abs, sqrt, min, max = math.floor, math.abs, math.sqrt, math.min, math.max
local function tan(degrees) return math.tan(math.rad(degrees)) end

-- Yards of rise a yard. The client refuses 50 degrees; a player there slides back, along the slope as well.
local STAND, CLIMB, HARD = tan(50), tan(46), tan(34)
local STAIR = 1.6 -- yards a floor may rise from one point to the next: Navi/Floors.lua takes the same as one surface
local LIP = 0.15 -- yards of rise that are a bump and no slope
local FALL = 14.57 -- yards: a drop beyond this hurts
-- The steepness classes: the slope that two fifths of a cell are not over, in degrees.
local CLASS = { tan(18), tan(26), tan(33), tan(41) }

local st = G.State(map)
local C, cs, N = st.C, st.cs, st.C * st.C
local POINTS = 512 -- Floors' points a tile, which start at its edge; a cluster is a tile
local S = C * cs / POINTS
local EDGE = 8 -- points kept around the cluster: a cell
local W = POINTS + 2 * EDGE
local LAYERS = 12
local ORIGIN = 32 * 1600 / 3
local DX, DY = { [0] = 1, -1, 0, 0, 1, 1, -1, -1 }, { [0] = 0, 0, 1, -1, 1, -1, 1, -1 }

local surfaces = T.Surfaces -- the floors over one 32 by 32 block of points
local height = ffi.new("float[?]", W * W * LAYERS)
local isFloor = ffi.new("bool[?]", W * W * LAYERS)
local count = ffi.new("int[?]", W * W)
local slope = ffi.new("float[?]", W * W)
local floorsIn = ffi.new("bool[?]", (C + 2) * (C + 2)) -- cells with a floor in them, the cluster's from 1

-- The cell a row of points is in, from 0 for the one before the cluster's first; and each cell's first point, the one
-- after its last being the next cell's.
local cellAt, first = {}, {}
for a = 0, W - 1 do
	local cell = max(0, min(C + 1, floor((a - EDGE) * C / POINTS + 1e-6) + 1))
	cellAt[a] = cell
	first[cell] = first[cell] or a
end
first[C + 2] = W

local function Load(X0, Y0)
	ffi.fill(count, ffi.sizeof(count))
	ffi.fill(floorsIn, ffi.sizeof(floorsIn))
	local i0, j0 = floor((ORIGIN - X0) / S + 0.5), floor((ORIGIN - Y0) / S + 0.5)
	local lowI, highI, lowJ, highJ = i0 - (W - 1 - EDGE), i0 + EDGE, j0 - (W - 1 - EDGE), j0 + EDGE
	for row = floor(lowI / 32), floor(highI / 32) do
		for column = floor(lowJ / 32), floor(highJ / 32) do
			local block = surfaces(map, row, column)
			if block then
				for i = max(lowI, row * 32), min(highI, row * 32 + 31) do
					for j = max(lowJ, column * 32), min(highJ, column * 32 + 31) do
						local p = (i % 32) * 32 + j % 32 + 1
						local a, b = i0 - i + EDGE, j0 - j + EDGE
						local at, n = a * W + b, 0
						for layer = 0, min(block.n, LAYERS - 1) - 1 do
							local h = block[p + layer * 1024]
							if not h then break end
							height[at * LAYERS + n], isFloor[at * LAYERS + n] = h * 0.1, true
							n = n + 1
						end
						if n > 0 then
							count[at] = n
							floorsIn[cellAt[a] * (C + 2) + cellAt[b]] = true
						end
					end
				end
			end
		end
	end
	for a = 0, W - 1 do
		for b = 0, W - 1 do
			local at, x, y = a * W + b, X0 + (a - EDGE) * S + 0.001, Y0 + (b - EDGE) * S + 0.001
			local h = T.Height(map, x, y)
			slope[at] = 0
			if h then
				local s, e = T.Height(map, x + 0.02, y) or h, T.Height(map, x, y + 0.02) or h
				slope[at] = sqrt((s - h) ^ 2 + (e - h) ^ 2) / 0.02
				local n, hidden = count[at], false
				for layer = 0, n - 1 do
					local over = height[at * LAYERS + layer] - h
					hidden = hidden or over >= 0 and over < 1.7
				end
				if not hidden then
					height[at * LAYERS + n], isFloor[at * LAYERS + n] = h, false
					count[at] = n + 1
				end
			end
		end
	end
end

-- Whether a player gets from surface u to surface v of the next point, length yards on. gentle: on ground no steeper
-- than HARD. A flight of stairs is never too steep.
local function Foot(u, v, length, gentle)
	local rise = height[v] - height[u]
	if isFloor[v] then return rise <= STAIR and rise >= -FALL end
	local s = slope[floor(v / LAYERS)]
	if s > STAND and rise > -0.7 * length then return false end -- nobody stands there; down it is a slide
	if gentle then return rise <= max(0.1, HARD * length) and rise >= -FALL end
	return rise >= -FALL and (rise <= LIP or s <= CLIMB and rise <= CLIMB * length)
end

local seen, generation = ffi.new("int[?]", W * W * LAYERS), 0
local queue = ffi.new("int[?]", W * W * LAYERS)
local wanted, wanting = ffi.new("int[?]", W * W * LAYERS), 0

-- From the n surfaces in the queue, as far as Foot allows inside the box. With goal, whether a wanted surface is
-- reached; else how many were. both: only where the way back is open too.
local function Flood(n, x0, x1, y0, y1, gentle, goal, both)
	generation = generation + 1
	for q = 0, n - 1 do seen[queue[q]] = generation end
	local i = 0
	while i < n do
		local u = queue[i]
		i = i + 1
		if goal and wanted[u] == wanting then return true end
		local at = floor(u / LAYERS)
		local px, py = floor(at / W), at % W
		for d = 0, 11 do
			-- the last four step over one point, whose floor a seam may have lost
			local over = d >= 8
			local x, y = px + (over and DX[d - 8] * 2 or DX[d]), py + (over and DY[d - 8] * 2 or DY[d])
			if x >= x0 and x <= x1 and y >= y0 and y <= y1 then
				local length = over and 2 * S or d < 4 and S or 1.41422 * S
				local to = x * W + y
				for v = to * LAYERS, to * LAYERS + count[to] - 1 do
					if seen[v] ~= generation and (not over or isFloor[u] and isFloor[v] and abs(height[v] - height[u]) <= STAIR)
						and Foot(u, v, length, gentle) and (not both or Foot(v, u, length)) then
						seen[v] = generation
						queue[n] = v
						n = n + 1
					end
				end
			end
		end
	end
	return not goal and n
end

-- The surfaces a node stands on: of those near its height in its cell, the largest piece that hangs together. The
-- map's heights are in steps of 2 and stand up to 3 over a slope. Where nothing hangs together it is all of them, and
-- sheer: a slope somebody only slides down.
local piece, pieces = ffi.new("int[?]", W * W * LAYERS), 0
local function Near(v, z) return abs(height[v] - z) <= (isFloor[v] and 2.2 or 3.2) end
local function Stand(cx, cy, z)
	local x0, x1, y0, y1 = first[cx + 1], first[cx + 2] - 1, first[cy + 1], first[cy + 2] - 1
	pieces = pieces + 1
	local best, most, ground = nil, 2, false
	local all, sloping = {}, 0
	for x = x0, x1 do
		for y = y0, y1 do
			local at = x * W + y
			for v = at * LAYERS, at * LAYERS + count[at] - 1 do
				if Near(v, z) then
					all[#all + 1] = v
					if not isFloor[v] then sloping = sloping + 1 end
				end
				if piece[v] ~= pieces and Near(v, z) then
					queue[0] = v
					local n, held, onFloor = Flood(1, x0, x1, y0, y1, false, false, true), 0, 0
					for q = 0, n - 1 do
						piece[queue[q]] = pieces
						if Near(queue[q], z) then
							held = held + 1
							if isFloor[queue[q]] then onFloor = onFloor + 1 end
						end
					end
					if held > most then
						most, best, ground = held, {}, onFloor * 2 < held
						for q = 0, n - 1 do
							if Near(queue[q], z) then best[#best + 1] = queue[q] end
						end
					end
				end
			end
		end
	end
	if best then return { on = best, ground = ground } end
	return #all > 2 and sloping * 2 > #all and { on = all, ground = true, sheer = true } or false
end

local function Unknown(x, y) return T.Unknown(map, floor((ORIGIN - x) / S + 0.5), floor((ORIGIN - y) / S + 0.5)) end

local char = string.char
local function u16(n) return char(n % 256, floor(n / 256)) end

local file = assert(io.open(out, "wb"))
local steps, walls, hards = 0, 0, 0
local started = os.clock()
for k = part, st.D.nx * st.ny - 1, parts do
	local val = G.grid(st, k)
	if val then
		local z, at = st.z[k], st.at[k]
		local X0, Y0 = st.x0 + floor(k / st.ny) * C * cs, st.y0 + (k % st.ny) * C * cs
		local gx0, gy0 = floor(k / st.ny) * C, k % st.ny * C
		Load(X0, Y0)
		local stands = {}
		local function Standing(owner, node, cx, cy, h)
			local id = owner * 65536 + node
			if stands[id] == nil then stands[id] = Stand(cx, cy, h) end
			return stands[id]
		end
		-- a cell's class, and whether a line across it has to be looked at
		local look, class = {}, {}
		for c = 0, N - 1 do
			local cx, cy = floor(c / C), c % C
			local slopes, top = {}, 0
			for x = first[cx + 1], first[cx + 2] - 1 do
				for y = first[cy + 1], first[cy + 2] - 1 do
					local s = slope[x * W + y]
					slopes[#slopes + 1] = s
					top = max(top, s)
				end
			end
			table.sort(slopes)
			local s, kind = slopes[math.ceil(#slopes * 0.4)], 0
			while kind < 4 and s > CLASS[kind + 1] do kind = kind + 1 end
			class[c] = kind
			look[c] = floorsIn[(cx + 1) * (C + 2) + cy + 1] and 2 or top > HARD and 1 or 0
		end
		local wall, hard, links = {}, {}, {}
		for c = 0, N - 1 do wall[c], hard[c] = 0, 0 end
		local kinds, dirty = {}, false
		for node = 0, #val - 1 do
			local c = node < N and node or at[node + 1]
			local cx, cy = floor(c / C), c % C
			local kind = 0
			if val[node + 1] == 1 or val[node + 1] == 3 then
				local here = Standing(k, node, cx, cy, z[node + 1])
				if here and here.ground then kind = here.sheer and 5 or class[c] end
				for d = 0, 7 do
					local K, V, cost = {}, {}, {}
					for e = 1, G.neighbours(st, k, node, gx0 + cx, gy0 + cy, DX[d], DY[d], true, K, V, cost) do
						local tk, target = K[e], V[e]
						local there = G.grid(st, tk)[target + 1]
						if cost[e] == 0 and there ~= 2 and here then
							steps = steps + 1
							local tx, ty = cx + DX[d], cy + DY[d]
							local yonder = Standing(tk, target, tx, ty, st.z[tk][target + 1])
							if yonder then
								local x0, x1 = max(0, first[min(cx, tx) + 1] - 3), min(W - 1, first[max(cx, tx) + 2] + 2)
								local y0, y1 = max(0, first[min(cy, ty) + 1] - 3), min(W - 1, first[max(cy, ty) + 2] + 2)
								wanting = wanting + 1
								for _, v in ipairs(yonder.on) do wanted[v] = wanting end
								local function Way(gentle)
									for q, v in ipairs(here.on) do queue[q - 1] = v end
									return Flood(#here.on, x0, x1, y0, y1, gentle, true)
								end
								local bit = 0 -- 1 too hard to like, 2 impossible
								if yonder.sheer then
									walls = walls + 1 -- said once, by its class
								elseif not Way(true) then
									bit = Way(false) and 1 or 2
									if Unknown(X0 + (cx + 0.5) * cs, Y0 + (cy + 0.5) * cs) then bit = 0 end
								end
								if bit > 0 then
									if bit == 2 then walls = walls + 1 else hards = hards + 1 end
									if node < N and target < N then
										local set = bit == 2 and wall or hard
										set[c] = set[c] + 2 ^ d
									else
										links[#links + 1] = u16(node) .. char(d + (bit == 2 and 8 or 0)) .. u16(target)
									end
									dirty = true
								end
							end
						end
					end
				end
			end
			kinds[node] = kind
			dirty = dirty or kind > 0 or node < N and look[node] > 0
		end
		if dirty then
			local a, b, d = {}, {}, {}
			for node = 0, #val - 1 do a[node + 1] = char(kinds[node] + (node < N and look[node] * 8 or 0)) end
			for c = 0, N - 1 do b[c + 1], d[c + 1] = char(wall[c]), char(hard[c]) end
			local record = u16(#val) .. table.concat(a) .. table.concat(b) .. table.concat(d) .. table.concat(links)
			file:write(("%d %d\n"):format(k, #record), record)
		end
	end
end
file:close()
io.stderr:write(("map %d part %d: %d steps, %d impossible, %d hard, %.0f s\n"):format(map, part, steps, walls, hards,
	os.clock() - started))

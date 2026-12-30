-- Writes Navi_Maps/Buried.lua: the nodes of the walking maps on the ground a city is built over, where nobody ever is.
-- Run it from the repository's root, always after the walking maps, the floors or the climbs were imported anew:
--   luajit tools/buried.lua
-- It reads nothing but this repository.
--
-- The game keeps the hills a city stands on, and the walking maps took them for ground: a second one under the streets.
-- From the docks and lifts it goes over every step a player can take. What is left is ground nobody gets to; where much
-- of one piece of it has a floor over it with a node people do get to, the piece is a city's, and all of it somebody
-- there could walk to is buried. Lower floors that are real have a way in, and so are none of it.
local MANY = 50 -- nodes under a street that make a piece a city's: the next largest, under a pier, has 21
local BESIDE, ABOUT, DEEP = 2, 5, 10 -- its corners: cells they are off it, off a street, and yards they are under that
local HIGH = 3 -- yards a floor is over the ground at least
local ORIGIN, SPACE = 32 * 1600 / 3, 1600 / 3 / 512 -- as in Navi/Floors.lua
-- the city no step leads into: its island's dock is joined to it by a portal
local SEEDS = { [0] = {}, [1] = { { x = 9950, y = 2280, z = 1341 } } }

local client = dofile("tests/client.lua")
local Navi = client.login()
local ns = NaviPathData.ns
assert(Navi.Engine.LoadMaps(), "the maps did not load")
NaviPathData.buried = nil
local G, Climb, T = ns.PathGrid, ns.Climb, Navi.Terrain
ns.Path.cacheKB, ns.Path.clusters = 6e5, 600
local ffi, floor = require("ffi"), math.floor

local function Buried(map)
	local st = G.State(map)
	local C, last = st.C, st.D.nx * st.ny - 1
	local N, first, total = C * C, {}, 0
	for k = 0, last do
		local val = G.grid(st, k)
		if val then first[k], total = total, total + #val end
	end
	local function Cell(k, node)
		local c = node < N and node or st.at[k][node + 1]
		return c, floor(k / st.ny) * C + floor(c / C), k % st.ny * C + c % C
	end
	-- f(cluster, node, height) for every node of a cell
	local function Each(gx, gy, f)
		local k = floor(gx / C) * st.ny + floor(gy / C)
		if not first[k] then return end
		local val, z, at, c = G.grid(st, k), st.z[k], st.at[k], gx % C * C + gy % C
		local node = c
		while node do
			if val[node + 1] ~= 0 then f(k, node, z[node + 1]) end
			node = node == c and at[-(c + 1)] or node + 1
			if at[node + 1] ~= c then node = nil end
		end
	end
	local K, V = {}, {}
	-- f(cluster, node) for every step out of a node that a player can take
	local function Steps(k, node, f)
		G.grid(st, k)
		local _, gx, gy = Cell(k, node)
		local record = Climb.Of(map, k)
		for d = 0, 7 do
			for i = 1, G.neighbours(st, k, node, gx, gy, G.DX[d], G.DY[d], true, K, V) do
				if Climb.Step(record, node, V[i], d, Climb.Of(map, K[i])) < 2 then f(K[i], V[i]) end
			end
		end
	end
	local qk, qn, mark = ffi.new("int[?]", total), ffi.new("int[?]", total), ffi.new("int[?]", total)
	-- every node one gets to from those in the queue, marked; none that has a mark already
	local function Flood(n, with)
		local i = 0
		while i < n do
			Steps(qk[i], qn[i], function(k, node)
				local at = first[k] + node
				if mark[at] == 0 then
					mark[at], qk[n], qn[n] = with, k, node
					n = n + 1
				end
			end)
			i = i + 1
		end
		return n
	end

	local function Seed(spot)
		local k, cell = G.locate(st, spot.x, spot.y)
		if not (k and first[k]) then return end
		G.grid(st, k)
		local node = G.snap(st, k, cell, spot.x, spot.y, spot.z)
		if node and mark[first[k] + node] == 0 then
			mark[first[k] + node], qk[0], qn[0] = 1, k, node
			return Flood(1, 1)
		end
	end
	local reached = 0
	for _, dock in pairs(ns.Docks) do
		if dock.map == map then reached = reached + (Seed(dock.walk or dock) or 0) end
	end
	for _, spot in ipairs(SEEDS[map]) do reached = reached + (Seed(spot) or 0) end
	assert(reached > total / 2, "most of the map is not reached")

	-- the ground nobody gets to under a floor that has a node somebody does
	local function Under(k, node)
		local val, z = G.grid(st, k), st.z[k]
		if val[node + 1] == 0 or val[node + 1] == 2 or mark[first[k] + node] == 1 then return false end
		local _, gx, gy = Cell(k, node)
		local above = false
		Each(gx, gy, function(_, other, h) above = above or mark[first[k] + other] == 1 and h > z[node + 1] + HIGH end)
		if not above then return false end
		local x, y = st.x0 + (gx + 0.5) * st.cs, st.y0 + (gy + 0.5) * st.cs
		local ground = T.Height(map, x, y)
		if not ground or math.abs(ground - z[node + 1]) > 4 then return false end
		local i, j = floor((ORIGIN - x) / SPACE + 0.5), floor((ORIGIN - y) / SPACE + 0.5)
		local block = T.Surfaces(map, floor(i / 32), floor(j / 32))
		for layer = 0, block and block.n - 1 or -1 do
			local h = block[i % 32 * 32 + j % 32 + 1 + layer * 1024]
			if h and h * 0.1 > ground + HIGH then return true end
		end
		return false
	end
	local found, taken, piece = {}, {}, 1
	for k = 0, last do
		for node = 0, first[k] and #G.grid(st, k) - 1 or -1 do
			if mark[first[k] + node] == 0 and Under(k, node) then
				piece = piece + 1
				mark[first[k] + node], qk[0], qn[0] = piece, k, node
				local n, under, nodes = Flood(1, piece), 0, {}
				for i = 0, n - 1 do
					if Under(qk[i], qn[i]) then under = under + 1 end
					nodes[i + 1] = { qk[i], qn[i] }
				end
				if under >= MANY then
					local x0, x1, y0, y1 = math.huge, -math.huge, math.huge, -math.huge
					for _, one in ipairs(nodes) do
						-- water stays: somebody may swim there
						if G.grid(st, one[1])[one[2] + 1] ~= 2 then
							found[one[1]] = found[one[1]] or {}
							table.insert(found[one[1]], one[2])
							taken[first[one[1]] + one[2]] = true
						end
						local _, gx, gy = Cell(one[1], one[2])
						x0, x1, y0, y1 = math.min(x0, gx), math.max(x1, gx), math.min(y0, gy), math.max(y1, gy)
					end
					io.stderr:write(("map %d: %d nodes, %d of them under a street, x %.0f to %.0f, y %.0f to %.0f\n"):format(map, n,
						under, st.x0 + x0 * st.cs, st.x0 + (x1 + 1) * st.cs, st.y0 + y0 * st.cs, st.y0 + (y1 + 1) * st.cs))
				end
			end
		end
	end

	-- Corners of it that walls part from the rest, and bits of floor in the foundations: what nobody gets to beside it,
	-- deep under a street near by.
	local edge = {}
	for k, nodes in pairs(found) do
		for _, node in ipairs(nodes) do edge[#edge + 1] = { k, node } end
	end
	local pockets, i = 0, 0
	while edge[i + 1] do
		i = i + 1
		local _, gx, gy = Cell(edge[i][1], edge[i][2])
		for x = gx - BESIDE, gx + BESIDE do
			for y = gy - BESIDE, gy + BESIDE do
				local street, mine = -math.huge, {}
				Each(x, y, function(k, node, h)
					local at = first[k] + node
					if mark[at] ~= 1 and not taken[at] and G.grid(st, k)[node + 1] ~= 2 then mine[#mine + 1] = { k, node, h } end
				end)
				for cx = x - ABOUT, #mine > 0 and x + ABOUT or -1 do
					for cy = y - ABOUT, y + ABOUT do
						Each(cx, cy, function(k, node, h)
							if mark[first[k] + node] == 1 then street = math.max(street, h) end
						end)
					end
				end
				for _, one in ipairs(mine) do
					if one[3] <= street - DEEP then
						taken[first[one[1]] + one[2]] = true
						found[one[1]] = found[one[1]] or {}
						table.insert(found[one[1]], one[2])
						edge[#edge + 1], pockets = one, pockets + 1
					end
				end
			end
		end
	end
	if pockets > 0 then io.stderr:write(("map %d: %d more in corners of them\n"):format(map, pockets)) end
	return found
end

local out = assert(io.open("Navi_Maps/Buried.lua", "w"))
out:write("-- Generated by tools/buried.lua; do not edit. By map and cluster of the walking map: how many nodes on from the\n",
	"-- last run the next begins, and how long it is.\nNaviPathData.buried = {\n")
for map = 0, 1 do
	local found, order = Buried(map), {}
	for k in pairs(found) do order[#order + 1] = k end
	table.sort(order)
	out:write("[", map, "]={\n")
	for _, k in ipairs(order) do
		local list, runs, at, i = found[k], {}, 0, 1
		table.sort(list)
		while i <= #list do
			local j = i
			while list[j + 1] == list[j] + 1 do j = j + 1 end
			runs[#runs + 1], runs[#runs + 2] = list[i] - at, j - i + 1
			at, i = list[j] + 1, j + 1
		end
		out:write("[", k, "]={", table.concat(runs, ","), "},\n")
	end
	out:write("},\n")
end
out:write("}\n")
out:close()

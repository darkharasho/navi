---@class SPFNamespace
local ns = NaviPathData.ns

-- rule-ignore: file-size-no-growth - the walking search and its refinement share one hot path

if ns.broken then
	return
end

-- Walking searches over PathGrid.lua's decoded maps: HPA* between ADT-tile clusters, an 8 yd grid inside them, and
-- FindMany's abstract Dijkstra. PathJobs.lua slices them over frames.
---@class SPFPath
local Path = ns.Path
local Grid = ns.PathGrid
local tick, slice, Deadline, Expansions, State, surface, grid =
	Grid.tick, Grid.slice, Grid.Deadline, Grid.Expansions, Grid.State, Grid.surface, Grid.grid
local cellOf, nodesOf, metadata = Grid.cellOf, Grid.nodesOf, Grid.metadata
local adjacent, preceding = Grid.adjacent, Grid.preceding
local entrance, locate, standing, snap, smooth = Grid.entrance, Grid.locate, Grid.standing, Grid.snap, Grid.smooth
local spot = Grid.spot
local toward, peak, climbNodes = Grid.toward, Grid.peak, Grid.climbNodes

local TILE, SNAP, ZTOL, DX, DY = Grid.TILE, Grid.SNAP, Grid.ZTOL, Grid.DX, Grid.DY
local OFFROAD, ROAD_MAX, FREE = Grid.OFFROAD, Grid.ROAD_MAX, Grid.FREE

-- An expansion of the entrance graph prices far more edges than a grid step, so each one reads the clock.
local function expanded()
	tick()
	slice()
end

-- A water yard's cost in running yards on this map, and where it lies between the two costs every graph edge carries:
-- 0 is walking on water, 1 the swim the map was baked with. The real edge never costs less than the line between those
-- two, so the graph stays a lower bound of the grid it was cut from.
---@param st table
---@param waterCost number|false? nil and false take the map's own
---@return number swim, number blend
local function waterPrice(st, waterCost)
	local swim = waterCost and math.min(waterCost, st.swim) or st.swim
	return swim, st.swim > 1 and (swim - 1) / (st.swim - 1) or 0
end
-- Real yards say how many steps nobody can take they go over: each adds WALLED to them. For the way of travel each counts
-- as DELAY yards; a walk that is drawn has its own length.
local WALLED, DELAY = 1000000, 200
-- the yards, with what the steps take if counted is set, and the number of those
local function unwalled(real, counted)
	local walls = math.floor(real / WALLED)
	return real - walls * (WALLED - (counted and DELAY or 0)), walls
end

-- An edge's cost for choosing a route and its real yards.
local function edgeRoad(ratios, edge, swum, walked, blend)
	local at = edge * 4
	local wet, dry, wetReal, dryReal = ratios[at - 3], ratios[at - 1], swum * ratios[at - 2], walked * ratios[at]
	local wall = ns.Climb and ns.Climb.WALL or 0
	-- below nothing is a number of steps nobody can take, over ground priced as rough
	if wet < 0 then
		wet, wetReal = swum * 4 - wet * wall, wetReal - wet * WALLED
	else
		wet = swum * wet
	end
	if dry < 0 then
		dry, dryReal = walked * 4 - dry * wall, dryReal - dry * WALLED
	else
		dry = walked * dry
	end
	return dry + (wet - dry) * blend, dryReal + (wetReal - dryReal) * blend
end
-- A drop of 8 yd or more (heights are in steps of 2) costs FALL_PRICE yards more than it is long, on whatever ground.
-- No drop is as high as NO_FALL: such a link is a teleport.
local FALL, NO_FALL, FALL_PRICE = 7.5, 20, 75
-- A cell's own surface is the one at its middle: over water, a deck kept above that only reaches into the cell. Stepping
-- between the bank and such a cell cuts the corner of the bridge, so of two ways as long the other is taken.
local CORNER = 1.0005
local RETRIES = 8 -- other cells tried for an endpoint stuck in a pocket
-- How far below its surface a stuck endpoint may move. Format 1 keeps the bake it shipped with; format 2 knows the
-- player's falling limit, and past 14.57 yards the drop hurts.
local DROP, DROP_LEGACY = 14.57, 30
local SQRT2 = math.sqrt(2)
local START, GOAL = -1, -2
local ALPHABET = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"

local floor, sqrt, huge, max, min, abs = math.floor, math.sqrt, math.huge, math.max, math.min, math.abs
local yield = coroutine.yield

-- Binary min-heap on parallel arrays, reset per search.
local hk, hv, hn = {}, {}, 0

local function push(k, v)
	hn = hn + 1
	local i = hn
	while i > 1 do
		local p = floor(i / 2)
		local parent = hk[p]
		if parent <= k then
			break
		end
		hk[i], hv[i] = parent, hv[p]
		i = p
	end
	hk[i], hv[i] = k, v
end

local function pop()
	local top = hv[1]
	local k, v = hk[hn], hv[hn]
	hn = hn - 1
	local size = hn
	local i = 1
	while true do
		local c = i * 2
		if c > size then
			break
		end
		local child = hk[c]
		if c < size then
			local right = hk[c + 1]
			if right < child then
				c, child = c + 1, right
			end
		end
		if child >= k then
			break
		end
		hk[i], hv[i] = child, hv[c]
		i = c
	end
	hk[i], hv[i] = k, v
	return top
end

-- A hazard profile (Journey/Hazards.lua) keeps its costs per map: entrance factors, near-town clusters and local cell
-- factors. A new profile starts when the costs it charges change.
local function memoOf(st, hz)
	local memo = st.hazards
	if not memo or memo.key ~= hz.key then
		memo = { key = hz.key, at = {}, near = {}, cell = {} }
		st.hazards = memo
	end
	return memo
end

-- What a hazard profile charges at a local cell, read at its centre: a cell search meets a hazard on the same terms
-- the entrance graph does.
local function cellFactor(st, hz, k, cell)
	local C = st.C
	local x = st.x0 + (floor(k / st.ny) * C + floor(cell / C) + 0.5) * st.cs
	local y = st.y0 + (k % st.ny * C + cell % C + 0.5) * st.cs
	return hz.Point(st.map, x, y)
end

-- The factors the profile charges across cluster k's cells, kept per profile and read at each cell the first time a
-- search reaches it; nil when nothing in the cluster is charged, so its search keeps its plain costs.
local function cellFactors(st, hz, k)
	local memo = memoOf(st, hz)
	local cells = memo.cell[k]
	if cells == nil then
		local C, cs = st.C, st.cs
		local x, y = st.x0 + floor(k / st.ny) * C * cs, st.y0 + (k % st.ny) * C * cs
		if not hz.Charged(st.map, x, y, x + C * cs, y + C * cs) then
			cells = false
		else
			cells = {}
		end
		memo.cell[k] = cells
	end
	return cells or nil
end

-- The factor the profile charges at a path entry, for the string-pulling in PathGrid.lua: the same per-profile memo
-- the cluster searches fill, so the drawn line and the chosen one weigh the same cells. A floor node maps to its base
-- cell the way the search does.
---@param hz SPFHazards
---@return fun(k: number, node: number): number
local function factorOf(st, hz)
	local C = st.C
	return function(k, node)
		local cells = cellFactors(st, hz, k)
		if not cells then
			return 1
		end
		local base = node < C * C and node or cellOf(st, k, node)
		local f = cells[base]
		if not f then
			f = cellFactor(st, hz, k, base)
			cells[base] = f
		end
		return f
	end
end

local opposite, DIRECTION = Grid.OPPOSITE, Grid.DIRECTION
local outgoing, hasDirection = {}, {}
for mask = 0, 255 do
	local steps, directions = {}, {}
	for d = 0, 7 do
		if floor(mask / 2 ^ d) % 2 == 1 then
			steps[#steps + 1], directions[d] = d, true
		end
	end
	outgoing[mask], hasDirection[mask] = steps, directions
end
local function directedBaseSteps(m, C, u, ux, uy, reverse, visit)
	if reverse then
		for d = 0, 7 do
			local dx, dy = DX[d], DY[d]
			local x, y = ux + dx, uy + dy
			if x >= 0 and x < C and y >= 0 and y < C then
				local v = u + dx * C + dy
				if hasDirection[m[v + 1]][opposite[d]] then
					visit(v, d < 4 and 1 or SQRT2)
				end
			end
		end
	else
		local steps = outgoing[m[u + 1]]
		for i = 1, #steps do
			local d = steps[i]
			local dx, dy = DX[d], DY[d]
			local x, y = ux + dx, uy + dy
			if x >= 0 and x < C and y >= 0 and y < C then
				visit(u + dx * C + dy, d < 4 and 1 or SQRT2)
			end
		end
	end
end

-- Grid search inside one cluster, entering water costing swim times its length. tree holds g/parent keyed by
-- node + 1. Dijkstra: it stops at the goal, or once every node in targets (a set of nodes) is settled.
local function Tree()
	return { g = {}, r = {}, par = {}, stamp = {}, closed = {}, gen = 0 }
end
-- Iterate one cell's directed steps. Keep the decoded arrays alive across a budget yield, even if the grid is evicted.
local function gridSteps(st, k, reverse, val, z, at)
	local m, links = st.moves[k], st.links[k]
	local fmt, back = st.fmt, reverse and st.linksIn[k]
	local C, N = st.C, st.C * st.C
	return function(u, relax)
		local i = u + 1
		local cell = u < N and u or at[i]
		local ux, uy = floor(cell / C), cell % C
		if u < N and fmt >= 4 then
			directedBaseSteps(m, C, u, ux, uy, reverse, relax)
		elseif u < N then
			local mi = m[i] % 16
			local px, mx = mi % 2 == 1, ux > 0 and m[i - C] % 2 == 1
			local py, my = mi % 4 >= 2, uy > 0 and m[i - 1] % 4 >= 2
			if px then
				relax(u + C, 1)
			end
			if mx then
				relax(u - C, 1)
			end
			if py then
				relax(u + 1, 1)
			end
			if my then
				relax(u - 1, 1)
			end
			if mi % 8 >= 4 then
				relax(u + C + 1, SQRT2)
			end
			if mi >= 8 then
				relax(u + C - 1, SQRT2)
			end
			if ux > 0 and uy > 0 and m[i - C - 1] % 8 >= 4 then
				relax(u - C - 1, SQRT2)
			end
			if ux > 0 and uy < C - 1 and m[i - C + 1] % 16 >= 8 then
				relax(u - C + 1, SQRT2)
			end
		end
		local l
		if reverse and fmt >= 2 then
			l = back and back[i]
		else
			l = links[i]
		end
		if l then
			for e = 1, #l do
				if fmt >= 2 then
					-- the cell offset, the landing layer and the cost in whole yards (0 for an ordinary step)
					local entry = l[e]
					local tx, ty = ux + entry % 16 - 8, uy + floor(entry / 16) % 16 - 8
					if tx >= 0 and ty >= 0 and tx < C and ty < C then
						local v = surface(st, k, tx * C + ty, floor(entry / 256) % 64 - 1, z[i], val, z, at)
						if v then
							local cost, free = floor(entry / 16384) % 4096, entry >= FREE
							if cost > 0 then
								relax(v, nil, cost, free)
							else
								relax(v, (tx ~= ux and ty ~= uy) and SQRT2 or 1, nil, free)
							end
						end
					end
				else
					local d = l[e] % 8
					local tx, ty = ux + DX[d], uy + DY[d]
					if tx >= 0 and ty >= 0 and tx < C and ty < C then
						local v = surface(st, k, tx * C + ty, floor(l[e] / 8) - 1, z[i], val, z, at)
						if v then
							relax(v, d >= 4 and SQRT2 or 1)
						end
					end
				end
			end
		end
	end
end

-- One grid search loop; splitting moves its retained arrays to upvalues on the hot path. It orders by cost alone: a
-- baked link can cost less than the distance it spans, so no distance to the goal bounds what is left (a goal-directed
-- search priced a walk above the tree that reached the same node). g is the preference
-- cost it orders by, weighted by the hazard profile where one is given, and r the real cost it reports. reverse
-- follows the links that reach a node instead of the ones it leaves, so the tree's cost is a walk into the source and a
-- one-way drop is never climbed.
local function search(st, k, swim, source, tree, goal, targets, left, roads, hz, reverse)
	local val = grid(st, k)
	-- Search only enters populated grids, through snapped endpoints or decoded entrances.
	---@cast val number[]
	-- A paused search retains these arrays even if another job evicts its cluster.
	local z, at = st.z[k], st.at[k]
	local steps = gridSteps(st, k, reverse, val, z, at)
	local steep, bakedClimb = st.steep, st.fmt >= 3
	local C, cs = st.C, st.cs
	local N = C * C
	local g, r, par, stamp, closed = tree.g, tree.r, tree.par, tree.stamp, tree.closed
	local factor = hz and cellFactors(st, hz, k) or nil
	local offroad = hz and hz.roadFactor or OFFROAD
	-- No road record means unpainted ground; it does not switch the preference off.
	local roadsOn = hz and hz.roads and offroad ~= 1
	local links = st.links[k]
	local room = st.fmt >= 4 and (links.clearance or links.clearanceWet or links.clearancePlanes)
	local roadExtra = offroad - 1
	local climb = ns.Climb and ns.Climb.Of(st.map, k)
	tree.gen = tree.gen + 1
	local gen = tree.gen
	tree.k = k
	hn = 0
	g[source + 1], r[source + 1], par[source + 1], stamp[source + 1] = 0, 0, -1, gen
	push(0, source)

	---@type number, number, number, number
	local u, gu, ru, ui
	local function relax(v, length, override, free)
		local i = v + 1
		local previous = stamp[i] == gen and g[i]
		-- Every edge adds a nonnegative cost. This also rejects most back edges before testing their terrain.
		-- What has no value is buried ground.
		if previous and previous <= gu or val[i] == 0 then
			return
		end
		-- Forward walks u -> v; a reverse tree walks the stored edge the other way, v -> u, into the source. A step
		-- the bake's walk decided is taken as written.
		if steep and not free then
			if bakedClimb then
				-- Format 3's steepGround check only needs heights when either surface is flagged.
				if val[ui] == 3 or val[i] == 3 then
					local from, to = z[ui], z[i]
					if (reverse and from > to) or (not reverse and to > from) then
						return
					end
				end
			elseif reverse then
				if not steep(val, z, v, val, z, u, (length or 1) * cs) then
					return
				end
			elseif not steep(val, z, u, val, z, v, (length or 1) * cs) then
				return
			end
		end
		-- A step is charged for the cell it enters, whichever way the tree walks it: water, Follow roads and a
		-- hazard profile's weight are all properties of that cell.
		local entered = reverse and u or v
		local step = override or length * cs * (val[entered + 1] == 2 and swim or 1)
		local choice = step
		if roadsOn or factor then
			local base = entered < N and entered or at[entered + 1]
			if roadsOn then
				choice = step * (1 + roadExtra * (1 - (roads and (roads[entered] or roads[base]) or 0)))
			end
			if factor then
				local f = factor[base]
				if not f then
					f = cellFactor(st, hz, k, base)
					factor[base] = f
				end
				choice = choice * f
			end
		end
		if climb then
			choice = choice * ns.Climb.Ground(climb, entered)
			if length then
				local a, b = u, v
				if reverse then
					a, b = v, u
				end
				local ca, cb = a < N and a or at[a + 1], b < N and b or at[b + 1]
				local dy = cb % C - ca % C
				local d = DIRECTION[((cb - ca - dy) / C + 1) * 3 + dy + 1]
				if d then
					local price = ns.Climb.Price(climb, a, b, d)
					choice = choice + price
					if price >= ns.Climb.WALL then
						step = step + WALLED
					end
				end
			end
		end
		if override and override > 0 then
			local fall = reverse and z[i] - z[ui] or z[ui] - z[i]
			if fall > FALL and fall < NO_FALL then
				choice = choice + FALL_PRICE
			end
		end
		if (u < N) ~= (v < N) then
			local over, beside = u < N and v or u, u < N and u or v
			local under = at[over + 1] + 1
			if val[over + 1] == 1 and val[under] == 2 and z[over + 1] > z[under] + 3 and not at[-(beside + 1)] then
				choice = choice * CORNER
			end
		end
		local gv = gu + choice
		if not previous or gv < previous then
			g[i], r[i], par[i], stamp[i] = gv, ru + step, u, gen
			push(gv, v)
		elseif room and gv == previous and ru + step == r[i] then
			-- The same prefix and the same arrival labels leave only the two steps around this corner to compare.
			local old, common = par[i], par[ui]
			if old ~= u and common >= 0 and par[old + 1] == common then
				local from, to = common, v
				if reverse then
					from, to = to, from
				end
				if Grid.widerAscent(C, links, val, z, from, old, u, to) then
					par[i] = u
				end
			end
		end
	end

	while hn > 0 do
		u = pop()
		ui = u + 1
		local i = ui
		if closed[i] ~= gen then
			closed[i] = gen
			tick()
			if u == goal then
				return true
			end
			if targets and targets[u] then
				left = left - 1
				if left <= 0 then
					return true
				end
			end
			gu, ru = g[i], r[i]
			steps(u, relax)
		end
	end
	return goal == nil
end

local function reached(tree, node)
	return tree.stamp[node + 1] == tree.gen and tree.closed[node + 1] == tree.gen
end

-- Node path in a tree from node back to its source (node first).
local function trace(tree, node, out)
	local par = tree.par
	while node >= 0 do
		out[#out + 1] = node
		node = par[node + 1]
	end
	return out
end

local trees = { S = Tree(), G = Tree(), R = Tree() }

-- The bake runs a whole map's searches back to back; the trees keep their grown arrays instead of rebuilding four
-- tables for every search. The gen stamp makes each search start clean.
local bakeTrees = { Tree(), Tree(), Tree(), Tree() }

-- An entrance's world position: the centre of its cell.
local function nodeXY(st, id)
	local k, C = floor(id / 4096), st.C
	nodesOf(st, k)
	local lc = metadata(st, id)
	return st.x0 + (floor(k / st.ny) * C + floor(lc / C) + 0.5) * st.cs,
		st.y0 + ((k % st.ny) * C + lc % C + 0.5) * st.cs
end

-- What a hazard profile (Journey/Hazards.lua) multiplies an entrance graph edge by: the mean of its ends' factors, or
-- a town's when the edge crosses one. Ends are kept per profile; the town test runs only in clusters a town is near.
local function hazard(st, hz, u, v)
	local memo = memoOf(st, hz)
	local at, ux, uy, vx, vy = memo.at, nil, nil, nil, nil
	local fu, fv = at[u], at[v]
	if not fu then
		ux, uy = nodeXY(st, u)
		fu = hz.Point(st.map, ux, uy)
		at[u] = fu
	end
	if not fv then
		vx, vy = nodeXY(st, v)
		fv = hz.Point(st.map, vx, vy)
		at[v] = fv
	end
	local f, k = (fu + fv) / 2, floor(u / 4096)
	local near = memo.near[k]
	if near == nil then
		-- An edge stays within its cluster's neighbours, so a town matters if it is within a cluster of this one.
		local x, y = st.x0 + (floor(k / st.ny) - 1) * TILE, st.y0 + (k % st.ny - 1) * TILE
		near = hz.Near(st.map, x, y, x + 3 * TILE, y + 3 * TILE)
		memo.near[k] = near
	end
	if near then
		if not ux then
			ux, uy = nodeXY(st, u)
		end
		if not vx then
			vx, vy = nodeXY(st, v)
		end
		local town = hz.Chord(st.map, ux, uy, vx, vy)
		if town > f then
			f = town
		end
	end
	return f
end

-- Abstract A* state.
local ag, areal, apar, astamp, aclosed, agen = {}, {}, {}, {}, {}, 0

-- Endpoint searches: grid Dijkstra to the cluster's entrances, or from them when reverse.
local function endpoint(st, swim, tree, k, node, roadsOn, hz, reverse)
	local targets, left = {}, 0
	for _, id in ipairs(nodesOf(st, k)) do
		local e = entrance(st, id)
		if e and not targets[e] then
			targets[e], left = true, left + 1
		end
	end
	search(st, k, swim, node, tree, nil, targets, left, roadsOn and Grid.roads(st, k), hz, reverse)
end
-- An endpoint on a rooftop or ledge the grid cannot leave moves to the nearest node that reaches an entrance, down
-- a ledge but never up one, onto another level, or over a fall that hurts. A goal is judged by the walks into it, so
-- its search runs in reverse: a ledge a drop lands on is connected already and stays where it is.
local function settle(st, swim, tree, k, node, roadsOn, hz, reverse)
	local C = st.C
	endpoint(st, swim, tree, k, node, roadsOn, hz, reverse)
	local function connected()
		for _, id in ipairs(nodesOf(st, k)) do
			local e = entrance(st, id)
			if e and reached(tree, e) then
				return true
			end
		end
		return false
	end
	if connected() then
		return node
	end
	local tries = 0
	local reach = st.fmt >= 2 and DROP or DROP_LEGACY
	grid(st, k)
	local h = st.z[k][node + 1]
	local cell = cellOf(st, k, node)
	local lx, ly = floor(cell / C), cell % C
	for r = 1, SNAP do
		for dx = -r, r do
			for dy = -r, r do
				if tries >= RETRIES then
					return node
				end
				local x, y = lx + dx, ly + dy
				local ring = dx == r or dx == -r or dy == r or dy == -r
				if ring and x >= 0 and y >= 0 and x < C and y < C then
					local near = standing(st, k, x * C + y, h)
					local rise = near and st.z[k][near + 1] - h
					if near and rise <= ZTOL and rise >= -reach and not reached(tree, near) then
						tries, node = tries + 1, near
						endpoint(st, swim, tree, k, node, roadsOn, hz, reverse)
						if connected() then
							return node
						end
					end
				end
			end
		end
	end
	return node
end

-- Both APIs connect endpoints with the same local search: outbound from a start, and into a goal so a drop is not
-- climbed. The same-cluster direct edge retains the grid's entering-water direction.
local function connections(st, tree, k)
	local edges, reals = {}, {}
	for _, id in ipairs(nodesOf(st, k)) do
		local e = entrance(st, id)
		if e and reached(tree, e) then
			edges[id], reals[id] = tree.g[e + 1], tree.r[e + 1]
		end
	end
	return edges, reals
end

local function pointNode(st, point)
	local k, node = locate(st, point.x, point.y)
	if not k then
		return nil, nil, "outside"
	end
	node = snap(st, k, node, point.x, point.y, point.z)
	return k, node, not node and "offmesh" or nil
end

-- Fixed places recur in both batches and in later journeys. Keep their small entrance-cost vectors and only the
-- last eight grid trees; cap the cache so moving start positions cannot grow it for the entire play session.
-- reverse gives the cost into the node, which is what a goal needs; format 1's links are symmetric, so it reuses the
-- outbound search.
local function connect(st, swim, k, node, roadsOn, hz, reverse)
	nodesOf(st, k)
	if reverse and st.fmt < 2 and not (roadsOn and hz and hz.roadFactor and hz.roadFactor ~= OFFROAD) then
		reverse = nil -- preserve the legacy/default cache; custom road costs depend on the entered cell
	end
	local key = k
		.. ":"
		.. node
		.. ":"
		.. swim
		.. (roadsOn and ":r" or "")
		.. (hz and ":" .. hz.key or "")
		.. (reverse and ":i" or "")
	local entry = st.ends[key]
	if not entry then
		local tree = Tree()
		local settled = settle(st, swim, tree, k, node, roadsOn, hz, reverse)
		local edges, reals = connections(st, tree, k)
		entry = { node = settled, edges = edges, reals = reals, tree = tree }
		-- A handful of local trees removes repeated endpoint searches without retaining a continent's grids.
		st.endTrees = st.endTrees or {}
		st.endTrees[#st.endTrees + 1] = entry
		if #st.endTrees > 8 then
			table.remove(st.endTrees, 1).tree = nil
		end
		if st.endCount >= 256 then
			st.ends, st.endCount = {}, 0
		end
		st.ends[key], st.endCount = entry, st.endCount + 1
	end
	return entry.node, entry.edges, entry.reals, entry.tree
end

-- The surfaces a point stands on: its snapped node, or for a point without a height every distinct surface within
-- a cell of it, dry before water, narrowed by the player's height band.
local function surfaces(st, k, node, point)
	local nodes = { node }
	if not point.z then
		local values = grid(st, k)
		assert(values)
		local C, val, z, at = st.C, values, st.z[k], st.at[k]
		local cell = cellOf(st, k, node)
		local lx, ly = floor(cell / C), cell % C
		-- A pier's planks stand over the water: the base surface at the point's spot is the water, and the planks
		-- are a floor six to eight yards above it. Take every surface within a cell, then choose the dry ones first:
		-- a dry surface within ZTOL replaces an already-taken water node at the same spot, so a walk from a pier
		-- starts on its planks rather than in the water below (#889).
		local candidates = {}
		for r = 0, 1 do
			for dx = -r, r do
				for dy = -r, r do
					local x, y = lx + dx, ly + dy
					if (dx == r or dx == -r or dy == r or dy == -r) and x >= 0 and y >= 0 and x < C and y < C then
						local c = x * C + y
						if val[c + 1] ~= 0 then
							candidates[#candidates + 1] = { n = c, r = r, wet = val[c + 1] == 2 }
						end
						local n = at[-(c + 1)]
						while n and at[n + 1] == c do
							if val[n + 1] ~= 0 then
								candidates[#candidates + 1] = { n = n, r = r, wet = val[n + 1] == 2 }
							end
							n = n + 1
						end
					end
				end
			end
		end
		local taken = {}
		local function take(candidate)
			local n, r = candidate.n, candidate.r
			-- A neighbour's water is where the point is not: it would be standing in it.
			if r > 0 and candidate.wet then
				return
			end
			for index, m in ipairs(taken) do
				if abs(z[n + 1] - z[m + 1]) <= ZTOL and (r > 0 or candidate.wet) then
					if not candidate.wet and val[m + 1] == 2 then
						taken[index] = n
					end
					return
				end
			end
			taken[#taken + 1] = n
		end
		-- Two passes rather than a sort: every dry surface is considered before any water at the same spot, so the
		-- planks on a pier win over the water under them without reordering the handful of candidates.
		for _, candidate in ipairs(candidates) do
			if not candidate.wet then
				take(candidate)
			end
		end
		for _, candidate in ipairs(candidates) do
			if candidate.wet then
				take(candidate)
			end
		end
		nodes = taken
		local band = point.band
		if band and ns.Band then
			local inside = {}
			for _, n in ipairs(nodes) do
				if ns.Band.Holds(band, z[n + 1]) then
					inside[#inside + 1] = n
				end
			end
			if #inside > 0 then
				nodes = inside
			end
		end
	end
	return nodes
end

-- A point without a height (the player, whose UnitPosition height is a placeholder 0, or a map click) could stand on
-- any surface at its spot, so it starts from each one within a cell of it at a distinct height and the search keeps
-- the cheapest: a street beside or over a canal is not walked from the canal bed. The player's measured height band
-- (Band.lua) narrows those surfaces to the ones they can be standing on; a band that fits none of them is no
-- measurement and every surface stays, exactly as a point with no band. Returns each surface's connection, the
-- entrance costs merged by minimum (a surface the point is hardly on, ELSEWHERE dearer) and, per entrance, the surface it came from. inbound returns the costs into the
-- point instead, which is what a goal needs, in the fifth to seventh places, and leaves the outbound ones empty: each
-- caller walks a point one way, and on format 2 the other way is a second grid search. The surfaces themselves are
-- returned too: a walk drawn or searched to a point ends on them, never on wherever the outbound rescue moved it.
-- A cached entrance vector starts where its node stands. Charge the connector on the endpoint's surface.
local function connector(st, swim, k, node, point, roadsOn, hz)
	local cell = cellOf(st, k, node)
	local x, y = spot(st, k, node)
	local real = sqrt((point.x - (st.x0 + x * st.cs)) ^ 2 + (point.y - (st.y0 + y * st.cs)) ^ 2)
		* ((st.val[k] or grid(st, k))[node + 1] == 2 and swim or 1)
	local choice = real
	if roadsOn then
		local roads = Grid.roads(st, k)
		choice = choice * (1 + ((hz.roadFactor or OFFROAD) - 1) * (1 - (roads and (roads[node] or roads[cell]) or 0)))
	end
	if hz then
		local cells = cellFactors(st, hz, k)
		if cells then
			local factor = cells[cell] or cellFactor(st, hz, k, cell)
			cells[cell] = factor
			choice = choice * factor
		end
	end
	return choice, real
end

local ELSEWHERE = 5000
local function connectPoint(st, swim, k, node, point, roadsOn, hz, inbound)
	local nodes = surfaces(st, k, node, point)
	-- In the open there is one height to stand at, and what is another in the walking map is up a face or down one: the
	-- way goes there only where there is none to the right one.
	local open = not point.z and #nodes > 1 and ns.Climb and ns.Climb.Open(st.map, point.x, point.y)
	local aside = {}
	for _, n in ipairs(open and nodes or {}) do
		aside[n] = math.abs(st.z[k][n + 1] - open) > 4
	end
	local ends, merged, mergedReal, via = {}, {}, {}, {}
	for _, start in ipairs(nodes) do
		local n, edges, reals, tree = connect(st, swim, k, start, roadsOn, hz, inbound)
		local ownOffset, ownRealOffset = connector(st, swim, k, start, point, roadsOn, hz)
		if aside[start] then
			ownOffset = ownOffset + ELSEWHERE
		end
		-- A rescued walk starts or ends on the replacement surface itself. The old point has no walking connector
		-- to that surface.
		local offset, realOffset = 0, 0
		if start == n then
			offset, realOffset = ownOffset, ownRealOffset
		end
		local entry = {
			node = n,
			tree = tree,
			own = start,
			offset = offset,
			realOffset = realOffset,
			ownOffset = ownOffset,
			ownRealOffset = ownRealOffset,
		}
		ends[#ends + 1] = entry
		for id, cost in pairs(edges) do
			cost = cost + offset
			if not merged[id] or cost < merged[id] then
				merged[id], mergedReal[id], via[id] = cost, reals[id] + realOffset, entry
			end
		end
	end
	if inbound then
		return ends, {}, {}, {}, merged, mergedReal, via
	end
	return ends, merged, mergedReal, via, {}, {}, {}
end

-- The walk from a to b inside their cluster, and the node it starts on. It leaves the surface the point stands on when
-- that one reaches the goal, and only otherwise the one it was moved to for an entrance (#1687). It ends on the surface
-- the goal stands on, never on where the goal was moved. The last result says the point was moved and need not have
-- been: its entrances are then no way to this goal, since no walk joins the point to them.
local function localWalk(st, k, swim, a, b, tree, roads, hz)
	local first, last, offset, realOffset = a.own, b.own, a.ownOffset, a.ownRealOffset
	if not search(st, k, swim, first, tree, last, nil, nil, roads, hz) then
		first, offset, realOffset = a.node, a.offset, a.realOffset
		if first == a.own or not search(st, k, swim, first, tree, last, nil, nil, roads, hz) then
			return nil
		end
	end
	return first,
		tree.g[last + 1] + offset + b.ownOffset,
		tree.r[last + 1] + realOffset + b.ownRealOffset,
		first ~= a.node
end

-- A point's position in global cells, and the node it stands on in its own cell: within ZTOL of its height, or the
-- base surface when it has none.
local function own(st, point)
	local fx, fy = (point.x - st.x0) / st.cs, (point.y - st.y0) / st.cs
	local k, lc = locate(st, point.x, point.y)
	local node, gap = standing(st, k, lc, point.z, point.x, point.y)
	return fx, fy, k, (node and gap <= ZTOL) and node or nil
end

-- The string is pulled between nodes, but the line is drawn from the endpoints themselves. Whether the drawn
-- segment between point and where path entry j stands stays on the walkable surface, walked in the direction it is
-- travelled (outbound from the start, inbound to the goal), and crosses no cell a hazard profile charges more than
-- the path entries it replaces. A point standing on a surface must be reached on it, or
-- leave from it; one with no surface in its cell (inside rock or a building the grid has none for) passes when the
-- segment runs on into it only across cells with no surface at all.
local function clearEnd(st, P, j, point, outbound, water, limit, budget, real)
	local fx, fy, k, node = own(st, point)
	local cx, cy = P.sx[j], P.sy[j]
	local keepCover = not real and P.depth ~= nil
	if keepCover and node and (Grid.terrainDepth(st, k, node) ~= nil) ~= (P.depth[j] ~= nil) then
		return false
	end
	if outbound and node then
		local tk, tn, time =
			toward(st, P, k, node, fx, fy, cx, cy, water, limit, budget, real, P.k[j], P.n[j], nil, keepCover)
		return tk == P.k[j] and tn == P.n[j], time
	end
	-- With no start surface this reverse legality check cannot establish a directed outbound reference.
	-- Keep the assembled fallback, but do not authorize an optional shortcut from an unmeasured connector.
	if outbound and real then
		return false
	end
	local tk, tn, time =
		toward(st, P, P.k[j], P.n[j], cx, cy, fx, fy, water, limit, budget, real, k, node, nil, keepCover)
	if not tk then
		return tn == true, time
	end
	return not node or (tk == k and tn == node), time
end

-- With no pulled vertex between them, the line is the one chord between the two points: walked whole from a start
-- that stands on a surface to the goal's cell, on the goal's own surface when it has one, against the same hazard
-- limit the path's own entries allow and no slower than the route's own time (#742).
local function clearChord(st, P, from, to, water, limit, budget)
	local fx, fy, k, node = own(st, from)
	if not node then
		return false
	end
	if P.depth and (Grid.terrainDepth(st, k, node) ~= nil) ~= (P.depth[1] ~= nil) then
		return false
	end
	local tx, ty, gk, goal = own(st, to)
	local tk, tn = toward(st, P, k, node, fx, fy, tx, ty, water, limit, budget, nil, gk, goal, nil, P.depth ~= nil)
	if not tk then -- a goal with no surface in its cell, reached across cells with none, as clearEnd allows
		return tn == true
	end
	return not goal or (tk == gk and tn == goal)
end

-- The largest factor a hazard profile charges over path entries first..last, or nil without a profile: a drawn segment
-- may cross no cell charged more than the walk it replaces.
local function limitOver(P, first, last)
	return P.factor and peak(P, P.factor, first, last, 1)
end

-- How far in yards the drawn height may leave the ground. Base heights are stored in steps of 2.
local GRADE = 2

-- The same hazards without the road preference, for what only asks what a walk costs.
local function Unroaded(hz)
	if not (hz and hz.roads) then
		return hz
	end
	hz.unroaded = hz.unroaded
		or setmetatable({ roads = false, roadFactor = false, key = (hz.key:gsub(":roads:[^:]*", "")) }, { __index = hz })
	return hz.unroaded
end
Path.Unroaded = Unroaded
-- The road preference without the hazards, for a short walk to a flight master or dock, which no hazard may turn away.
local function Unhazarded(hz)
	if not hz.roads then
		return nil
	end
	hz.unhazarded = hz.unhazarded
		or {
			roads = hz.roads,
			roadFactor = hz.roadFactor,
			key = "connector:roads:" .. tostring(hz.roadFactor),
			Point = function()
				return 1
			end,
			Charged = function()
				return false
			end,
			Near = function()
				return false
			end,
		}
	return hz.unhazarded
end
-- How far in yards a straight line may pass from a road point of the walk it replaces. A town's streets are narrow, and
-- 8 yd from one is grass or a wall.
local ROAD_TOLERANCE, TOWN_TOLERANCE = 8, 6
-- The town both places are in (ns.Towns, baked beside the road edges). Its stretch, if any, takes the place of
-- TOWN_STRETCH there.
local function TownOf(map, from, to)
	local function within(t, p)
		return t[2] == map and p.x >= t[3] and p.x <= t[5] and p.y >= t[4] and p.y <= t[6]
	end
	for _, t in ipairs(ns.Towns or {}) do
		if within(t, from) and within(t, to) then
			return t
		end
	end
end

-- What run asks while roads are preferred, in one table: a function may have no more than 60 upvalues.
local Prefer = { unwalled = unwalled }

function Prefer.near(map, from, to)
	return Grid.roadTolerance or TownOf(map, from, to) and TOWN_TOLERANCE or ROAD_TOLERANCE
end

-- Whether the straight line from a to b passes closely every road point among path entries first..last.
function Prefer.along(P, ax, ay, bx, by, first, last)
	local dx, dy = bx - ax, by - ay
	local long, most = dx * dx + dy * dy, P.near
	for i = first, last do
		if P.r[i] == (P.r[i - 1] or 0) then
			local x, y = P.sx[i] - ax, P.sy[i] - ay
			local t = long > 0 and max(0, min(1, (x * dx + y * dy) / long)) or 0
			if (x - t * dx) ^ 2 + (y - t * dy) ^ 2 > most * most + 1e-9 then
				return false
			end
		end
	end
	return true
end

-- A drawn corner sharper than this is rounded into an arc of joints no sharper than the second, leaving each leg at
-- most this many yards before the corner and passing at most this far inside it. A turn back on itself is kept.
local ROUND_JOINT, ROUND_STEP, ROUND_REACH, ROUND_DEPTH, ROUND_MOST = math.rad(25), math.rad(22), 8, 2, math.rad(160)

-- The node a drawn point at height z stands on.
local function under(st, x, y, z)
	local k, cell = locate(st, x, y)
	if not k then
		return nil
	end
	local node, gap = standing(st, k, cell, z, x, y)
	if node and gap <= ZTOL then
		return k, node
	end
end

-- Whether the line through these points can be walked floor to floor, keeping out of water the corner was not in and
-- of ground a hazard profile charges more than the corner did. Gives each point the height it is walked at.
local function walkRound(st, P, line, corner)
	local k, node = under(st, line[1].x, line[1].y, line[1].z)
	local last = line[#line]
	local wk, wn = under(st, last.x, last.y, last.z)
	local ck, cn = under(st, corner.x, corner.y, corner.z or corner.ground)
	if not (k and wk and ck) then
		return false
	end
	local water, limit = false, P.factor and 1
	for _, on in ipairs({ { k, node }, { ck, cn }, { wk, wn } }) do
		water = water or grid(st, on[1])[on[2] + 1] == 2
		limit = limit and max(limit, P.factor(on[1], on[2]))
	end
	for i = 2, #line do
		local a, b = line[i - 1], line[i]
		k, node = toward(st, P, k, node, (a.x - st.x0) / st.cs, (a.y - st.y0) / st.cs, (b.x - st.x0) / st.cs,
			(b.y - st.y0) / st.cs, water, limit, nil, false, i == #line and wk or nil, i == #line and wn or nil)
		if not k then
			return false
		end
		grid(st, k)
		-- the line's own height where the floor is near it: a node's is one for its whole cell, and dips a sloping line
		if math.abs(st.z[k][node + 1] - b.z) > ZTOL then
			b.z = st.z[k][node + 1]
		end
	end
	return k == wk and node == wn
end

-- The points that replace corner b between a and c, or nil when no arc there can be walked.
local function arc(st, P, a, b, c, bend)
	local ux, uy, vx, vy = b.x - a.x, b.y - a.y, c.x - b.x, c.y - b.y
	local l1, l2 = sqrt(ux * ux + uy * uy), sqrt(vx * vx + vy * vy)
	local az, bz, cz = a.z or a.ground, b.z or b.ground, c.z or c.ground
	if not (az and bz and cz) or math.abs(bend) > ROUND_MOST then
		return nil
	end
	ux, uy, vx, vy = ux / l1, uy / l1, vx / l2, vy / l2
	local turned = math.abs(bend)
	local reach = min(l1 / 2, l2 / 2, ROUND_REACH, ROUND_DEPTH / math.tan(turned / 4))
	-- an arc shorter than this is no rounder than the corner
	if reach < 1.5 then
		return nil
	end
	for _ = 1, 2 do
		local function before(d)
			return { map = b.map, x = b.x - ux * d, y = b.y - uy * d, z = bz + (az - bz) * d / l1 }
		end
		local function after(d)
			return { map = b.map, x = b.x + vx * d, y = b.y + vy * d, z = bz + (cz - bz) * d / l2 }
		end
		local first, last = before(reach), after(reach)
		local line = { before(min(l1, reach + 4)), first }
		local n = math.ceil(turned / ROUND_STEP)
		local chord = 2 * reach / math.tan(turned / 2) * math.sin(turned / (2 * n))
		local x, y, heading = first.x, first.y, math.atan2(uy, ux)
		for i = 1, n - 1 do
			local to = heading + (i - 0.5) * bend / n
			x, y = x + chord * math.cos(to), y + chord * math.sin(to)
			line[#line + 1] = { map = b.map, x = x, y = y, z = bz }
		end
		line[#line + 1] = last
		line[#line + 1] = after(min(l2, reach + 4))
		if walkRound(st, P, line, b) then
			table.remove(line)
			table.remove(line, 1)
			return line
		end
		reach = reach / 2
	end
end

-- Rounds the drawn line's corners. A corner where that cannot be checked stays, marked sharp; one at a jump or under
-- cover is left alone. With checked, no arc goes over ground that is worse to walk than the corner.
local function rounded(st, P, points, checked)
	local out = { points[1] }
	local function add(point)
		local last = out[#out]
		if (point.x - last.x) ^ 2 + (point.y - last.y) ^ 2 > 0.01 then
			out[#out + 1] = point
		end
	end
	for i = 2, #points - 1 do
		local a, b, c = points[i - 1], points[i], points[i + 1]
		local ux, uy, vx, vy = b.x - a.x, b.y - a.y, c.x - b.x, c.y - b.y
		local bend = math.atan2(ux * vy - uy * vx, ux * vx + uy * vy)
		local line
		if math.abs(bend) > ROUND_JOINT then
			if not (a.jump or b.jump or a.depth or b.depth or c.depth or a.depthCut or b.depthCut) then
				line = arc(st, P, a, b, c, bend)
				if line and checked then
					local round = { out[#out] }
					for j, point in ipairs(line) do
						round[j + 1] = point
					end
					round[#round + 1] = c
					if not ns.Climb.AsGood(st, { out[#out], b, c }, round) then
						line = nil
					end
				end
			end
			b.sharp = not line or nil
		end
		if line then
			for j, point in ipairs(line) do
				-- marks the segments that are new geometry: the ones ending on the arc past its first point
				point.arc = j > 1 or nil
				add(point)
			end
		else
			out[#out + 1] = b
		end
	end
	if #points > 1 then
		out[#out + 1] = points[#points]
	end
	return out
end

-- On a pier, a bridge or another walkway with water or a drop on both sides, the drawn line moves to the middle of
-- what can be walked. The walking data knows that no finer than its cells, so the middle is read across them every few
-- yards and averaged along the walk. Wider than WIDE yards between its edges, or bounded by what rises from it, ground
-- is open and the line is left where it is.
local SPACING, WIDE, LOOK, BLEND, SHIFT, SLACK, PASSES, DRIFT, CLEAR = 4, 34, 12, 15, 12, 3, 3, 0.5, 8

-- The height of the walking surface at (x, y) within 3 yards of z, dry ground only unless the walk swims there.
local function floorAt(st, x, y, z, wet)
	local k, cell = locate(st, x, y)
	local val = k and grid(st, k)
	if not val then
		return nil
	end
	local best
	local node, heights, at = cell, st.z[k], st.at[k]
	while node do
		local v = val[node + 1]
		if v == 1 or wet and v == 2 then
			local h = heights[node + 1]
			if math.abs(h - z) <= 3 and (not best or math.abs(h - z) < math.abs(best - z)) then
				best = h
			end
		end
		node = node == cell and at[-(cell + 1)] or node + 1
		if node and at[node + 1] ~= cell then
			node = nil
		end
	end
	return best
end

-- Whether cell ground past an edge at height z is water or lies well below.
local function fallsAway(st, x, y, z)
	local k, cell = locate(st, x, y)
	local val = k and grid(st, k)
	if not val then
		return false
	end
	local node, heights, at = cell, st.z[k], st.at[k]
	while node do
		if val[node + 1] == 2 or val[node + 1] == 1 and heights[node + 1] < z - 3 then
			return true
		end
		node = node == cell and at[-(cell + 1)] or node + 1
		if node and at[node + 1] ~= cell then
			node = nil
		end
	end
	return false
end

-- How far from (x, y) along (nx, ny) the walkable cells reach, when they end within WIDE at water or a drop.
local function reach(st, x, y, z, wet, nx, ny)
	local fx, fy = (x - st.x0) / st.cs, (y - st.y0) / st.cs
	local sx, sy = nx > 0 and 1 or -1, ny > 0 and 1 or -1
	local alongX, alongY = nx ~= 0 and st.cs / math.abs(nx) or huge, ny ~= 0 and st.cs / math.abs(ny) or huge
	local atX = nx ~= 0 and (sx > 0 and floor(fx) + 1 - fx or fx - floor(fx)) * alongX or huge
	local atY = ny ~= 0 and (sy > 0 and floor(fy) + 1 - fy or fy - floor(fy)) * alongY or huge
	while true do
		local d = min(atX, atY)
		if d > WIDE then
			return nil
		end
		if atX <= atY then
			atX = atX + alongX
		else
			atY = atY + alongY
		end
		local px, py = x + nx * (d + 0.01), y + ny * (d + 0.01)
		local h = floorAt(st, px, py, z, wet)
		if not h then
			return fallsAway(st, px, py, z) and d or nil
		end
		z = h
	end
end

-- How far left of where it is a sample heading along (dx, dy) would be in the middle of a walkway.
local function sideways(st, sample, dx, dy)
	local x, y = sample.x, sample.y
	local h = floorAt(st, x, y, sample.z, sample.wet)
	local left = h and reach(st, x, y, h, sample.wet, -dy, dx)
	local right = left and reach(st, x, y, h, sample.wet, dy, -dx)
	if not right or left + right > WIDE then
		return 0
	end
	return max(-SHIFT, min(SHIFT, (left - right) / 2))
end

-- Whether the straight line from a to b crosses only cells the walk itself could step between, floor to floor, landing
-- on dry ground unless an end of it is in water. A pull asks more of a dry line: clearance that no step between two
-- cells over water has, so no pull would ever run down the middle of a pier.
local stepK, stepN, nextK, nextN, stepCost = {}, {}, {}, {}, {}
local function straight(st, P, a, b)
	local k, node = under(st, a.x, a.y, a.z)
	local wk, wn = under(st, b.x, b.y, b.z)
	if not (k and wk) then
		return false
	end
	local water = grid(st, k)[node + 1] == 2 or grid(st, wk)[wn + 1] == 2
	local limit = P.factor and max(1, P.factor(k, node), P.factor(wk, wn))
	local fx, fy = (a.x - st.x0) / st.cs, (a.y - st.y0) / st.cs
	local tx, ty = (b.x - st.x0) / st.cs, (b.y - st.y0) / st.cs
	local x, y, ex, ey = floor(fx), floor(fy), floor(tx), floor(ty)
	local dx, dy = tx - fx, ty - fy
	local sx, sy = dx > 0 and 1 or -1, dy > 0 and 1 or -1
	local alongX, alongY = dx ~= 0 and 1 / math.abs(dx) or huge, dy ~= 0 and 1 / math.abs(dy) or huge
	local atX = (sx > 0 and x + 1 - fx or fx - x) * alongX
	local atY = (sy > 0 and y + 1 - fy or fy - y) * alongY
	local ks, ns_, count = { k }, { node }, 1
	while x ~= ex or y ~= ey do
		tick()
		local mx, my = 0, 0
		if x == ex then
			my = sy
		elseif y == ey then
			mx = sx
		elseif math.abs(atX - atY) < 1e-9 then
			mx, my = sx, sy
		elseif atX < atY then
			mx = sx
		else
			my = sy
		end
		if mx ~= 0 then
			atX = atX + alongX
		end
		if my ~= 0 then
			atY = atY + alongY
		end
		-- a diagonal passes the corner of the cells to either side, which must be dry ground too
		if mx ~= 0 and my ~= 0 and not water then
			local z = st.z[ks[1]][ns_[1] + 1]
			local beside = floorAt(st, st.x0 + (x + mx + 0.5) * st.cs, st.y0 + (y + 0.5) * st.cs, z)
			if not (beside and floorAt(st, st.x0 + (x + 0.5) * st.cs, st.y0 + (y + my + 0.5) * st.cs, z)) then
				return false
			end
		end
		local kk, nn, kept = {}, {}, 0
		for i = 1, count do
			for j = 1, Grid.neighbours(st, ks[i], ns_[i], x, y, mx, my, true, stepK, stepN, stepCost) do
				local tk, tn = stepK[j], stepN[j]
				local dry = water or grid(st, tk)[tn + 1] ~= 2
				if dry and stepCost[j] == 0 and (not limit or P.factor(tk, tn) <= limit) then
					local seen = false
					for m = 1, kept do
						seen = seen or kk[m] == tk and nn[m] == tn
					end
					if not seen then
						kept = kept + 1
						kk[kept], nn[kept] = tk, tn
					end
				end
			end
		end
		if kept == 0 then
			return false
		end
		ks, ns_, count = kk, nn, kept
		x, y = x + mx, y + my
	end
	for i = 1, count do
		if ks[i] == wk and ns_[i] == wn then
			return true
		end
	end
	return false
end

-- One stretch of the line with no jump or cover in it, moved to the middle and simplified again.
local function centre(st, P, run, mask)
	local samples, along = {}, 0
	for i = 1, #run do
		local a, b = run[i], run[i + 1]
		local za = a.z or a.ground
		samples[#samples + 1] = { point = a, x = a.x, y = a.y, z = za, at = along, seg = i }
		if b then
			local dx, dy, zb = b.x - a.x, b.y - a.y, b.z or b.ground
			local length = sqrt(dx * dx + dy * dy)
			local n = math.ceil(length / SPACING)
			for j = 1, n - 1 do
				local t = j / n
				samples[#samples + 1] =
					{ x = a.x + dx * t, y = a.y + dy * t, z = za + (zb - za) * t, at = along + length * t, seg = i }
			end
			along = along + length
		end
	end
	local n = #samples
	for i = 1, n do
		local at = samples[i]
		local k, node = under(st, at.x, at.y, at.z)
		at.wet = k ~= nil and grid(st, k)[node + 1] == 2
		-- the ground's own height, so simplifying pass after pass cannot drift off it
		at.z = floorAt(st, at.x, at.y, at.z, at.wet) or at.z
		at.hx, at.hy = at.x, at.y
		slice()
	end
	-- the point of the line so many yards from its start
	local function spotAt(where, from)
		local i = from
		while i > 1 and samples[i].at > where do
			i = i - 1
		end
		while i < n - 1 and samples[i + 1].at < where do
			i = i + 1
		end
		local a, b = samples[i], samples[i + 1]
		local t = b.at > a.at and max(0, min(1, (where - a.at) / (b.at - a.at))) or 0
		return a.hx + (b.hx - a.hx) * t, a.hy + (b.hy - a.hy) * t
	end
	for i = 2, n - 1 do
		local sample = samples[i]
		local ax, ay = spotAt(sample.at - LOOK, i)
		local bx, by = spotAt(sample.at + LOOK, i)
		local dx, dy = bx - ax, by - ay
		local length = sqrt(dx * dx + dy * dy)
		if length > 0.1 then
			sample.dx, sample.dy = dx / length, dy / length
			sample.off = sideways(st, sample, sample.dx, sample.dy)
		end
		slice() -- one sample looks across many cells
	end
	-- averaged along the walk, so a staircase of cells does not swing the line; the ends stay where they are
	for i = 1, n do
		local sample = samples[i]
		local sum, weight = 0, 0
		for _, step in ipairs({ -1, 1 }) do
			local j = step == 1 and i or i - 1
			while j >= 1 and j <= n and math.abs(samples[j].at - sample.at) <= BLEND do
				local w = BLEND + SPACING - math.abs(samples[j].at - sample.at)
				sum, weight, j = sum + (samples[j].off or 0) * w, weight + w, j + step
			end
		end
		local ramp = min(sample.at, samples[n].at - sample.at)
		sample.shift = sample.dx and max(-ramp, min(ramp, sum / weight)) or 0
		sample.hz = sample.z
		slice()
	end
	-- nor at all near where centring was found to do harm
	for i = 1, n do
		local sample = samples[i]
		for _, spot in ipairs(mask) do
			if (sample.x - spot.x) ^ 2 + (sample.y - spot.y) ^ 2 < CLEAR ^ 2 then
				sample.shift = 0
			end
		end
	end
	-- sideways only gradually, seen from either end
	local function ease(first, last_, step)
		for i = first, last_, step do
			local sample, before = samples[i], samples[i - step]
			local most = DRIFT * math.abs(sample.at - before.at)
			sample.shift = sample.dx and max(before.shift - most, min(before.shift + most, sample.shift)) or 0
		end
	end
	ease(2, n, 1)
	ease(n - 1, 1, -1)
	local function place(sample)
		sample.x, sample.y, sample.z, sample.moved = sample.hx, sample.hy, sample.hz, nil
		if math.abs(sample.shift) > 0.5 then
			local x, y = sample.hx - sample.dy * sample.shift, sample.hy + sample.dx * sample.shift
			local h = floorAt(st, x, y, sample.hz, sample.wet)
			if h then
				sample.x, sample.y, sample.z, sample.moved = x, y, h, true
			end
		end
	end
	for i = 1, n do
		place(samples[i])
		slice()
	end
	-- Where a moved segment cannot be walked, the whole stretch round it gives up half its shift, and in the end all of
	-- it: putting single samples back would leave the line stepping sideways and back.
	local last = 3
	for round = 1, last do
		local failed = {}
		for i = 2, n do
			local a, b = samples[i - 1], samples[i]
			if (a.moved or b.moved) and not straight(st, P, a, b) then
				failed[#failed + 1] = i
			end
			slice()
		end
		if #failed == 0 then
			break
		end
		local scale = {}
		for _, i in ipairs(failed) do
			for _, step in ipairs({ -1, 1 }) do
				local j = step == 1 and i or i - 1
				while j >= 1 and j <= n and math.abs(samples[j].at - samples[i].at) <= BLEND do
					-- least at the failure, easing back to the whole shift at BLEND yards from it
					local near = math.abs(samples[j].at - samples[i].at) / BLEND
					local keep = round == last and near or (1 + near) / 2
					scale[j], j = min(scale[j] or 1, keep), j + step
				end
			end
		end
		for j, keep in pairs(scale) do
			samples[j].shift = samples[j].shift * keep
			place(samples[j])
		end
	end
	local moved = false
	for i = 1, n do
		moved = moved or samples[i].moved
	end
	if not moved then
		return run
	end
	-- Simplify: the furthest sample a straight line reaches while passing every one between within SLACK yards and
	-- at its height. Samples nothing moved are held to the line as pulled.
	local function near(i, j)
		local a, b = samples[i], samples[j]
		local dx, dy = b.x - a.x, b.y - a.y
		local long = dx * dx + dy * dy
		local shifted = a.moved or b.moved
		for k = i + 1, j - 1 do
			local c = samples[k]
			shifted = shifted or c.moved
			local t = long > 0 and max(0, min(1, ((c.x - a.x) * dx + (c.y - a.y) * dy) / long)) or 0
			local most = c.moved and SLACK or 0.3
			if
				(c.x - a.x - t * dx) ^ 2 + (c.y - a.y - t * dy) ^ 2 > most * most
				or math.abs(a.z + (b.z - a.z) * t - c.z) > GRADE
			then
				return false
			end
		end
		return true, shifted
	end
	local out, i = { run[1] }, 1
	while i < n do
		local j = i + 1
		while j < n do
			local fits, shifted = near(i, j + 1)
			if not fits or shifted and not straight(st, P, samples[i], samples[j + 1]) then
				break
			end
			j = j + 1
			slice()
		end
		local sample = samples[j]
		if j == n or not sample.moved and sample.point then
			out[#out + 1] = sample.point
		else
			out[#out + 1] = { map = run[1].map, x = sample.x, y = sample.y, z = sample.z }
		end
		i = j
		tick()
	end
	return out
end

-- Drops the little steps left in the line: a point on a leg shorter than STUB yards, when the straight line past it
-- stays within 2 yards of every point dropped, keeps their height and can be walked.
local STUB = 5
local function tidy(st, P, points)
	local out, dropped = { points[1] }, {}
	for i = 2, #points - 1 do
		local a, b, c = out[#out], points[i], points[i + 1]
		local dx, dy = c.x - a.x, c.y - a.y
		local long = dx * dx + dy * dy
		local az, cz = a.z or a.ground, c.z or c.ground
		local short = (b.x - a.x) ^ 2 + (b.y - a.y) ^ 2 < STUB ^ 2 or (c.x - b.x) ^ 2 + (c.y - b.y) ^ 2 < STUB ^ 2
		local drop = short and az and cz and long > 0 and not (a.jump or b.jump or a.depth or b.depth or c.depth)
		if drop then
			dropped[#dropped + 1] = b
			for _, d in ipairs(dropped) do
				local t = max(0, min(1, ((d.x - a.x) * dx + (d.y - a.y) * dy) / long))
				local dz = d.z or d.ground
				drop = drop and (d.x - a.x - t * dx) ^ 2 + (d.y - a.y - t * dy) ^ 2 <= 4
					and math.abs(az + (cz - az) * t - dz) <= GRADE
			end
			drop = drop and straight(st, P, { x = a.x, y = a.y, z = az }, { x = c.x, y = c.y, z = cz })
		end
		if not drop then
			-- a point kept for its height still need not step sideways
			if short and long > 0 and not (a.jump or b.jump or a.depth or b.depth or c.depth) then
				local t = max(0, min(1, ((b.x - a.x) * dx + (b.y - a.y) * dy) / long))
				local x, y = a.x + dx * t, a.y + dy * t
				local on = { x = x, y = y, z = b.z or b.ground }
				if
					(b.x - x) ^ 2 + (b.y - y) ^ 2 <= 9
					and t > 0
					and t < 1
					and on.z
					and az
					and cz
					and straight(st, P, { x = a.x, y = a.y, z = az }, on)
					and straight(st, P, on, { x = c.x, y = c.y, z = cz })
				then
					b.x, b.y = x, y
				end
			end
			out[#out + 1], dropped = b, {}
		end
	end
	if #points > 1 then
		out[#out + 1] = points[#points]
	end
	return out
end

local function centred(st, P, points, mask)
	local out, run, moved = {}, {}, false
	local function flush()
		if #run > 2 or #run == 2 then
			-- each pass reads the middle again from where the last one left the line
			for _ = 1, PASSES do
				local before = run
				run = centre(st, P, run, mask)
				if run == before then
					break
				end
				moved = true
			end
			for _, point in ipairs(run) do
				out[#out + 1] = point
			end
		elseif run[1] then
			out[#out + 1] = run[1]
		end
		run = {}
	end
	for _, point in ipairs(points) do
		if point.depth or point.depthCut or not (point.z or point.ground) then
			flush()
			out[#out + 1] = point
		else
			run[#run + 1] = point
			if point.jump then
				flush()
			end
		end
	end
	flush()
	return moved and tidy(st, P, out) or nil
end

-- Yards of a drawn line along the very edge of a walkway. A cell counts as floor if any part of it is, so a walkway's
-- outer yards may be in the air beside it.
local EDGE = 6
-- How sharp a joint may be that takes a line off an edge.
local TURNED = math.rad(60)
local function brink(st, points)
	local yards = 0
	for i = 2, #points do
		local a, b = points[i - 1], points[i]
		local az, bz = a.z or a.ground, b.z or b.ground
		local dx, dy = b.x - a.x, b.y - a.y
		local length = sqrt(dx * dx + dy * dy)
		if az and bz and length > 0.1 and not (a.jump or a.depth) then
			dx, dy = dx / length, dy / length
			local n = math.ceil(length / SPACING)
			for j = 1, n do
				local d = (j - 0.5) / n
				local x, y = a.x + dx * length * d, a.y + dy * length * d
				local h = floorAt(st, x, y, az + (bz - az) * d)
				local left = h and reach(st, x, y, h, false, -dy, dx)
				local right = left and reach(st, x, y, h, false, dy, -dx)
				if right and left + right <= WIDE and min(left, right) < min(EDGE, (left + right) / 2 - 1) then
					yards = yards + length / n
				end
				slice()
			end
		end
	end
	return yards
end

-- Centring is kept only where it leaves the line no more crooked, no wetter and no further off the floor than it was:
-- a smooth line matters more than the exact middle. But a line along the very edge may turn more to get off it.
local ZIG, ON, SAME = math.rad(20), 0.35, math.rad(1.5)

-- How crooked a drawn line is: what it turns, turns back and forth, joints over a rounded one's, and the sharpest.
local function crooked(points, over, spots)
	local turn, zigzags, joints, worst, last, before = 0, 0, 0, 0, 0, nil
	for i = 2, #points do
		local dx, dy = points[i].x - points[i - 1].x, points[i].y - points[i - 1].y
		if dx * dx + dy * dy > 0.01 then
			local heading = math.atan2(dy, dx)
			if before then
				local bend = (heading - before + math.pi) % (2 * math.pi) - math.pi
				local size = math.abs(bend)
				turn = turn + size
				if size > ROUND_JOINT + 0.0002 then
					joints, worst = joints + 1, max(worst, size)
				end
				local back = bend * last < 0 and size > ZIG and math.abs(last) > ZIG
				if back then
					zigzags = zigzags + 1
				end
				if spots and (back or size > over) then
					spots[#spots + 1] = points[i - 1]
				end
				last = bend
			end
			before = heading
		end
	end
	return turn, zigzags, joints, worst
end

-- Yards of a drawn line over water, and at heights with no floor.
local function astray(st, points, spots)
	local wet, off = 0, 0
	for i = 2, #points do
		local a, b = points[i - 1], points[i]
		local az, bz = a.z or a.ground, b.z or b.ground
		if az and bz and not (a.jump or a.depth) then
			local length = sqrt((b.x - a.x) ^ 2 + (b.y - a.y) ^ 2)
			local n = max(1, math.ceil(length / 2))
			for j = 1, n do
				local t = (j - 0.5) / n
				local x, y, z = a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t, az + (bz - az) * t
				if not floorAt(st, x, y, z) and not (ns.Climb and ns.Climb.Decked(st, x, y, z)) then
					if floorAt(st, x, y, z, true) then
						wet = wet + length / n
					else
						off = off + length / n
					end
					if spots then
						spots[#spots + 1] = { x = x, y = y }
					end
				end
				slice() -- each point asks for a floor or two
			end
		end
	end
	return wet, off
end

-- Whether the stretch new is as smooth and as well placed as old, and how much more it turns to get off an edge. Where
-- it is not, the places at fault go into spots.
local function noWorse(st, old, new, spots)
	local turn, zigzags, joints, worst = crooked(old)
	local t, z, j, w = crooked(new)
	local smooth = z <= zigzags and j <= joints and w <= worst + SAME
	local wet, off = astray(st, old)
	local found = {}
	local newWet, newOff = astray(st, new, found)
	local placed = newWet <= wet and newOff <= off
	if smooth and placed and t <= turn + 0.001 then
		return true, 0
	end
	-- a joint more is fair for a turn back and forth less, and one sharp bend for a line that is far straighter
	if z <= zigzags and z + j <= zigzags + joints
		and (w <= max(worst + SAME, TURNED) or z < zigzags and t < turn * 0.6) then
		-- off the edge at last; a step in the maps' heights on the way may read as a few yards with no floor
		local gain = brink(st, old) - brink(st, new)
		local most = 4
		if ns.Climb then
			gain, most = max(gain, ns.Climb.Aside(st, old) - ns.Climb.Aside(st, new)), 3
		end
		if gain >= 2 * SPACING and (not ns.Climb or math.deg(t - turn) <= gain)
			and newWet + newOff <= wet + off + min(most, gain / 10) then
			return true, max(0, t - turn)
		end
	end
	if not smooth or t > turn + 0.001 then
		crooked(new, max(worst + SAME, ROUND_JOINT + 0.0002), spots)
	end
	if not placed then
		for _, spot in ipairs(found) do
			spots[#spots + 1] = spot
		end
	end
	return false, 0
end

-- How far along the line (x, y, z) lies on it, searching from segment i and no further than so many yards from the
-- start, and the segment found.
local function onLine(line, along, i, from, to, x, y, z)
	while i < #line and along[i] <= to do
		local a, b = line[i], line[i + 1]
		local dx, dy = b.x - a.x, b.y - a.y
		local long = dx * dx + dy * dy
		local t = long > 0 and max(0, min(1, ((x - a.x) * dx + (y - a.y) * dy) / long)) or 0
		if (x - a.x - t * dx) ^ 2 + (y - a.y - t * dy) ^ 2 <= ON * ON then
			local az, bz = a.z or a.ground, b.z or b.ground
			local s = along[i] + t * (along[i + 1] - along[i])
			if s >= from - 0.5 and (not (z and az and bz) or math.abs(az + (bz - az) * t - z) <= 3) then
				return s, i
			end
		end
		i = i + 1
	end
end

-- The centred line, with each stretch where it leaves the uncentred one judged against the stretch it replaces.
local function choose(st, old, new, again)
	local along = { 0 }
	for i = 2, #old do
		along[i] = along[i - 1] + sqrt((old[i].x - old[i - 1].x) ^ 2 + (old[i].y - old[i - 1].y) ^ 2)
	end
	local at, shared = {}, {}
	local seg, pos, gone = 1, 0, 0
	for k = 1, #new do
		local point, before = new[k], new[k - 1]
		local z = point.z or point.ground
		if before then
			gone = gone + sqrt((point.x - before.x) ^ 2 + (point.y - before.y) ^ 2)
		end
		local found, i = onLine(old, along, seg, pos, pos + gone + 60, point.x, point.y, z)
		if found and before and at[k - 1] then
			local bz = before.z or before.ground
			shared[k - 1] = onLine(old, along, seg, pos, found + 1, (before.x + point.x) / 2, (before.y + point.y) / 2,
				z and bz and (z + bz) / 2) ~= nil
			-- and at the heights the old line has there, which the floor is judged by
			for _, end_ in ipairs({ { point, found, i, z }, { before, pos, seg, bz } }) do
				local p, s, j, h = end_[1], end_[2], end_[3], end_[4]
				local a, b = old[j], old[j + 1]
				local az, cz = a and (a.z or a.ground), b and (b.z or b.ground)
				if h and az and cz and along[j + 1] > along[j] then
					local t = max(0, min(1, (s - along[j]) / (along[j + 1] - along[j])))
					shared[k - 1] = shared[k - 1] and math.abs(az + (cz - az) * t - h) <= 0.5
				end
			end
			for j = seg, i + 1 do
				local h = old[j] and (old[j].z or old[j].ground)
				if h and z and bz and along[j] >= pos - 0.1 and along[j] <= found + 0.1 and found > pos then
					local t = max(0, min(1, (along[j] - pos) / (found - pos)))
					shared[k - 1] = shared[k - 1] and math.abs(bz + (z - bz) * t - h) <= 0.5
				end
			end
		end
		if found then
			at[k], seg, pos, gone = found, i, found, 0
		end
		tick()
	end
	at[#new] = at[#new] or along[#old]
	local out, k, next_, allowed = { new[1] }, 1, 1, 0.001
	while k < #new do
		if shared[k] then
			out[#out + 1], k = new[k + 1], k + 1
		else
			local e = k + 1
			while e < #new and not (at[e] and shared[e]) do
				e = e + 1
			end
			while next_ <= #old and along[next_] <= at[k] + 0.1 do
				next_ = next_ + 1
			end
			local was, is = { out[#out - 1] }, { out[#out - 1] }
			was[#was + 1], is[#is + 1] = out[#out], out[#out]
			local first = #was
			for i = next_, #old do
				if along[i] >= at[e] - 0.1 then
					break
				end
				was[#was + 1] = old[i]
			end
			was[#was + 1] = new[e]
			for i = k + 1, e do
				is[#is + 1] = new[i]
			end
			was[#was + 1], is[#is + 1] = new[e + 1], new[e + 1]
			local last, spots = new[e + 1] and #was - 1 or #was, {}
			local keep, stop = is, e - k + first
			local fine, extra = noWorse(st, was, is, spots)
			if not fine then
				keep, stop = was, last
				-- centred once more on its own, leaving alone where it did harm: one bad spot need not cost a whole pier
				-- its middle
				local span, mask = { unpack(was, first, last) }, {}
				for _ = 1, 2 do
					local middle = #spots > 0 and again(span, mask, spots)
					if not middle then
						break
					end
					local try = { unpack(was, 1, first - 1) }
					for _, point in ipairs(middle) do
						try[#try + 1] = point
					end
					local past = #try
					try[#try + 1] = new[e + 1]
					spots = {}
					fine, extra = noWorse(st, was, try, spots)
					if fine then
						keep, stop = try, past
						break
					end
				end
			end
			allowed = allowed + (fine and extra or 0)
			for i = first + 1, stop do
				out[#out + 1] = keep[i]
			end
			k = e
		end
	end
	local turn, zigzags, joints = crooked(old)
	local t, z, j = crooked(out)
	if t > turn + allowed or z > zigzags or z + j > zigzags + joints then
		return old
	end
	return out
end

-- Sliced A* and refinement share scratch trees; splitting adds hot-path calls and upvalues
local function run(map, from, to, waterCost, costOnly, hz, job)
	if hz and hz.ConnectorWalk and hz.ConnectorWalk(from, to) then
		hz = Unhazarded(hz)
	end
	local st = State(map)
	if not st then
		return nil, "nodata"
	end
	local swim, blend = waterPrice(st, waterCost)
	local sk, sc = locate(st, from.x, from.y)
	local gk, gc = locate(st, to.x, to.y)
	if not sk or not gk then
		return nil, "outside"
	end
	if not costOnly then
		Grid.Hold(job, st, sk)
		Grid.Hold(job, st, gk)
	end
	sc, gc = snap(st, sk, sc, from.x, from.y, from.z), snap(st, gk, gc, to.x, to.y, to.z)
	if not sc or not gc then
		return nil, "offmesh"
	end
	-- A start at a known height on a surface the goal can stand on walks nowhere: a map click on a flight master is
	-- probed from that flight master. The search below answers 0 for it too, after connecting both ends to their
	-- cluster, which is most of a probe's time (#1080).
	local coLocated = from.x == to.x and from.y == to.y
	if costOnly and coLocated and from.z and sk == gk then
		for _, n in ipairs(surfaces(st, gk, gc, to)) do
			if n == sc then
				return 0
			end
		end
	end
	local C = st.C
	local roadsOn = hz and hz.roads and hz.roadFactor ~= 1
	local offroad = hz and hz.roadFactor or OFFROAD

	local S, G = trees.S, trees.G
	local starts, source, sourceReal, sourceVia = connectPoint(st, swim, sk, sc, from, roadsOn, hz)
	-- The goal's costs are the walks into it, so a ledge drop is not climbed to reach it. A local walk to it ends on
	-- the surfaces it stands on, not on wherever the outbound rescue moved it.
	local goals, _, _, _, target, targetReal, targetVia = connectPoint(st, swim, gk, gc, to, roadsOn, hz, true)
	local key = table.concat({
		sk,
		sc,
		gk,
		gc,
		swim,
		from.z and 1 or 0,
		to.z and 1 or 0,
		hz and hz.key or "",
		from.band and string.format("%.1f:%.1f", from.band.lo, from.band.hi) or "",
		to.band and string.format("%.1f:%.1f", to.band.lo, to.band.hi) or "",
	}, ":")
	st.paths = st.paths or {}
	local cached = st.paths[key]
	local hops, cost, directFrom, directTo
	local x0, y0, cs = st.x0, st.y0, st.cs
	if cached and cached.sx == from.x and cached.sy == from.y and cached.gx == to.x and cached.gy == to.y then
		hops, cost, directFrom, directTo = cached.hops, cached.cost, cached.directFrom, cached.directTo
	else
		local direct, directReal
		if sk == gk then
			local roadSet = roadsOn and Grid.roads(st, sk)
			for _, a in ipairs(starts) do
				for _, b in ipairs(goals) do
					local first, gv, rv, stayed = localWalk(st, sk, swim, a, b, S, roadSet, hz)
					if first and coLocated and first == b.own then
						gv, rv = 0, 0
					end
					if first and (not direct or gv < direct) then
						direct, directReal, directFrom, directTo = gv, rv, first, b.own
					end
					if stayed then
						source = {}
					end
				end
			end
		end

		local comps, shared = {}, false
		for id in pairs(source) do
			nodesOf(st, floor(id / 4096))
			local _, _, component = metadata(st, id)
			if component then
				comps[component] = true
			end
		end
		for id in pairs(target) do
			nodesOf(st, floor(id / 4096))
			local _, _, component = metadata(st, id)
			shared = shared or (component ~= nil and comps[component])
		end
		if not direct and not shared then
			return nil, "unreachable"
		end

		-- Search from START to GOAL. The entrance-only search uses geometric priority.
		-- Rounded graph edges and snapping must not let the heuristic overstate the remaining cost: a point can
		-- snap to a surface up to SNAP cells from the cell centre the heuristic measures to, and a drop shortens a
		-- fall to less than the cell-centre distance it replaces. Subtract that reach before scaling.
		local goalCell = cellOf(st, gk, gc)
		local goalX = x0 + (floor(gk / st.ny) * C + floor(goalCell / C) + 0.5) * cs
		local goalY = y0 + (gk % st.ny * C + goalCell % C + 0.5) * cs
		local lower = max(0, 1 - 0.5 / cs)
		local margin = SNAP * SQRT2 * cs
		local function h(id)
			local x, y = nodeXY(st, id)
			local dx, dy = abs(x - goalX), abs(y - goalY)
			local gap = dx > dy and dx + (SQRT2 - 1) * dy or dy + (SQRT2 - 1) * dx
			return max(0, gap - margin) * lower
		end
		agen = agen + 1
		local gen = agen
		hn = 0
		local g, distances, parent, stamp, closed = ag, areal, apar, astamp, aclosed
		-- Encoded drops can cost less than their horizontal span. Settle the shared frontier by cost
		-- so a cheaper approach can reach a landing before it closes.
		-- A goal up on a rock costs what no walk is worth, and the search for it goes over half the continent. The
		-- longer one takes, the more it heads for the goal.
		local eager, patience = 1, 3000
		local function hurry()
			eager, patience = eager * 4, 3000
			local size, waiting = hn, hv
			hk, hv, hn = {}, {}, 0
			for i = 1, size do
				local v = waiting[i]
				if closed[v] ~= gen then
					push(g[v] + (v == GOAL and 0 or h(v) * eager), v)
				end
			end
		end
		local function relax(v, gv, rv, fromNode)
			if stamp[v] ~= gen or gv < g[v] then
				g[v], distances[v], parent[v], stamp[v] = gv, rv, fromNode, gen
				push(gv + (v == GOAL and 0 or h(v) * eager), v)
			end
		end
		for id, distance in pairs(source) do
			relax(id, distance, sourceReal[id], START)
		end
		if direct then
			relax(GOAL, direct, directReal, START)
		end
		local found = false
		local u, gu, ru
		while hn > 0 do
			u = pop()
			if closed[u] ~= gen then
				closed[u] = gen
				expanded()
				if u == GOAL then
					found = true
					break
				end
				patience = patience - 1
				if patience == 0 then
					hurry()
				end
				gu, ru = g[u], distances[u]
				if target[u] then
					relax(GOAL, gu + target[u], ru + targetReal[u], u)
				end
				nodesOf(st, floor(u / 4096))
				local adj = adjacent(st, u, true)
				local ratios = Grid.roadEdges(st, u, roadsOn)
				for e = 1, #adj, 3 do
					local v = adj[e]
					if closed[v] ~= gen and climbNodes(st, u, v) then
						nodesOf(st, floor(v / 4096))
						local factor = hz and hazard(st, hz, u, v) or 1
						local choice, yards = edgeRoad(ratios, (e + 2) / 3, adj[e + 1], adj[e + 2], blend)
						relax(v, gu + choice * factor, ru + yards, u)
					end
				end
			end
		end
		if not found then
			return nil, "unreachable"
		end
		cost = distances[GOAL]
		hops = { GOAL }
		while hops[#hops] ~= START do
			hops[#hops + 1] = parent[hops[#hops]]
		end

		if (st.pathCount or 0) >= 16 then
			st.paths, st.pathCount = {}, 0
		end
		st.paths[key] = {
			hops = hops,
			cost = cost,
			directFrom = directFrom,
			directTo = directTo,
			sx = from.x,
			sy = from.y,
			gx = to.x,
			gy = to.y,
		}
		st.pathCount = (st.pathCount or 0) + 1
	end
	cost = Prefer.unwalled(cost, costOnly)
	if costOnly then
		return cost
	end

	local held
	for _, hop in ipairs(hops) do
		if hop ~= START and hop ~= GOAL then
			local k = floor(hop / 4096)
			if k ~= held then
				Grid.Hold(job, st, k)
				held = k
			end
		end
	end

	-- Refine each hop into nodes with their global cells and a running count of water nodes. The pruned entrance
	-- graph may route through an entrance a little off the way, which refines to a spur walked out and back: a node
	-- reached again cuts the loop since its first visit, so the drawn walk never doubles back.
	---@type SPFPathPoints
	local P = { x = {}, y = {}, sx = {}, sy = {}, z = {}, w = {}, t = {}, k = {}, n = {}, swim = swim }
	if hz then
		P.factor = factorOf(st, hz)
	end
	if roadsOn then
		P.distance, P.field, P.r, P.roadFactor = {}, {}, {}, offroad
		P.near = Prefer.near(map, from, to) / cs
	end
	local seen = {}
	local function add(k, node)
		local id = k * 1048576 + node
		local at = seen[id]
		if at then
			for j = #P.x, at + 1, -1 do
				seen[P.k[j] * 1048576 + P.n[j]] = nil
				P.x[j], P.y[j], P.z[j], P.w[j], P.t[j], P.k[j], P.n[j] = nil, nil, nil, nil, nil, nil, nil
				P.sx[j], P.sy[j] = nil, nil
				if P.r and P.distance and P.field then
					P.r[j], P.distance[j], P.field[j] = nil, nil, nil
				end
			end
			return
		end
		local n = #P.x
		local standX, standY = spot(st, k, node)
		P.sx[n + 1], P.sy[n + 1] = standX, standY
		P.x[n + 1], P.y[n + 1] = floor(standX), floor(standY)
		P.k[n + 1], P.n[n + 1] = k, node
		local wet = ((st.val[k] or grid(st, k))[node + 1] == 2)
		P.z[n + 1] = st.z[k][node + 1]
		P.w[n + 1] = (P.w[n] or 0) + (wet and 1 or 0)
		-- The walk's own time to this entry, charged as the search charges a step: the cell it enters, land at run
		-- speed and water at the walk's water cost.
		local dx, dy = 0, 0
		if n > 0 then
			dx, dy = P.x[n + 1] - P.x[n], P.y[n + 1] - P.y[n]
		end
		local length = sqrt(dx * dx + dy * dy)
		P.t[n + 1] = (P.t[n] or 0) + length * st.cs * (wet and swim or 1)
		if P.r and P.distance and P.field then
			local outside = Grid.roadNode(st, k, node) == 0 and 1 or 0
			P.r[n + 1] = (P.r[n] or 0) + outside
			local field = 0
			if n > 0 then
				if abs(dx) <= 1 and abs(dy) <= 1 then
					-- A step between adjacent centres spends half its length in each cell.
					field = length * (outside + P.r[n] - (P.r[n - 1] or 0)) / 2
				else
					length, field = Grid.roadDistance(st, P.sx[n], P.sy[n], standX, standY)
				end
			end
			P.distance[n + 1] = (P.distance[n] or 0) + length
			P.field[n + 1] = (P.field[n] or 0) + field
		end
		seen[id] = n + 1
	end
	local function addAll(k, nodes, first, last, step)
		for i = first, last, step do
			add(k, nodes[i])
		end
	end
	local R = trees.R
	for i = #hops, 2, -1 do
		local a, b = hops[i], hops[i - 1]
		if a == START and b == GOAL then
			search(st, sk, swim, directFrom, S, directTo, nil, nil, roadsOn and Grid.roads(st, sk), hz)
			local nodes = trace(S, directTo, {})
			addAll(sk, nodes, #nodes, 1, -1)
		elseif a == START then
			local start = sourceVia[b]
			local tree = start.tree
			if not tree or not reached(tree, entrance(st, b)) then
				search(st, sk, swim, start.node, S, entrance(st, b), nil, nil, roadsOn and Grid.roads(st, sk), hz)
				tree = S
			end
			local nodes = trace(tree, entrance(st, b), {})
			addAll(sk, nodes, #nodes, 1, -1)
		elseif b == GOAL then
			local goal = targetVia[a]
			local tree = goal.tree
			if not tree or not reached(tree, entrance(st, a)) then
				search(st, gk, swim, goal.node, G, entrance(st, a), nil, nil, roadsOn and Grid.roads(st, gk), hz, true)
				tree = G
			end
			local nodes = trace(tree, entrance(st, a), {})
			addAll(gk, nodes, 1, #nodes, 1)
		else
			-- A mid-route cluster's walk is refined with the hazard profile: the entrance edge the search chose was
			-- charged for the ground it crosses, and the drawn line must keep out of the same ground rather than
			-- cut across it. The reported cost stays the search's real cost.
			local ka, kb = floor(a / 4096), floor(b / 4096)
			local ea, eb = entrance(st, a), entrance(st, b)
			if ka == kb and search(st, ka, swim, ea, R, eb, nil, nil, roadsOn and Grid.roads(st, ka), hz) then
				local nodes = trace(R, eb, {})
				addAll(ka, nodes, #nodes, 1, -1)
			else -- neighbouring entrances across a cluster border
				add(ka, ea)
				add(kb, eb)
			end
		end
	end

	if ns.Climb and not (job and job.bare) then
		if job then
			job.kept = job.kept or {}
		end
		local before = P.t[#P.t]
		local clusters, nodes = ns.Climb.Around(st, P, function(k, node)
			return ((st.val[k] or grid(st, k))[node + 1] == 2 and swim or 1)
				* (roadsOn and 1 + (offroad - 1) * (1 - Grid.roadNode(st, k, node)) or 1)
				* (P.factor and P.factor(k, node) or 1)
		end, roadsOn and function(k, node)
			return Grid.roadNode(st, k, node) > 0
		end, job and job.kept or {})
		if clusters then
			seen = {}
			for _, list in pairs(P) do
				if type(list) == "table" then
					for i = #list, 1, -1 do
						list[i] = nil
					end
				end
			end
			for i = 1, #clusters do
				add(clusters[i], nodes[i])
			end
			cost = cost + max(0, P.t[#P.t] - before)
		end
		P.refuses = function(ax, ay, az, bx, by, bz)
			return ns.Climb.Refuses(st, { x = st.x0 + ax * st.cs, y = st.y0 + ay * st.cs, z = az },
				{ x = st.x0 + bx * st.cs, y = st.y0 + by * st.cs, z = bz })
		end
	end

	-- Points carry the height of the surface they stand on; the returned cost uses real walking/swimming time, with
	-- hazards affecting only the route chosen. points.wet is the yards over water, which call for Water Walking.
	local n = #P.x
	if st.D.ceiling and ns.PathCeilingAt then
		local depth = {}
		for i = 1, n do
			depth[i] = Grid.terrainDepth(st, P.k[i], P.n[i])
			tick()
		end
		P.depth = depth
	end
	local startOK, startTime = clearEnd(st, P, 1, from, true, P.w[1] > 0, limitOver(P, 1, 1), nil, true)
	local goalOK, goalTime =
		clearEnd(st, P, n, to, false, P.w[n] - (P.w[n - 1] or 0) > 0, limitOver(P, n, n), nil, true)
	local snappedGoal = false
	if job.snapGoal == "blocked" and st.fmt >= 4 and not goalOK then
		-- A drawn map pin may cross a disconnected surface on the way into its unmeasured goal cell.
		snappedGoal = true
	elseif job.snapGoal == true or (st.fmt >= 4 and to.z ~= nil and not goalOK) then
		local _, _, _, goalNode = own(st, to)
		snappedGoal = (goalNode ~= nil and not goalOK) or (job.snapGoal == true and goalNode == nil)
	end
	-- P.t is the refined walk's real running-yard prefix, independent of reported/cached search cost.
	local chordBudget = startOK and goalOK and startTime + P.t[n] - P.t[1] + goalTime
	local sx, sy = (from.x - x0) / cs, (from.y - y0) / cs
	local gx, gy = (to.x - x0) / cs, (to.y - y0) / cs
	local startLength, startField, goalLength, goalField = 0, 0, 0, 0
	if P.distance and P.field then
		startLength, startField = Grid.roadDistance(st, sx, sy, P.sx[1], P.sy[1])
		if not snappedGoal then
			goalLength, goalField = Grid.roadDistance(st, P.sx[n], P.sy[n], gx, gy)
		end
		local length = startLength + P.distance[n] + goalLength
		P.fieldShare = length > 0 and (startField + P.field[n] + goalField) / length or 0
	end
	local function roadClear(ax, ay, bx, by, first, last)
		return not P.r or Prefer.along(P, ax, ay, bx, by, first, last)
	end
	-- The end segments the line is drawn with, for the pull to measure and check as drawn.
	local function startClear(j)
		if not roadClear(sx, sy, P.sx[j], P.sy[j], 1, j, startLength, startField) then
			return false
		end
		return clearEnd(st, P, j, from, true, P.w[j] > 0, limitOver(P, 1, j), startTime + P.t[j] - P.t[1])
	end
	local function goalClear(j)
		if not roadClear(P.sx[j], P.sy[j], gx, gy, j, n, goalLength, goalField) then
			return false
		end
		return clearEnd(
			st,
			P,
			j,
			to,
			false,
			P.w[n] - (P.w[j - 1] or 0) > 0,
			limitOver(P, j, n),
			P.t[n] - P.t[j] + goalTime
		)
	end
	local keep, startDetour, goalDetour, links, ground = smooth(st, P, {
		sx = sx,
		sy = sy,
		gx = gx,
		gy = gy,
		start = startOK and startClear,
		goal = not snappedGoal and goalOK and goalClear,
		chord = function()
			return chordBudget
				and roadClear(sx, sy, gx, gy, 1, n, startLength + goalLength, startField + goalField)
				and clearChord(st, P, from, to, P.w[n] > 0, limitOver(P, 1, n), chordBudget)
		end,
	})
	-- The pull chose whether each end is drawn through its end entry's centre: a start or goal segment that is not
	-- clear detours that way, so the rest of the line holds as it was pulled.
	local drawn = { 1 }
	if startDetour and not (snappedGoal and n == 1) then
		drawn[#drawn + 1] = 1
	end
	for i = 2, #keep - 1 do
		drawn[#drawn + 1] = keep[i]
	end
	-- Both ends on one node already pass through its centre once the start has detoured.
	if goalDetour and not snappedGoal and not (startDetour and n == 1) then
		drawn[#drawn + 1] = n
	end
	drawn[#drawn + 1] = n
	local points = { { map = map, x = from.x, y = from.y, z = from.z } }
	for i = 2, #drawn - 1 do
		local j = drawn[i]
		points[#points + 1] = { map = map, x = x0 + P.sx[j] * cs, y = y0 + P.sy[j] * cs, z = P.z[j] }
	end
	-- A steering caller needs a walkable end even when the requested point has no clear final segment.
	points[#points + 1] = snappedGoal and { map = map, x = x0 + P.sx[n] * cs, y = y0 + P.sy[n] * cs, z = P.z[n] }
		or { map = map, x = to.x, y = to.y, z = to.z }
	-- An end given without a height keeps its entry's ground, for the slope of the line to it.
	points[1].ground = not points[1].z and P.z[1] or nil
	points[#points].ground = not points[#points].z and P.z[n] or nil
	-- A jump marks the departure of a drop or teleport so line readers skip that segment.
	-- The pull keeps both ends of a link, so only consecutive points span one.
	for i = 2, #drawn do
		points[i - 1].jump = links[drawn[i]] > links[drawn[i - 1]] and 1 or nil
	end
	if P.depth then
		for i, j in ipairs(drawn) do
			local point = points[i]
			local cellX, cellY = floor((point.x - x0) / cs), floor((point.y - y0) / cs)
			-- The endpoint can be off the grid and join the nearest cell. Only mark the cell the point is on.
			if cellX == P.x[j] and cellY == P.y[j] then
				point.depth = P.depth[j]
			end
		end
		for i = 2, #points do
			local a, b = points[i - 1], points[i]
			if not a.jump and (a.depth == nil) ~= (b.depth == nil) then
				local covered = drawn[b.depth and i or i - 1]
				local cellX, cellY = P.x[covered], P.y[covered]
				local ax, ay = (a.x - x0) / cs, (a.y - y0) / cs
				local bx, by = (b.x - x0) / cs, (b.y - y0) / cs
				local dx, dy = bx - ax, by - ay
				local cutX, cutY
				if floor(ax) ~= floor(bx) then
					cutX = (cellX + ((dx > 0) ~= (b.depth ~= nil) and 1 or 0) - ax) / dx
				end
				if floor(ay) ~= floor(by) then
					cutY = (cellY + ((dy > 0) ~= (b.depth ~= nil) and 1 or 0) - ay) / dy
				end
				-- At a corner, enter the covered cell after both crossings and leave it at the first.
				local cut = cutX and cutY and (b.depth and max(cutX, cutY) or min(cutX, cutY)) or cutX or cutY
				if cut then
					a.depthCut = max(0, min(1, cut))
				end
			end
		end
	end
	local wetYards = 0
	for i = 2, #points do
		local p, q = drawn[i - 1], drawn[i]
		-- A segment to or from an end node's own centre is as wet as that node.
		local wet = q > p and (P.w[q] - P.w[p]) / (q - p) or P.w[q] - (P.w[q - 1] or 0)
		local length = sqrt((points[i].x - points[i - 1].x) ^ 2 + (points[i].y - points[i - 1].y) ^ 2)
		wetYards = wetYards + length * wet
	end
	-- A pulled segment keeps the ground's height: a point marked grade stands wherever the ground leaves the straight
	-- slope from the last point by more than GRADE, always on a surface the segment crosses.
	local shaped = { points[1] }
	for i = 2, #points do
		local a, b = points[i - 1], points[i]
		local under = ground[i == #points and not snappedGoal and n + 1 or drawn[i]]
		local az, bz = a.z or a.ground, b.z or b.ground
		if under and not a.jump and not a.depthCut then
			local passed, z, low, high = 0, az, -math.huge, math.huge
			for j = 1, #under + 1 do
				local here = under[j] or { at = 1, z = bz }
				local slope = (here.z - z) / (here.at - passed)
				if slope < low or slope > high then
					local turn = under[j - 1]
					shaped[#shaped + 1] = {
						map = map,
						x = a.x + (b.x - a.x) * turn.at,
						y = a.y + (b.y - a.y) * turn.at,
						z = turn.z,
						depth = a.depth and turn.depth,
						grade = true,
					}
					passed, z, low, high = turn.at, turn.z, -math.huge, math.huge
				end
				low = max(low, (here.z - GRADE - z) / (here.at - passed))
				high = min(high, (here.z + GRADE - z) / (here.at - passed))
			end
		end
		shaped[#shaped + 1] = b
	end
	-- the middle of a copy of the line, rounded, or nil when nothing moves
	local function middleOf(line, mask)
		local copy = {}
		for i, point in ipairs(line) do
			local own = {}
			for key, value in pairs(point) do
				own[key] = value
			end
			own.sharp, own.arc = nil, nil
			copy[i] = own
		end
		local middle = centred(st, P, copy, mask)
		if middle and Path.rounding ~= false then
			middle = rounded(st, P, middle)
		end
		return middle
	end
	local function again(span, mask, spots)
		for _, spot in ipairs(spots) do
			mask[#mask + 1] = spot
		end
		return middleOf(span, mask)
	end
	-- the next try at the same walk goes over much the same ground
	local stuck, known = {}, job and job.ground or {}
	known.lost, known.hazards = {}, hz
	if job then
		job.ground = known
	end
	local function dress(walk, centring, middle)
		local plain = walk
		if Path.rounding ~= false then
			walk = rounded(st, P, walk)
		end
		if middle then
			walk = choose(st, walk, middle, again)
		end
		if ns.Climb then
			if centring then
				walk = ns.Climb.Middle(st, walk)
			end
			walk, stuck = ns.Climb.Mend(st, walk, true, known)
			if centring then
				walk = ns.Climb.Middle(st, walk)
			end
			if Path.rounding ~= false then
				walk = rounded(st, P, walk, true)
			end
			if #stuck > 0 then -- it may be the rounding, or the middle of a floor that is not one
				local _, left = ns.Climb.Mend(st, plain, false, known, stuck)
				if #left < #stuck then
					local other, all = ns.Climb.Mend(st, plain, true, known)
					if #all < #stuck then
						walk, stuck = other, all
					end
				end
			end
		end
		walk.wet = wetYards
		return walk
	end
	shaped.wet = wetYards
	if job and job.bare then -- only looked at, not drawn
		return shaped, cost
	end
	if job and job.across and not job.best and job.across(shaped, cost) then
		return nil, "across" -- the one across country is to be drawn
	end
	-- A walk planned again is drawn only when the places nothing was found for on the last are mended on it.
	local places = job and job.best and job.best.places
	if places then
		local line = Path.rounding ~= false and rounded(st, P, shaped) or shaped
		stuck = select(2, ns.Climb.Mend(st, line, false, known, places))
	end
	if not places or #stuck < #places then
		points = dress(shaped, false)
	end
	-- What is centred is mended elsewhere too, so each stretch is judged against the one it replaces. The plain line comes
	-- first: what mending it takes is then the same with centring and without.
	local function middled()
		local moved = Path.centring ~= false and middleOf(shaped, {})
		if Path.centring == false or not moved and not (ns.Climb and ns.Climb.Middle(st, points) ~= points) then
			return points, stuck
		end
		local plain = stuck
		local middle = dress(shaped, true, moved)
		if #stuck < #plain then
			return middle, stuck
		elseif #stuck > #plain then
			return points, plain
		end
		local both = choose(st, points, middle, function() end)
		if Path.rounding ~= false then
			both = rounded(st, P, both, true) -- where the two were joined
			both.wet = wetYards
		end
		return both, plain
	end
	-- Where no line could be drawn over the ground, the step the walk takes there is one nobody can take: it is planned
	-- once more without it. The best walk found is kept, and only that one is centred.
	if job and #stuck > 0 then
		job.same = (job.same or 0) + 1
		if not job.best or #stuck < job.best.stuck then
			if job.best and job.across and job.across(shaped, cost) then
				return nil, "across" -- the one across country is to be drawn
			end
			job.best, job.same, job.vain = { stuck = #stuck, places = stuck, middled = middled, cost = cost }, 0, {}
		end
		local news = false
		for _, place in ipairs(stuck) do
			news = ns.Climb.Avoid(st, P, place, job.vain) or news
		end
		job.tries = (job.tries or 0) + 1
		if news and job.tries < 8 and job.same < 2 and (known.spent or 0) < 2.5 * ns.Climb.PLENTY then
			return Prefer.run(map, from, to, waterCost, costOnly, hz, job)
		end
		ns.Climb.Forget(job.vain)
		points, cost = ns.Climb.Short(st, (job.best.middled())), job.best.cost
	else
		points, stuck = middled()
	end
	if job then
		job.best, job.tries, job.same, job.vain, job.ground = nil, nil, nil, nil, nil
	end
	-- Smoothing only changes drawing: planning and FindMany use the same hazard-selected graph route and real cost.
	return points, cost
end

Prefer.run = run

-- A goal no walk reaches from any place on its landmass moves to the nearest node those places do reach. In game such
-- a spot is a plateau ringed by faces past the player's slope and step limits, which nobody can walk onto (#1113): the
-- closest a player can stand is the honest end of the route. Test whether the places reach each entrance; clusters
-- are tried nearest first until one starts farther away than the best node found.
local function nearestGround(st, swim, gk, gnode, reachable)
	-- its own tree: a search can yield, and another job's search would overwrite a shared one meanwhile
	local tree = Tree()
	local C, cs, ny = st.C, st.cs, st.ny
	local nx, N = st.GX / C, C * C
	grid(st, gk)
	local cell = cellOf(st, gk, gnode)
	local cx, cy = floor(gk / ny), gk % ny
	local gx, gy, h = cx * C + floor(cell / C), cy * C + cell % C, st.z[gk][gnode + 1]
	-- the best node found, in grid cells and yards: a yield may evict its cluster before the search ends
	local best, bx, by, bz = huge, nil, nil, nil
	for r = 0, max(nx, ny) do
		-- every cluster on ring r starts at least r - 1 whole clusters away
		if r > 1 and ((r - 1) * C * cs) ^ 2 >= best then
			break
		end
		-- only ring r itself: its top and bottom rows, then the sides between them
		for side = 1, r == 0 and 1 or 4 do
			local n = side <= 2 and 2 * r + 1 or max(0, 2 * r - 1)
			for i = 0, n - 1 do
				local dx, dy
				if side == 1 then
					dx, dy = i - r, -r
				elseif side == 2 then
					dx, dy = i - r, r
				elseif side == 3 then
					dx, dy = -r, i - r + 1
				else
					dx, dy = r, i - r + 1
				end
				local kx, ky = cx + dx, cy + dy
				-- the cluster's nearest cell, in cells along each axis: no node in it is closer
				local ox = max(0, kx * C - gx, gx - kx * C - C + 1)
				local oy = max(0, ky * C - gy, gy - ky * C - C + 1)
				if kx >= 0 and ky >= 0 and kx < nx and ky < ny and (ox * cs) ^ 2 + (oy * cs) ^ 2 < best then
					local k = kx * ny + ky
					local val = grid(st, k)
					local seen = {}
					for _, id in ipairs(val and nodesOf(st, k) or {}) do
						local e = entrance(st, id)
						if e and not seen[e] and reachable(id) then
							search(st, k, swim, e, tree, nil, nil, nil, nil, nil, false)
							-- the search may have yielded: read the cluster's heights and cells after it
							grid(st, k)
							local z, at = st.z[k], st.at[k]
							for v = 0, #val - 1 do
								if v % 256 == 255 then
									slice()
								end
								if not seen[v] and reached(tree, v) then
									seen[v] = true
									local c = v < N and v or at[v + 1]
									local x, y = kx * C + floor(c / C), ky * C + c % C
									local d = ((x - gx) * cs) ^ 2 + ((y - gy) * cs) ^ 2 + (z[v + 1] - h) ^ 2
									if d < best then
										best, bz = d, z[v + 1]
										bx, by = spot(st, k, v)
									end
								end
							end
						end
					end
				end
				tick()
			end
		end
	end
	return bx and { map = st.map, x = st.x0 + bx * cs, y = st.y0 + by * cs, z = bz }
end

-- Walk backwards from a candidate entrance until a transport place can walk to one of its predecessors.
-- Link places only in clusters the reverse search visits. Exhausting the frontier proves the entrance unreachable.
local function groundReachability(st, swim, targets, roads)
	local places, seeds = {}, {}
	for _, point in ipairs(targets) do
		local k = locate(st, point.x, point.y)
		if k then
			if not places[k] then
				places[k] = {}
			end
			table.insert(places[k], point)
		end
	end
	if not next(places) then
		return nil
	end
	local verdict = {}
	return function(id)
		if verdict[id] ~= nil then
			return verdict[id]
		end
		local parent, queue, head = { [id] = id }, { id }, 1
		while queue[head] do
			local u = queue[head]
			head = head + 1
			local k = floor(u / 4096)
			local list = places[k]
			if list then
				places[k] = nil
				for _, point in ipairs(list) do
					local _, node = pointNode(st, point)
					if node then
						local _, ends = connectPoint(st, swim, k, node, point, false, nil, false)
						for seed in pairs(ends) do
							seeds[seed] = true
						end
					end
				end
			end
			if seeds[u] or verdict[u] then
				while u ~= id do
					verdict[u], u = true, parent[u]
				end
				verdict[id] = true
				return true
			end
			local edges = preceding(st, u, roads)
			for i = 1, #edges, 3 do
				local v = edges[i]
				if not parent[v] and verdict[v] ~= false and climbNodes(st, v, u) then
					parent[v] = u
					queue[#queue + 1] = v
				end
			end
			expanded()
		end
		-- the queue holds every entrance reached
		for i, u in ipairs(queue) do
			if i % 256 == 0 then
				slice()
			end
			verdict[u] = false
		end
		return false
	end
end

-- Lazy terminal-node connections let nearby targets settle without first searching every faraway endpoint.
-- One sliced Dijkstra owns the heap swap and frontier locals across endpoint searches
local function runMany(map, from, targets, waterCost, reverse, job, hz)
	local costs = job and job.costs or {}
	local function failed(reason)
		for i = 1, #targets do
			costs[i] = false
		end
		return costs, reason
	end
	local st = State(map)
	if not st then
		return failed("nodata")
	end
	local sk, sc, reason = pointNode(st, from)
	if not sc then
		return failed(reason)
	end
	if job then
		job.valid, job.sourceCluster, job.sourceNode = true, sk, sc
		for i, point in ipairs(targets) do
			if point.x == from.x and point.y == from.y then
				local k, node = pointNode(st, point)
				if k == sk and node == sc then
					costs[i] = 0
					job.revision = job.revision + 1
				end
			end
		end
		-- Publish endpoint validity before doing local Dijkstra work. Invalid goals and co-located
		-- transfers can then settle without launching speculative walks across the continent.
		if job.progress then
			yield()
		end
	end
	local swim, blend = waterPrice(st, waterCost)
	local roadsOn = hz and hz.roads and hz.roadFactor ~= 1
	local starts, source, sourceReal, _, sourceIn, sourceInReal =
		connectPoint(st, swim, sk, sc, from, roadsOn, hz, reverse)
	-- A target's connection to its own cluster, made once: false when it stands on no node.
	local linked = {}
	local function link(i, k)
		if linked[i] == nil then
			local _, node = pointNode(st, targets[i])
			if node then
				-- A forward batch costs a walk into each target, so a drop is not climbed to reach it; a reverse batch
				-- costs a walk out of it, and its meeting point is whatever reaches `from`.
				local goals, ends, realEnds, _, into, intoReal =
					connectPoint(st, swim, k, node, targets[i], roadsOn, hz, not reverse)
				if not reverse then
					ends, realEnds = into, intoReal
				end
				linked[i] = { goals = goals, ends = ends, realEnds = realEnds }
			else
				linked[i] = false
			end
		end
		return linked[i]
	end
	-- Local targets can settle immediately when both points use the same node. With one surface at each end and
	-- neither one moved, all alternatives pay these connectors plus a nonnegative grid cost.
	-- connectPoint reuses the shared heap, which still holds the source connection's frontier.
	local heldKeys, heldValues, heldSize = hk, hv, hn
	hk, hv, hn = {}, {}, 0
	for i, point in ipairs(targets) do
		if costs[i] == nil and locate(st, point.x, point.y) == sk then
			local target = link(i, sk)
			local colocated = point.x == from.x and point.y == from.y
			for _, a in ipairs(target and starts or {}) do
				for _, b in ipairs(target and target.goals or {}) do
					local start, goal = a, b
					if reverse then
						start, goal = b, a
					end
					if costs[i] == nil and start.node == goal.own then
						if colocated then
							costs[i] = 0
						elseif #starts == 1 and #target.goals == 1 and goal.node == goal.own then
							costs[i] = start.realOffset + goal.ownRealOffset
						end
						if job and costs[i] ~= nil then
							job.revision = job.revision + 1
						end
					end
				end
			end
		end
	end
	hk, hv, hn = heldKeys, heldValues, heldSize
	if job then
		-- A batch that snapped may be what a caller waits on before it plans (JourneySearch's unsnapped batches).
		job.snapped, job.revision = true, job.revision + 1
	end
	-- Resolve a short dock/flight-master connector on its own. FindMany shares one frontier among its targets, so a
	-- single target cannot remove hazard weights from the rest of that frontier.
	if hz and hz.ConnectorWalk then
		for i, point in ipairs(targets) do
			if costs[i] == nil and hz.ConnectorWalk(from, point) then
				-- a reverse batch costs the walk from the target, which on directed maps is not the walk back
				local cost = run(map, reverse and point or from, reverse and from or point, waterCost, true, nil)
				if cost then
					costs[i] = cost
					if job then
						job.revision = job.revision + 1
					end
				end
			end
		end
	end
	local clusters, links, dist, real, closed, left = {}, {}, {}, {}, {}, #targets
	for i, point in ipairs(targets) do
		local k = locate(st, point.x, point.y)
		if costs[i] ~= nil then
			left = left - 1
		elseif k then
			clusters[k] = clusters[k] or {}
			clusters[k][#clusters[k] + 1] = i
		else
			costs[i], left = false, left - 1
		end
	end
	hn = 0
	-- The frontier once more, by its real yards. The way to any target still unsettled goes over the frontier, and its
	-- yards only grow, so the fewest there bound them all, whatever hills and roads made each cost.
	local yardKeys, yardValues, yardSize = {}, {}, 0
	-- where each entrance of it is, and the one just gone on from while its edges are still to come
	local atX, atY, open = {}, {}, nil
	local function apart(act, yards, id)
		local keys, values, size = hk, hv, hn
		hk, hv, hn = yardKeys, yardValues, yardSize
		act(yards, id)
		yardKeys, yardValues, yardSize = hk, hv, hn
		hk, hv, hn = keys, values, size
	end
	local function relax(id, cost, realCost)
		if not dist[id] or cost < dist[id] then
			dist[id], real[id] = cost, realCost
			push(cost, id)
			if job then
				apart(push, unwalled(realCost, true), id)
			end
		end
	end
	local function nearer()
		-- What was reached cheaper since, or gone on from, is not on the frontier. Thousands of those can come up at once:
		-- the rest is left for the next time, as with them the bound is only lower than it could be.
		for _ = 1, 50 do
			if yardSize == 0 then
				break
			end
			local id = yardValues[1]
			if not closed[id] and unwalled(real[id], true) == yardKeys[1] then
				break
			end
			apart(pop)
		end
		job.radius = yardSize > 0 and yardKeys[1] or huge
	end
	-- The fewest yards a walk to or from target i can still have: over the frontier, and from there straight on.
	-- `radius` alone waits for the last hillside behind you, which leads nowhere near it.
	local function bound(i)
		if open == nil then
			return 0
		end
		local goal, least = targets[i], huge
		local gx, gy, cs = goal.x, goal.y, st.cs
		local slack, lower = (4 * SNAP + 3) * SQRT2 * cs, max(0, 1 - 0.5 / cs)
		local function over(id, yards)
			local x = atX[id]
			if x then
				local dx, dy = abs(x - gx), abs(atY[id] - gy)
				yards = yards + max(0, (dx > dy and dx + (SQRT2 - 1) * dy or dy + (SQRT2 - 1) * dx) - slack) * lower
			elseif id < 0 and id ~= -i then
				return
			end
			if yards < least then
				least = yards
			end
		end
		if open then
			over(open, unwalled(real[open], true))
		end
		-- down the heap, and no further where the yards alone are more than the least so far
		local waiting, size, looked = { 1 }, 1, 0
		while size > 0 do
			local n = waiting[size]
			size = size - 1
			looked = looked + 1
			if looked % 64 == 0 then
				slice() -- a frontier has thousands, and a plan asks for many targets; the search itself waits meanwhile
			end
			if n <= yardSize and yardKeys[n] < least then
				local id = yardValues[n]
				if not closed[id] then
					over(id, unwalled(real[id], true))
				end
				waiting[size + 1], waiting[size + 2] = 2 * n + 1, 2 * n
				size = size + 2
			end
		end
		return least
	end
	if job then
		job.Bound = bound
	end
	local function prepare(k)
		local list = clusters[k]
		if not list then
			return
		end
		clusters[k] = nil
		-- Local searches need their own heap, including across a yield midway through a connection.
		local keys, values, size = hk, hv, hn
		hk, hv, hn = {}, {}, 0
		local direct, directReal, ends, realEnds, goalsOf = {}, {}, {}, {}, {}
		for _, i in ipairs(list) do
			local target = link(i, k)
			if target then
				goalsOf[i], ends[i], realEnds[i] = target.goals, target.ends, target.realEnds
			else
				costs[i], left = false, left - 1
				if job then
					job.revision = job.revision + 1
				end
			end
		end
		for _, i in ipairs(list) do
			local goals = goalsOf[i]
			if goals then
				for _, a in ipairs(k == sk and starts or {}) do
					for _, b in ipairs(goals) do
						-- Both trees search outward from their endpoint; a reverse batch walks to the source.
						local start, goal = a, b
						if reverse then
							start, goal = b, a
						end
						local last, tree = goal.own, start.tree
						local cost, realCost, stayed, _
						if start.node == start.own and tree and reached(tree, last) then
							cost = tree.g[last + 1] + start.offset + goal.ownOffset
							realCost = tree.r[last + 1] + start.realOffset + goal.ownRealOffset
						else
							_, cost, realCost, stayed =
								localWalk(st, k, swim, start, goal, trees.R, roadsOn and Grid.roads(st, k), hz)
						end
						if cost and (not direct[i] or cost < direct[i]) then
							direct[i], directReal[i] = cost, realCost
						end
						if stayed then
							ends[i] = nil
						end
					end
				end
			end
		end
		hk, hv, hn = keys, values, size
		for i, cost in pairs(direct) do
			relax(-i, cost, directReal[i])
		end
		for i, edges in pairs(ends) do
			local reals = realEnds[i]
			for id, cost in pairs(edges) do
				links[id] = links[id] or {}
				local joined = links[id]
				joined[#joined + 1], joined[#joined + 2], joined[#joined + 3] = -i, cost, reals[id]
			end
		end
	end
	prepare(sk)
	-- A reverse batch costs a walk into `from`, so it starts from the entrances that reach it and follows the edges
	-- that lead there.
	local seed, seedReal = (reverse and sourceIn) or source, (reverse and sourceInReal) or sourceReal
	for id, cost in pairs(seed) do
		if job then
			atX[id], atY[id] = nodeXY(st, id)
		end
		relax(id, cost, seedReal[id])
	end
	open = false
	local u
	while hn > 0 and left > 0 do
		-- Until the popped node's outgoing edges are relaxed, its key still bounds the frontier.
		if job then
			nearer()
		end
		u = pop()
		if not closed[u] then
			closed[u], open = true, u
			if u < 0 then
				costs[-u], left = unwalled(real[u], true), left - 1
				if job then
					job.revision = job.revision + 1
				end
			else
				local k = floor(u / 4096)
				prepare(k)
				local ends = links[u]
				for i = 1, ends and #ends or 0, 3 do
					relax(ends[i], dist[u] + ends[i + 1], real[u] + ends[i + 2])
				end
				nodesOf(st, k)
				local adj = reverse and preceding(st, u, true) or adjacent(st, u, true)
				-- a reverse search over format 2 walks the edges into u, whose ratios are their sources' outbound ones;
				-- format 1's symmetric graph keeps the outbound list as it shipped
				local ratios = reverse and st.fmt >= 2 and Grid.roadEdgesIn(st, u, roadsOn) or Grid.roadEdges(st, u, roadsOn)
				for e = 1, #adj, 3 do
					local v = adj[e]
					if not closed[v] and climbNodes(st, reverse and v or u, reverse and u or v) then
						local factor = hz and hazard(st, hz, u, v) or 1
						local choice, yards = edgeRoad(ratios, (e + 2) / 3, adj[e + 1], adj[e + 2], blend)
						if job and not atX[v] then
							-- an edge to another cluster is one step over its border, and that one need not be loaded for this
							if floor(v / 4096) == k then
								atX[v], atY[v] = nodeXY(st, v)
							else
								atX[v], atY[v] = atX[u], atY[u]
							end
						end
						relax(v, dist[u] + choice * factor, real[u] + yards)
					end
				end
			end
		end
		open = false
		if job then
			nearer()
		end
		expanded()
	end
	-- A reverse frontier spent is a proof: closed contains exactly the entrances that walk into from.
	local exhausted = reverse and hn == 0
	local any = false
	for i = 1, #targets do
		if costs[i] == nil then
			costs[i] = false
		end
		any = any or costs[i] ~= false
	end
	local moved
	if reverse and not any then
		-- no target is settled yet, and the move below may take several frames: the batch is still running
		if job then
			job.radius = huge
			-- kept only for a goal no target reaches, where it is the small pocket that walks into it
			if exhausted then
				job.into, job.revision = closed, job.revision + 1
			end
		end
		local keys, values, size = hk, hv, hn
		hk, hv, hn = {}, {}, 0
		local reachable = groundReachability(st, swim, targets, roadsOn == true)
		if reachable then
			moved = nearestGround(st, swim, sk, sc, reachable)
		end
		hk, hv, hn = keys, values, size
		if job then
			job.moved = moved
		end
	end
	return costs, nil, moved
end

-- Does a walk from point reach the goal of an exhausted reverse batch? Every such walk either leaves point's cluster
-- through an entrance that walks into the goal, which the batch closed, or stays in the goal's own cluster. It
-- answers from the batch and one local search, never a search of the continent.
local function walksInto(st, job, point)
	local k, node = pointNode(st, point)
	if not node then
		return nil
	end
	local hz = job.hazards
	local roadsOn = hz and hz.roads and hz.roadFactor ~= 1
	local swim = waterPrice(st, job.waterCost)
	local into = job.into
	local keys, values, size = hk, hv, hn
	hk, hv, hn = {}, {}, 0
	local _, out = connectPoint(st, swim, k, node, point, roadsOn, hz, false)
	local found = false
	for id in pairs(out) do
		found = found or into[id] == true
	end
	hk, hv, hn = keys, values, size
	-- A walk that never leaves the goal's own cluster passes no entrance, so there the batch proves nothing.
	if found or k ~= job.sourceCluster then
		return found
	end
end

-- For a reverse batch none of whose targets is reached: true when a walk from point reaches its goal, false when none
-- does, nil while the batch has not proved it.
---@param job SPFPathJob?
---@param point SPFPoint
---@return boolean?
function Path.WalksInto(job, point)
	local st = job and job.into and job.map == point.map and State(job.map)
	if not st then
		return nil
	end
	-- One cluster's search at most, and the point's own connection is cached by the batch that walked from it.
	return (Grid.Quiet(walksInto, st, job, point))
end

-- Does this cluster's grid contain water? Walking with water walking and swimming costs the same over a grid with
-- none, so the bake can answer both modes from one search.
local function wetCluster(st, k)
	local val = grid(st, k)
	if not val then
		return true
	end
	for i = 1, st.C * st.C do
		if val[i] == 2 then
			return true
		end
	end
	return false
end

-- A bake search walks one cluster's grid from each of its entrances in turn, so the work search() repeats for every
-- expansion (the move masks, the heights a step may not climb, the water each cell enters, whether the landing cell is
-- road) is resolved once per cluster instead: flat arrays hold, per exit, the node it reaches, its cost swimming and
-- water walking, and the preference multiplier a road cell changes. The order is search()'s: the base grid's eight
-- directions, then the cluster's explicit links, so equal costs settle in the same order and every ratio is unchanged.
---@return table<number, number>? flat, table<number, number>?
local function bakeEdges(st, k, road, offroad)
	local val = grid(st, k)
	if not val then
		return nil
	end
	local m, z, at, links = st.moves[k], st.z[k], st.at[k], st.links[k]
	local steep, fmt, C, cs, swim = st.steep, st.fmt, st.C, st.cs, st.swim
	local N = C * C
	-- Floor nodes follow the base cells; the highest one bounds the head table.
	local top = N
	for node in pairs(at) do
		if node > top then
			top = node
		end
	end
	local flat, head, size = {}, {}, 0
	local climb = ns.Climb and ns.Climb.Of(st.map, k)
	local function add(from, v, length, override, free)
		if steep and not free and not steep(val, z, from, val, z, v, (length or 1) * cs) then
			return
		end
		local i = v + 1
		local step, wet, bare
		if override then
			step, wet = override, override
		else
			bare = length * cs
			step, wet = bare * (val[i] == 2 and swim or 1), bare
		end
		local base = v < N and v or at[i]
		size = size + 4
		flat[size - 3], flat[size - 2], flat[size - 1], flat[size] =
			v, step, wet, 1 + (offroad - 1) * (1 - (road and (road[v] or road[base]) or 0))
		if climb then
			flat[size] = flat[size] * ns.Climb.Ground(climb, v)
			if length and bare > 0 then
				local here = from < N and from or at[from + 1]
				local dy = base % C - here % C
				local d = DIRECTION[((base - here - dy) / C + 1) * 3 + dy + 1]
				if d then
					flat[size] = flat[size] + ns.Climb.Price(climb, from, v, d) / bare
				end
			end
		end
		if override then
			local fall = z[from + 1] - z[i]
			if fall > FALL and fall < NO_FALL then
				flat[size] = flat[size] + FALL_PRICE / step
			end
		end
	end
	local from
	local function addBase(v, length)
		add(from, v, length)
	end
	for node = 0, top - 1 do
		head[node + 1] = size + 1
		local i = node + 1
		if node < N and fmt >= 4 then
			from = node
			directedBaseSteps(m, C, node, floor(node / C), node % C, false, addBase)
		elseif node < N then
			local mi = m[i] % 16
			local ux, uy = floor(node / C), node % C
			if val[i] ~= 0 then
				local px, mx = mi % 2 == 1, ux > 0 and m[i - C] % 2 == 1
				local py, my = mi % 4 >= 2, uy > 0 and m[i - 1] % 4 >= 2
				if px then
					add(node, node + C, 1)
				end
				if mx then
					add(node, node - C, 1)
				end
				if py then
					add(node, node + 1, 1)
				end
				if my then
					add(node, node - 1, 1)
				end
				if mi % 8 >= 4 then
					add(node, node + C + 1, SQRT2)
				end
				if mi >= 8 then
					add(node, node + C - 1, SQRT2)
				end
				if ux > 0 and uy > 0 and m[i - C - 1] % 8 >= 4 then
					add(node, node - C - 1, SQRT2)
				end
				if ux > 0 and uy < C - 1 and m[i - C + 1] % 16 >= 8 then
					add(node, node - C + 1, SQRT2)
				end
			end
		end
		local list = links[i]
		if list then
			local cell = node < N and node or at[i]
			local ux, uy = floor(cell / C), cell % C
			for e = 1, #list do
				local v, length, override, free
				local entry = list[e]
				if fmt >= 2 then
					-- the cell offset, the landing layer and the cost in whole yards (0 for an ordinary step)
					local tx, ty = ux + entry % 16 - 8, uy + floor(entry / 16) % 16 - 8
					if tx >= 0 and ty >= 0 and tx < C and ty < C then
						v = surface(st, k, tx * C + ty, floor(entry / 256) % 64 - 1, z[i], val, z, at)
						if v then
							local cost = floor(entry / 16384) % 4096
							free = entry >= FREE
							if cost > 0 then
								override = cost
							else
								length = (tx ~= ux and ty ~= uy) and SQRT2 or 1
							end
						end
					end
				else
					local d = entry % 8
					local tx, ty = ux + DX[d], uy + DY[d]
					if tx >= 0 and ty >= 0 and tx < C and ty < C then
						v = surface(st, k, tx * C + ty, floor(entry / 8) - 1, z[i], val, z, at)
						length = d >= 4 and SQRT2 or 1
					end
				end
				if v then
					add(node, v, length, override, free)
				end
			end
		end
	end
	head[top + 1] = size + 1
	return flat, head
end

-- One cluster's Dijkstra from a bake source, over bakeEdges' arrays, settling every target. It is search() with the
-- bake's fixed arguments (no goal, hazards or reverse) and its exits already resolved, on one of the bake's trees.
local function bakeSearch(tree, source, targets, left, flat, head, waterWalking)
	local g, r, stamp, closed = tree.g, tree.r, tree.stamp, tree.closed
	tree.gen = tree.gen + 1
	local gen = tree.gen
	hn = 0
	local i = source + 1
	g[i], r[i], stamp[i] = 0, 0, gen
	push(0, source)
	while hn > 0 do
		local u = pop()
		local ui = u + 1
		if closed[ui] ~= gen then
			closed[ui] = gen
			tick()
			if targets[u] then
				left = left - 1
				if left <= 0 then
					return
				end
			end
			local gu, ru = g[ui], r[ui]
			-- A node whose exits bakeEdges skipped has none.
			local stop = head[u + 2]
			if stop then
				local column = waterWalking and 2 or 1
				for e = head[u + 1], stop - 1, 4 do
					local v, vi = flat[e], flat[e] + 1
					local step = flat[e + column]
					local gv = gu + step * flat[e + 3]
					if stamp[vi] ~= gen or gv < g[vi] then
						g[vi], r[vi], stamp[vi] = gv, ru + step, gen
						push(gv, v)
					end
				end
			end
		end
	end
end

-- Bake RoadEdges.lua: each entrance graph edge's ratios at 50% (RoadEdges) and at the strongest preference
-- (RoadEdgesStrong), four base64 symbols per non-default edge, or a default run as "=" and its length in two
-- symbols. A strong default edge is one the 1.5 walk serves. Only the bake tool calls this.
---@param map number
---@return table<number, string> edges, table<number, string> strong
function Path.BakeRoadEdges(map)
	Deadline(huge)
	local st = State(map)
	local out, strongOut = {}, {}
	if not st then
		return out, strongOut
	end
	local most, wall = math.log(Grid.RATIO_MAX), ns.Climb and ns.Climb.WALL or huge
	local function ratioQ(value)
		return floor(math.log(min(max(value, 1), Grid.RATIO_MAX)) / most * 55 + 0.5)
	end
	local OFF = ratioQ(ROAD_MAX)
	-- A walk inside the cluster, by its own search tree. An edge that no walk was found for keeps the default.
	local function insideQ(tree, target, yards, limit)
		if not (tree and target) or yards == 0 or not reached(tree, target) then
			return ratioQ(limit), 0
		end
		local choice, real = tree.g[target + 1], ratioQ(tree.r[target + 1] / yards)
		if choice >= wall then
			return 55 + min(8, floor(choice / wall)), real
		end
		return ratioQ(choice / yards), real
	end
	-- A step across the border, by the paint it lands on and the ground it goes over.
	local function crossingQ(coverage, yards, limit, u, v, from, to)
		local ratio = 1 + (limit - 1) * (1 - coverage)
		if ns.Climb and from and to and yards > 0 then
			local ku, kv = floor(u / 4096), floor(v / 4096)
			local here, there = ns.Climb.Of(st.map, ku), ns.Climb.Of(st.map, kv)
			if there then
				ratio = ratio * ns.Climb.Ground(there, to)
			end
			local C, a, b = st.C, cellOf(st, ku, from), cellOf(st, kv, to)
			local dx = floor(kv / st.ny) * C + floor(b / C) - floor(ku / st.ny) * C - floor(a / C)
			local dy = kv % st.ny * C + b % C - ku % st.ny * C - a % C
			local d = abs(dx) <= 1 and abs(dy) <= 1 and DIRECTION[(dx + 1) * 3 + dy + 1]
			local price = d and ns.Climb.Price(here, from, to, d, there) or 0
			if price >= wall then
				return 56, 0
			end
			ratio = ratio + price / yards
		end
		return ratioQ(ratio), 0
	end
	local function symbol(q)
		return ALPHABET:sub(q + 1, q + 1)
	end
	local function flush(set)
		while set.defaults > 0 do
			local n = min(set.defaults, 4095)
			set[#set + 1] = "=" .. symbol(floor(n / 64)) .. symbol(n % 64)
			set.defaults = set.defaults - n
		end
	end
	local function put(set, default, a, b, c, d)
		if default then
			set.defaults = set.defaults + 1
			return
		end
		flush(set)
		set.any = true
		set[#set + 1] = symbol(a) .. symbol(b) .. symbol(c) .. symbol(d)
	end
	local function finish(set)
		flush(set)
		return set.any and table.concat(set) or nil
	end
	-- Every edge asks for the node at one of its ends, and each cross-cluster edge asks after a neighbour's cluster:
	-- answer each id once so a bake decodes a cluster's grid once, however many edges point into it.
	local seen = {}
	local function nodeAt(id)
		local node = seen[id]
		if node == nil then
			node = entrance(st, id) or false
			seen[id] = node
		end
		return node or nil
	end
	for k = 0, st.D.nx * st.ny - 1 do
		local nodes = nodesOf(st, k)
		if #nodes > 0 then
			local road = Grid.roads(st, k)
			local flat, head, flatStrong, headStrong, wet
			local climb = ns.Climb and ns.Climb.Of(st.map, k)
			if road or climb then
				flat, head = bakeEdges(st, k, road, 1)
				flatStrong, headStrong = bakeEdges(st, k, road, ROAD_MAX)
			end
			local plain, strong = { defaults = 0 }, { defaults = 0 }
			for _, u in ipairs(nodes) do
				local adj = adjacent(st, u)
				local degree = #adj / 3
				local uNode = nodeAt(u)
				local targets, left = {}, 0
				if flat and uNode then
					for e = 1, degree do
						local v = adj[e * 3 - 2]
						if floor(v / 4096) == k then
							local target = nodeAt(v)
							if target and not targets[target] then
								targets[target], left = true, left + 1
							end
						end
					end
				end
				local dry, wetTree, dryStrong, wetStrong
				if left > 0 and flat then
					if wet == nil then
						wet = st.swim ~= 1 and wetCluster(st, k)
					end
					-- A grid with no water enters every cell at the same cost either way, so one tree answers both.
					local function bothWays(first, edges, heads)
						local onDry = bakeTrees[first]
						bakeSearch(onDry, uNode, targets, left, edges, heads)
						if not wet then
							return onDry, onDry
						end
						local onWater = bakeTrees[first + 1]
						bakeSearch(onWater, uNode, targets, left, edges, heads, true)
						return onDry, onWater
					end
					dry, wetTree = bothWays(1, flat, head)
					dryStrong, wetStrong = bothWays(3, flatStrong, headStrong)
				end
				for e = 1, degree do
					local v = adj[e * 3 - 2]
					local c1, c2 = adj[e * 3 - 1], adj[e * 3]
					local q1, q2, q3, q4
					local s1, s2, s3, s4
					local otherK = floor(v / 4096)
					if otherK == k then
						local target = nodeAt(v)
						q1, q2 = insideQ(dry, target, c1, 1)
						q3, q4 = insideQ(wetTree, target, c2, 1)
						s1, s2 = insideQ(dryStrong, target, c1, ROAD_MAX)
						s3, s4 = insideQ(wetStrong, target, c2, ROAD_MAX)
					else
						local other = Grid.roads(st, otherK)
						local landing = (other or ns.Climb) and nodeAt(v)
						local coverage = other and landing and Grid.roadNode(st, otherK, landing) or 0
						q1, q2 = crossingQ(coverage, c1, 1, u, v, uNode, landing)
						q3, q4 = crossingQ(coverage, c2, 1, u, v, uNode, landing)
						s1, s2 = crossingQ(coverage, c1, ROAD_MAX, u, v, uNode, landing)
						s3, s4 = crossingQ(coverage, c2, ROAD_MAX, u, v, uNode, landing)
					end
					put(plain, q1 == 0 and q2 == 0 and q3 == 0 and q4 == 0, q1, q2, q3, q4)
					put(strong, s1 == OFF and s2 == 0 and s3 == OFF and s4 == 0, s1, s2, s3, s4)
				end
			end
			out[k], strongOut[k] = finish(plain), finish(strong)
		end
	end
	return out, strongOut
end

-- Eight-direction grid distance is a lower bound even across clusters. Costs omit snapping and height
-- and round each abstract edge to yards. Each endpoint can snap
-- SNAP cells and then move SNAP more off a ledge; each nonzero grid step is at least cs before rounding.
-- This bound is in running yards whatever water costs, before the planner divides by walkSpeed.
---@param map number
---@param from SPFPoint
---@param to SPFPoint
---@return number
function Path.LowerBound(map, from, to)
	---@type SPFNavData?
	local D = NaviPathData and NaviPathData[map]
	-- Unloaded maps need no synchronous addon load just to publish an admissible preview.
	if not D then
		return 0
	end
	local cs = TILE / D.cells
	local dx, dy = abs(from.x - to.x), abs(from.y - to.y)
	local gap = dx > dy and dx + (SQRT2 - 1) * dy or dy + (SQRT2 - 1) * dx
	return max(0, gap - (4 * SNAP + 1) * SQRT2 * cs) * max(0, 1 - 0.5 / cs)
end

-- How many distinct surfaces a heightless point stands on at its spot, nil until that cluster is decoded.
---@param map number
---@param point SPFPoint
---@return number?
function Path.SurfaceCount(map, point)
	local st = State(map)
	if not st then
		return 0
	end
	local k, node = locate(st, point.x, point.y)
	if not k then
		return 0
	end
	if not Grid.Ready(st, k) then
		return nil
	end
	if not grid(st, k) then
		return 0
	end
	return #surfaces(st, k, node, point)
end

---@param job SPFPathJob?
---@param point SPFPoint
---@param sliced? boolean asked from inside a path job, which may pause to decode the point's cluster
---@return boolean
function Path.ReuseMany(job, point, sliced)
	if not job or job.map ~= point.map or not job.sourceNode then
		return false
	end
	local from = job.from
	-- Callers that reuse exact batch costs need the same coordinates. The sliced fixed-place check
	-- only uses the baked bound and already checks the place's coordinates within its own tolerance.
	local dx, dy = from.x - point.x, from.y - point.y
	if (sliced and dx * dx + dy * dy > 9) or (not sliced and (dx ~= 0 or dy ~= 0)) then
		return false
	end
	if from.z and point.z and abs(from.z - point.z) > ZTOL then
		return false
	end
	-- A start inside a different height band may have been settled on another surface.
	local one, other = from.band, point.band
	if (one or other) and not (one and other and one.lo == other.lo and one.hi == other.hi) then
		return false
	end
	local st = State(job.map)
	if not st then
		return false
	end
	if Grid.locate(st, point.x, point.y) ~= job.sourceCluster then
		return false
	end
	if sliced then
		local k, node = pointNode(st, point)
		return k == job.sourceCluster and node == job.sourceNode
	end
	-- Asked in the caller's frame, where the client may be inside a C call no yield crosses (#803): only a decoded
	-- cluster answers, since decoding one whole is a frame spike. The player's own cluster is normally decoded (Floor
	-- pins it); otherwise the batch is searched again, sliced.
	if not Grid.Ready(st, job.sourceCluster) then
		return false
	end
	local k, node = Grid.Quiet(pointNode, st, point)
	return k == job.sourceCluster and node == job.sourceNode
end

-- Polestar's entrance-graph sketch: join each endpoint to its cluster's entrances by octile distance.
-- These joins do not test local terrain. Only the refined walk can be followed or used as a cost.
local function findCoarse(map, from, to, waterCost, hz)
	local st = State(map)
	if not st then
		return nil, "nodata"
	end
	local sk, gk = locate(st, from.x, from.y), locate(st, to.x, to.y)
	if not sk or not gk or sk == gk then
		return nil, "cluster"
	end
	if hz and hz.ConnectorWalk and hz.ConnectorWalk(from, to) then
		hz = nil
	end
	local function gap(ax, ay, bx, by)
		local dx, dy = abs(ax - bx), abs(ay - by)
		return max(dx, dy) + (SQRT2 - 1) * math.min(dx, dy)
	end
	local _, blend = waterPrice(st, waterCost)
	local lower = max(0, 1 - 0.5 / st.cs)
	agen = agen + 1
	local gen = agen
	hn = 0
	local function relax(id, cost, parent, remaining)
		if astamp[id] ~= gen or cost < ag[id] then
			ag[id], apar[id], astamp[id] = cost, parent, gen
			push(cost + remaining * lower, id)
		end
	end
	for _, id in ipairs(nodesOf(st, sk) or {}) do
		local x, y = nodeXY(st, id)
		relax(id, gap(from.x, from.y, x, y), START, gap(x, y, to.x, to.y))
	end
	while hn > 0 do
		local u = pop()
		if aclosed[u] ~= gen then
			aclosed[u] = gen
			expanded()
			if u == GOAL then
				local hops = {}
				local id = apar[GOAL]
				while id ~= START do
					hops[#hops + 1] = id
					id = apar[id]
				end
				local points = { { map = map, x = from.x, y = from.y, z = from.z } }
				for i = #hops, 1, -1 do
					local x, y = nodeXY(st, hops[i])
					points[#points + 1] = { map = map, x = x, y = y }
				end
				points[#points + 1] = { map = map, x = to.x, y = to.y, z = to.z }
				return points
			end
			if floor(u / 4096) == gk then
				local x, y = nodeXY(st, u)
				relax(GOAL, ag[u] + gap(x, y, to.x, to.y), u, 0)
			end
			local adj = adjacent(st, u, false)
			for e = 1, #adj, 3 do
				local v = adj[e]
				if aclosed[v] ~= gen then
					local x, y = nodeXY(st, v)
					local factor = hz and hazard(st, hz, u, v) or 1
					local yards = adj[e + 2] + (adj[e + 1] - adj[e + 2]) * blend
					relax(v, ag[u] + yards * factor, u, gap(x, y, to.x, to.y))
				end
			end
		end
	end
	return nil, "unreachable"
end

-- Whether the road walk meets a hostile town or a high zone that none of the others meets.
local function Strays(hz, road, ...)
	local function met(points)
		local notes = {}
		for first = 1, ns.Hazards and #points - 1 or 0, 8 do -- a few points at a time, as a long walk is many yards to look at
			local piece = { unpack(points, first, math.min(first + 8, #points)) }
			for _, note in ipairs(ns.Hazards.Notes(hz, { from = piece[1], to = piece[1] }, piece) or {}) do
				notes[#notes + 1] = note
			end
			slice()
		end
		return notes
	end
	local allowed = {}
	for _, other in ipairs({ ... }) do
		for _, note in ipairs(met(other)) do
			allowed[note] = true
		end
	end
	for _, note in ipairs(met(road)) do
		if not allowed[note] then
			return true
		end
	end
	return false
end

-- How many times as long as straight across a walk along the streets of a town may be: there is no rough ground in one to
-- be kept off.
local TOWN_STRETCH = 1.6

-- The walk to draw while roads are preferred: along them, unless that goes somewhere the walk across country does not.
local function AlongRoads(job)
	local hz = job.hazards
	local long = ns.LongSwimming and ns.LongSwimming()
	local town = TownOf(job.map, job.from, job.to)
	local stretch = town and (town.stretch or TOWN_STRETCH)
	local direct = sqrt((job.from.x - job.to.x) ^ 2 + (job.from.y - job.to.y) ^ 2)
	local plain, plainCost
	-- Asked before a road walk is drawn, which is most of the work.
	function job.across(road, cost)
		local first, last = road[1], road[#road]
		-- what is met at either end, every walk meets
		if not long and not Strays(hz, road, { first, first }, { last, last }) then
			if not stretch or cost <= direct * stretch then
				return false
			end
			-- how long the other walk is does not take the walk itself
			plainCost = plainCost or run(job.map, job.from, job.to, job.waterCost, true, Unroaded(hz), job)
			return plainCost ~= nil and cost > plainCost * stretch
		end
		if not plain then
			job.bare = true
			plain, plainCost = run(job.map, job.from, job.to, job.waterCost, false, Unroaded(hz), job)
			job.bare = nil
		end
		-- with long swims asked for, a road walk does not take the place of a swim
		return plain
			and (
				stretch and cost > plainCost * stretch
				or Strays(hz, road, plain)
				or long and (plain.wet or 0) > (road.wet or 0) + 100
			)
	end
	local road, cost = run(job.map, job.from, job.to, job.waterCost, false, hz, job)
	job.across = nil
	if cost == "across" then
		job.best, job.tries, job.same, job.vain, job.ground = nil, nil, nil, nil, nil
		return run(job.map, job.from, job.to, job.waterCost, false, Unroaded(hz), job)
	end
	slice(2) -- what is asked about a long walk as it is handed over takes a while, and all of it in one frame
	return road, cost
end

local function start(job)
	if job.notify then
		local owner = job.owner
		if not owner.cancelled then
			job.notify(job.points, job.cost, owner)
		end
		return
	end
	Expansions(0)
	if job.coarse then
		return findCoarse(job.map, job.from, job.to, job.waterCost, job.hazards)
	end
	if job.targets then
		return runMany(job.map, job.from, job.targets, job.waterCost, job.reverse, job, job.hazards)
	end
	if not job.costOnly and job.hazards and job.hazards.roads then
		return AlongRoads(job)
	end
	return run(job.map, job.from, job.to, job.waterCost, job.costOnly, job.hazards, job)
end

local spare
local function scratch(saved)
	local previous = { hk, hv, hn, trees, ag, areal, apar, astamp, aclosed, agen }
	if not saved and spare then
		saved, spare = spare, nil
		saved[3] = 0
	end
	if saved then
		hk, hv, hn, trees = saved[1], saved[2], saved[3], saved[4]
		ag, areal, apar, astamp, aclosed, agen = saved[5], saved[6], saved[7], saved[8], saved[9], saved[10]
	else
		hk, hv, hn = {}, {}, 0
		trees = { S = Tree(), G = Tree(), R = Tree() }
		ag, areal, apar, astamp, aclosed, agen = {}, {}, {}, {}, {}, 0
	end
	return previous
end

-- Synchronous search, for tests and tools. Returns points, cost (or nil, reason) and the expansion count.
---@param map number
---@param from SPFPoint
---@param to SPFPoint
---@param waterCost? number
---@param hazards? SPFHazards
function Path.FindSync(map, from, to, waterCost, hazards)
	Deadline(huge)
	local job = { map = map, from = from, to = to, waterCost = waterCost, hazards = hazards }
	local co = coroutine.create(start)
	local saved = scratch()
	local ok, points, cost = coroutine.resume(co, job)
	Grid.Release(job)
	scratch(saved)
	if not ok then
		error(points)
	end
	return points, cost, Expansions()
end

-- Costs indexed like targets, false for unreachable/off-mesh points; no geometry is built. reverse returns
-- target -> from costs, including the directed same-cluster water step: format 2's abstract edges are directed. A
-- reverse batch none of whose targets reaches from also returns the nearest point they do reach, when there is one.
---@param map number
---@param from SPFPoint
---@param targets SPFPoint[]
---@param waterCost? number
---@param reverse? boolean
---@param hazards? SPFHazards
function Path.FindManySync(map, from, targets, waterCost, reverse, hazards)
	Deadline(huge)
	Expansions(0)
	local saved = scratch()
	local costs, reason, moved = runMany(map, from, targets, waterCost, reverse, nil, hazards)
	scratch(saved)
	return costs, reason, Expansions(), moved
end

-- PathJobs.lua resumes start in a coroutine between scratch swaps; a finished search's scratch is kept as spare.
---@class SPFPathSearch
ns.PathSearch = {
	start = start,
	scratch = scratch,
	Spare = function(saved)
		spare = saved
	end,
}

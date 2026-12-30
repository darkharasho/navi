-- Many walks, each drawn three ways: as the search found it, smoothed without centring, and in full. Centring may not
-- add zigzags, nor turning or sharp joints but where that takes the line off the edge of a bridge or pier, and smoothing
-- may not take the line into water or off the floor where the walk did not go. Run by sweep_a_spec.lua and sweep_b_spec.lua, half each.
jit.off() -- the game's Lua has no compiler

local half = ...

local client = dofile("tests/client.lua")
NaviEngineDB, NaviEngineCharDB, NaviDB = nil, nil, nil
local Navi = client.login()
local ns, Engine = NaviPathData.ns, Navi.Engine
client.useZones(ns.Zones)
assert(Engine.LoadMaps(), "maps did not load")

local failures = 0
local function expect(ok, message)
	if not ok then
		failures = failures + 1
		print("not ok " .. message)
	end
end

-- flight masters, towns and the walks a review found wrong: { name, map, x, y, z, x, y, z }
local WALKS = {
	{ "Moonglade to Nighthaven", 1, 7470.39, -2123.38, 492.34, 7787.72, -2404.1, 489.56 },
	{ "Tainted Foothills to Valormok", 1, 4393.52, -2836.35, 1108.13, 3661.52, -4390.38, 113.05 },
	{ "Orgrimmar to Talrendis Point", 1, 1677.59, -4315.71, 61.17, 2721.99, -3880.64, 100.87 },
	{ "Stormwind to Sentinel Hill", 0, -8832.77, 478.623, 109.616, -10628.9, 1036.68, 34.06 },
	{ "Stonard to Lakeshire", 0, -10457, -3279.25, 21.35, -9429.1, -2231.4, 68.65 },
	{ "Thorium Point to Kargath", 0, -6552.59, -1168.27, 309.31, -6633.99, -2180.05, 244.14 },
	{ "Flame Crest to Morgan's Vigil", 0, -7504.03, -2187.54, 165.53, -8364.61, -2738.35, 185.46 },
	{ "Thelsamar to Menethil Harbor", 0, -5421.91, -2930.01, 347.25, -3792.26, -783.29, 9.06 },
	{ "Astranaar to Splintertree Post", 1, 2827.34, -289.24, 107.16, 2302.39, -2524.55, 104.4 },
	{ "Marshal's Refuge to Thalanaar", 1, -6113.82, -1142.7, -187.63, -4491.88, -775.89, -39.52 },
	{ "Everlook to Summit of Eternity", 1, 6799.24, -4742.44, 701.5, 5283.19, -3306.7, 1658.93 },
	{ "Crossroads to Ratchet", 1, -441.8, -2596.08, 96.06, -894.59, -3773.01, 11.48 },
	{ "Crossroads to Camp Taurajo", 1, -441.8, -2596.08, 96.06, -2380.67, -1882.67, 95.85 },
	{ "Orgrimmar to Crossroads", 1, 1677.59, -4315.71, 61.17, -441.8, -2596.08, 96.06 },
	{ "Darkshire to Lakeshire", 0, -10515.5, -1261.65, 41.34, -9429.1, -2231.4, 68.65 },
	{ "Southshore to Tarren Mill", 0, -711.48, -515.48, 26.11, -0.06, -859.91, 58.83 },
	{ "Southshore to Refuge Pointe", 0, -711.48, -515.48, 26.11, -1240.53, -2515.11, 22.16 },
	{ "Refuge Pointe to Hammerfall", 0, -1240.53, -2515.11, 22.16, -916.29, -3496.89, 70.45 },
	{ "Aerie Peak to Revantusk Village", 0, 283.74, -2002.76, 194.74, -635.26, -4720.5, 5.38 },
	{ "The Sepulcher to Undercity", 0, 478.86, 1536.59, 131.32, 1568.62, 267.97, -43.1 },
	{ "Chillwind Camp to Light's Hope Chapel", 0, 931.32, -1430.11, 64.67, 2327.41, -5286.89, 81.78 },
	{ "Theramore to Brackenwall Village", 1, -3825.37, -4516.58, 10.44, -3147.39, -2842.18, 34.61 },
	{ "Astranaar to Zoram'gar Outpost", 1, 2827.34, -289.24, 107.16, 3374.71, 996.97, 5.19 },
	{ "Talonbranch Glade to Bloodvenom Post", 1, 6205.88, -1949.63, 571.29, 5068.4, -337.22, 367.41 },
	{ "Nijel's Point to Shadowprey Village", 1, 139.24, 1325.82, 193.5, -1767.64, 3263.89, 4.94 },
	{ "Sun Rock Retreat to Stonetalon Peak", 1, 966.57, 1040.32, 104.27, 2681.13, 1461.68, 232.88 },
	{ "Grom'gol to Booty Bay", 0, -12414.2, 146.29, 3.28, -14444.3, 509.62, 26.2 },
	{ "Nethergarde Keep to Stonard", 0, -11112.2, -3435.74, 79.09, -10457, -3279.25, 21.35 },
	{ "Lakeshire to Morgan's Vigil", 0, -9429.1, -2231.4, 68.65, -8364.61, -2738.35, 185.46 },
	{ "Splintertree Post to Talrendis Point", 1, 2302.39, -2524.55, 104.4, 2721.99, -3880.64, 100.87 },
	{ "Ironforge to Thorium Point", 0, -4821.78, -1155.44, 502.21, -6552.59, -1168.27, 309.31 },
	{ "Freewind Post to Thalanaar", 1, -5407.71, -2414.3, 90.32, -4491.88, -775.89, -39.52 },
	{ "Camp Mojache to Thalanaar", 1, -4419.86, 199.31, 25.06, -4491.88, -775.89, -39.52 },
	{ "Gadgetzan to Marshal's Refuge", 1, -7223.97, -3734.59, 8.39, -6113.82, -1142.7, -187.63 },
	{ "Cenarion Hold to Gadgetzan", 1, -6811.39, 836.74, 49.81, -7223.97, -3734.59, 8.39 },
	{ "Moonglade to Talonbranch Glade", 1, 7458.45, -2487.21, 462.33, 6205.88, -1949.63, 571.29 },
	{ "Stormwind to Darkshire", 0, -8832.77, 478.623, 109.616, -10515.5, -1261.65, 41.34 },
	{ "Stormwind gate to Sentinel Hill", 0, -9100, 390, nil, -10628.9, 1036.68, nil },
	{ "the Loch road", 0, -5424, -2929, nil, -4750, -3500, nil },
	{ "Auberdine south", 1, 6402, 490, nil, 4600, 390, nil },
	{ "Auberdine north-east", 1, 6402, 490, nil, 7300, -750, nil },
	{ "Goldshire to Westfall", 0, -9464, 62, nil, -10629, 1037, nil },
	{ "Crossroads to Ratchet, on foot", 1, -440, -2650, nil, -950, -3700, nil },
	{ "Kharanos to Ironforge gate", 0, -5600, -480, nil, -5050, -780, nil },
	{ "Ironforge gate to Menethil", 0, -5050, -780, nil, -3750, -830, nil },
	{ "Auberdine long pier", 1, 6420, 545, nil, 6419.9, 823.9, nil },
	{ "Auberdine far pier", 1, 6420, 545, nil, 6539.3, 935.3, nil },
	{ "Menethil south pier", 0, -3750, -750, nil, -3896.5, -593, nil },
	{ "Theramore pier", 1, -3800, -4520, nil, -4008, -4732.3, nil },
}

local function floorKind(st, x, y, z)
	local Grid = ns.PathGrid
	local k, cell = Grid.locate(st, x, y)
	local val = k and Grid.grid(st, k)
	if not val then return nil end
	local found
	local heights, at = st.z[k], st.at[k]
	local node = cell
	while node do
		if val[node + 1] and val[node + 1] > 0 and math.abs(heights[node + 1] - z) <= 3 then
			if val[node + 1] == 1 then return "dry" end
			found = "wet"
		end
		node = node == cell and at[-(cell + 1)] or node + 1
		if node and at[node + 1] ~= cell then node = nil end
	end
	if found then return found end
	-- the line lies on the real floors where it was drawn over the ground, and a cell here has one height for 8 yards, in
	-- steps of 2: as in middle_spec it may be 4 yards out, as under the arch of the bridge at Lakeshire
	local h, known = Navi.Terrain.Floor(st.map, x, y, z, 4)
	-- where a floor may be missing from the models, nothing is known against the line
	return h and (not known or math.abs(h - z) <= 4) and "dry" or nil
end

-- yards of the line over water, and at heights the maps have no floor at
local function ground(map, points)
	local st = ns.PathGrid.State(map)
	local wet, off = 0, 0
	for i = 2, #points do
		local a, b = points[i - 1], points[i]
		local za, zb = a.z or a.ground, b.z or b.ground
		local length = math.sqrt((b.x - a.x) ^ 2 + (b.y - a.y) ^ 2)
		local n = math.max(1, math.ceil(length / 2))
		for s = 1, n do
			local t = (s - 0.5) / n
			if za and zb and not (a.jump or a.depth) then
				local kind = floorKind(st, a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t, za + (zb - za) * t)
				if kind == "wet" then wet = wet + length / n elseif not kind then off = off + length / n end
			end
		end
	end
	return wet, off
end

-- The height of the dry floor within 3 yards of z, or nil and whether what lies there is water or a drop.
local function surface(st, x, y, z)
	local k, cell = ns.PathGrid.locate(st, x, y)
	local val = k and ns.PathGrid.grid(st, k)
	if not val then return nil, false end
	local heights, at, node = st.z[k], st.at[k], cell
	local best, drop
	while node do
		local h = heights[node + 1]
		if val[node + 1] == 1 and math.abs(h - z) <= 3 then
			if not best or math.abs(h - z) < math.abs(best - z) then best = h end
		elseif val[node + 1] == 2 or val[node + 1] == 1 and h < z then
			drop = true
		end
		node = node == cell and at[-(cell + 1)] or node + 1
		if node and at[node + 1] ~= cell then node = nil end
	end
	return best, drop
end

-- yards from (x, y) along (nx, ny) to water or a drop, or nil when something else ends the floor or nothing within 34 does
local function toEdge(st, x, y, z, nx, ny)
	for d = 0.25, 34, 0.25 do
		local h, drop = surface(st, x + nx * d, y + ny * d, z)
		if not h then return drop and d or nil end
		z = h
	end
end

-- the same on a real deck, from the game's models, which the walking map has only by cells of 8 yards
local function realEdge(st, x, y, z, nx, ny)
	for d = 0.5, 34, 0.5 do
		local h, _, own = Navi.Terrain.Floor(st.map, x + nx * d, y + ny * d, z, 1)
		if not own or z - h > 1 then return d - 0.25 end
		z = h
	end
end

-- yards of the line within 6 yards of the edge of a bridge or pier, and not near its middle
local function edge(map, points)
	local st = ns.PathGrid.State(map)
	local yards = 0
	for i = 2, #points do
		local a, b = points[i - 1], points[i]
		local za, zb = a.z or a.ground, b.z or b.ground
		local dx, dy = b.x - a.x, b.y - a.y
		local length = math.sqrt(dx * dx + dy * dy)
		if za and zb and length > 0.1 and not (a.jump or a.depth) then
			local n = math.ceil(length / 2)
			for s = 1, n do
				local t = (s - 0.5) / n
				local x, y = a.x + dx * t, a.y + dy * t
				local z = za + (zb - za) * t
				local h, _, own = Navi.Terrain.Floor(map, x, y, z, 2.5)
				local reach = own and realEdge or toEdge
				if not own then h = surface(st, x, y, z) end
				local left = h and reach(st, x, y, h, -dy / length, dx / length)
				local right = left and reach(st, x, y, h, dy / length, -dx / length)
				if right and left + right <= 34 and math.min(left, right) < math.min(6, (left + right) / 2 - 1) then
					yards = yards + length / n
				end
			end
		end
	end
	return yards
end

-- over: degrees a joint of the centred line may have, 2 more than a rounded one: it is joined where the two lines meet
local function shape(points, over)
	local turn, zigzags, joints, yards, last, before = 0, 0, 0, 0, 0, nil
	for i = 2, #points do
		local dx, dy = points[i].x - points[i - 1].x, points[i].y - points[i - 1].y
		local length = math.sqrt(dx * dx + dy * dy)
		if length > 0.1 then
			yards = yards + length
			local heading = math.atan2(dy, dx)
			if before then
				local bend = math.deg((heading - before + math.pi) % (2 * math.pi) - math.pi)
				turn = turn + math.abs(bend)
				if math.abs(bend) > (over or 25.01) then joints = joints + 1 end
				if bend * last < 0 and math.abs(bend) > 20 and math.abs(last) > 20 then zigzags = zigzags + 1 end
				last = bend
			end
			before = heading
		end
	end
	return { turn = turn, zigzags = zigzags, joints = joints, yards = yards }
end

local function walk(w, roads, way)
	ns.db.followRoads = roads
	if way ~= "full" then ns.Path.centring = false end
	if way == "found" then ns.PathGrid.roadTolerance, ns.Path.rounding = 0, false end
	local from = { map = w[2], x = w[3], y = w[4], z = w[5] }
	local to = { map = w[2], x = w[6], y = w[7], z = w[8] }
	local points, why = ns.Path.FindSync(w[2], from, to, nil, ns.Hazards.Profile(from, to))
	ns.PathGrid.roadTolerance, ns.Path.rounding, ns.Path.centring = nil, nil, nil
	assert(points, w[1] .. ": " .. tostring(why))
	return points
end

local cases = 0
for i, w in ipairs(WALKS) do
	if i % 2 == half then
		for _, roads in ipairs({ true, false }) do
			local name = w[1] .. (roads and ", roads on" or ", roads off")
			local found, plain, full = walk(w, roads, "found"), walk(w, roads, "uncentred"), walk(w, roads, "full")
			local a, b = shape(plain), shape(full, 27)
			local wet0, off0 = ground(w[2], found)
			local wet1, off1 = ground(w[2], full)
			local wet2, off2 = ground(w[2], plain)
			cases = cases + 1
			if os.getenv("SWEEP") then
				print(("sweep: %-44s %5.0f yd turn %5.0f/%5.0f zig %3d/%3d joints %3d/%3d wet %3.0f/%3.0f/%3.0f off %3.0f/%3.0f/%3.0f")
					:format(name, b.yards, a.turn, b.turn, a.zigzags, b.zigzags, a.joints, b.joints, wet0, wet2, wet1, off0, off2, off1))
			end
			-- Only a line taken at least 8 yards off an edge may turn more, a degree for each of those yards, or have a
			-- sharp joint more where a turn back and forth went for it.
			local more = b.turn > a.turn + 1 or b.joints > a.joints
			-- off an edge, or, as the engine has it, over 2 yards nearer the middle of a real deck
			local st = ns.PathGrid.State(w[2])
			local gain = more and math.max(edge(w[2], plain) - edge(w[2], full), ns.Climb.Aside(st, plain) - ns.Climb.Aside(st, full)) or 0
			local leaves = gain >= 8
			if more and os.getenv("SWEEP") then
				print(("sweep: %-44s turns %.1f deg more, %d joints more, %.0f yd off an edge"):format(name, b.turn - a.turn,
					b.joints - a.joints, gain))
			end
			expect(b.turn <= a.turn + (leaves and gain or 0) + 1, ("%s: centring turns more, %.0f against %.0f deg, for %.0f yd off an edge")
				:format(name, b.turn, a.turn, gain))
			expect(b.zigzags <= a.zigzags, ("%s: centring zigzags more, %d against %d"):format(name, b.zigzags, a.zigzags))
			expect(b.joints <= a.joints + (leaves and a.zigzags - b.zigzags or 0),
				("%s: centring kinks more, %d against %d, for %.0f yd off an edge"):format(name, b.joints, a.joints, gain))
			expect(wet1 <= wet0 + 4, ("%s: %.0f yd in water, %.0f as found"):format(name, wet1, wet0))
			expect(off1 <= off0 + 4, ("%s: %.0f yd off the floor, %.0f as found"):format(name, off1, off0))
		end
	end
end
assert(#Engine.errors == 0, Engine.errors[1])
print(("sweep: %d walks checked"):format(cases))

os.exit(failures == 0 and 0 or 1)

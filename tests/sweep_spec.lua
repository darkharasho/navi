-- Where the ground line is drawn beside its route: the softer corners, and the sweep over from the player. First on
-- flat, empty ground seen from above, then on walks through real places with walls. Run with: luajit tests/sweep_spec.lua
local abs, max, min, sqrt, ceil = math.abs, math.max, math.min, math.sqrt, math.ceil

local failures = 0
local function test(name, fn)
	local ok, err = pcall(fn)
	if ok then
		print("ok   " .. name)
	else
		failures = failures + 1
		print("FAIL " .. name .. "\n     " .. tostring(err))
	end
end

local X, Y = -9000, 100
local HEDGE = { { -10, -2 }, { 0, -2 }, { 12, -5 }, { 24, 1 }, { 60, 1 }, { 120, 1 } } -- a sharp corner just ahead
local KINKS = { { -10, -2 }, { 0, -2 }, { 12, -5 }, { 24, 1 }, { 40, 1 }, { 50, 10 }, { 60, 10 }, { 75, 4 }, { 140, 4 } }

local function route(list)
	local points = {}
	for i, p in ipairs(list) do points[i] = { map = 0, x = X + p[1], y = Y + p[2] } end
	return points
end

-- what is drawn, as places along its middle, each { yards north, yards west } of the start
local function flat(curve, softness, pull)
	local client = dofile("tests/client.lua")
	local ns = client.load("Navi/Camera.lua")
	client.load("Navi/Extras.lua")
	client.load("Navi/Sweep.lua")
	client.load("Navi/Line.lua")
	ns.Sweep.Length(curve or 36)
	ns.Sweep.Softness(softness or 8)
	ns.Sweep.Pull((pull or 35) / 100)
	local seen = {}
	ns.Camera.Body = function() return 0, 0 end
	ns.Camera.View = function(x, y) seen[#seen + 1] = { x - X, y - Y } return 0, 0, 0 end
	local w = { Line = ns.Line, Sweep = ns.Sweep, now = 0 }
	function w.draw(north, west)
		for i = #seen, 1, -1 do seen[i] = nil end
		w.now = w.now + 1 / 60
		ns.Line.Draw(X + north, Y + west, 0, w.now)
		local middle = {}
		for i = 1, #seen, 2 do middle[#middle + 1] = seen[i] end -- each section is its middle, then a yard to its left
		return middle
	end
	return w
end

local function turning(line, yards)
	local all, most, gone, was = 0, 0, 0, nil
	for i = 2, #line do
		local dx, dy = line[i][1] - line[i - 1][1], line[i][2] - line[i - 1][2]
		local d = sqrt(dx * dx + dy * dy)
		if d > 0.2 then
			local at = math.atan2(dy, dx)
			if was then
				local bend = abs((at - was + math.pi) % (2 * math.pi) - math.pi)
				all, most = all + bend, max(most, bend)
			end
			was, gone = at, gone + d
			if gone > yards then break end
		end
	end
	return math.deg(all), math.deg(most)
end

-- the most a line lies from another over 2 to 40 yards along it
local function moved(from, to)
	local worst, gone = 0, 0
	for i = 2, #from do
		local a = from[i]
		gone = gone + sqrt((a[1] - from[i - 1][1]) ^ 2 + (a[2] - from[i - 1][2]) ^ 2)
		if gone > 40 then break end
		if gone > 2 then
			local best = 1e9
			for k = 2, min(#to, 70) do
				local b, c = to[k - 1], to[k]
				local dx, dy = c[1] - b[1], c[2] - b[2]
				local span = dx * dx + dy * dy
				local t = span > 0 and max(0, min(1, ((a[1] - b[1]) * dx + (a[2] - b[2]) * dy) / span)) or 0
				best = min(best, (b[1] + dx * t - a[1]) ^ 2 + (b[2] + dy * t - a[2]) ^ 2)
			end
			worst = max(worst, sqrt(best))
		end
	end
	return worst
end

local function off(p, list)
	local best = 1e9
	for i = 2, #list do
		local a, b = list[i - 1], list[i]
		local dx, dy = b[1] - a[1], b[2] - a[2]
		local t = max(0, min(1, ((p[1] - a[1]) * dx + (p[2] - a[2]) * dy) / (dx * dx + dy * dy)))
		best = min(best, sqrt((a[1] + dx * t - p[1]) ^ 2 + (a[2] + dy * t - p[2]) ^ 2))
	end
	return best
end

test("a sharp corner by a hedge just ahead: no corner in what is drawn", function()
	for _, pull in ipairs({ 35, 100 }) do
		-- as the route has it, and as it is planned anew from where the player stands just before it
		for _, list in ipairs({ HEDGE, { { 0, 0 }, { 6, -3 }, { 18, 3 }, { 60, 3 }, { 120, 3 } } }) do
			local w = flat(36, 8, pull)
			w.Line.SetPath(route(list), 1)
			local all, most = turning(w.draw(0, 0), 36)
			print(string.format("     turns %.0f degrees in all, %.1f at most from yard to yard", all, most))
			assert(most < 10 and all < 90, "turns " .. all .. ", at once " .. most)
		end
	end
end)

test("it moves smoothly as the player walks past kinks, at every setting", function()
	for _, set in ipairs({ { 36, 8, 35 }, { 36, 8, 100 }, { 80, 20, 100 }, { 80, 0, 100 }, { 4, 20, 100 }, { 4, 0, 0 } }) do
		local worst = 0
		for _, side in ipairs({ 0, 3, -4 }) do
			local w = flat(unpack(set))
			w.Line.SetPath(route(KINKS), 1)
			local before = w.draw(0, side)
			for frame = 1, 685 do
				local line = w.draw(frame * 7 / 60, side)
				worst = max(worst, moved(before, line))
				before = line
			end
		end
		print(string.format("     curve %d, softness %d, pull %d: at most %.2f yd a frame", set[1], set[2], set[3], worst))
		assert(worst < 0.5, "a jump of " .. worst .. " yd")
	end
end)

test("softness: none leaves the route as it is, more goes further from it and never past its bound", function()
	local least = -1
	for _, softness in ipairs({ 0, 1, 4, 8, 20 }) do
		local w = flat(36, softness, 0)
		w.Line.SetPath(route(KINKS), 1)
		local most = 0
		for _ = 1, 30 do
			for _, p in ipairs(w.draw(0, -2)) do most = max(most, off(p, KINKS)) end
		end
		print(string.format("     softness %d: at most %.2f yd from the route", softness, most))
		assert(softness > 0 or most < 1e-6, "off the route by " .. most)
		assert(most >= least and most <= max(1.5, softness * 0.375) + 0.01, "off the route by " .. most)
		least = most
	end
end)

test("pull: so much of the way over to the player, and none at 0", function()
	for _, pull in ipairs({ 0, 35, 100 }) do
		local w = flat(36, 8, pull)
		w.Line.SetPath(route({ { -50, 0 }, { 300, 0 } }), 1)
		local line = w.draw(0, 6)
		assert(abs(line[1][2] - 6 * pull / 100) < 0.05, pull .. "%: begins at " .. line[1][2])
		for i = 2, #line do assert(line[i][2] <= line[i - 1][2] + 1e-9 and line[i][2] >= -1e-9, "not straight over to the line") end
		assert(abs(line[45][2]) < 1e-6, "not on the line 45 yd on: " .. line[45][2])
	end
end)

test("the sweep is as long as it is set to", function()
	for _, curve in ipairs({ 20, 36, 80 }) do
		local w = flat(curve, 8, 100)
		w.Line.SetPath(route({ { -50, 0 }, { 300, 0 } }), 1)
		local back
		for _, p in ipairs(w.draw(0, 4)) do
			if p[2] < 1e-4 then back = p[1] break end
		end
		assert(back and abs(back - curve) <= 1.6, curve .. " yd: back on the line at " .. tostring(back))
	end
end)

test("where the route doubles back it keeps to the way out", function()
	local w = flat(36, 8, 100)
	w.Line.SetPath(route({ { 0, 0 }, { 60, 0 }, { 60, 12 }, { 0, 12 } }), 1)
	local far = 0
	for _, p in ipairs(w.draw(38, -2)) do far = max(far, p[1]) end
	assert(far > 56, "turns back at " .. far)
end)

test("dragging the sliders while walking: no error, and nothing allocated once it is let go", function()
	local w = flat()
	w.Line.SetPath(route(KINKS), 1)
	for frame = 1, 420 do
		w.Sweep.Softness(frame % 21)
		w.Sweep.Length(4 + frame * 2 % 78)
		w.Sweep.Pull(frame * 5 % 105 / 100)
		for _, p in ipairs(w.draw(frame * 7 / 60, 2)) do
			assert(p[1] == p[1] and p[2] == p[2] and abs(p[1]) < 200 and abs(p[2]) < 50, "nowhere at frame " .. frame)
		end
	end
	for _, softness in ipairs({ 0, 20 }) do
		w.Sweep.Softness(softness)
		for _ = 1, 60 do w.draw(49, 2) end
		jit.off()
		jit.flush()
		-- only the sweep itself: what looks on here makes tables of its own
		local path
		local lay, place = w.Sweep.Lay, w.Sweep.Place
		local said
		w.Sweep.Lay = function(p, ...) path, said = p, { ... } return lay(p, ...) end
		w.draw(49, 2)
		w.Sweep.Lay = lay
		collectgarbage()
		collectgarbage("stop")
		local before = collectgarbage("count")
		for i = 1, 1000 do
			w.Sweep.Soften(path, 0, said[4])
			lay(path, said[1], said[2], said[3], said[4], said[5], said[6], said[7] + i / 60)
			for k = said[4], said[4] + 40 do place(path, k, 0.5) end
		end
		local grown = collectgarbage("count") - before
		collectgarbage("restart")
		jit.on()
		assert(grown < 2, grown .. " KB over 1000 frames, softness " .. softness)
	end
end)

---------------------------------------------------------------- real places
local client = dofile("tests/client.lua")
local Navi = client.login()
client.useZones(NaviPathData.ns.Zones)
assert(Navi.Engine.LoadMaps())
local Terrain, Walls, Line, Sweep, Engine = Navi.Terrain, Navi.Walls, Navi.Line, Navi.Sweep, Navi.Engine
local seen = {}
Navi.Camera.Body = function() return 0, 0 end

-- the walls, and the steps too high to walk, on the first `yards` of a line
local function crossings(line, yards)
	local walls, gone, x, y, h = 0, 0, nil, nil, nil
	for i = 2, #line do
		local a, b = line[i - 1], line[i]
		local d = sqrt((b[1] - a[1]) ^ 2 + (b[2] - a[2]) ^ 2)
		if gone > yards then break end
		local n = max(1, ceil(d / 0.5))
		for k = 1, n do
			local t = k / n
			local x2, y2, z2 = a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t, a[3] + (b[3] - a[3]) * t
			local h2 = Terrain.Floor(client.player.map, x2, y2, z2, 0.8) or z2
			if x and d > 0 and Walls.Between(client.player.map, x, y, h, x2, y2, h2) then walls = walls + 1 end
			x, y, h, gone = x2, y2, h2, gone + d / n
		end
	end
	return walls
end

-- Walks a planned way, swaying up to 3 yd to its sides where one can: the frames in which what is drawn goes through a
-- wall the route does not, and the most it moves in one. from and to are yards along it.
local function sway(map, from, to, first, last)
	local p = client.player
	p.map, p.x, p.y = map, from[1], from[2]
	client.step(5)
	Engine.StandOn({ map = map, x = from[1], y = from[2], z = from[3] })
	Engine.Go({ map = map, x = to[1], y = to[2], z = to[3] })
	local points
	for frame = 1, 7200 do
		client.step(1)
		local plan = Engine.Plan()
		if frame > 120 and plan and not plan.provisional and not Engine.Status() then
			for _, leg in ipairs(plan.legs) do if leg.mode == "walk" then points = leg.walkPoints break end end
			break
		end
	end
	Engine.Clear()
	client.step(2)
	assert(points, "no walk")
	local dense = {} -- the route at every tenth of a yard
	for i = 2, #points do
		local a, b = points[i - 1], points[i]
		local d = sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2)
		local n = max(1, ceil(d / 0.1))
		for k = 1, n do
			local t = k / n
			dense[#dense + 1] = { a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t, a.z + (b.z - a.z) * t,
				dx = (b.x - a.x) / max(d, 1e-6), dy = (b.y - a.y) / max(d, 1e-6) }
		end
	end
	local view = Navi.Camera.View
	Navi.Camera.View = function(x, y, z) seen[#seen + 1] = { x, y, z } return 0, 0, 0 end
	Line.SetPath()
	Line.SetPath(points, {})
	local through, worst, frames, aside, before, px, py, hopped = 0, 0, 0, 0, nil, nil, nil, 0
	local s = first * 10 + 1
	while s < min(#dense - 20, last * 10) do
		frames = frames + 1
		s = s + (frames % 6 == 0 and 2 or 1)
		local c = dense[s]
		local aim = aside + max(-2 / 60, min(2 / 60, 3 * math.sin(s / 10 * 2 * math.pi / 45) - aside))
		local x, y = c[1] - c.dy * aim, c[2] + c.dx * aim
		local h, h2 = Terrain.Floor(map, c[1], c[2], c[3], 0.8), Terrain.Floor(map, x, y, c[3], 0.8)
		if not h or not h2 or abs(h - h2) > 2.5 or abs(aim) > 0.3 and crossings({ { c[1], c[2], h }, { x, y, h2 } }, 9) > 0 then
			aim = aside * 0.95
			x, y = c[1] - c.dy * aim, c[2] + c.dx * aim
		end
		aside = aim
		-- at a corner of the route the sway swings about with it: a hop nobody makes, and nothing to judge the line by
		hopped = px and sqrt((x - px) ^ 2 + (y - py) ^ 2) > 0.4 and 6 or hopped - 1
		p.x, p.y, px, py = x, y, x, y
		client.step(1)
		for i = #seen, 1, -1 do seen[i] = nil end
		Line.Draw(x, y, Engine.Feet(map, x, y), GetTime())
		local line = {}
		for i = 1, #seen, 2 do line[#line + 1] = { seen[i][1], seen[i][2], seen[i][3] + Line.feet } end
		if #line > 4 and frames > 60 then
			if hopped <= 0 then
				if frames % 2 == 0 then
					local walls = crossings(line, 40)
					if walls > 0 then
						local own = {}
						for i = s, min(#dense, s + 480), 5 do own[#own + 1] = dense[i] end
						if walls > crossings(own, 48) then through = through + 1 end
					end
				end
				if before then worst = max(worst, moved(before, line)) end
			end
			before = line
		end
	end
	Navi.Camera.View = view
	return through, worst, frames
end

-- the yards of each where the line went through a wall or jumped while this was made
local WALKS = {
	{ "Stormwind", 0, { -8832, 614, 94 }, { -8817, 357, 101 }, 340, 440 },
	{ "Stormwind's canals", 0, { -8500, 525, 98 }, { -8620, 780, 96 }, 120, 210 },
	{ "the Undercity", 0, { 1600, 240, -62 }, { 1640, 420, -62 }, 40, 110 },
	{ "Ironforge", 0, { -4840, -1140, 502 }, { -4700, -960, 502 }, 0, 80 },
	{ "Timbermaw Hold", 1, { 6800, -2200 }, { 7200, -2350 }, 440, 520 },
}
for _, set in ipairs({ { 36, 8, 35 }, { 36, 8, 100 }, { 80, 20, 100 }, { 4, 0, 100 } }) do
	test(string.format("curve %d, softness %d, pull %d: through no wall, and no jump, on walks in towns and caves", unpack(set)), function()
		Sweep.Length(set[1])
		Sweep.Softness(set[2])
		Sweep.Pull(set[3] / 100)
		local bad = {}
		for _, w in ipairs(WALKS) do
			local through, worst, frames = sway(w[2], w[3], w[4], w[5], w[6])
			print(string.format("     %s: %d frames, %d through a wall, moves %.2f yd at most", w[1], frames, through, worst))
			if through > 0 or worst > 0.55 then bad[#bad + 1] = w[1] end
		end
		assert(#bad == 0, table.concat(bad, ", "))
	end)
end

os.exit(failures == 0 and 0 or 1)

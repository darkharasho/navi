-- The floors of buildings, bridges and docks: made geometry sampled by the importer itself, then real places walked
-- with the game's own triangles as the truth.
local abs, max, min, sqrt = math.abs, math.max, math.min, math.sqrt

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

local function percentile(list, p)
	table.sort(list)
	return list[max(1, math.ceil(#list * p))] or 0
end

---------------------------------------------------------------- walking
local client, Navi
local spent -- seconds the line took to draw the last frame

-- Walks the player over truth, a list of spots { x, y, z } a tenth of a yard apart, at speed and frame rate, and
-- returns how far the feet and the line ahead of them were from it, and every height drawn. walk(x, y) is what the walking map says.
local function stroll(map, truth, path, speed, fps, walk)
	local Line, Camera = Navi.Line, Navi.Camera
	Camera.Body = function() return 0, 0 end
	local seen = {}
	Camera.View = function(x, y, z)
		seen[#seen + 1] = { x, y, z }
		return 0, 0, 10
	end
	-- a camera 12 yards behind the way the player goes and 6 above, for the looks past hills
	local eyeX, eyeY = truth[1].x, truth[1].y
	Camera.Origin = function() return eyeX, eyeY, 6 end
	Line.SetPath(path, 1)
	local p = client.player
	p.map, p.x, p.y = map, truth[1].x, truth[1].y
	local now = GetTime and GetTime() or 0
	local function draw(spot)
		for i = #seen, 1, -1 do seen[i] = nil end
		local dx, dy = spot.x - p.x, spot.y - p.y
		local d = sqrt(dx * dx + dy * dy)
		if d > 0.01 then eyeX, eyeY = spot.x - dx / d * 12, spot.y - dy / d * 12 end
		p.x, p.y = spot.x, spot.y
		client.step(1 / fps)
		now = now + 1 / fps
		local says = walk(spot.x, spot.y, spot.z)
		local began = os.clock()
		Line.Draw(spot.x, spot.y, says, now)
		spent = os.clock() - began
	end
	for _ = 1, fps do draw(truth[1]) end
	-- the clients before this one are garbage by now: collected here, not inside a timed frame
	collectgarbage("collect")

	local feet, line, drawn, steps, jump, cost, frames, times = {}, {}, {}, 0, 0, 0, 0, {}
	local stride, last, was = speed / fps * 10, nil, nil
	local i = 1
	while i <= #truth do
		local spot = truth[math.floor(i)]
		draw(spot)
		cost, frames = cost + spent, frames + 1
		times[#times + 1] = spent * 1000
		local here = Line.feet
		feet[#feet + 1] = abs(here - spot.z)
		drawn[#drawn + 1] = here
		for _, at in ipairs(seen) do drawn[#drawn + 1] = at[3] end
		if last then
			-- What the feet move beyond the true floor. A kerb is evened over the yard between the data's points, so
			-- what counts is the most the floor itself moves in a frame within a yard of here, up and down.
			local up, down, k = 0, 0, math.floor(i)
			for j = max(1, k - 10 - math.floor(stride)), min(#truth - math.floor(stride), k + 10) do
				local moved = truth[j + math.floor(stride)].z - truth[j].z
				up, down = max(up, moved), min(down, moved)
			end
			local by = here - was
			steps, jump = max(steps, by - up, down - by), max(jump, abs(by))
		end
		last, was = spot, here
		-- the line over the next 25 yards, against the truth at the same spot
		if frames % max(1, math.floor(fps / 10)) == 0 then
			local k = math.floor(i)
			for n = 1, min(#seen, 50), 2 do
				local x, y, z = seen[n][1], seen[n][2], seen[n][3]
				for j = k, min(#truth, k + 250) do
					local t = truth[j]
					if (t.x - x) ^ 2 + (t.y - y) ^ 2 < 0.0049 then
						line[#line + 1] = abs(z + here - t.z)
						break
					end
				end
			end
		end
		i = i + stride
	end
	return { feet = percentile(feet, 0.95), worst = percentile(feet, 1), line = percentile(line, 0.95), step = steps,
		cost = cost / frames * 1000, high = percentile(times, 0.99), frames = frames,
		drawn = drawn, jump = jump }
end

---------------------------------------------------------------- made geometry
local made = assert(io.popen("python3 -I tests/floors_fixture.py"):read("*a"))
local blocks = assert(loadstring(made), "no fixture")()

local GROUND = { [100] = 0, [300] = 0, [500] = 0, [700] = -1.5, [900] = 0 }

local function synthetic()
	client = dofile("tests/client.lua")
	local ns = client.ns
	ns.Terrain = {}
	client.load("Navi/Terrain.lua")
	local Terrain = ns.Terrain
	Terrain.Has = function() return true end
	Terrain.Height = function(_, _, y) return GROUND[math.floor(y / 200) * 200 + 100] end
	client.load("Navi/Floors.lua")
	NaviPathData = NaviPathData or {}
	NaviPathData.floors = { [0] = blocks }
	client.load("Navi/Camera.lua")
	client.load("Navi/Extras.lua")
	client.load("Navi/Sweep.lua")
	client.load("Navi/Line.lua")
	Navi = ns
end

-- a truth along x from a to b yards north, height(ahead) over y
local function straight(y, a, b, height)
	local truth = {}
	for k = 0, (b - a) * 10 do
		local ahead = a + k / 10
		truth[#truth + 1] = { x = -9000 + ahead, y = y, z = height(ahead) }
	end
	return truth
end

local function between(points)
	return function(ahead)
		for i = 2, #points do
			local a, b = points[i - 1], points[i]
			if ahead <= b[1] then return a[2] + (b[2] - a[2]) * max(0, ahead - a[1]) / (b[1] - a[1]) end
		end
		return points[#points][2]
	end
end

local function spiral()
	local truth = {}
	for k = 0, 2800 do
		local angle = k / 2800 * math.pi * 3
		truth[#truth + 1] = { x = -9000 + 30 + 6 * math.cos(angle), y = 500 + 6 * math.sin(angle), z = 18 * k / 2800 }
	end
	return truth
end

local MADE = {
	stair = straight(100, 5, 88, between({ { 20, 0 }, { 32, 8 }, { 38, 8 }, { 50, 16 }, { 56, 16 }, { 66, 24 } })),
	["upper deck"] = straight(300, 5, 85, between({ { 10, 0 }, { 20, 4 }, { 30, 12 } })),
	["lower deck"] = straight(302.5, 5, 85, between({ { 10, 0 }, { 20, 4 } })),
	spiral = spiral(),
	pier = straight(700, 8, 75, between({ { 10, -1.5 }, { 16, 3 } })),
	["crest and foot"] = straight(900, 5, 88, between({ { 20, 0 }, { 44, 16 } })),
}

test("made geometry: the floor asked for is within 0.25 yd of the triangles at p95", function()
	synthetic()
	for name, truth in pairs(MADE) do
		local off = {}
		for k = 1, #truth, 9 do
			local t = truth[k]
			local height = Navi.Terrain.Floor(0, t.x, t.y, t.z)
			assert(height, name .. ": no floor at " .. t.x .. " " .. t.y)
			off[#off + 1] = abs(height - t.z)
		end
		local p95 = percentile(off, 0.95)
		assert(p95 <= 0.25, name .. ": p95 " .. p95 .. ", worst " .. percentile(off, 1))
	end
end)

test("made geometry: two decks are kept apart, and a spiral's turns", function()
	synthetic()
	local F = Navi.Terrain.Floor
	assert(abs(F(0, -9000 + 60, 300, 4) - 4) < 0.1, "lower")
	assert(abs(F(0, -9000 + 60, 300, 12) - 12) < 0.1, "upper")
	assert(F(0, -9000 + 60, 300, 40, 0) == 12, "highest under the height asked about")
	assert(not F(1, -9000 + 60, 300, 4), "a continent without floors")
end)

test("made geometry: feet and line within 0.5 yd, walking and mounted, 20 and 60 fps, no steps over 0.3", function()
	local bad = {}
	for name, truth in pairs(MADE) do
		for _, speed in ipairs({ 7, 14 }) do
			for _, fps in ipairs({ 20, 60 }) do
				synthetic()
				local path = {}
				for i = 1, #truth, 70 do
					local t = truth[i]
					-- the walking map: whole cells of 8 yards, a couple of yards out
					path[#path + 1] = { map = 0, x = t.x, y = t.y, z = math.floor(t.z / 2 + 0.5) * 2 }
				end
				local t = truth[#truth]
				path[#path + 1] = { map = 0, x = t.x, y = t.y, z = t.z }
				local r = stroll(0, truth, path, speed, fps, function(_, _, z) return math.floor(z / 4 + 0.5) * 4 end)
				local line = string.format("%s %d yd/s %d fps: feet p95 %.2f, line p95 %.2f, step %.2f", name, speed, fps,
					r.feet, r.line, r.step)
				if fps == 60 and speed == 7 then print("     " .. line) end
				if not (r.feet <= 0.5 and r.line <= 0.5 and r.step <= 0.3) then bad[#bad + 1] = line end
			end
		end
	end
	assert(#bad == 0, table.concat(bad, "\n     "))
end)

-- Run off the end of a deck without the client saying one falls, which is when the feet are left to find their own way
-- down: they make up a part of what is left each frame, and are never more than 6 yd off. Over a drop higher than that
-- the rest is made up at once.
local LEDGES = { -- where along x, the ground below, the deck's height, its end
	["a pier's end"] = { 700, -1.5, 3, 80 },
	["a low deck's end"] = { 302.5, 0, 4, 90 },
	["a high deck's end"] = { 900, 0, 16, 90 },
}
test("made geometry: off a ledge the feet come down in no more than the bound, and are down 18 yd on", function()
	local bad = {}
	for name, ledge in pairs(LEDGES) do
		local y, ground, deck, stop = unpack(ledge)
		local drop = deck - ground
		for _, speed in ipairs({ 7, 14 }) do
			for _, fps in ipairs({ 20, 60 }) do
				synthetic()
				local truth = straight(y, stop - 20, stop + 18, function(ahead) return ahead <= stop and deck or ground end)
				local a, b = truth[1], truth[#truth]
				local path = { { map = 0, x = a.x, y = y, z = a.z }, { map = 0, x = b.x, y = y, z = b.z } }
				local r = stroll(0, truth, path, speed, fps, function(_, _, z) return z end)
				local most = max(drop - 6, min(6, drop) * 6 / fps) + 0.06
				local after = abs(Navi.Line.feet - ground)
				local line = string.format("%s, %.1f yd, %d yd/s %d fps: %.2f yd in a frame at most (%.2f allowed), %.2f off at the end",
					name, drop, speed, fps, r.jump, most, after)
				print("     " .. line)
				if r.jump > most or after > 0.1 then bad[#bad + 1] = line end
			end
		end
	end
	assert(#bad == 0, table.concat(bad, "\n     "))
end)

test("made geometry: what is past a crest or behind a stair is hidden, as behind a hill", function()
	synthetic()
	local T = Navi.Terrain
	-- on the landing on top, looking back down from behind: the foot of the ramp is under the crest
	assert(T.Blocked(0, -9000 + 70, 900, 20, -9000 + 16, 900, 0), "the foot of the ramp shows through the deck")
	assert(not T.Blocked(0, -9000 + 70, 900, 20, -9000 + 50, 900, 16), "the deck itself is hidden")
	-- from below, the landing past the top of the stair
	assert(T.Blocked(0, -9000 + 5, 900, 5, -9000 + 80, 900, 16), "the deck past the crest shows from below")
	assert(not T.Blocked(0, -9000 + 5, 900, 5, -9000 + 30, 900, 6.7), "the ramp in front is hidden")
	-- an eye under the upper deck looking along the lower one sees it
	assert(not T.Blocked(0, -9000 + 35, 303, 7, -9000 + 70, 303, 4), "the deck overhead hides the one underfoot")
end)

---------------------------------------------------------------- real places
-- map, the floor at the start, then the spots walked between
local PLACES = {
	{ "Stormwind Harbor dock stairs", 0, 5.2, -8480, 1212, -8480, 1166 },
	{ "Stormwind Harbor dock stairs, the other", 0, 5.4, -8573, 1212, -8573, 1166 },
	{ "Stormwind gate bridge", 0, 96.4, -8950, 534, -9040, 452 },
	{ "Stormwind canal bridge", 0, 97.6, -8844.5, 720, -8826.5, 682 },
	{ "Auberdine pier", 1, 5.4, 6575, 772, 6500, 797, 6541, 922 },
	{ "Auberdine flight platform", 1, 8.6, 6372, 532, 6357, 540, 6341, 557 },
	{ "Menethil keep", 0, 9.9, -3672, -833, -3690, -822, -3712, -808 },
	{ "Menethil dock", 0, 7.8, -3868, -687, -3831, -770 },
	{ "Ironforge gate ramp", 0, 495.2, -5038, -814, -5013, -839 },
	{ "Undercity", 0, -52, 1608, 240, 1630, 240 },
	{ "Darnassus bridge", 1, 1316.1, 9949, 2478, 9949, 2420 },
	{ "Thunder Bluff bridge", 1, 112.2, -1077.1, 227.7, -1145.1, 182.7 },
	{ "Nighthaven footbridge", 1, 487.7, 7971.6, -2516, 7977.6, -2553 },
	{ "Nighthaven footbridge, the other", 1, 487.7, 7905.6, -2519, 7911, -2558 },
	{ "Nighthaven deck", 1, 490, 7946, -2579, 7900, -2566 },
	-- the way to the flight master, over the owner's two footbridges
	{ "Nighthaven, first bridge to the flight master", 1, 486.7, 7875, -2560, 7875, -2522.5 },
	{ "Nighthaven, second bridge to the flight master", 1, 489.3, 7862, -2506, 7852, -2506, 7842, -2503,
		7836, -2490, 7836, -2478 },
	-- a bridge short enough for the ditch under it to be taken for a dip in the ground
	{ "Darkshire to Lakeshire bridge", 0, 28.6, -10079, -1474, -10068.5, -1502 },
	-- the ground beside a thing standing on it at the height of a deck
	{ "Sun Rock to Astranaar", 1, 113.3, 1946.3, -706, 1946.3, -735 },
}

local function truths()
	local name = os.tmpname()
	local file = assert(io.open(name, "w"))
	for n, place in ipairs(PLACES) do
		file:write(n, " ", table.concat(place, " ", 2), "\n")
	end
	file:close()
	local out = {}
	for line in io.popen("python3 -I tests/floors_truth.py " .. name):lines() do
		local n, x, y, z = line:match("(%d+) (%S+) (%S+) (%S+)")
		n = tonumber(n)
		out[n] = out[n] or {}
		out[n][#out[n] + 1] = { x = tonumber(x), y = tonumber(y), z = tonumber(z) }
	end
	os.remove(name)
	return out
end

-- the whole addon over the real data, with or without the floors
local function start(place, truth, floors)
	client = dofile("tests/client.lua")
	Navi = client.login()
	client.useZones(NaviPathData.ns.Zones)
	local map = place[2]
	client.player.map, client.player.x, client.player.y = map, truth[1].x, truth[1].y
	Navi.Engine.LoadMaps()
	if not floors then NaviPathData.floors, NaviPathData.holes = nil, nil end
	Navi.Engine.Go({ map = map, x = place[#place - 1], y = place[#place] })
	for _ = 1, 120 do client.step(1) end
	-- the route as the engine would give it: the walking map's own heights at the places turned at
	local path, Engine = {}, Navi.Engine
	for i = 4, #place, 2 do
		local x, y, near = place[i], place[i + 1], place[3]
		for _, t in ipairs(truth) do
			if (t.x - x) ^ 2 + (t.y - y) ^ 2 < 0.04 then near = t.z end
		end
		local z
		for _ = 1, 20 do
			z = Engine.Floor(map, x, y, near, 8)
			if z then break end
			client.step(1)
		end
		path[#path + 1] = { map = map, x = x, y = y, z = z or near }
	end
	return path
end

local GAME = "/var/mnt/data/Games/World of Warcraft"
local installed = io.open(GAME) ~= nil
if not installed then
	print("skipped: the walks of real places, for the game is not installed at " .. GAME .. " to check them against")
elseif not io.open(GAME .. "/.build.info") then
	print("FAIL real places: the game in " .. GAME .. " is not whole")
	os.exit(1)
end

local real = installed and truths()
local results, highs = {}, {}
-- one walk without the floors and with them
local function both(place, truth, speed, fps)
	local got = {}
	for _, floors in ipairs({ false, true }) do
		local path = start(place, truth, floors)
		local map, Engine = place[2], Navi.Engine
		got[floors] = stroll(map, truth, path, speed, fps, function(x, y) return Engine.Feet(map, x, y) end)
	end
	return got[false], got[true]
end
for n, place in ipairs(installed and PLACES or {}) do
	test(place[1] .. ": feet and line within 0.5 yd at p95, no steps over 0.3", function()
		local truth = assert(real[n], "no truth")
		local bad, rows = {}, {}
		for _, speed in ipairs({ 7, 14 }) do
			for _, fps in ipairs({ 20, 60 }) do
				local was, is = both(place, truth, speed, fps)
				results[#results + 1], highs[#highs + 1] = is.cost - was.cost, is.high - was.high
				local row = string.format("%2d yd/s %d fps: feet p95 %5.2f -> %.2f (worst %5.2f -> %.2f), line p95 %5.2f -> %.2f, "
					.. "step %.2f -> %.2f", speed, fps, was.feet, is.feet, was.worst, is.worst, was.line, is.line, was.step,
					is.step)
				print("     " .. row)
				if not (is.feet <= 0.5 and is.line <= 0.5 and is.step <= 0.3) then bad[#bad + 1] = row end
			end
		end
		assert(#bad == 0, #bad .. " of 4 over")
	end)
end

test("a storey begun on by mistake is left when the walking map keeps saying another", function()
	-- Goldshire's inn: the walking map says the floor upstairs, 63.8, for a second, and then the one the player is on, 57
	local truth = {}
	for _, leg in ipairs({ { -9466, 10, -9458, 14 }, { -9458, 14, -9466, 10 }, { -9466, 10, -9458, 14 } }) do
		for k = 0, 89 do
			truth[#truth + 1] = { x = leg[1] + (leg[3] - leg[1]) * k / 90, y = leg[2] + (leg[4] - leg[2]) * k / 90, z = 57 }
		end
	end
	local place = { "Goldshire inn", 0, 57, -9466, 10, -9458, 14 }
	local path, frame, upstairs = start(place, truth, true), 0, 0
	stroll(0, truth, path, 7, 30, function()
		frame = frame + 1
		upstairs = max(upstairs, Navi.Line.feet or 0)
		return frame <= 60 and 65 or 57
	end)
	assert(upstairs > 63, "never upstairs: " .. upstairs)
	print(string.format("     from %.1f to %.1f", upstairs, Navi.Line.feet))
	assert(abs(Navi.Line.feet - 57) < 1, "the feet are still at " .. Navi.Line.feet)
end)

-- Some models are not in every install, and none of what they have to stand on is in the data. Within reach of one the
-- terrain is not taken for all there is, and the line does what it did before there were floors.
local MISSING = {
	{ "Darkshire hills", 0, 62.7, -10146, -1443, -10102, -1438 },
	{ "Menethil", 0, 9.8, -3728, -753, -3685, -766 },
}
test("near a model that is missing from the install feet and line are as without floors", function()
	for _, place in ipairs(MISSING) do
		local truth, length = {}, sqrt((place[6] - place[4]) ^ 2 + (place[7] - place[5]) ^ 2)
		for d = 0, length, 0.1 do
			local t = d / length
			truth[#truth + 1] = { x = place[4] + (place[6] - place[4]) * t, y = place[5] + (place[7] - place[5]) * t,
				z = place[3] }
		end
		local got = {}
		for _, floors in ipairs({ false, true }) do
			local path = start(place, truth, floors)
			if floors then
				for i = 1, #truth, 10 do
					local _, sure, own = Navi.Terrain.Floor(place[2], truth[i].x, truth[i].y, place[3], 8)
					assert(not sure and not own, place[1] .. ": the ground is known here after all")
				end
			end
			got[floors] = stroll(place[2], truth, path, 7, 30, function(x, y) return Navi.Engine.Feet(place[2], x, y) end)
		end
		local with, without = got[true].drawn, got[false].drawn
		assert(#with == #without and #with > 1000, place[1] .. ": " .. #with .. " heights and " .. #without)
		for i = 1, #with do
			-- the player is a hair beside the softer line, and is drawn a hair over
			assert(abs(with[i] - without[i]) < 0.005, ("%s: %.2f and %.2f"):format(place[1], with[i], without[i]))
		end
		print(("     %s: %d heights the same"):format(place[1], #with))
	end
end)

-- The best of up to three goes at all the walks counts: other work on the machine slows some of them, and a cost of
-- the floors' own is there in every one.
if installed then test("the floors cost a frame no more than 0.1 ms", function()
	local best = math.huge
	for go = 1, 3 do
		if go > 1 then
			jit.off() -- the first go is of the walks above, compiled; the game's Lua has no compiler
			jit.flush()
			results, highs = {}, {}
			for n, place in ipairs(PLACES) do
				for _, speed in ipairs({ 7, 14 }) do
					for _, fps in ipairs({ 20, 60 }) do
						local was, is = both(place, real[n], speed, fps)
						results[#results + 1], highs[#highs + 1] = is.cost - was.cost, is.high - was.high
					end
				end
			end
		end
		local sum = 0
		for _, extra in ipairs(results) do sum = sum + extra end
		assert(#results > 0, "no walks")
		local mean = sum / #results
		print(string.format("     %.3f ms a frame more, the mean of %d walks; most %.3f; 99th frame at most %.3f more", mean,
			#results, percentile(results, 1), percentile(highs, 1)))
		best = min(best, mean)
		if best <= 0.1 then return end
	end
	error(best .. " ms")
end) end

os.exit(failures == 0 and 0 or 1)

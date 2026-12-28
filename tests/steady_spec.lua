-- The line stays where the ground is while one jumps about on ground of several storeys: Navi whole, on real walks
-- through Stormwind, where the walking map has the ground 40 yd under the streets as well, and beside them nothing else.
-- Run with: luajit tests/steady_spec.lua
local abs, max, min, sqrt = math.abs, math.max, math.min, math.sqrt
local UP, DOWN = 7.9555, 9.6456 -- the client's jump: yards a second, yards a second squared
local MOST = 1.5 -- yards the line may be off what it was half a second ago, more than the character moved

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

-- x, y and the street's height there, from the game's own triangles
local WALKS = {
	{ name = "by the canals, on the way to the harbour", goal = { map = 1, x = 7075.7, y = 436.9 },
		{ -8724.4, 780.2, 98 }, { -8731.7, 752.2, 97.8 }, { -8726.4, 743.2, 97.7 }, { -8707.2, 731.1, 97.6 },
		{ -8704.4, 728, 97.6 }, { -8701.4, 727.8, 97.5 }, { -8697, 736.7, 98 }, { -8699.6, 738.8, 98 }, { -8703.2, 741.6, 98 },
		{ -8702.3, 743.3, 98 }, { -8705, 746.5, 98 }, { -8709.1, 749.2, 98 }, { -8711.8, 749.4, 98.1 },
		{ -8713.9, 747.2, 98.1 }, { -8705, 746.5, 98 }, { -8702.3, 743.3, 98 }, { -8697, 736.7, 98 },
		{ -8707.2, 731.1, 97.6 }, { -8726.4, 743.2, 97.7 }, { -8731.7, 752.2, 97.8 } },
	{ name = "in a courtyard of the Old Town", goal = { map = 0, x = -8850, y = 650 },
		{ -8759.5, 378.1, 101.1 }, { -8759.9, 374.7, 101.3 }, { -8758.8, 376.4, 101.3 }, { -8757.0, 377.7, 101.1 },
		{ -8755.9, 379.6, 101.1 }, { -8754.9, 380.0, 101.1 }, { -8753.8, 379.9, 101.1 }, { -8753.0, 379.1, 101.1 },
		{ -8752.4, 376.9, 101.1 }, { -8750.8, 374.8, 101.1 }, { -8747.3, 372.4, 101.1 }, { -8741.8, 379.3, 101.1 },
		{ -8741.9, 380.6, 101.1 }, { -8742.8, 381.5, 101.1 }, { -8744.1, 381.6, 101.1 }, { -8745.3, 380.7, 101.1 },
		{ -8745.4, 378.8, 101.1 }, { -8743.7, 377.7, 101.1 }, { -8742.0, 378.6, 101.1 }, { -8741.9, 380.6, 101.1 },
		{ -8743.1, 381.5, 101.1 }, { -8744.5, 381.4, 101.1 }, { -8746.5, 379.8, 101.1 }, { -8747.9, 377.7, 101.1 },
		{ -8749.4, 377.2, 101.1 }, { -8750.5, 377.4, 101.1 }, { -8751.5, 378.3, 101.1 }, { -8751.7, 379.3, 101.1 },
		{ -8751.3, 380.4, 101.1 }, { -8750.6, 381.0, 101.1 }, { -8749.4, 381.1, 101.1 }, { -8746.0, 379.5, 101.1 },
		{ -8744.1, 377.2, 101.1 }, { -8743.5, 373.8, 101.3 }, { -8743.0, 373.3, 101.3 }, { -8740.1, 376.3, 101.3 },
		{ -8743.1, 378.7, 101.1 }, { -8744.6, 378.8, 101.1 }, { -8746.1, 377.9, 101.1 }, { -8746.9, 375.9, 101.1 },
		{ -8746.2, 373.4, 101.1 }, { -8745.1, 375.0, 101.3 }, { -8742.4, 378.0, 101.1 }, { -8739.9, 379.6, 101.1 },
		{ -8737.4, 380.0, 101.1 }, { -8736.4, 380.7, 101.1 }, { -8737.2, 381.8, 101.1 }, { -8739.0, 382.4, 101.1 },
		{ -8741.5, 381.9, 101.1 }, { -8742.4, 381.0, 101.1 }, { -8742.7, 379.7, 101.1 }, { -8742.3, 378.5, 101.1 },
		{ -8741.1, 377.6, 101.1 }, { -8740.7, 377.9, 101.1 }, { -8741.9, 380.5, 101.1 } },
}

-- The character runs the walk, jumping every so often. Returns the furthest the line got from the ground in half a
-- second, and where.
local function run(walk, every)
	local client = dofile("tests/client.lua")
	local Navi = client.login()
	client.useZones(NaviPathData.ns.Zones)
	local p = client.player
	p.map, p.x, p.y, p.speed = 0, walk[1][1], walk[1][2], 0
	client.camera.pitch, client.camera.zoom, client.camera.pivot = 0.35, 12, 1.8
	client.mouse.right = true
	-- as after a reload there: the engine knows which storey it is
	local ns = NaviPathData.ns
	ns.charDB.floor = { map = 0, x = p.x, y = p.y, z = walk[1][3], nav = ns.NavVersion and ns.NavVersion() }
	Navi.Engine.LoadMaps()
	client.step(60)
	Navi.Trip.Start(walk.goal)
	for i = 1, 2400 do
		client.step(1)
		if i > 180 and not Navi.Engine.Status() then break end
	end
	client.step(60)
	local Line = Navi.Line
	assert(Line.feet and abs(Line.feet - walk[1][3]) < 2, "starts with the feet at " .. tostring(Line.feet))
	local off, worst, where, frames, air = {}, 0, nil, 0, nil
	p.speed = 7
	local gone = 0 -- yards, on past the point the leg begins at
	for leg = 2, #walk do
		local from, to = walk[leg - 1], walk[leg]
		local dx, dy = to[1] - from[1], to[2] - from[2]
		local length = sqrt(dx * dx + dy * dy)
		p.facing = math.atan2(dy, dx)
		while gone < length do
			local t = gone / length
			gone = gone + 7 / 60
			p.x, p.y = from[1] + dx * t, from[2] + dy * t
			local ground = from[3] + (to[3] - from[3]) * t
			frames = frames + 1
			if not air and frames % every == 0 then
				JumpOrAscendStart()
				air = 0
			end
			local height = ground
			if air then
				air = air + 1
				local s = air / 60
				height = ground + UP * s - DOWN * s * s
				if height <= ground then air, height = nil, ground end
			end
			client.falling = air ~= nil and air > 1
			client.step(1)
			off[frames] = Line.feet - height
			local low, high = off[frames], off[frames]
			for i = max(1, frames - 30), frames do low, high = min(low, off[i]), max(high, off[i]) end
			if high - low > worst then
				worst = high - low
				where = string.format("(%.1f, %.1f), feet drawn at %.1f, really at %.1f", p.x, p.y, Line.feet, height)
			end
		end
		gone = gone - length
	end
	local state = Navi.Trip.Snapshot()
	assert(state.state == "walking" and state.path, "the trip has " .. state.state .. ": " .. tostring(state.text))
	return worst, where
end

for _, walk in ipairs(WALKS) do
	test("jumping " .. walk.name .. " leaves the line on the ground", function()
		for _, every in ipairs({ 5000, 77, 60 }) do
			local worst, where = run(walk, every)
			print(string.format("     %s: %.2f yd", every == 5000 and "no jump" or string.format("a jump every %.1f s", every / 60), worst))
			assert(worst <= MOST, string.format("it moved %.2f yd at %s", worst, where))
		end
	end)
end

os.exit(failures == 0 and 0 or 1)

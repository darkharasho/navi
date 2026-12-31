-- Jumps and falls: the client gives no height, and the camera goes up and down with the character, so the line has
-- to work the height out to stay on the ground. Run with: luajit tests/air_spec.lua
local floor, sqrt, abs, max = math.floor, math.sqrt, math.abs, math.max
local UP, DOWN = 7.9555, 9.6456 -- the client's jump: yards a second, yards a second squared
local X, Y = -9000, 100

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

-- a character running north over ground(x), seen by the real camera, the line along its way
local function world(ground, fps, mounted)
	local client = dofile("tests/client.lua")
	local ns = client.ns
	ns.Terrain = { Has = function() return true end, Blocked = function() return false end,
		Height = function(_, x) return ground(x - X) end }
	client.load("Navi/Air.lua")
	client.load("Navi/Camera.lua")
	client.load("Navi/Extras.lua")
	client.load("Navi/Sweep.lua")
	client.load("Navi/Line.lua")
	local Camera, Line = ns.Camera, ns.Line
	local driver = CreateFrame("Frame")
	driver:SetScript("OnUpdate", function(_, dt) Camera.Update(dt) end)
	local p = client.player
	p.map, p.x, p.y, p.facing, client.mounted = 0, X, Y, 0, mounted and true or false
	client.camera.yaw, client.camera.pitch, client.camera.zoom = 0, 0.35, 12
	-- the camera turns about a higher point on a mount
	if mounted then client.camera.pivot = 1.8 + 1.17 end
	client.mouse.right = true
	local points = {}
	for d = -10, 200, 5 do points[#points + 1] = { map = 0, x = X + d, y = Y, z = ground(d) } end
	Line.SetPath(points, 1)
	Camera.Start()

	local w = { client = client, Line = Line, feet = ground(0), air = nil }
	-- one of the game's frames: the character moves, and IsFalling says so a frame after it has left the ground
	function w.frame(speed, jump)
		p.x = p.x + speed / fps
		local d = p.x - X
		local air = w.air
		if jump and not air then
			w.air = { t = 0, base = w.feet, up = UP, frames = 0 }
		elseif not air and ground(d) < w.feet - 0.5 then
			w.air = { t = 0, base = w.feet, up = 0, frames = 0 }
		end
		air = w.air
		if air then
			air.frames = air.frames + 1
			air.t = (air.frames - 1) / fps
			w.feet = air.base + air.up * air.t - DOWN * air.t ^ 2
			if w.feet <= ground(d) and air.t > 0 then w.feet, w.air = ground(d), nil end
		else
			w.feet = ground(d)
		end
		client.falling = w.air ~= nil and w.air.frames >= 2
		client.step(60 / fps)
		-- the key is read in the frame the character leaves the ground
		if jump then JumpOrAscendStart() end
		Line.Draw(p.x, p.y, nil, GetTime())
	end
	-- pixels between where a ground point 10 yd ahead is and where the line would put it
	function w.miss()
		local x = p.x + 10
		local z = ground(x - X)
		local sx, sy = Camera.Screen(Camera.View(x, Y, z - Line.feet))
		local tx, ty = client.project(x, Y, z - w.feet)
		return sqrt((tx - sx) ^ 2 + (ty - sy) ^ 2)
	end
	return w
end

local flat = function() return 0 end

local CASES = {
	{ "a standing jump", flat, speed = 0, jumps = 1 },
	{ "a running jump", flat, speed = 7, jumps = 1 },
	{ "a jump downhill", function(d) return -0.2 * d end, speed = 7, jumps = 1 },
	{ "a jump uphill", function(d) return 0.2 * d end, speed = 7, jumps = 1 },
	{ "a run off a 5 yd ledge", function(d) return d < 16 and 0 or -5 end, speed = 7, jumps = 0 },
	{ "a jump off a 5 yd ledge", function(d) return d < 16 and 0 or -5 end, speed = 7, jumps = 1 },
	{ "two jumps in a row", flat, speed = 7, jumps = 2 },
	{ "a mounted jump", flat, speed = 14, jumps = 1, mounted = true },
}

for _, case in ipairs(CASES) do
	test("the line stays on the ground through " .. case[1], function()
		local said = {}
		for _, fps in ipairs({ 20, 30, 60 }) do
			local w = world(case[2], fps, case.mounted)
			for _ = 1, 2 * fps do w.frame(case.speed) end
			local errors, jumps, landed = {}, case.jumps, 0
			-- from the take-off to half a second after the last landing
			for _ = 1, 6 * fps do
				local jump = jumps > 0 and not w.air
				if jump then jumps = jumps - 1 end
				w.frame(case.speed, jump)
				if w.air then landed = 0 elseif #errors > 0 then landed = landed + 1 end
				if w.air or #errors > 0 then errors[#errors + 1] = w.miss() end
				if jumps == 0 and landed >= fps / 2 then break end
			end
			assert(#errors > fps / 2, "nothing left the ground at " .. fps .. " fps")
			table.sort(errors)
			local p95 = errors[floor(#errors * 0.95)]
			said[#said + 1] = string.format("%d fps %.1f px", fps, p95)
			assert(p95 < 8, string.format("p95 %.1f px at %d fps", p95, fps))
		end
		print("     p95 " .. table.concat(said, ", "))
	end)
end

test("the length of the last level jump is in the report", function()
	local w = world(flat, 60)
	for _ = 1, 120 do w.frame(0) end
	NaviDB = NaviDB or {}
	NaviDB.report = {}
	w.frame(0, true)
	for _ = 1, 90 do w.frame(0) end
	assert(NaviDB.report.jumpS and abs(NaviDB.report.jumpS - 0.825) < 0.04, tostring(NaviDB.report.jumpS))
end)

test("a long fall, as with a slow fall, ends up on the floor and never under it", function()
	local w = world(flat, 30)
	for _ = 1, 60 do w.frame(7) end
	JumpOrAscendStart()
	for i = 1, 150 do
		w.frame(7)
		w.client.falling = true
		assert(w.Line.feet > -0.01, "under the floor: " .. w.Line.feet)
		if i > 30 then assert(abs(w.Line.feet) < 0.01, "off the floor: " .. w.Line.feet) end
	end
end)

test("swimming, flying and taxis are left alone", function()
	local w = world(flat, 30)
	for _ = 1, 60 do w.frame(7) end
	for _, what in ipairs({ "swimming", "flying", "taxi" }) do
		local swim, fly, taxi = IsSwimming, IsFlying, UnitOnTaxi
		if what == "swimming" then IsSwimming = function() return true end end
		if what == "flying" then IsFlying = function() return true end end
		if what == "taxi" then UnitOnTaxi = function() return true end end
		JumpOrAscendStart()
		for _ = 1, 10 do
			w.client.falling = true
			w.client.step(2)
			w.Line.Draw(w.client.player.x, Y, nil, GetTime())
			assert(abs(w.Line.feet) < 0.01, what .. ": the feet rose to " .. w.Line.feet)
		end
		IsSwimming, IsFlying, UnitOnTaxi = swim, fly, taxi
		w.client.falling = false
		w.client.step(60)
		w.Line.Draw(w.client.player.x, Y, nil, GetTime())
	end
end)

test("a secret IsFalling is not read", function()
	local w = world(flat, 30)
	for _ = 1, 60 do w.frame(7) end
	w.client.secret("falling")
	JumpOrAscendStart()
	for _ = 1, 10 do w.frame(7) end
	assert(abs(w.Line.feet) < 0.01)
end)

-- The client goes on saying it is falling for a frame or two after the character is down, and a key pressed then is a
-- jump already.
test("a jump pressed the moment one lands is a jump too", function()
	for _, fps in ipairs({ 20, 30, 60 }) do
		for late = 0, 2 do
			local w = world(flat, fps)
			local client, step = w.client, w.client.step
			for _ = 1, 2 * fps do w.frame(7) end
			local most, down, up = 0, 0, 0 -- frames since the last landing, and in the air
			-- the client's word is late frames behind
			function client.step(...)
				if w.air then up, down = up + 1, down + 1 else up, down = 0, 1 end
				client.falling = up >= 2 or down <= late
				return step(...)
			end
			for i = 1, 4 * fps do
				w.frame(7, i > 1 and not w.air)
				-- a frame or two of the way up are not seen
				if up > 2 then most = max(most, abs(w.Line.feet - w.feet)) end
			end
			client.step = step
			assert(most < 0.6, string.format("%.2f yd off at %d fps, %d frames late", most, fps, late))
		end
	end
end)

os.exit(failures == 0 and 0 or 1)

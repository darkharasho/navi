-- The record kept when the line leaves the ground: Navi/Jumps.lua. Run with: luajit tests/jumps_spec.lua
local abs, floor = math.abs, math.floor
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

-- a character on ground(x) + lift, which is what the addon is told, with the line along its way
local function world(ground)
	NaviDB = nil
	local client = dofile("tests/client.lua")
	local ns = client.ns
	local w = { client = client, lift = 0, air = nil }
	ns.Trip = { Snapshot = function() return { goal = w } end }
	ns.Record = function(message) w.problem = message end
	ns.Terrain = { Has = function() return true end, Blocked = function() return false end,
		Height = function(_, x) return ground(x - X) + w.lift end }
	for _, file in ipairs({ "Air", "Camera", "Extras", "Jumps", "Sweep", "Line" }) do client.load("Navi/" .. file .. ".lua") end
	local driver = CreateFrame("Frame")
	driver:SetScript("OnUpdate", function(_, dt) w.usable = w.ns.Camera.Update(dt) end)
	local p = client.player
	p.map, p.x, p.y, p.facing = 0, X, Y, 0
	client.mouse.right, client.camera.yaw = true, 0
	local points = {}
	for d = -10, 400, 5 do points[#points + 1] = { map = 0, x = X + d, y = Y, z = ground(d) } end
	ns.Line.SetPath(points, 1)
	ns.Camera.Start()
	w.Line, w.ns, w.feet = ns.Line, ns, ground(0)
	function w.frame(speed, jump)
		p.x = p.x + speed / 60
		local here = ground(p.x - X)
		if not w.air and (jump or here < w.feet - 0.5) then w.air = { t = -1 / 60, base = w.feet, up = jump and UP or 0 } end
		local air = w.air
		w.feet = here
		if air then
			air.t = air.t + 1 / 60
			w.feet = air.base + air.up * air.t - DOWN * air.t ^ 2
			if air.t > 0 and w.feet <= here then w.feet, w.air = here, nil end
		end
		client.falling = w.air ~= nil and w.air.t > 0
		client.step(1)
		if jump then JumpOrAscendStart() end
		if w.usable then w.Line.Draw(p.x, p.y, w.lift ~= 0 and w.lift or nil, GetTime()) end -- lifted, the walking map says so too
		assert(not w.problem, w.problem)
	end
	function w.run(frames, speed) for _ = 1, frames do w.frame(speed or 7) end end
	return w
end

local function kept() return NaviDB and NaviDB.jumps or {} end
local flat = function() return 0 end

test("walking, riding up a steep slope, jumping and falling leave nothing", function()
	for _, case in ipairs({ { flat, 7 }, { function(d) return 1.1 * d end, 14 }, { function(d) return d < 20 and 0 or -9 end, 7 } }) do
		local w = world(case[1])
		w.run(60, case[2])
		for _ = 1, 4 do
			if not w.air then w.frame(case[2], true) end
			w.run(75, case[2])
		end
		assert(#kept() == 0, #kept() .. " kept, the first by " .. tostring(kept()[1] and kept()[1].rule))
	end
end)

test("the feet put on another floor are kept, with what put them there", function()
	local w = world(flat)
	w.run(120)
	w.lift = 10
	w.run(30)
	assert(#kept() == 1, #kept() .. " kept")
	local r = kept()[1]
	assert(r.rule == "terrain" and r.map == 0 and abs(r.x - w.client.player.x) < 5 and r.y == Y, "the wrong place or rule")
	assert(abs(r.was) < 0.1 and r.feet > 1.5 and r.camera > 1 and abs(r.pitch - 0.35) < 0.1 and r.moving == true
		and r.jumping == false, "the wrong figures")
	local size = 0
	for key, value in pairs(r) do size = size + #tostring(key) + #tostring(value) + 8 end
	assert(size < 500, size .. " bytes")
end)

test("so are they right after a jump", function()
	local w = world(flat)
	w.run(120)
	w.frame(7, true)
	while w.air do w.frame(7) end
	assert(#kept() == 0)
	w.lift = 10
	w.run(30)
	assert(#kept() == 1, #kept() .. " kept")
end)

test("a spot of the line that moves is kept", function()
	local w = world(flat)
	w.run(120)
	local path
	for i = 1, 60 do
		local name, value = debug.getupvalue(w.Line.Draw, i)
		if name == "path" then path = value end
	end
	for i = path.lo, path.hi do if path.x[i] > w.client.player.x + 4 then path.ground[i] = 3 end end
	w.run(30)
	assert(#kept() == 1 and kept()[1].lineWas == 0 and kept()[1].line == 3, #kept() .. " kept")
end)

test("a new path hardly beside the old one leaves nothing", function()
	local w = world(flat)
	w.run(120)
	w.Line.SetPath({ { map = 0, x = X - 10, y = Y, z = 0 }, { map = 0, x = X + 300, y = Y + 2, z = 0 } }, 2)
	w.run(60)
	assert(#kept() == 0)
end)

local function kinds() return NaviDB and NaviDB.jumpKinds or {} end

local function upvalue(fn, wanted)
	for i = 1, 60 do
		local name, value = debug.getupvalue(fn, i)
		if name == wanted then return value end
	end
end

local function named(kind, least)
	local k = kinds()[kind]
	assert(k and k.count >= (least or 1) and k.most >= 2, kind .. " not seen; " .. (next(kinds()) or "nothing") .. " was")
	for _, r in ipairs(kept()) do if r.kind == kind then return r end end
	error("no record of " .. kind)
end

test("a play of turns, tilts, zooming and jumps leaves nothing while the camera is right", function()
	local w = world(function(d) return 0.2 * d end)
	w.run(120)
	local c, p = w.client.camera, w.client.player
	for i = 1, 900 do
		local swing = math.sin(i / 25)
		p.facing = p.facing + 0.03 * swing
		c.yaw, c.pitch = p.facing, 0.4 + 0.2 * math.sin(i / 40)
		if i % 150 == 0 then c.zoom = c.zoom == 12 and 7 or 12 end
		w.frame(p.facing ^ 2 < 1 and 5 or 0, i % 100 == 0 and not w.air)
	end
	local kind = next(kinds())
	assert(not kind, kind and kind .. " " .. kinds()[kind].count .. " times, " .. kinds()[kind].most)
end)

test("the camera read wrong is kept, by which part of it moved", function()
	for _, case in ipairs({ { "pitch", 0.08 }, { "yaw", 0.08 }, { "pivot", 1 }, { "dist", -5, "pull" } }) do
		local w = world(flat)
		w.run(120)
		local view, update = upvalue(w.ns.Camera.Look, "view"), w.ns.Camera.Update
		local off = 0
		function w.ns.Camera.Update(dt)
			local usable = update(dt)
			view[case[1]] = view[case[1]] + off
			return usable
		end
		w.run(30)
		assert(#kept() == 0)
		off = case[2]
		w.run(30)
		local r = named(case[3] or case[1])
		assert(r.size >= 2 and r.read ~= nil and r.placed and r.x and r.camera, "the figures")
	end
end)

test("feet put elsewhere in the middle of a jump are kept", function()
	local w = world(flat)
	w.run(120)
	w.frame(7, true)
	w.run(15)
	assert(w.air and #kept() == 0)
	local see, lift = w.ns.Jumps.See, 0
	function w.ns.Jumps.See(path, segment, map, x, y, feet, ...) return see(path, segment, map, x, y, feet + lift, ...) end
	w.run(5)
	lift = 2
	w.run(5)
	assert(named("feet").jumping == true)
end)

test("a new path elsewhere is kept, one in the same place is not", function()
	for _, aside in ipairs({ 0, 5 }) do
		local w = world(flat)
		w.run(120)
		w.Line.SetPath({ { map = 0, x = X - 10, y = Y + aside, z = 0 }, { map = 0, x = X + 300, y = Y + aside, z = 0 } }, 2)
		w.run(60)
		if aside == 0 then assert(not next(kinds())) else assert(named("path").aside > 4) end
	end
end)

test("a waypoint moved leaves the time since", function()
	local w = world(flat)
	w.run(120)
	local view, update, attempts = upvalue(w.ns.Camera.Look, "view"), w.ns.Camera.Update, nil
	function w.ns.Camera.Update(dt)
		local usable = update(dt)
		if attempts and w.client.attempts > attempts then view.pitch = view.pitch + 0.1 end
		return usable
	end
	attempts = w.client.attempts
	w.run(90)
	assert(named("pitch").placed < 0.1, "placed " .. named("pitch").placed)
end)

test("a rare kind outlives the common ones", function()
	local w = world(flat)
	w.run(120)
	local view, update, off = upvalue(w.ns.Camera.Look, "view"), w.ns.Camera.Update, { yaw = 0, pitch = 0 }
	function w.ns.Camera.Update(dt)
		local usable = update(dt)
		view.yaw, view.pitch = view.yaw + off.yaw, view.pitch + off.pitch
		return usable
	end
	off.yaw = 0.1
	w.run(60, 3)
	for i = 1, 20 do
		off.pitch = i % 2 * 0.1
		w.run(60, 3)
	end
	assert(#kept() == 12, #kept() .. " kept")
	assert(kinds().yaw.count == 1 and kinds().pitch.count == 20, kinds().yaw.count .. " and " .. kinds().pitch.count)
	assert(kinds().pitch.most > 2 and kinds().pitch.at)
end)

test("the newest twelve are kept", function()
	local w = world(flat)
	w.run(120)
	for i = 1, 15 do
		w.lift = i % 2 * 10
		w.run(150, 1)
	end
	assert(#kept() == 12, #kept() .. " kept")
	for i = 2, 12 do assert(kept()[i].at >= kept()[i - 1].at) end
	assert(kept()[12].at > 30)
end)

test("a damaged save is put right", function()
	for _, damaged in ipairs({ 5, "x", { jumps = 7 }, { jumps = "x", jumpKinds = 3 }, { jumpKinds = { feet = 2 } } }) do
		local w = world(flat)
		w.run(120)
		NaviDB = damaged
		w.lift = 10
		w.run(30)
		assert(type(NaviDB) == "table" and #NaviDB.jumps == 1)
	end
end)

test("it costs next to nothing", function()
	local w = world(flat)
	w.run(120)
	local path
	for i = 1, 60 do
		local name, value = debug.getupvalue(w.Line.Draw, i)
		if name == "path" then path = value end
	end
	collectgarbage() collectgarbage("stop")
	local memory, start = collectgarbage("count"), os.clock()
	for i = 1, 10000 do w.ns.Watched(w.ns.Jumps.See, path, 20, 0, X, Y, 0, "terrain", false, nil, 100 + i / 60) end
	local took, used = (os.clock() - start) / 10000 * 1000, (collectgarbage("count") - memory) / 10000
	collectgarbage("restart")
	print(string.format("     %.5f ms and %.0f bytes a frame", took, used * 1024))
	assert(took < 0.01 and used * 1024 < 64)
end)

os.exit(failures == 0 and 0 or 1)

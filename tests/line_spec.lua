local abs, max, min, sqrt, huge = math.abs, math.max, math.min, math.sqrt, math.huge
local sin, cos = math.sin, math.cos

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

local function near(got, want, slack, what)
	assert(got and abs(got - want) <= slack, (what or "value") .. ": got " .. tostring(got) .. ", want " .. want)
end

local X, Y = -9000, 100 -- where the player stands
local SCALE = 2 -- px a yard in the top-down view

-- a fresh game with Camera and Line loaded
local function world()
	local client = dofile("tests/client.lua")
	local ns = client.load("Navi/Camera.lua")
	client.load("Navi/Extras.lua")
	client.load("Navi/Line.lua")
	return { client = client, Camera = ns.Camera, Line = ns.Line }
end

-- no character to hide the line behind, for the specs that are about where it lies
local function bare(w)
	w.Camera.Body = function() return 0, 0 end
	return w
end

-- looking straight down at the player's start, north up: quad corners read back as yards
local function topdown()
	local w = bare(world())
	w.Camera.View = function(x, y) return Y - y, x - X, 1 end
	w.Camera.Screen = function(right, up)
		return w.client.width / 2 + SCALE * right, w.client.height / 2 + SCALE * up
	end
	return w
end

-- the real camera, solved while the player stands still facing north
local function solved()
	local w = world()
	local client, Camera = w.client, w.Camera
	client.player.facing, client.camera.yaw = 0, 0
	local driver = CreateFrame("Frame")
	driver:SetScript("OnUpdate", function(_, dt) w.usable = Camera.Update(dt) end)
	Camera.Start()
	client.step(60)
	assert(w.usable, "camera not solved: " .. Camera.status)
	return w
end

-- points given as { north, west, z } from the player's start
local function route(list, map)
	local points = {}
	for i, p in ipairs(list) do points[i] = { map = p.map or map or 0, x = X + p[1], y = Y + p[2], z = p[3] } end
	return points
end

local BASE = { { 0, 1 }, { 0, 0 }, { 1, 1 }, { 1, 0 } } -- upper left, lower left, upper right, lower right

local function textures(w)
	local all = {}
	for _, frame in ipairs(w.client.frames) do
		for _, t in ipairs(frame.textures or {}) do all[#all + 1] = t end
	end
	return all
end

-- the shown quads in drawing order, corners as { near left, near right, far left, far right } in overlay units
local function quads(w)
	local core, glow = {}, {}
	for _, t in ipairs(textures(w)) do
		if t.shown then
			local c = {}
			for i = 1, 4 do c[i] = { t.offsets[i][1] + BASE[i][1], t.offsets[i][2] + BASE[i][2] } end
			local q = { c[2], c[4], c[1], c[3], color = t.color }
			local list = abs(t.color[2] - 0.65) < 1e-9 and abs(t.color[1] - 0.10) < 1e-9 and glow or core
			list[#list + 1] = q
		end
	end
	return core, glow
end

-- top-down screen back to yards north and west of the start
local function ground(w, c) return (c[2] - w.client.height / 2) / SCALE, (w.client.width / 2 - c[1]) / SCALE end
local function middle(w, a, b)
	local ax, ay = ground(w, a)
	local bx, by = ground(w, b)
	return (ax + bx) / 2, (ay + by) / 2
end
local function width(w, a, b)
	local ax, ay = ground(w, a)
	local bx, by = ground(w, b)
	return sqrt((ax - bx) ^ 2 + (ay - by) ^ 2)
end

local function from_segment(x, y, ax, ay, bx, by)
	local dx, dy = bx - ax, by - ay
	local t = max(0, min(1, ((x - ax) * dx + (y - ay) * dy) / (dx * dx + dy * dy)))
	return sqrt((x - ax - t * dx) ^ 2 + (y - ay - t * dy) ^ 2)
end

test("resampling: a 100 yd route with a corner becomes 1 yd steps that stay on it", function()
	local w = topdown()
	w.Line.SetPath(route({ { 0, 0 }, { 60.5, 0 }, { 60.5, 39.5 } }), 1)
	w.Line.Draw(X, Y, 0, 0)
	local core = quads(w)
	assert(#core >= 97, "quads " .. #core)
	local far
	for i, q in ipairs(core) do
		local ax, ay = middle(w, q[1], q[2])
		local bx, by = middle(w, q[3], q[4])
		if far then near(sqrt((ax - far[1]) ^ 2 + (ay - far[2]) ^ 2), 0, 1e-6, "gap before quad " .. i) end
		far = { bx, by }
		assert(sqrt((bx - ax) ^ 2 + (by - ay) ^ 2) <= 1 + 1e-6, "quad " .. i .. " longer than 1 yd")
		for t = 0, 1, 0.25 do
			local x, y = ax + (bx - ax) * t, ay + (by - ay) * t
			local off = min(from_segment(x, y, 0, 0, 60.5, 0), from_segment(x, y, 60.5, 0, 60.5, 39.5))
			assert(off <= 0.75, "quad " .. i .. " is " .. off .. " yd off the route")
		end
	end
	near(far[1], 60.5, 1e-6, "end north")
	near(far[2], 39.5, 1e-6, "end west")
end)

-- every corner of the first quads against the game's own projection; height(d) is relative to the feet
local function on_the_ground(w, height)
	local core, glow = quads(w)
	assert(#core > 20 and #glow > 20, "only " .. #core .. " quads")
	for _, set in ipairs({ { core, 0.22 }, { glow, 0.55 } }) do
		for k = 1, 20 do
			local q = set[1][k]
			local from, to = k == 1 and 1.5 or k, k + 1
			for i, corner in ipairs({ { from, 1 }, { from, -1 }, { to, 1 }, { to, -1 } }) do
				local d, side = corner[1], corner[2]
				local tx, ty = w.client.project(X + d, Y + side * set[2], height(d))
				local miss = sqrt((q[i][1] - tx) ^ 2 + (q[i][2] - ty) ^ 2)
				assert(miss < 1, "quad " .. k .. " corner " .. i .. " is " .. miss .. " px off")
			end
		end
	end
end

test("slope: corners land within 1 px of the true ground", function()
	local w = bare(solved())
	w.Line.SetPath(route({ { 0, 0, 10 }, { 100, 0, 40 } }), 1)
	w.Line.Draw(X, Y, 10, 0)
	on_the_ground(w, function(d) return 0.3 * d end)
end)

test("no feet: the route's height at the player stands in", function()
	local w = bare(solved())
	w.Line.SetPath(route({ { -20, 0, 4 }, { 100, 0, 40 } }), 1)
	w.Line.Draw(X, Y, nil, 0)
	on_the_ground(w, function(d) return 0.3 * d end)
end)

test("missing z: interpolated between known neighbours", function()
	local w = bare(solved())
	w.Line.SetPath(route({ { 0, 0, 10 }, { 8, 0 }, { 17, 0 }, { 40, 0, 14 }, { 80, 0 } }), 1)
	w.Line.Draw(X, Y, 10, 0)
	on_the_ground(w, function(d) return 0.1 * d end)
end)

test("no z at all: flat at the player's feet", function()
	local w = bare(solved())
	w.Line.SetPath(route({ { 0, 0 }, { 30, 0 }, { 80, 0 } }), 1)
	w.Line.Draw(X, Y, 57, 0)
	on_the_ground(w, function() return 0 end)
end)

test("extent: from 1.5 yd ahead to 150 yd, fading out over the last 12", function()
	local w = topdown()
	w.Line.SetPath(route({ { -10, 0 }, { 300, 0 } }), 1)
	w.Line.Draw(X, Y, 0, 0)
	local core, glow = quads(w)
	for _, set in ipairs({ { core, 0.85 }, { glow, 0.30 } }) do
		local list, full = set[1], set[2]
		near((middle(w, list[1][1], list[1][2])), 1.5, 1e-6, "start")
		near((middle(w, list[#list][3], list[#list][4])), 150, 1e-6, "end")
		local last = 0
		for i, q in ipairs(list) do
			local a, b = middle(w, q[1], q[2]), middle(w, q[3], q[4])
			local d, alpha = (a + b) / 2, q.color[4]
			assert(d < 150, "drawn at " .. d)
			if d > 138 then
				near(alpha, full * (150 - d) / 12, 1e-6, "alpha at " .. d)
				assert(alpha < last, "alpha not falling at " .. d)
			elseif d > 6 then
				near(alpha, full, 1e-9, "alpha at " .. d)
			end
			last = alpha
		end
		assert(last < full / 12, "end alpha " .. last)
	end
end)

test("extent: starts 1.5 yd ahead of a player part way along", function()
	local w = topdown()
	w.Line.SetPath(route({ { 0, 0 }, { 300, 0 } }), 1)
	w.Line.Draw(X + 33.4, Y, 0, 0)
	local core = quads(w)
	near((middle(w, core[1][1], core[1][2])), 34.9, 1e-6, "start")
end)

test("behind the camera: no corner beyond 4x the screen", function()
	local w = solved()
	local client = w.client
	w.Line.SetPath(route({ { 0, 0 }, { -12, 1 }, { -11, -30 }, { -13, 30 }, { -40, 3 }, { 0, 6 }, { 60, -2 } }), 1)
	local seen = 0
	for turn = 0, 62 do
		client.mouse.right = true
		client.player.facing, client.camera.yaw = turn / 10, turn / 10
		client.camera.pitch = 0.1 + (turn % 7) / 10
		client.step(1)
		for _, at in ipairs({ 0, 3, 6 }) do
			w.Line.SetPath(route({ { 0, 0 }, { -12, 1 }, { -11, -30 }, { -13, 30 }, { -40, 3 }, { 0, 6 }, { 60, -2 } }), turn * 10 + at)
			client.player.y = Y + at
			w.Line.Draw(client.player.x, client.player.y, 0, 0)
			for _, set in ipairs({ quads(w) }) do
				for _, q in ipairs(set) do
					seen = seen + 1
					for i = 1, 4 do
						assert(abs(q[i][1]) <= 4 * client.width and abs(q[i][2]) <= 4 * client.height,
							"corner at " .. q[i][1] .. ", " .. q[i][2])
					end
				end
			end
		end
		client.player.y = Y
	end
	assert(seen > 1000, "quads " .. seen)
end)

test("doubling back: progress stays on the way out, then follows onto the way back", function()
	local w = topdown()
	w.Line.SetPath(route({ { 0, 0 }, { 60, 0 }, { 60, 2 }, { 0, 2 } }), 1)
	local function first()
		local core = quads(w)
		return (middle(w, core[1][1], core[1][2]))
	end
	local now = 0
	local function walk(north, west)
		now = now + 1 / 60
		return w.Line.Draw(X + north, Y + west, 0, now)
	end
	walk(0, 0.3)
	for i = 1, 550 do
		local north = i / 10
		local west = min(1.3, 0.3 + i / 100) -- drifting nearer the return half than the way out
		near(walk(north, west), west, 1e-6, "distance at " .. north)
		near(first(), north + 1.5, 0.6, "line start at " .. north)
	end
	for i = 551, 600 do walk(i / 10, 0) end
	for i = 0, 20 do walk(60, i / 10) end
	for i = 599, 200, -1 do walk(i / 10, 2) end
	near(first(), 20 - 1.5, 1e-6, "line start on the way back")
end)

test("widths, colours and the pulse", function()
	local w = topdown()
	w.Line.SetPath(route({ { 0, 0 }, { 100, 0 } }), 1)
	for _, now in ipairs({ 0, 1, 7.3 }) do
		w.Line.Draw(X, Y, 0, now)
		local core, glow = quads(w)
		assert(#core == #glow and #core > 90, "quads " .. #core)
		for i, q in ipairs(core) do
			near(width(w, q[1], q[2]), 0.44, 1e-6, "core width")
			near(width(w, q[3], q[4]), 0.44, 1e-6, "core width")
			near(width(w, glow[i][1], glow[i][2]), 1.10, 1e-6, "glow width")
			local d = (middle(w, q[1], q[2]) + middle(w, q[3], q[4])) / 2
			local pulse = max(0, 1 - abs((d - now * 14) % 24 - 3) / 3)
			near(q.color[1], 0.35 + 0.65 * pulse, 1e-6, "red at " .. d)
			near(q.color[2], 0.85 + 0.15 * pulse, 1e-6, "green at " .. d)
			near(q.color[3], 1, 1e-9, "blue")
			local c = glow[i].color
			near(c[1], 0.10, 1e-9)
			near(c[2], 0.65, 1e-9)
			near(c[3], 1, 1e-9)
		end
		near(glow[20].color[4], 0.30, 1e-9, "glow alpha")
	end
end)

test("textures: at most 320 for a 150 yd path, hidden and reused", function()
	local w = topdown()
	w.Line.SetPath(route({ { 0, 0 }, { 150, 0 } }), 1)
	w.Line.Draw(X, Y, 0, 0)
	local made = #textures(w)
	assert(made > 250 and made <= 320, "textures " .. made)
	w.Line.Hide()
	assert(#quads(w) == 0, "still shown")
	for i = 1, 100 do w.Line.Draw(X + i / 10, Y, 0, i / 60) end
	assert(#textures(w) <= 320, "textures " .. #textures(w))
	made = #textures(w)
	w.Line.SetPath(route({ { 0, 0 }, { 20, 0 } }), 2)
	w.Line.Draw(X, Y, 0, 0)
	local core, glow = quads(w)
	assert(#core + #glow < 50 and #textures(w) == made, "not hidden or recreated")
end)

test("a frame allocates nothing", function()
	local w = solved()
	w.Line.SetPath(route({ { 0, 0, 1 }, { 80, 10, 4 }, { 150, 0, 2 } }), 1)
	jit.off()
	jit.flush()
	for _ = 1, 3 do w.Line.Draw(X, Y, 0, 5) end
	collectgarbage()
	collectgarbage("stop")
	local before = collectgarbage("count")
	for _ = 1, 1000 do w.Line.Draw(X, Y, 0, 5) end
	local grown = collectgarbage("count") - before
	collectgarbage("restart")
	jit.on()
	assert(grown < 2, grown .. " KB over 1000 frames") -- a one-off under 1 KB, nothing per frame
end)

test("distance is returned with nothing on screen", function()
	local w = topdown()
	w.Line.SetPath(route({ { 0, 500 }, { 100, 500 } }), 1)
	near(w.Line.Draw(X + 50, Y, 0, 0), 500, 1e-6, "distance")
	assert(#quads(w) == 0, "drawn off screen")
	w.Line.SetPath(route({ { 0, 500 }, { 100, 500 } }), 2)
	near(w.Line.Draw(X - 30, Y + 540, 0, 0), 50, 1e-6, "distance past the end")
end)

test("a path on another continent is not drawn", function()
	local w = topdown()
	w.Line.SetPath(route({ { 0, 0 }, { 100, 0 } }, 1), 1)
	assert(w.Line.Draw(X, Y, 0, 0) == nil and #quads(w) == 0, "drawn")
	w.Line.SetPath(route({ { 0, 0 }, { 40, 0 }, { 60, 0, map = 1 }, { 90, 0, map = 1 } }), 2)
	near(w.Line.Draw(X, Y, 0, 0), 0, 1e-6, "distance")
	local core = quads(w)
	near((middle(w, core[#core][3], core[#core][4])), 40, 1e-6, "ends where the continent does")
end)

test("the same revision is a no-op and nil clears", function()
	local w = topdown()
	w.Line.SetPath(route({ { 0, 0 }, { 100, 0 } }), 1)
	w.Line.SetPath(route({ { 0, 30 }, { 100, 30 } }), 1)
	near(w.Line.Draw(X, Y, 0, 0), 0, 1e-6, "same revision")
	w.Line.SetPath(route({ { 0, 30 }, { 100, 30 } }), 2)
	near(w.Line.Draw(X, Y, 0, 0), 30, 1e-6, "new revision")
	w.Line.SetPath(nil)
	assert(w.Line.Draw(X, Y, 0, 0) == nil and #quads(w) == 0, "not cleared")
end)

test("secret values hide the line without an error", function()
	local w = topdown()
	w.Line.SetPath(route({ { 0, 0 }, { 100, 0 } }), 1)
	w.Line.Draw(X, Y, 0, 0)
	w.client.secret(true)
	local hidden = GetPlayerFacing()
	w.client.secret(false)
	assert(w.Line.Draw(hidden, Y, 0, 0) == nil and #quads(w) == 0, "secret position")
	near(w.Line.Draw(X, Y, hidden, 0), 0, 1e-6, "secret height")
	assert(#quads(w) == 0, "drawn with a secret height")
	w.client.secret("position")
	assert(w.Line.Draw(X, Y, 0, 10) == nil and #quads(w) == 0, "secret continent")
end)

test("fade out: 0.6 s, then cleared and done once", function()
	local w = topdown()
	local client = w.client
	w.Line.SetPath(route({ { 0, 0 }, { 100, 0 } }), 1)
	w.Line.Draw(X, Y, 0, 0)
	local frame = textures(w)[1].parent
	local done = 0
	w.Line.FadeOut(function() done = done + 1 end)
	client.step(18)
	w.Line.Draw(X, Y, 0, 0.3)
	near(frame:GetAlpha(), 0.5, 0.05, "alpha half way")
	client.step(17)
	assert(done == 0, "done early")
	client.step(2)
	assert(done == 1 and #quads(w) == 0 and w.Line.Draw(X, Y, 0, 1) == nil, "not finished")
	client.step(60)
	assert(done == 1, "done twice")
	w.Line.SetPath(route({ { 0, 0 }, { 100, 0 } }), 1)
	w.Line.Draw(X, Y, 0, 2)
	assert(frame:GetAlpha() == 1 and #quads(w) > 0, "next line not at full strength")
end)

test("a new path during a fade keeps the line and drops the old done", function()
	local w = topdown()
	w.Line.SetPath(route({ { 0, 0 }, { 100, 0 } }), 1)
	w.Line.Draw(X, Y, 0, 0)
	local done = false
	w.Line.FadeOut(function() done = true end)
	w.client.step(10)
	w.Line.SetPath(route({ { 0, 0 }, { 50, 0 } }), 2)
	w.client.step(60)
	w.Line.Draw(X, Y, 0, 1)
	assert(not done and #quads(w) > 0 and textures(w)[1].parent:GetAlpha() == 1, "old fade still running")
end)

test("clearing during a fade finishes it", function()
	local w = topdown()
	w.Line.SetPath(route({ { 0, 0 }, { 100, 0 } }), 1)
	local done = 0
	w.Line.FadeOut(function() done = done + 1 end)
	w.Line.SetPath(nil)
	w.client.step(60)
	assert(done == 1, "done " .. done)
end)

-- walks in straight legs through points { north, west } at 7 yd/s, drawing every frame
local function walker(w, north, west)
	local self = { north = north, west = west, now = 0 }
	local function draw()
		self.now = self.now + 1 / 60
		self.distance = w.Line.Draw(X + self.north, Y + self.west, 0, self.now)
		if self.each then self.each() end
	end
	function self.to(tn, tw)
		local fn, fw = self.north, self.west
		local frames = math.ceil(sqrt((tn - fn) ^ 2 + (tw - fw) ^ 2) / 7 * 60)
		for i = 1, frames do
			self.north, self.west = fn + (tn - fn) * i / frames, fw + (tw - fw) * i / frames
			draw()
		end
	end
	function self.wait(seconds)
		for _ = 1, seconds * 60 do draw() end
	end
	draw()
	return self
end

-- every shown core quad lies along the leg at this many yards west
local function only_leg(w, west)
	local core = quads(w)
	for _, q in ipairs(core) do
		local _, at = middle(w, q[1], q[2])
		near(at, west, 0.6, "a quad off the leg")
	end
	return #core
end

local U = { { 0, 0 }, { 100, 0 }, { 100, 30 }, { 0, 30 } }

test("rejoin: cutting across a U moves progress to the way back", function()
	local w = topdown()
	w.Line.SetPath(route(U), 1)
	local p = walker(w, 0, 0)
	p.to(10, 0)
	p.to(10, 30)
	p.wait(1)
	near(p.distance, 0, 1, "distance after the cut")
	assert(only_leg(w, 30) > 5, "way back not drawn")
	p.to(0, 30)
	near(p.distance, 0, 1, "distance at the end")
	only_leg(w, 30)
end)

test("rejoin: cutting across a switchback ends on the last leg", function()
	local w = topdown()
	w.Line.SetPath(route({ { 0, 0 }, { 100, 0 }, { 100, 20 }, { 0, 20 }, { 0, 40 }, { 100, 40 } }), 1)
	local p = walker(w, 0, 0)
	p.to(10, 0)
	p.to(10, 40)
	p.wait(1)
	near(p.distance, 0, 1, "distance after the cut")
	assert(only_leg(w, 40) > 50, "last leg not drawn")
	p.to(100, 40)
	near(p.distance, 0, 1, "distance at the end")
	only_leg(w, 40)
end)

test("rejoin: 30 yd off the route and staying there never jumps", function()
	local w = topdown()
	w.Line.SetPath(route(U), 1)
	local p = walker(w, 0, 0)
	p.to(10, 0)
	p.each = function()
		local core = quads(w)
		local north, west = middle(w, core[1][1], core[1][2])
		assert(west < 0.6 and north < 13, "jumped to " .. north .. ", " .. west)
	end
	p.to(10, -30)
	p.wait(5)
	near(p.distance, 30, 1e-6, "distance")
end)

test("rejoin: the search runs at most once a second", function()
	local w = topdown()
	w.Line.SetPath(route(U), 1)
	w.Line.Draw(X + 10, Y, 0, 0)
	near(w.Line.Draw(X + 10, Y + 15, 0, 1), 15, 1e-6, "midway")
	near(w.Line.Draw(X + 10, Y + 30, 0, 1.9), 30, 1e-6, "too soon")
	near(w.Line.Draw(X + 10, Y + 30, 0, 2.1), 0, 1e-6, "a second on")
end)

test("rejoin: a place behind is taken when there is none ahead", function()
	local w = topdown()
	w.Line.SetPath(route(U), 1)
	w.Line.Draw(X + 10, Y + 30, 0, 0) -- on the way back
	near(w.Line.Draw(X + 50, Y, 0, 1), 0, 1e-6, "distance")
	near((middle(w, quads(w)[1][1], quads(w)[1][2])), 51.5, 1e-6, "line start")
end)

test("first search: the earlier of two places as near as each other", function()
	local w = topdown()
	w.Line.SetPath(route({ { 0, 0 }, { 60, 0 }, { 60, 2 }, { 0, 2 } }), 1)
	near(w.Line.Draw(X + 30, Y + 1.3, 0, 0), 1.3, 1e-6, "distance")
	near((middle(w, quads(w)[1][1], quads(w)[1][2])), 31.5, 0.5, "line start")
end)

test("an exact reversal does not twist the ribbon", function()
	local w = topdown()
	for _, turn in ipairs({ 40, 40.5 }) do
		w.Line.SetPath(route({ { 0, 0 }, { turn, 0 }, { 10, 0 } }), turn)
		w.Line.Draw(X, Y, 0, 0)
		local core, glow = quads(w)
		assert(#core > 60, "quads " .. #core)
		for _, set in ipairs({ core, glow }) do
			for i, q in ipairs(set) do
				local ax, ay = ground(w, q[1])
				local bx, by = ground(w, q[2])
				local cx, cy = ground(w, q[3])
				local dx, dy = ground(w, q[4])
				assert((ax - bx) * (cx - dx) + (ay - by) * (cy - dy) >= 0, "quad " .. i .. " twisted")
			end
		end
	end
end)

test("a whole-path search on a 20,000 yd route costs under 1 ms", function()
	local w = solved()
	local points = { { 0, 0 } }
	for i = 1, 200 do points[i + 1] = { i * 60, i % 2 * 80 } end -- legs of 100 yd
	w.Line.SetPath(route(points), 1)
	jit.off()
	jit.flush()
	w.Line.Draw(X, Y, 0, 0)
	local n, start = 200, os.clock()
	for i = 1, n do assert(w.Line.Draw(X - 30, Y - 20, 0, i * 2) > 8) end -- searches every time, finds nothing
	local ms = (os.clock() - start) * 1000 / n
	local first = 0
	for i = 1, 20 do
		w.Line.SetPath(route(points), i + 1)
		local t = os.clock()
		w.Line.Draw(X, Y, 0, 0)
		first = first + (os.clock() - t) * 50
	end
	jit.on()
	print(string.format("     rejoin frame %.3f ms, first frame %.3f ms", ms, first))
	assert(ms < 1 and first < 1, "too slow")
end)

test("fade out with nothing to call", function()
	local w = topdown()
	w.Line.SetPath(route({ { 0, 0 }, { 100, 0 } }), 1)
	w.Line.FadeOut()
	w.client.step(60)
	assert(w.Line.Draw(X, Y, 0, 1) == nil, "not cleared")
end)

---------------------------------------------------------------- the line and the character
-- the line runs north from the player's feet; the camera looks `yaw` round from north
local function facing(pitch, zoom, yaw, mounted)
	local w = world()
	local client, Camera = w.client, w.Camera
	client.mounted = mounted or false
	client.player.facing, client.camera.yaw = yaw, yaw
	client.camera.pitch, client.camera.zoom = pitch, zoom
	client.camera.pivot = mounted and 1.8 + 1.17 or 1.8
	local driver = CreateFrame("Frame")
	driver:SetScript("OnUpdate", function(_, dt) w.usable = Camera.Update(dt) end)
	Camera.Start()
	client.mouse.right = true
	client.camera.pitch = 0.35
	client.step(60)
	-- tipped down from there, as a player does it
	for i = 1, 60 do
		client.camera.pitch = 0.35 + (pitch - 0.35) * i / 60
		client.step(1)
	end
	client.step(60)
	-- From close overhead no waypoint fits on the screen and the camera cannot be solved (with or without this
	-- fading), so the true camera stands in: the fading is what is under test.
	if not w.usable then
		assert(pitch > 1 and zoom <= 5, string.format("camera not solved at pitch %.2f zoom %d: %s", pitch, zoom, Camera.status))
		local cy, sy, cp, sp, pivot = cos(yaw), sin(yaw), cos(pitch), sin(pitch), client.camera.pivot
		Camera.View = function(x, y, z)
			x, y, z = x - X, y - Y, z - pivot
			return x * sy - y * cy, x * sp * cy + y * sp * sy + z * cp, x * cp * cy + y * cp * sy - z * sp + zoom
		end
		Camera.Origin = function() return X - zoom * cp * cy, Y - zoom * cp * sy, pivot + zoom * sp end
		local f = 0.98156 * client.height
		Camera.Screen = function(right, up, depth)
			return client.width / 2 + f * right / depth, client.height / 2 + f * up / depth
		end
	end
	w.Line.SetPath(route({ { 0, 0, 0 }, { 200, 0, 0 } }), 1)
	return w
end

-- the yards along the line of the point between two corners
local function along(client, a, b)
	local cx, cy = (a[1] + b[1]) / 2, (a[2] + b[2]) / 2
	local found, best = nil, huge
	for at = 0, 160, 0.025 do
		local x, y, depth = client.project(X + at, Y, 0)
		local d = depth > 0.5 and (x - cx) ^ 2 + (y - cy) ^ 2 or huge
		if d < best then found, best = at, d end
	end
	return found
end

-- the share of its strength each core quad has, with the pixels from the true body's middle line to the quad
local function strengths(w)
	w.Line.Draw(X, Y, 0, 0)
	local client = w.client
	local height = client.camera.pivot * 1.15
	local yaw = client.camera.yaw
	local sx, sy = client.project(X, Y, 0)
	local hx, hy = client.project(X, Y, height)
	local mx, my = client.project(X, Y, height / 2)
	local ex = client.project(X + 0.5 * sin(yaw), Y - 0.5 * cos(yaw), height / 2)
	local radius = abs(ex - mx)
	local all = {}
	local core = quads(w)
	for _, q in ipairs(core) do
		local cx, cy = (q[1][1] + q[2][1] + q[3][1] + q[4][1]) / 4, (q[1][2] + q[2][2] + q[3][2] + q[4][2]) / 4
		-- between the yards along the line of its two ends, to the
		-- sixteenth: the line is cut into half yards and yards, and their quarters
		local mid = math.floor((along(client, q[1], q[2]) + along(client, q[3], q[4])) * 8 + 0.5) / 16
		local full = 0.85 * min(1, (150 - mid) / 12) * min(1, (mid - 1.5) / 3)
		local span = (hx - sx) ^ 2 + (hy - sy) ^ 2
		local t = span > 0 and max(0, min(1, ((cx - sx) * (hx - sx) + (cy - sy) * (hy - sy)) / span)) or 0
		local off = sqrt((cx - sx - t * (hx - sx)) ^ 2 + (cy - sy - t * (hy - sy)) ^ 2)
		if full > 0.02 then all[#all + 1] = { share = q.color[4] / full, off = off, mid = mid } end
	end
	return all, radius
end

test("the line beyond the character fades behind their body, and only there", function()
	for _, pitch in ipairs({ 0.1, 0.35, 0.8, 1.3 }) do
		for _, zoom in ipairs({ 5, 15, 30 }) do
			local hidden, clear = 0, 0
			-- straight behind, and turned so that the line leaves the body to one side
			for _, yaw in ipairs({ 0, 0.5 }) do
			local all, radius = strengths(facing(pitch, zoom, yaw))
			for _, q in ipairs(all) do
				local where = string.format("pitch %.2f zoom %d, %.1f yd on, %.0f px off the body", pitch, zoom, q.mid, q.off)
				if q.off <= radius * 0.4 then
					assert(q.share >= 0.25 - 1e-9 and q.share <= 0.4, where .. ": strength " .. q.share)
					hidden = hidden + 1
				elseif q.off >= radius * 1.7 + 6 then
					assert(q.share >= 0.95, where .. ": strength " .. q.share)
					clear = clear + 1
				end
			end
			end
			-- from steeply above, the body is in front of nothing the line reaches
			assert(hidden > 0 or pitch > 1, "nothing behind the body at pitch " .. pitch .. " zoom " .. zoom)
			assert(clear > 0, "nothing clear of the body at pitch " .. pitch .. " zoom " .. zoom)
		end
	end
end)

test("the line between the camera and the character stays", function()
	for _, pitch in ipairs({ 0.1, 0.35, 0.8, 1.3 }) do
		for _, zoom in ipairs({ 5, 15, 30 }) do
			-- looking south, the route comes towards the camera
			for _, q in ipairs(strengths(facing(pitch, zoom, math.pi))) do
				assert(q.share >= 0.95, "pitch " .. pitch .. " zoom " .. zoom .. ", " .. q.mid .. " yd: " .. q.share)
			end
		end
	end
end)

test("a mounted character hides more of the line", function()
	local function faded(mounted)
		local n = 0
		for _, q in ipairs(strengths(facing(0.35, 15, 0.12, mounted))) do
			if q.share < 0.5 then n = n + 1 end
		end
		return n
	end
	local on_foot, riding = faded(false), faded(true)
	assert(riding > on_foot, on_foot .. " quads on foot, " .. riding .. " mounted")
end)

test("turning the camera past the body neither flickers nor cuts a hard edge", function()
	local w = facing(0.2, 12, -0.3)
	local client = w.client
	local last, worst, least = {}, 0, 1
	for frame = 0, 120 do
		client.camera.yaw = -0.3 + frame * 0.005
		client.player.facing = client.camera.yaw
		client.step(1)
		for _, q in ipairs((strengths(w))) do
			-- quads are told apart by the quarter yard of line they are on
			local key = math.floor(q.mid * 4)
			if last[key] and last[key].frame == frame - 1 then worst = max(worst, abs(q.share - last[key].share)) end
			last[key] = { share = q.share, frame = frame }
			least = min(least, q.share)
		end
	end
	print(string.format("     most change in a frame %.2f, faintest %.2f", worst, least))
	assert(least < 0.4, "the body never covered the line")
	assert(least >= 0.25 - 1e-9, "the line went out behind the body: " .. least)
	assert(worst <= 0.25, "a change of " .. worst .. " in one frame")
end)

-- no frame of a trip may take long: a new route is cut up and its ground looked up a little at a time
test("a 20,000 yd route over real terrain: every frame under 3 ms, the median under 1", function()
	local client = dofile("tests/client.lua")
	NaviPathData = {}
	for file in assert(io.open("Navi_Maps/Terrain/Terrain.xml")):read("*a"):gmatch('<Script file="([^"]+)"') do
		dofile("Navi_Maps/Terrain/" .. file)
	end
	local ns = client.load("Navi/Camera.lua")
	client.load("Navi/Terrain.lua")
	client.load("Navi/Extras.lua")
	client.load("Navi/Line.lua")
	local Camera, Line = ns.Camera, ns.Line
	client.player.facing, client.camera.yaw = 0, 0
	local points = {}
	for i = 0, 200 do points[i + 1] = { map = 0, x = X - i * 8, y = Y + i % 2 * 100, z = ns.Terrain.Height(0, X - i * 8, Y + i % 2 * 100) } end
	local times, revision, frame = {}, 0, 0
	local north, west = points[1].x, points[1].y
	local driver = CreateFrame("Frame")
	driver:SetScript("OnUpdate", function(_, dt)
		local start = debugprofilestop()
		Camera.Update(dt)
		-- a new route every 5 s, as a player who keeps straying gets
		if frame % 300 == 0 then
			revision = revision + 1
			Line.SetPath(points, revision)
		end
		Line.Draw(north, west, ns.Terrain.Height(0, north, west), GetTime())
		times[#times + 1] = debugprofilestop() - start
	end)
	Camera.Start()
	client.mouse.right = true
	jit.off()
	jit.flush()
	for i = 0, 899 do
		frame = i
		-- along the first leg
		north, west = X - i % 300 * 7 / 60 * 0.6, Y + i % 300 * 7 / 60 * 0.8
		client.player.x, client.player.y = north, west
		client.step(1)
	end
	jit.on()
	driver:SetScript("OnUpdate", nil)
	NaviPathData = nil
	table.sort(times)
	local median, worst = times[math.ceil(#times / 2)], times[#times]
	print(string.format("     median %.3f ms, worst %.2f ms", median, worst))
	assert(Line.feet and median < 1 and worst < 3, "median " .. median .. " ms, worst " .. worst .. " ms")
end)

-- the line from the player on, where they stand beside the route: { north, west } of each piece's near end, and its turn
test("beside the route: the line begins at the player and comes over to it", function()
	for _, off in ipairs({ 0.5, 3, 8, 12, 14.9 }) do
		local w = topdown()
		w.Line.SetPath(route({ { 0, 0 }, { 300, 0 } }), 1)
		w.Line.Draw(X + 50, Y + off, 0, 0)
		local core = quads(w)
		local north, west = middle(w, core[1][1], core[1][2])
		assert(sqrt((north - 50) ^ 2 + (west - off) ^ 2) <= 1.8, off .. " yd off it begins at " .. north .. ", " .. west)
		local last, back = west, nil
		for _, q in ipairs(core) do
			local n, at = middle(w, q[3], q[4])
			assert(at <= last + 1e-6 and last - at <= 1, "a step from " .. last .. " to " .. at)
			if at < 0.01 then back = back or n end
			last = at
		end
		assert(back and back <= 50 + 37, "back on the route at " .. tostring(back))
		assert(back >= 50 + 25, "a short, sharp bend, back at " .. back)
	end
end)

test("beside the route: past 15 yd it is drawn where it is, and walking about moves the near end with the player", function()
	local w = topdown()
	w.Line.SetPath(route({ { 0, 0 }, { 300, 0 } }), 1)
	w.Line.Draw(X + 50, Y + 20, 0, 0)
	local _, west = middle(w, quads(w)[1][1], quads(w)[1][2])
	near(west, 0, 1e-6, "20 yd off")
	local p, before = walker(w, 50, 0), nil
	p.each = function()
		local core = quads(w)
		local north, at = middle(w, core[1][1], core[1][2])
		assert(sqrt((north - p.north) ^ 2 + (at - p.west) ^ 2) <= 2, "it begins at " .. north .. ", " .. at)
		assert(not before or abs(at - before) < 0.3, "a jump from " .. tostring(before) .. " to " .. at)
		before = at
	end
	p.to(60, 10)
	p.to(80, -10)
	p.to(120, 0)
end)

-- as by a hedge at the edge of a road: the route keeps to one side of it, and turns away from that sharply
local KINKED = { { -10, -2 }, { 0, -2 }, { 12, -5 }, { 24, 1 }, { 60, 1 }, { 120, 1 } }

test("a kink just ahead is not gone into: one long bend, with no corner in it", function()
	local w_
	local function turning(core, till)
		local all, most, was = 0, 0, nil
		for _, q in ipairs(core) do
			local n1, w1 = middle(w_, q[1], q[2])
			local n2, w2 = middle(w_, q[3], q[4])
			if n2 > till then break end
			local at = math.atan2(w2 - w1, n2 - n1)
			if was then all, most = all + abs(at - was), max(most, abs(at - was)) end
			was = at
		end
		return math.deg(all), math.deg(most)
	end
	w_ = topdown()
	w_.Line.SetPath(route(KINKED), 1)
	w_.Line.Draw(X, Y + 2, 0, 0)
	local all, most = turning(quads(w_), 34)
	w_ = nil
	print(string.format("     turns %.0f degrees in all, %.1f at most from piece to piece", all, most))
	assert(all < 35 and most < 5, "turns " .. all .. ", at once " .. most)
end)

test("the long bend moves smoothly as the player walks past kinks, on the route and beside it", function()
	for _, side in ipairs({ 0, 3, -4 }) do
		local w = topdown()
		w.Line.SetPath(route({ { -10, -2 }, { 0, -2 }, { 12, -5 }, { 24, 1 }, { 40, 1 }, { 50, 10 }, { 60, 10 }, { 75, 4 }, { 140, 4 } }), 1)
		local p, before, worst = walker(w, 0, side), nil, 0
		p.each = function()
			local at = {} -- the line's place 8, 16 and 24 yd on
			for _, q in ipairs(quads(w)) do
				local n1, w1 = middle(w, q[1], q[2])
				local n2, w2 = middle(w, q[3], q[4])
				for _, on in ipairs({ 8, 16, 24 }) do
					local north = p.north + on
					if n1 <= north and n2 > north then at[on] = w1 + (w2 - w1) * (north - n1) / (n2 - n1) end
				end
			end
			for on, west in pairs(at) do
				if before and before[on] then worst = max(worst, abs(west - before[on])) end
			end
			before = at
		end
		p.to(80, side)
		print(string.format("     %d yd to the side: at most %.2f yd a frame", side, worst))
		assert(worst < 0.45, "a jump of " .. worst .. " yd")
	end
end)

test("a bend to where it doubles back keeps to the way out", function()
	local w = topdown()
	w.Line.SetPath(route({ { 0, 0 }, { 60, 0 }, { 60, 12 }, { 0, 12 } }), 1)
	w.Line.Draw(X + 38, Y - 2, 0, 0)
	local far = 0
	for _, q in ipairs(quads(w)) do far = max(far, (middle(w, q[3], q[4]))) end
	assert(far > 54, "turns back at " .. far)
end)

os.exit(failures == 0 and 0 or 1)

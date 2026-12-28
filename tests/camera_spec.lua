local sin, cos, floor, sqrt = math.sin, math.cos, math.floor, math.sqrt
local RUN = 7 / 60 -- yards a frame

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

-- a fresh game with the addon loaded and a driver that runs the camera every frame
local function world()
	local client = dofile("tests/client.lua")
	local Camera = client.load("Navi/Camera.lua").Camera
	local driver = CreateFrame("Frame")
	local w = { client = client, Camera = Camera }
	driver:SetScript("OnUpdate", function(_, dt) w.usable = Camera.Update(dt) end)
	return w
end

local function run_along(client, yaw)
	client.player.x = client.player.x + RUN * cos(yaw)
	client.player.y = client.player.y + RUN * sin(yaw)
end

local function set(client, facing, pitch)
	client.player.facing, client.camera.yaw = facing, facing
	if pitch then client.camera.pitch = pitch end
end

-- pixels between the truth and Navi for a ground point 15 yd ahead of the camera
local function miss(w)
	local c = w.client
	local x = c.player.x + 15 * cos(c.camera.yaw)
	local y = c.player.y + 15 * sin(c.camera.yaw)
	local tx, ty = c.project(x, y, 0)
	local sx, sy = w.Camera.Screen(w.Camera.View(x, y, 0))
	return sqrt((tx - sx) ^ 2 + (ty - sy) ^ 2)
end

local function p95(w, step)
	w.Camera.Start()
	local errors = {}
	for i = 1, 600 do
		step(w.client, i)
		w.client.step(1)
		if i > 20 then
			assert(w.usable, "camera not usable at frame " .. i .. " (" .. w.Camera.status .. ")")
			errors[#errors + 1] = miss(w)
		end
	end
	table.sort(errors)
	return errors[floor(#errors * 0.95)]
end

local function accuracy(name, limit, step)
	test(name, function()
		local got = p95(world(), step)
		print(string.format("     p95 %.2f px (limit %g)", got, limit))
		assert(got < limit, "p95 " .. got)
	end)
end

accuracy("running forward", 1, function(c) run_along(c, 1) end)

accuracy("right mouse turning", 6, function(c, i)
	c.mouse.right = true
	set(c, 1 + 1.5 * sin(i / 40), 0.4 + 0.2 * sin(i / 30))
end)

accuracy("running and turning", 6, function(c, i)
	c.mouse.right = true
	set(c, 1 + 1.5 * sin(i / 40), 0.4 + 0.2 * sin(i / 30))
	run_along(c, c.player.facing)
end)

accuracy("running and keyboard turning", 6, function(c, i)
	set(c, 1 + 1.5 * sin(i / 40))
	run_along(c, c.player.facing)
end)

accuracy("full spin", 6, function(c, i) set(c, 1 + i / 60 * 2) end)

accuracy("left drag orbit", 25, function(c, i)
	c.mouse.left = true
	c.camera.yaw = 1 + i / 60
end)

-- Review Focus 2: a wall or tree pushes the camera in while GetCameraZoom stays put
local function pull_in(i)
	if i < 200 then return nil end
	return 15 - 11 * math.min(1, (i - 199) / 10)
end

accuracy("wall pull-in, keyboard turning", 12, function(c, i)
	c.camera.zoom, c.camera.collision = 15, pull_in(i)
	set(c, 1 + 1.5 * sin(i / 40))
	run_along(c, c.player.facing)
end)

accuracy("wall pull-in, right mouse turning", 12, function(c, i)
	c.camera.zoom, c.camera.collision = 15, pull_in(i)
	c.mouse.right = true
	set(c, 1 + 1.5 * sin(i / 40))
	run_along(c, c.player.facing)
end)

accuracy("wall pull-in and release", 12, function(c, i)
	c.camera.zoom, c.camera.collision = 15, i < 400 and pull_in(i) or nil
	set(c, 1 + 1.5 * sin(i / 40))
	run_along(c, c.player.facing)
end)

accuracy("zooming", 6, function(c, i)
	if i % 60 == 0 then c.camera.zoom = 6 + (i / 60 % 3) * 6 end
	run_along(c, 1)
end)

---------------------------------------------------------------- height learning
-- a minute of play: running, with the right mouse held for four seconds in every six
local function play(w, seconds, step)
	w.Camera.Start()
	for i = 1, seconds * 60 do
		local c = w.client
		c.mouse.right = i % 360 < 240
		set(c, 1 + 0.3 * sin(i / 90))
		if step then step(c, i) else run_along(c, c.player.facing) end
		c.step(1)
	end
end

local function height_world()
	local w = world()
	w.client.camera.pivot, w.client.noise = 2.26, 0.16
	return w
end

test("height is learned over a minute of play", function()
	local w = height_world()
	play(w, 60)
	local learned = NaviDB and NaviDB.height and NaviDB.height["Human:foot"]
	print("     learned " .. tostring(learned))
	assert(learned and math.abs(learned - 2.26) < 0.15)
	local _, _, z = w.Camera.Origin()
	local c = w.client
	assert(math.abs(z - (learned + c.distance() * sin(c.camera.pitch))) < 0.2, "learned height is not in use")
end)

test("height is kept per mount and form", function()
	local w = height_world()
	w.client.mounted, w.client.camera.pivot = true, 3.2
	play(w, 60)
	local learned = NaviDB.height["Human:mount"]
	assert(learned and math.abs(learned - 3.2) < 0.15, tostring(learned))
	assert(NaviDB.height["Human:foot"] == nil)

	w = height_world()
	w.client.form = 1
	play(w, 60)
	assert(NaviDB.height["Human:form1"] and NaviDB.height["Human:foot"] == nil)
end)

test("nothing is learned from one place", function()
	local w = height_world()
	play(w, 60, function() end)
	assert(not (NaviDB and NaviDB.height and NaviDB.height["Human:foot"]))
end)

test("a zoom wrong by 0.3 yd in one place is not learned", function()
	local function stand(w, place)
		-- restart so that the jump between places is not read as the camera moving
		w.Camera.Stop()
		w.client.player.x = -9000 + 50 * place
		w.Camera.Start()
		for _ = 1, 600 do
			w.client.mouse.right = true
			w.client.step(1)
		end
	end
	local function learned() return NaviDB and NaviDB.height and NaviDB.height["Human:foot"] end

	-- two good places and a third where the camera is drawn 0.3 yd nearer, or farther, than GetCameraZoom says
	local w
	for _, wrong in ipairs({ 0.3, -0.3 }) do
		w = height_world()
		stand(w, 0)
		stand(w, 1)
		local honest = GetCameraZoom
		GetCameraZoom = function() return honest() + wrong end
		stand(w, 2)
		assert(learned() == nil, "learned " .. tostring(learned()) .. " with the zoom off by " .. wrong)
		GetCameraZoom = honest
	end

	-- an honest third place does learn, so the cases above were rejected for their zoom
	stand(w, 3)
	assert(learned() and math.abs(learned() - 2.26) < 0.15, "three honest places")
end)

test("no height learning with the camera zoomed close", function()
	local w = height_world()
	w.client.camera.zoom = 4
	play(w, 60)
	assert(not (NaviDB and NaviDB.height))
end)

---------------------------------------------------------------- the waypoint
local function original_waypoint(client)
	client.waypoint = UiMapPoint.CreateFromCoordinates(1429, 0.25, 0.75)
	client.tracked = true
	return UiMapPoint.CreateFromCoordinates(1429, 0.25, 0.75)
end

test("stop gives the waypoint back; start and stop are safe twice", function()
	local w = world()
	local original = original_waypoint(w.client)
	w.Camera.Start()
	w.Camera.Stop()
	assert(w.client.waypoint == original and w.client.tracked == true)

	w.Camera.Start()
	w.Camera.Start()
	w.client.step(120)
	assert(w.client.waypoint ~= original)
	w.Camera.Start()
	w.Camera.Stop()
	w.Camera.Stop()
	assert(w.client.waypoint == original and w.client.tracked == true)
	assert(w.Camera.Saved() == nil)
end)

test("no waypoint before, none after", function()
	local w = world()
	w.Camera.Start()
	w.client.step(30)
	w.Camera.Stop()
	assert(w.client.waypoint == nil and w.client.tracked == false)
end)

test("the saved state is plain data", function()
	local w = world()
	original_waypoint(w.client)
	w.client.quest = 176
	w.Camera.Start()
	w.client.step(30)
	local s = w.Camera.Saved()
	assert(s.map == 1429 and s.x == 0.25 and s.y == 0.75 and s.tracked == true and s.quest == 176)
	for _, v in pairs(s) do assert(type(v) ~= "table" and type(v) ~= "function") end
	assert(w.Camera.status == "ok" and w.usable, "a tracked quest must not stop the camera")
	w.Camera.Stop()
	assert(w.client.quest == 176)
end)

test("a quest picked mid-trip is restored and the camera carries on", function()
	local w = world()
	w.Camera.Start()
	w.client.step(60)
	C_SuperTrack.SetSuperTrackedQuestID(42)
	w.client.step(120)
	assert(w.usable and w.Camera.status == "ok", w.Camera.status)
	w.Camera.Stop()
	assert(w.client.quest == 42)
end)

test("another pin set mid-trip comes back at the end", function()
	local w = world()
	original_waypoint(w.client)
	w.Camera.Start()
	w.client.step(120)
	local theirs = UiMapPoint.CreateFromCoordinates(1429, 0.6, 0.6)
	w.client.waypoint = UiMapPoint.CreateFromCoordinates(1429, 0.6, 0.6)
	w.client.fire("USER_WAYPOINT_UPDATED")
	w.client.step(120)
	assert(w.Camera.status == "ok" and w.usable, w.Camera.status)
	w.Camera.Stop()
	assert(w.client.waypoint == theirs)
end)

test("an addon that keeps taking the waypoint is not fought every frame", function()
	local w = world()
	w.Camera.Start()
	w.client.step(120)
	local theirs = UiMapPoint.CreateFromCoordinates(1429, 0.6, 0.6)
	local addon = CreateFrame("Frame")
	addon:SetScript("OnUpdate", function()
		w.client.waypoint = theirs
		w.client.fire("USER_WAYPOINT_UPDATED")
	end)
	w.client.attempts = 0
	w.client.step(600)
	print("     attempts " .. w.client.attempts)
	assert(w.client.attempts <= 11 and w.Camera.status == "blocked")
	assert(not w.usable)

	addon:SetScript("OnUpdate", nil)
	w.client.step(300)
	assert(w.Camera.status == "ok" and w.usable, "recovers once left alone")
	w.Camera.Stop()
	assert(w.client.waypoint == theirs)
end)

test("the game's marker is hidden only while started", function()
	local w = world()
	w.client.step(2)
	assert(SuperTrackedFrame.alpha == 1)
	w.Camera.Start()
	w.client.step(2)
	assert(SuperTrackedFrame.alpha == 0)
	w.Camera.Stop()
	w.client.step(2)
	assert(SuperTrackedFrame.alpha == 1)
	w.Camera.Start()
	w.Camera.Stop()
	w.Camera.Start()
	w.client.step(2)
	assert(SuperTrackedFrame.alpha == 0)
end)

---------------------------------------------------------------- losing it
test("an unsolvable camera stays usable for 0.25 s", function()
	local w = world()
	w.Camera.Start()
	w.client.step(60)
	assert(w.usable and w.Camera.status == "ok")
	w.client.markerHidden = true
	local frames = 0
	for _ = 1, 60 do
		w.client.step(1)
		if not w.usable then break end
		frames = frames + 1
	end
	assert(frames >= 14 and frames <= 16, "usable for " .. frames .. " frames")
	assert(w.Camera.status == "lost")
	w.client.markerHidden = false
	w.client.step(30)
	assert(w.usable and w.Camera.status == "ok")
end)

test("nothing is usable before the first solve", function()
	local w = world()
	w.client.markerHidden = true
	w.Camera.Start()
	w.client.step(1)
	assert(w.usable == false)
	w.client.step(60)
	assert(w.usable == false and w.Camera.status == "lost")
end)

test("secret values hide the line without an error", function()
	local w = world()
	w.Camera.Start()
	w.client.step(60)
	w.client.secret(true)
	for _ = 1, 30 do
		w.client.step(1)
		assert(w.usable == false and w.Camera.status == "nowhere", w.Camera.status)
	end
	assert(w.Camera.Player() == nil)
	w.client.secret(false)
	w.client.step(60)
	assert(w.usable and w.Camera.status == "ok", w.Camera.status)
end)

test("secret from the start, and stop while secret", function()
	local w = world()
	local original = original_waypoint(w.client)
	w.client.secret(true)
	w.Camera.Start()
	w.client.step(5)
	assert(w.usable == false and w.Camera.status == "nowhere")
	w.Camera.Stop()
	assert(w.client.waypoint == original)
end)

---------------------------------------------------------------- the player
test("Player gives the continent and world position", function()
	local w = world()
	local map, x, y = w.Camera.Player()
	assert(map == 0 and math.abs(x + 9000) < 1e-6 and math.abs(y - 100) < 1e-6)
	w.client.uiMap, w.client.player.x, w.client.player.y = 1430, 6341, 557
	map, x, y = w.Camera.Player()
	assert(map == 1 and math.abs(x - 6341) < 1e-6 and math.abs(y - 557) < 1e-6)
end)

test("changing continent carries on", function()
	local w = world()
	w.Camera.Start()
	w.client.step(60)
	w.client.uiMap, w.client.player.x, w.client.player.y = 1430, 6341, 557
	w.client.step(60)
	assert(w.usable and w.Camera.status == "ok", w.Camera.status)
	assert(miss(w) < 1)
end)

test("Origin is the camera", function()
	local w = world()
	w.Camera.Start()
	w.client.step(60)
	local c = w.client
	local x, y, z = w.Camera.Origin()
	local d, p, a = c.distance(), c.camera.pitch, c.camera.yaw
	assert(math.abs(x - (c.player.x - d * cos(p) * cos(a))) < 0.05)
	assert(math.abs(y - (c.player.y - d * cos(p) * sin(a))) < 0.05)
	assert(math.abs(z - (c.camera.pivot + d * sin(p))) < 0.05)
end)

test("loading makes no globals and leaves no OnUpdate", function()
	local client = dofile("tests/client.lua")
	local before = {}
	for k in pairs(_G) do before[k] = true end
	local Camera = client.load("Navi/Camera.lua").Camera
	Camera.Start()
	Camera.Update(1 / 60)
	Camera.Stop()
	for k in pairs(_G) do assert(before[k] or k == "NaviDB", "new global " .. k) end
	for _, f in ipairs(client.frames) do assert(not f.scripts.OnUpdate) end
	assert(not Camera.overlay:IsShown())
end)

os.exit(failures == 0 and 0 or 1)

local sin, cos, floor, sqrt, abs, max = math.sin, math.cos, math.floor, math.sqrt, math.abs, math.max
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

-- how far Navi has the player's feet, and the ground 10 yd on, from the truth: across and up, in pixels
local function errors(w)
	local c, found = w.client, {}
	for i, on in ipairs({ 0, 10 }) do
		local x, y = c.player.x + on * cos(c.camera.yaw), c.player.y + on * sin(c.camera.yaw)
		local tx, ty = c.project(x, y, 0)
		local sx, sy = w.Camera.Screen(w.Camera.View(x, y, 0))
		found[i] = { sx - tx, sy - ty }
	end
	return found
end

local function change(now, before)
	local most = 0
	for i, e in ipairs(now) do most = max(most, sqrt((e[1] - before[i][1]) ^ 2 + (e[2] - before[i][2]) ^ 2)) end
	return most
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

-- The waypoint is moved about once a second in a run, and the marker is where the last one was for a frame or more
for _, case in ipairs({ { "a slope behind pushing the camera in and out", push = true }, { "a marker late to the new waypoint", late = 5 },
	{ "both", push = true, late = 2 } }) do
	for _, speed in ipairs({ 1, 2 }) do
		test("a run with " .. case[1] .. " at " .. 7 * speed .. " yd/s: no step where the waypoint is moved", function()
			local w = world()
			local c = w.client
			c.camera.zoom, c.camera.pitch, c.late = 15, 0.233, case.late or 0
			w.Camera.Start()
			local attempts, since, before, moves, worst = 0, 99, nil, 0, 0
			for i = 1, 1200 do
				for _ = 1, speed do run_along(c, 1) end
				if case.push then c.camera.collision = 12 + 8 * sin(i / 20) end
				c.step(1)
				since = since + 1
				if c.attempts ~= attempts then attempts, since, moves = c.attempts, 0, moves + 1 end
				local off = errors(w)
				if i > 60 then
					assert(w.usable, "lost")
					if since <= 12 then worst = max(worst, change(off, before)) end
				end
				before = off
			end
			print(string.format("     %d moves, the largest step %.1f px", moves, worst))
			assert(moves > 10 and worst < 10)
		end)
	end
end

-- On a winding way the waypoint comes to be beside the player, from where it hardly tells how far down the camera looks:
-- a height a little off then upsets all. The right button is held, or not, or pressed and let go on the way.
for _, button in ipairs({ "held", "not held", "pressed and let go" }) do
	for _, speed in ipairs({ 1, 2 }) do
		test("a winding run at " .. 7 * speed .. " yd/s, the right button " .. button .. ": no step, the height being off", function()
			local w = world()
			local c = w.client
			c.camera.zoom, c.camera.pitch, c.camera.pivot = 15, 0.233, 1.856 -- taken for 1.8
			w.Camera.Start()
			local before, worst, aside, turned = nil, 0, button == "held" and 0 or 0.15, 1
			for i = 1, 3600 do
				local held = button == "held" or button == "pressed and let go" and i % 260 >= 130
				-- pressed, the character turns to where the camera looks, and it stays behind them from then on
				if held then turned, aside = turned + aside, 0 end
				c.mouse.right = held
				c.player.facing = turned + 1.2 * sin(i / 70)
				c.camera.yaw = c.player.facing + aside
				c.camera.collision = 14 + 7 * sin(i / 37)
				for _ = 1, speed do run_along(c, c.player.facing) end
				c.step(1)
				local off = errors(w)
				if i > 60 then
					assert(w.usable, "lost")
					worst = max(worst, change(off, before))
				end
				before = off
			end
			print(string.format("     the largest step %.1f px", worst))
			assert(worst < 10)
		end)
	end
end

test("a camera the game swings back behind the player is no wall, the height being off", function()
	local w = world()
	local c = w.client
	local Setting = GetCVar
	function GetCVar(name) return name == "cameraSmoothStyle" and "4" or Setting(name) end
	c.camera.zoom, c.camera.pitch, c.camera.pivot = 15, 0.233, 1.87
	w.Camera.Start()
	local before, worst = nil, 0
	for i = 1, 3600 do
		c.player.facing = 1 + 0.5 * sin(i / 90)
		c.camera.yaw = c.camera.yaw + (c.player.facing - c.camera.yaw) * (1 - math.exp(-1 / 24))
		run_along(c, c.player.facing)
		c.step(1)
		local off = errors(w)
		if i > 60 then worst = max(worst, change(off, before)) end
		before = off
	end
	GetCVar = Setting
	assert(worst < 10, worst .. " px")
end)

-- The camera swings back by itself and something is behind it, both at once: neither is to be taken for the other
for _, style in ipairs({ "1", "2", "4" }) do
	for _, wall in ipairs({ "nothing", "a slope", "a wall closing in" }) do
		for _, way in ipairs({ "straight", "winding", "winding, the right button pressed and let go" }) do
			test("camera style " .. style .. ", " .. wall .. " behind, " .. way, function()
				local w = world()
				local c = w.client
				local Setting = GetCVar
				function GetCVar(name) return name == "cameraSmoothStyle" and style or Setting(name) end
				c.camera.zoom, c.camera.pitch, c.camera.pivot = 15, 0.233, 1.856 -- taken for 1.8
				w.Camera.Start()
				local before, worst, off, turned = nil, 0, 0, 1
				for i = 1, 1800 do
					local want = way == "straight" and 0 or 1.2 * sin(i / 72)
					local held = way:find("pressed") and i % 260 >= 130
					if held and not c.mouse.right then turned = c.camera.yaw - want end
					c.mouse.right = held or false
					c.player.facing = turned + want
					if held then
						c.camera.yaw = c.player.facing
					else
						c.camera.yaw = c.camera.yaw + (c.player.facing - c.camera.yaw) * (1 - math.exp(-1 / 24))
					end
					if wall == "a slope" then c.camera.collision = 12.25 + 3.25 * math.cos(i / 90) end
					if wall == "a wall closing in" then c.camera.collision = 11.5 + 4 * math.cos(i / 360) end
					run_along(c, c.player.facing)
					c.step(1)
					local now = errors(w)
					if i > 60 then
						worst = max(worst, change(now, before))
						for _, one in ipairs(now) do off = max(off, sqrt(one[1] ^ 2 + one[2] ^ 2)) end
					end
					before = now
				end
				GetCVar = Setting
				print(string.format("     at most %.1f px off, the largest step %.1f px", off, worst))
				-- pressing the button stops the swing at once, which the marker shows a frame later: 10.5 px
				assert(off < 25 and worst < 12)
			end)
		end
	end
end

-- Let go of while looking down further than the game leaves it, the camera is brought back up to its limit by the game
-- (style 4), or stays (style 1): the first is no wall, and the second no reason to miss one
for _, case in ipairs({
	{ style = "4", limit = "23", to = 23, way = "straight", ["a slope"] = 0.02, ["a wall"] = 0.1 },
	{ style = "4", limit = "10", to = 10, way = "straight", ["a slope"] = 0.02, ["a wall"] = 0.13 },
	-- turning only once the tilt is at rest, right at the limit it is to be held to: with one a degree lower these fail
	{ style = "4", limit = "23", to = 23, way = "then turning with the keys", ["a slope"] = 0.02, ["a wall"] = 0.13 },
	{ style = "1", limit = "23", way = "winding", ["a slope"] = 0.02, ["a wall"] = 0.02 },
}) do
	for _, wall in ipairs({ "a slope", "a wall" }) do
		test(string.format("camera style %s, limit %s, let go of at 35 degrees, %s, %s behind", case.style, case.limit, case.way, wall), function()
			local w = world()
			local c = w.client
			local Setting = GetCVar
			local set = { cameraSmoothStyle = case.style, cameraPitchSmoothMax = case.limit }
			function GetCVar(name) return set[name] or Setting(name) end
			c.camera.zoom, c.camera.pitch, c.camera.pivot = 15, 0.233, 1.856 -- taken for 1.8
			w.Camera.Start()
			local all, far, turned = 0, 0, 1
			for i = 1, 3600 do
				local since = i % 600
				c.mouse.right = since < 120
				if since < 60 then
					c.camera.pitch = c.camera.pitch + (math.rad(35) - c.camera.pitch) * 0.1
				elseif since >= 120 and case.to then
					c.camera.pitch = c.camera.pitch + (math.rad(case.to) - c.camera.pitch) * 0.03
				end
				-- the keys turn 180 degrees a second: half a second one way, a second and a half on, then the other way
				if case.way == "then turning with the keys" and since >= 300 and i % 120 < 30 then
					turned = turned + (i % 240 < 120 and 1 or -1) * math.pi / 60
				end
				c.player.facing = turned + (case.way == "winding" and 0.5 * sin(i / 90) or 0)
				if c.mouse.right then
					c.camera.yaw = c.player.facing
				else
					c.camera.yaw = c.camera.yaw + (c.player.facing - c.camera.yaw) * (1 - math.exp(-1 / 24))
				end
				c.camera.collision = wall == "a slope" and 12.25 + 3.25 * math.cos(i / 90) or 11 + 5 * math.cos(i / 50)
				run_along(c, c.player.facing)
				c.step(1)
				if i > 120 then
					all = all + 1
					if miss(w) > 20 then far = far + 1 end
				end
			end
			GetCVar = Setting
			print(string.format("     %.1f%% of frames over 20 px off", 100 * far / all))
			-- while the game brings it back a wall is read as before the tilt was ever held to: 8.6 and 12.9% then
			assert(far / all < case[wall])
		end)
	end
end

-- a tilt the game changes by itself, though none was looked for, is not something behind for good
test("a camera that swings back is tilted with no button held: found again", function()
	local w = world()
	local c = w.client
	local Setting = GetCVar
	function GetCVar(name) return name == "cameraSmoothStyle" and "4" or Setting(name) end
	c.camera.zoom, c.camera.pitch = 15, 0.3
	w.Camera.Start()
	local off = 0
	for i = 1, 600 do
		c.camera.pitch = 0.3 + 0.2 * math.min(1, max(0, i - 100) / 60)
		run_along(c, 1)
		c.step(1)
		if i > 200 then off = max(off, miss(w)) end
	end
	GetCVar = Setting
	assert(off < 20, off .. " px")
end)

-- looking steeply down there may be no better place for the waypoint in sight, so it is not to be sought all the time
test("looking steeply down with a wall behind, the waypoint is not moved over and over", function()
	for _, pitch in ipairs({ 0.9, 1, 1.15 }) do
		for _, wall in ipairs({ 6, 9.5, 11 }) do
			if pitch < 1.1 or wall > 6 then
				local w = world()
				local c = w.client
				c.camera.zoom, c.camera.pitch, c.mouse.right = 15, 0.4, true
				w.Camera.Start()
				local moves = 0
				for i = 1, 1200 do
					c.camera.pitch = 0.4 + (pitch - 0.4) * math.min(1, i / 60)
					if i > 100 then c.camera.collision = max(wall, 15 - (i - 100) / 5) end
					run_along(c, 1)
					c.step(1)
					if i == 300 then moves = c.attempts end
					assert(i < 100 or w.usable, "lost")
				end
				moves = (c.attempts - moves) / 15
				assert(moves < 4, string.format("%.1f moves a second at %.2f, wall %.1f", moves, pitch, wall))
			end
		end
	end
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

test("nothing is learned while jumping or falling", function()
	local w = height_world()
	w.client.load("Navi/Air.lua")
	w.client.falling = true
	play(w, 60)
	assert(not (NaviDB and NaviDB.height and NaviDB.height["Human:foot"]), "learned in the air")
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

test("a quest another addon tracks again straight after the marker takes over is not picked (Forever Routes)", function()
	local w = world()
	w.client.quest = 176
	local set = C_SuperTrack.SetSuperTrackedQuestID
	local guide = true
	C_SuperTrack.SetSuperTrackedQuestID = function(id)
		set(id)
		if guide and id == 0 then C_Timer.After(0.05, function() set(176) end) end
	end
	w.Camera.Start()
	for _ = 1, 240 do
		w.client.step(1)
		assert(w.Camera.Picked() == nil, "handed back, taken for picked")
	end
	assert(w.Camera.Focus() == 176, "the focus")
	guide = false
	w.client.step(120)
	set(0)
	w.client.step(120)
	set(176)
	w.client.step(2)
	assert(w.Camera.Picked() == 176, "picked by the player later")
	C_SuperTrack.SetSuperTrackedQuestID = set
	w.Camera.Stop()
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

---------------------------------------------------------------- a camera that turns on its own
local function percentile(errors, q)
	table.sort(errors)
	return errors[math.max(1, floor(#errors * q))]
end

-- run for n frames, moving the camera with turn(i); returns the errors and whether every frame was usable
local function drive(w, n, turn)
	local errors, all = {}, true
	for i = 1, n do
		if turn then turn(i) end
		if w.moving then run_along(w.client, w.client.player.facing) end
		w.client.step(1)
		all = all and w.usable
		errors[#errors + 1] = miss(w)
	end
	return errors, all
end

-- left-drag the camera away, let go, then let it swing back behind the player at rate rad/s (nil: at once)
local function swing_back(zoom, rate, drag, moving)
	local w = world()
	local c = w.client
	c.camera.zoom, w.moving = zoom, moving
	w.Camera.Start()
	drive(w, 120)
	c.mouse.left = true
	drive(w, 90, function(i) c.camera.yaw = 1 + drag * i / 90 end)
	c.mouse.left = false
	drive(w, 30)
	local left = drag
	local during = drive(w, rate and math.ceil(math.abs(drag) / rate * 60) or 1, function()
		local step = rate and math.min(math.abs(left), rate / 60) or math.abs(left)
		left = left - (left > 0 and step or -step)
		c.camera.yaw = 1 + left
	end)
	drive(w, 30)
	local after, all = drive(w, 180)
	return percentile(during, 0.5), percentile(during, 1), percentile(after, 1), all, w.Camera.status
end

for _, rate in ipairs({ 0.5, 1.5, 3, "snap" }) do
	for _, zoom in ipairs({ 8, 12 }) do
		test(string.format("camera swings back after a left drag: %s rad/s, zoom %d", rate, zoom), function()
			for _, drag in ipairs({ 1.5, -1.5 }) do
				for _, moving in ipairs({ true, false }) do
					local r = rate ~= "snap" and rate or nil
					local during, peak, after, all, status = swing_back(zoom, r, drag, moving)
					local where = string.format(" (drag %g, %s)", drag, moving and "running" or "standing")
					assert(after < 6, "after " .. after .. where)
					assert(all and status == "ok", status .. where)
					-- The marker is a frame behind, so a swinging camera is off by about a frame's turn (13 px per
					-- rad/s), and by up to six frames' turn while the marker leaves the screen and the moved waypoint settles.
					assert(not r or during < 6 + 15 * r, "during " .. during .. where)
					assert(not r or peak < 6 + 65 * r, "peak " .. peak .. where)
				end
			end
		end)
	end
end

-- camera keys or a saved view turn the camera away from the player's back with no mouse button held
for _, rate in ipairs({ 1.5, 3, "snap" }) do
	for _, zoom in ipairs({ 8, 12 }) do
		test(string.format("camera turns away on its own: %s rad/s, zoom %d", rate, zoom), function()
			for _, turn in ipairs({ 0.3, 1.5, -1.5, 3 }) do
				for _, moving in ipairs({ true, false }) do
					local w = world()
					local c = w.client
					c.camera.zoom, w.moving = zoom, moving
					w.Camera.Start()
					drive(w, 120)
					local frames = rate == "snap" and 1 or math.ceil(math.abs(turn) / rate * 60)
					drive(w, frames, function(i) c.camera.yaw = 1 + turn * i / frames end)
					drive(w, 120)
					local after, all = drive(w, 180)
					local where = string.format(" (turn %g, %s)", turn, moving and "running" or "standing")
					local worst = percentile(after, 1)
					assert(worst < 6, "after " .. worst .. where .. " " .. w.Camera.status)
					assert(all and w.Camera.status == "ok", w.Camera.status .. where)
				end
			end
		end)
	end
end

test("a camera it cannot see is searched for", function()
	for _, off in ipairs({ 1.5, -1.5, 2.5, 3.14 }) do
		local w = world()
		w.client.camera.yaw = 1 + off
		w.Camera.Start()
		w.client.step(180)
		assert(w.usable and miss(w) < 1, "camera " .. off .. " rad off: " .. w.Camera.status)
	end
end)

test("a lost solve starts over", function()
	local w = world()
	w.Camera.Start()
	w.client.step(60)
	w.client.markerHidden = true
	w.client.camera.yaw, w.client.player.facing = 3.5, 1
	w.client.step(60)
	w.client.markerHidden = false
	w.client.step(180)
	assert(w.usable and miss(w) < 1, w.Camera.status)
end)

---------------------------------------------------------------- what was there before the first pin of ours
local function pin(x) return UiMapPoint.CreateFromCoordinates(1429, x, 0.6) end

test("a pin and a quest picked before our first pin are kept", function()
	for _, wait in ipairs({ "none", "position" }) do
		local w = world()
		original_waypoint(w.client)
		w.Camera.Start()
		if wait == "position" then
			w.client.secret("position")
			w.client.step(30)
		end
		w.client.waypoint, w.client.tracked, w.client.quest = pin(0.6), false, 42
		w.client.secret(false)
		w.client.step(120)
		w.Camera.Stop()
		assert(w.client.waypoint == pin(0.6) and w.client.tracked == false, wait)
		assert(w.client.quest == 42, wait)
	end
end)

test("a pin cleared before our first pin stays cleared", function()
	local w = world()
	original_waypoint(w.client)
	w.Camera.Start()
	w.client.waypoint, w.client.tracked = nil, false
	w.client.step(120)
	w.Camera.Stop()
	assert(w.client.waypoint == nil)
end)

test("a waypoint that cannot be read is left alone", function()
	local w = world()
	original_waypoint(w.client)
	w.client.secret("waypoint")
	w.Camera.Start()
	w.client.attempts = 0
	w.client.step(120)
	assert(w.client.attempts == 0, "planted over it")
	assert(w.usable == false and w.Camera.status == "blocked", w.Camera.status)
	w.Camera.Stop()
	assert(w.client.waypoint == pin(0.25) or w.client.waypoint.position.x == 0.25)
	assert(w.client.tracked == true)
end)

test("an unreadable waypoint set mid-trip is left alone", function()
	local w = world()
	w.Camera.Start()
	w.client.step(120)
	w.client.waypoint = pin(0.6)
	w.client.secret("waypoint")
	w.client.attempts = 0
	w.client.step(120)
	assert(w.client.attempts == 0 and w.usable == false)
	w.Camera.Stop()
	assert(w.client.waypoint == pin(0.6))
end)

test("an old pin of ours put back is not taken for the player's", function()
	local w = world()
	local original = original_waypoint(w.client)
	w.Camera.Start()
	w.client.step(30)
	local first = C_Map.GetUserWaypoint()
	for _ = 1, 900 do
		run_along(w.client, 1)
		w.client.step(1)
	end
	assert(w.client.waypoint ~= first, "our pin should have moved")
	w.client.waypoint = first
	w.client.step(120)
	assert(w.usable and w.Camera.status == "ok", w.Camera.status)
	w.Camera.Stop()
	assert(w.client.waypoint == original)

	-- and after a stop, one left behind is not the player's either
	w.client.waypoint, w.client.tracked = first, true
	w.Camera.Start()
	w.client.step(120)
	assert(w.Camera.Saved().map == nil)
	w.Camera.Stop()
	assert(w.client.waypoint == nil)
end)

---------------------------------------------------------------- one secret value at a time
for _, kind in ipairs({ "position", "facing", "zoom", "marker", "waypoint", "quest", "form" }) do
	test("secret " .. kind .. " alone", function()
		local w = world()
		w.client.quest, w.client.form = 176, 1
		original_waypoint(w.client)
		w.Camera.Start()
		w.client.step(120)
		assert(w.usable, w.Camera.status)
		w.client.secret(kind)
		w.client.attempts = 0
		w.client.step(60)
		if kind == "quest" then
			assert(w.usable, "a quest we cannot read does not stop the camera")
		else
			assert(w.usable == false)
			local expected = { marker = "lost", waypoint = "blocked" }
			assert(w.Camera.status == (expected[kind] or "nowhere"), w.Camera.status)
		end
		w.client.secret(false)
		w.client.step(180)
		assert(w.usable and w.Camera.status == "ok", w.Camera.status)
		w.Camera.Stop()
		assert(w.client.quest == 176, "quest " .. tostring(w.client.quest))
		assert(w.client.waypoint.position.x == 0.25)
	end)
end

test("a shapeshift form that cannot be read is not learned as foot", function()
	local w = height_world()
	w.client.form = 1
	w.client.secret("form")
	play(w, 60)
	assert(not (NaviDB and NaviDB.height))
end)

---------------------------------------------------------------- walls: no mouse, camera behind the player
-- runs n frames with a wall easing in at frame 200; returns the errors and the worst status "ok" ending
local function into_a_wall(wall, ease, turn, orbit, noise)
	local w = world()
	local c = w.client
	c.camera.zoom, c.noise = 15, noise or 0
	w.Camera.Start()
	local errors = {}
	for i = 1, 600 do
		if orbit then
			-- a short left drag leaves the camera a little to one side
			c.mouse.left = i > 60 and i <= 90
			if c.mouse.left then c.camera.yaw = c.player.facing + orbit * (i - 60) / 30 end
		end
		c.player.facing = 1 + turn * i / 60
		if not c.mouse.left then c.camera.yaw = c.player.facing + (orbit and i > 90 and orbit or 0) end
		if i >= 200 then c.camera.collision = 15 - (15 - wall) * math.min(1, (i - 199) / ease) end
		run_along(c, c.player.facing)
		c.step(1)
		if i > 20 then errors[#errors + 1] = miss(w) end
	end
	local last = errors[#errors]
	table.sort(errors)
	return errors[floor(#errors * 0.95)], last, w.Camera.status
end

local function wall_test(name, ...)
	local args = { ... }
	test(name, function()
		local p, last, status = into_a_wall(unpack(args))
		print(string.format("     p95 %.1f px, last %.1f px, %s", p, last, status))
		assert(p < 20, "p95 " .. p)
		assert(not (status == "ok" and last > 100), "ok but " .. last .. " px off")
	end)
end

for _, turn in ipairs({ 0, 0.6 }) do
	for _, wall in ipairs({ 4, 6, 8, 11 }) do
		for _, ease in ipairs({ 10, 40 }) do
			wall_test(string.format("wall at %d eased over %d, turning %g", wall, ease, turn), wall, ease, turn)
		end
	end
end
-- a wall that closes in by well under 0.1 yd a frame must not be taken up into what counts as clear
for _, turn in ipairs({ 0, 0.6 }) do
	for _, wall in ipairs({ 4, 8, 11 }) do
		for _, ease in ipairs({ 100, 200 }) do
			wall_test(string.format("wall at %d creeping over %d, turning %g", wall, ease, turn), wall, ease, turn)
		end
	end
end
for _, orbit in ipairs({ 0.1, -0.1 }) do
	for _, ease in ipairs({ 10, 40 }) do
		wall_test(string.format("wall at 4 eased over %d with the camera %g rad aside", ease, orbit), 4, ease, 0, orbit)
	end
end

---------------------------------------------------------------- looking down
for _, pitch in ipairs({ 0.7, 1.0, 1.2 }) do
	for _, zoom in ipairs({ 8, 15, 25 }) do
		test(string.format("looking down at %g rad, zoom %d", pitch, zoom), function()
			for _, how in ipairs({ "standing", "running", "right mouse turning" }) do
				local w = world()
				local c = w.client
				c.camera.pitch, c.camera.zoom = pitch, zoom
				w.Camera.Start()
				local worst, lost, nearest, planted = 0, 0, 99, 0
				for i = 1, 600 do
					if how == "right mouse turning" then
						c.mouse.right = true
						set(c, 1 + 1.5 * sin(i / 40))
					end
					if how == "running" then run_along(c, c.player.facing) end
					c.step(1)
					if i > 90 and c.attempts > planted then
						local _, x, y = w.Camera.Player()
						local mx, my = c.waypoint.position.x, c.waypoint.position.y
						nearest = math.min(nearest, sqrt((-8000 - 3000 * my - x) ^ 2 + (1500 - 3000 * mx - y) ^ 2))
					end
					planted = c.attempts
					if i > 90 then
						if not w.usable then lost = lost + 1 end
						worst = math.max(worst, miss(w))
					end
				end
				assert(lost == 0 and w.Camera.status == "ok", how .. ": " .. w.Camera.status .. ", unusable " .. lost)
				assert(worst < 6, how .. ": " .. worst .. " px")
				-- only here does nothing 12 yd or more away fit on screen
				local limit = zoom == 8 and pitch >= 1 and 8 or 12
				assert(nearest >= limit - 0.01, how .. ": waypoint " .. nearest .. " yd away")
			end
		end)
	end
end

test("tilting down and back up keeps the camera", function()
	local w = world()
	local c = w.client
	w.Camera.Start()
	for i = 1, 600 do
		c.mouse.right = true
		c.camera.pitch = 0.4 + 0.8 * sin(math.min(i / 100, math.pi))
		run_along(c, 1)
		c.step(1)
		if i > 20 then assert(w.usable, "lost at frame " .. i .. ", pitch " .. c.camera.pitch) end
	end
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

---------------------------------------------------------------- other things the player tracks
local OTHERS = {
	mapPin = { function() C_SuperTrack.SetSuperTrackedMapPin(2, 6) end, "2 6" },
	content = { function() C_SuperTrack.SetSuperTrackedContent(1, 9) end, "1 9" },
	vignette = { function() C_SuperTrack.SetSuperTrackedVignette("Vignette-0-1") end, "Vignette-0-1" },
}
local function tracks(client, name)
	local value = client[name]
	return type(value) == "table" and value[1] .. " " .. value[2] or value
end
local function has(client, name, what)
	local got = tracks(client, name)
	assert(got == OTHERS[name][2], what .. ": wanted " .. OTHERS[name][2] .. ", got " .. tostring(got))
end
local function each(fn)
	for _, pins in ipairs({ "replaced", "kept" }) do
		for name, other in pairs(OTHERS) do
			local w = world()
			w.client.pins = pins
			fn(w, name, other[1], name .. " " .. pins)
		end
	end
end

test("a tracked map pin, content or vignette: the camera works meanwhile, and it is tracked again at the end", function()
	each(function(w, name, track, what)
		original_waypoint(w.client)
		track()
		local tracked = w.client.tracked
		w.Camera.Start()
		w.client.step(600)
		assert(w.usable and w.Camera.status == "ok", what .. ": " .. w.Camera.status)
		assert(w.client.attempts <= 3 and w.client.trackings <= 8, what .. ": it fights the game")
		w.Camera.Stop()
		has(w.client, name, what)
		assert(w.client.waypoint.position.x == 0.25 and w.client.tracked == tracked, what .. ": the waypoint")
	end)
end)

test("one tracked on the way is kept for the end, instead of or beside the quest from before", function()
	each(function(w, name, track, what)
		w.client.quest = 77
		w.Camera.Start()
		w.client.step(120)
		track()
		w.client.step(60)
		local settled = w.client.trackings
		w.client.step(300)
		assert(w.usable and w.Camera.status == "ok", what .. ": " .. w.Camera.status)
		assert(w.client.trackings == settled, what .. ": it fights the game")
		assert(w.Camera.Focus() == 77, what .. ": the focus")
		w.Camera.Stop()
		has(w.client, name, what)
		assert(w.client.quest == (w.client.pins == "kept" and 77 or 0), what .. ": the quest " .. w.client.quest)
	end)
end)

test("what was tracked last is what is tracked at the end", function()
	each(function(w, name, track, what)
		track()
		w.Camera.Start()
		w.client.step(120)
		C_SuperTrack.SetSuperTrackedQuestID(42)
		w.client.step(120)
		w.Camera.Stop()
		assert(w.client.quest == 42, what .. ": the quest")
		assert((tracks(w.client, name) ~= nil) == (w.client.pins == "kept"), what)

		w.Camera.Start()
		w.client.step(120)
		C_Map.SetUserWaypoint(UiMapPoint.CreateFromCoordinates(1429, 0.3, 0.4))
		C_SuperTrack.SetSuperTrackedUserWaypoint(true)
		w.client.step(120)
		w.Camera.Stop()
		assert(w.client.waypoint.position.x == 0.3 and w.client.tracked, what .. ": the player's new waypoint")
	end)
end)

test("one tracked is given back after a reload, and not over a newer one", function()
	each(function(w, name, track, what)
		track()
		w.Camera.Start()
		w.client.step(60)
		local saved, waypoint = w.Camera.Saved(), w.client.waypoint
		for _, v in pairs(saved) do assert(type(v) ~= "table") end
		for _, newer in ipairs({ false, true }) do
			w = world()
			w.client.pins = what:match("%S+$")
			w.client.waypoint, w.client.tracked = waypoint, true
			if newer then
				w.client.waypoint, w.client.quest = nil, 5
				C_Map.SetUserWaypoint(UiMapPoint.CreateFromCoordinates(1429, 0.3, 0.4))
			end
			w.Camera.Restore(saved)
			if newer then
				assert(w.client.quest == 5 and tracks(w.client, name) == nil, what .. ": over the newer")
			else
				has(w.client, name, what)
				assert(w.client.waypoint == nil, what .. ": our pin stays")
			end
		end
	end)
end)

test("a client without these functions, or that hides the values: no error, and nothing lost", function()
	each(function(w, name, track, what)
		for fn in pairs(C_SuperTrack) do
			if fn:find("MapPin") or fn:find("Content") or fn:find("Vignette") or fn:find("ClearAll") then C_SuperTrack[fn] = nil end
		end
		w.Camera.Start()
		w.client.step(60)
		assert(w.usable, what)
		w.Camera.Stop()

		w = world()
		w.client.pins = "kept"
		track()
		w.client.secret("pin")
		w.Camera.Start()
		w.client.step(120)
		w.client.secret(false)
		has(w.client, name, what .. ", hidden")
		w.client.step(120)
		assert(w.usable, what .. ", no longer hidden")
		w.Camera.Stop()
		has(w.client, name, what .. ", at the end")
	end)
end)

test("a quest handed in or dropped on the way is not tracked again", function()
	for _, event in ipairs({ "QUEST_TURNED_IN", "QUEST_REMOVED" }) do
		local w = world()
		w.client.quest = 77
		w.Camera.Start()
		w.client.step(60)
		w.client.fire(event, 5)
		assert(w.Camera.Saved().quest == 77, "another quest's " .. event)
		w.client.fire(event, 77)
		w.client.quest = 0
		w.client.step(60)
		w.Camera.Stop()
		assert(w.client.quest == 0, event)
	end
end)

test("a saved height that is no height, or not one this character can have, is not used", function()
	for _, damaged in ipairs({ 5, "x", { ["Human:foot"] = {} }, { ["Human:foot"] = "1.8" }, { ["Human:foot"] = 50 },
		{ ["Human:foot"] = 0 / 0 }, { ["Human:foot"] = -1 } }) do
		local w = world()
		NaviDB = { height = damaged }
		w.Camera.Start()
		w.client.step(60)
		local tall = w.Camera.Body()
		assert(w.usable and math.abs(tall - 1.8 * 1.15) < 1e-6, tostring(tall))
		-- and one can still be learnt
		play(w, 60)
		assert(type(NaviDB.height) == "table", "nothing learnt over " .. type(damaged))
		assert(math.abs(NaviDB.height["Human:foot"] - 1.8) < 0.3, "still " .. tostring(NaviDB.height["Human:foot"]))
	end
	NaviDB = nil
end)

test("a damaged saved waypoint is let be", function()
	for _, damaged in ipairs({ 5, "x", { map = "x" }, { map = 1429, x = {}, y = 0.5, tracked = true },
		{ quest = {}, mapPin = "x", content = 1, vignette = 5 }, { pinMap = 1429, pinX = "x", pinY = 1 } }) do
		local w = world()
		w.Camera.Restore(damaged)
		assert(w.client.waypoint == nil and w.client.quest == 0 and not w.client.mapPin and not w.client.content
			and not w.client.vignette)
		original_waypoint(w.client)
		w.Camera.Restore(damaged)
		assert(w.client.waypoint.position.x == 0.25, "the player's own")
	end
end)

test("the waypoint is given back even when the camera can no longer read what is tracked", function()
	local w = world()
	original_waypoint(w.client)
	w.Camera.Start()
	w.client.step(60)
	local read = C_SuperTrack.GetSuperTrackedQuestID
	C_SuperTrack.GetSuperTrackedQuestID = function() error("gone") end
	pcall(w.Camera.Stop)
	C_SuperTrack.GetSuperTrackedQuestID = read
	assert(w.client.waypoint.position.x == 0.25 and w.client.tracked, "not given back")
	w.Camera.Start()
	w.client.step(60)
	assert(w.usable, "not started again")
end)

---------------------------------------------------------------- the player's corpse
-- As a ghost, `ahead` yards from the body and `aside` off the way to it, which is `rise` yards over the feet. off: how
-- wrong Navi is about that height.
local function ghost(which, ahead, rise, off)
	local w = world()
	local c = w.client
	local body = { map = 0, x = c.player.x + ahead * cos(1.2), y = c.player.y + ahead * sin(1.2) }
	c.ghost, c.corpse, c.ghostMarker = true, body, which
	c.ground = function(_, x, y) return x == body.x and y == body.y and rise or 0 end
	w.body = { map = 0, x = body.x, y = body.y, Rise = function() return rise + (off or 0), nil, w.sure end }
	w.start = function()
		w.Camera.Start()
		w.Camera.Corpse(w.body)
	end
	return w
end

local function ghostly(w, step, from)
	w.start()
	local errors = {}
	for i = 1, 600 do
		step(w.client, i)
		w.client.step(1)
		if i > (from or 20) then
			assert(w.usable, "camera not usable at frame " .. i .. " (" .. w.Camera.status .. ")")
			errors[#errors + 1] = miss(w)
		end
	end
	table.sort(errors)
	return errors[floor(#errors * 0.95)]
end

local function turning(c, i)
	c.mouse.right = true
	set(c, 1.2 + 0.4 * sin(i / 40), 0.3 + 0.1 * sin(i / 30))
	c.player.x = c.player.x + RUN * cos(c.player.facing) * (i % 120 < 60 and 1 or -1)
	c.player.y = c.player.y + RUN * sin(c.player.facing) * (i % 120 < 60 and 1 or -1)
end

test("the corpse's marker: the camera from 40 to 1500 yards off", function()
	for _, ahead in ipairs({ 40, 60, 100, 300, 700, 1500 }) do
		-- near and high up it would be off the top of the screen
		for _, rise in ipairs({ 0, ahead < 100 and 3 or 12, -8 }) do
			local w = ghost("corpse", ahead, rise)
			w.client.noise = 0.16
			local got = ghostly(w, turning)
			print(string.format("     %4d yd, %+3d up: p95 %.2f px", ahead, rise, got))
			assert(got < 8, "p95 " .. got)
			assert(w.Camera.status == "ok")
		end
	end
end)

test("the corpse's height taken 3 yards wrong matters less the farther it is", function()
	local before = math.huge
	for _, ahead in ipairs({ 40, 100, 300, 700, 1500 }) do
		local got = ghostly(ghost("corpse", ahead, 0, 3), turning)
		print(string.format("     %4d yd: p95 %.2f px", ahead, got))
		assert(got < before, "no better")
		before = got
	end
	assert(before < 6, "far off: " .. before)
end)

-- the camera's true tilt less Navi's, and the same for the way it looks
local function off(w)
	local fx, fy, fz
	local _, _, d0 = w.Camera.View(0, 0, 0)
	for i, at in ipairs({ { 1, 0, 0 }, { 0, 1, 0 }, { 0, 0, 1 } }) do
		local _, _, d = w.Camera.View(at[1], at[2], at[3])
		if i == 1 then fx = d - d0 elseif i == 2 then fy = d - d0 else fz = d - d0 end
	end
	local yaw = w.client.camera.yaw - math.atan2(fy, fx)
	return w.client.camera.pitch + math.asin(fz), (yaw + math.pi) % (2 * math.pi) - math.pi
end

test("tilted down past 26 degrees, a body far off on level ground is over the top of the screen: carried on", function()
	for _, tilt in ipairs({ 0.45, 0.5 }) do
		local w = ghost("corpse", 700, 0)
		w.start()
		set(w.client, 1.2, tilt)
		w.client.step(60)
		local reason, _, _, carried = w.Camera.Unread()
		assert(w.usable and w.Camera.status == "ok" and carried == (tilt > 0.47), w.Camera.status)
		assert(reason == (carried and "away" or nil), tostring(reason))
	end
end)

test("a body off the screen that the camera carried on would show: turned just far enough, whichever side", function()
	for _, c in ipairs({
		-- the tilt when last seen, and now; and the yards to a body down below
		{ "over the top", 0.3, 0.6 }, { "under the bottom", 0.7, 0.05, 45 },
	}) do
		local w = ghost("corpse", c[4] or 300, c[4] and -45 or 0)
		w.start()
		set(w.client, 1.2, c[2])
		w.client.step(60)
		assert(select(4, w.Camera.Unread()) == false, c[1] .. ": not seen at first")
		w.client.camera.pitch = c[3]
		w.client.step(90)
		local tilt, turn = off(w)
		local now = c[3] - tilt
		print(string.format("     %s: from %.2f to %.2f, true %.2f", c[1], c[2], now, c[3]))
		assert(select(4, w.Camera.Unread()), c[1] .. ": seen")
		assert(abs(tilt) < abs(c[3] - c[2]) - 0.1, c[1] .. ": no nearer")
		assert((now - c[2]) * (c[3] - c[2]) > 0 and abs(now - c[2]) <= abs(c[3] - c[2]) + 0.03, c[1] .. ": too far")
		assert(abs(turn) < 0.01, c[1] .. ": turned")
	end
	for _, way in ipairs({ 1, -1 }) do
		local w = ghost("corpse", 300, 0)
		w.start()
		set(w.client, 1.2, 0.3)
		w.client.step(60)
		w.client.mouse.left = true
		w.client.camera.yaw = 1.2 + way * 1.2
		w.client.step(90)
		local tilt, turn = off(w)
		print(string.format("     to the side: %.2f of 1.20", 1.2 - abs(turn)))
		assert(abs(turn) < 0.65 and turn * way > -0.03 and abs(tilt) < 0.01, turn .. " " .. tilt)
	end
end)

test("a camera carried on looks up only as far as a sure height read it, and not at all from another", function()
	for _, sure in ipairs({ false, true }) do
		-- looking up when last seen, then the marker gone
		local w = ghost("corpse", 300, 60)
		w.sure = sure
		w.start()
		set(w.client, 1.2, -0.2)
		w.client.step(60)
		assert(abs(off(w)) < 0.01, "read as it is while it is seen")
		w.client.markerHidden = true
		w.client.step(120)
		local tilt = w.client.camera.pitch - off(w)
		if sure then
			assert(abs(tilt + 0.2) < 0.01, "not carried as read: " .. tilt)
		else
			assert(tilt >= -0.001, "looks up by " .. -tilt)
		end
		-- a body below the bottom of a camera that looks up: the marker says so, and no reading
		w = ghost("corpse", 45, -30)
		w.sure = sure
		w.start()
		set(w.client, 1.2, 0.7)
		w.client.step(60)
		w.client.camera.pitch = -0.4
		w.client.step(120)
		tilt = w.client.camera.pitch - off(w)
		assert(tilt >= -0.001 and tilt < 0.2, "at " .. tilt)
	end
end)

test("a wrong height reads a tilt that looks up: it is not carried above level", function()
	-- the body 20 yd lower than it is taken to be, so the marker has the camera look up when it looks level
	local w = ghost("corpse", 100, 0, 20)
	w.start()
	set(w.client, 1.2, 0.05)
	w.client.step(60)
	local read = w.client.camera.pitch - off(w)
	assert(read < -0.1, "not read as looking up: " .. read)
	w.client.markerHidden = true
	w.client.step(120)
	local tilt = w.client.camera.pitch - off(w)
	assert(tilt >= -0.001, "looks up by " .. -tilt)
end)

test("a tilt that looks up is not carried to another body", function()
	local w = ghost("corpse", 300, 60)
	w.sure = true
	w.start()
	set(w.client, 1.2, -0.2)
	w.client.step(60)
	w.client.markerHidden = true
	local body = w.body
	w.Camera.Corpse(body)
	w.client.step(2)
	assert(abs(w.client.camera.pitch - off(w) + 0.2) < 0.01, "the same body told of again: kept as read")
	w.Camera.Corpse(nil)
	w.Camera.Corpse({ map = body.map, x = body.x + 50, y = body.y, corpse = true, Rise = body.Rise })
	w.client.step(120)
	local tilt = w.client.camera.pitch - off(w)
	assert(tilt >= -0.001, "looks up by " .. -tilt)
end)

test("the body off the wrong edge of a camera carried on: put right too", function()
	-- never read, from the tilt saved: { saved, true, the body's height, what it comes to }
	local real = GetCVar
	for _, c in ipairs({ { "0", 1.2, -200, 1.06 }, { "60", -0.5, 0, 0 } }) do
		local w = ghost("corpse", 300, c[3])
		local cvar = GetCVar
		GetCVar = function(name) if name == "cameraSavedPitch" then return c[1] end return cvar(name) end
		w.start()
		set(w.client, 1.2, c[2])
		w.client.step(120)
		local now = c[2] - off(w)
		assert(select(4, w.Camera.Unread()), "seen")
		assert(abs(now - c[4]) < 0.05, "from " .. c[1] .. " degrees to " .. now .. ", true " .. c[2])
	end
	GetCVar = real
	-- the way it looks: the marker first at one side, then at the other
	for _, way in ipairs({ 1, -1 }) do
		local w = ghost("corpse", 300, 0)
		w.start()
		set(w.client, 1.2, 0.3)
		w.client.step(60)
		w.client.mouse.left = true
		w.client.camera.yaw = 1.2 + way * 1.2
		w.client.step(90)
		w.client.camera.yaw = 1.2 - way * 1.2
		w.client.step(120)
		local _, turn = off(w)
		assert(abs(turn) < 0.65, "still turned by " .. turn)
	end
end)

test("the marker's height is not used where the body's is not known: only the way the camera looks", function()
	local w = ghost("corpse", 60, 0)
	w.start()
	set(w.client, 1.2, 0.3)
	w.client.step(60)
	w.body.Rise = function() return nil, 0 end
	w.client.ground = function(_, x) return x == w.body.x and 9 or 0 end -- on the floor above
	w.client.mouse.left = true
	w.client.camera.yaw = 1.5
	w.client.step(60)
	local tilt, turn = off(w)
	local reason, _, _, carried = w.Camera.Unread()
	assert(w.usable and carried and reason == "height", tostring(reason))
	assert(abs(tilt) < 0.01, "tilted by " .. tilt)
	assert(abs(turn) < 0.03, "turned by " .. turn)
end)

test("never read: the tilt is the last known in this session, else the one the game saved, else a usual one", function()
	local real = GetCVar
	for _, c in ipairs({ { "20.769493", math.rad(20.769493) }, { "0", 0 }, { "60", math.rad(60) }, { "-10", 0.35 }, { "-40", 0.35 }, { "61", 0.35 }, { 35, math.rad(35) }, { nil, 0.35 },
		{ "junk", 0.35 }, { "900", 0.35 }, { "nan", 0.35 }, { "", 0.35 }, { "hidden", 0.35 } }) do
		for _, before in ipairs({ false, true }) do
			local w = ghost("corpse", 300, 0)
			local real = GetCVar
			local hidden
			w.client.secret(true)
			hidden = GetPlayerFacing()
			w.client.secret(false)
			GetCVar = function(name)
				if name ~= "cameraSavedPitch" then return real(name) end
				if c[1] == "hidden" then return hidden end
				return c[1]
			end
			if before then
				w.Camera.Start()
				w.client.ghost = false
				set(w.client, 1.2, 0.8)
				w.client.step(60)
				assert(w.usable)
				w.Camera.Stop()
				w.client.ghost = true
			end
			C_Navigation.HasValidScreenPosition = function() return false end
			w.start()
			w.client.step(30)
			local tilt = off(w)
			local got, want = w.client.camera.pitch - tilt, before and 0.8 or c[2]
			assert(w.usable and abs(got - want) < 0.01, tostring(c[1]) .. ": " .. got .. ", wanted " .. want)
		end
	end
	GetCVar = real
end)

test("the body going out of view and coming back, its marker held short of the edge or at it: the line does not jump", function()
	for _, margin in ipairs({ 0, 0.1 }) do
		local w = ghost("corpse", 300, 0)
		local place = C_Navigation.GetFrame()
		local clamped = C_Navigation.WasClampedToScreen
		C_Navigation.WasClampedToScreen = function()
			local _, y = place:GetCenter()
			return clamped() or y * place:GetEffectiveScale() / w.Camera.overlay:GetEffectiveScale() > w.client.height * (1 - margin)
		end
		w.start()
		local worst, most, last, outs, was = 0, 0, nil, 0, false
		for i = 1, 1200 do
			set(w.client, 1.2, 0.42 - 0.18 * cos(i / 60))
			w.client.step(1)
			if i > 60 then
				local tilt = off(w)
				if last then worst = max(worst, abs(tilt - last)) end
				last, most = tilt, max(most, abs(tilt))
				local _, _, _, carried = w.Camera.Unread()
				assert(w.usable)
				if carried and not was then outs = outs + 1 end
				was = carried
			end
		end
		print(string.format("     margin %.2f: out %d times, at most %.3f off, %.4f more in a frame", margin, outs, most, worst))
		assert(outs >= 3, "out only " .. outs)
		assert(worst < 0.02, "a jump of " .. worst)
	end
end)

test("a wall behind the camera is not noticed from the corpse, and the camera is right again without it", function()
	local w = ghost("corpse", 300, 0)
	w.start()
	set(w.client, 1.2, 0.3)
	w.client.step(60)
	w.client.camera.collision = 6
	w.client.step(60)
	print(string.format("     12 yd pushed in to 6: %.0f px", miss(w)))
	assert(w.usable)
	w.client.camera.collision = nil
	w.client.step(60)
	assert(miss(w) < 1, miss(w))
end)

test("the waypoint, where it goes before the corpse, is used as in life", function()
	local w = ghost("waypoint", 300, 12, 40)
	assert(ghostly(w, turning) < 6)
	assert(w.Camera.Owns() and w.Camera.Marker() == "waypoint", tostring(w.Camera.Marker()))
	assert(SuperTrackedFrame.alpha == 0, "the game's marker shows on Navi's waypoint")
	w.Camera.Stop()
	assert(w.client.waypoint == nil)
end)

test("where the corpse goes first the player's waypoint and quest are given back", function()
	for _, which in ipairs({ "corpse", "quest" }) do
		local w = ghost(which, 300, 0)
		C_Map.SetUserWaypoint(UiMapPoint.CreateFromCoordinates(1429, 0.3, 0.4))
		C_SuperTrack.SetSuperTrackedUserWaypoint(true)
		w.client.quest = 77
		assert(ghostly(w, turning) < 6)
		assert(w.Camera.Marker() == "corpse", tostring(w.Camera.Marker()))
		assert(not w.Camera.Owns(), "the waypoint is Navi's")
		assert(w.client.waypoint.position.x == 0.3 and w.client.tracked, "the player's waypoint")
		assert(w.Camera.Focus() == 77, "the quest")
		assert(w.client.attempts < 6, "set the waypoint " .. w.client.attempts .. " times")
		assert(SuperTrackedFrame.alpha == 1, "the game's own marker is hidden")
		w.Camera.Stop()
		assert(w.client.quest == 77, "the quest was not given back")
		assert(w.client.waypoint.position.x == 0.3 and w.client.tracked)
	end
end)

test("on a map that takes no waypoint the corpse's marker still does", function()
	local w = ghost("corpse", 200, 0)
	C_Map.CanSetUserWaypointOnMap = function() return false end
	assert(ghostly(w, turning) < 6)
	assert(w.Camera.Marker() == "corpse" and w.client.attempts == 0)
end)

test("looking away from the body the camera is carried on, and right again on looking back", function()
	local w = ghost("corpse", 200, 0)
	w.start()
	set(w.client, 1.2, 0.3)
	w.client.step(30)
	assert(w.usable)
	set(w.client, 1.2 + math.pi)
	w.client.step(60)
	assert(w.usable and miss(w) < 6 and select(4, w.Camera.Unread()), w.Camera.status)
	set(w.client, 1.2)
	w.client.step(30)
	assert(w.usable and miss(w) < 6 and w.Camera.status == "ok")
end)

test("no marker at all: no camera; a height that is not known: one carried on; and no error", function()
	local w = ghost("nothing", 200, 0)
	w.start()
	w.client.step(120)
	assert(not w.usable and w.Camera.status == "lost", w.Camera.status)
	w = ghost("corpse", 200, 0)
	w.body.Rise = function() end
	w.start()
	w.client.step(120)
	assert(w.usable and w.Camera.status == "ok", w.Camera.status)
end)

test("nothing is learnt of the character's height as a ghost", function()
	for _, which in ipairs({ "corpse", "waypoint" }) do
		NaviDB = nil
		local w = ghost(which, 2000, 0)
		w.client.camera.pivot = 2.4
		w.start()
		play(w, 60)
		assert(not (NaviDB and NaviDB.height), "learnt")
	end
end)

test("alive again the camera goes back to its own waypoint", function()
	local w = ghost("corpse", 200, 0)
	ghostly(w, turning)
	w.client.ghost, w.client.corpse = false, nil
	w.Camera.Corpse(nil)
	w.client.step(30)
	assert(w.usable and w.Camera.Owns() and miss(w) < 6)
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

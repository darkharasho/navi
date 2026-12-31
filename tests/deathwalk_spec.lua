-- Whole walks to a body with the game's marker on it, the camera looking down as far as the owner's has been seen to
-- and turning on the way: the line on the ground stays, and does not jump.
jit.off()
local h = dofile("tests/questclient.lua")
local case, is, at, run = h.case, h.is, h.at, h.run

local FIELD, GRAVE = { at(150, -120) }, { at(124, 420) }
local SOUTH = FIELD[1] - 400 -- as far off as graveyards are
local INN = { -9470, 0 } -- Goldshire's: floors one over another
local LAKE = { -9425, -2425 } -- the middle of Lake Everstill
local client, Navi, Camera

local function leading()
	local s = h.Trip.Snapshot()
	return s.goal ~= nil and s.goal.corpse == true and s.path ~= nil
end

local function drawn()
	if not Camera.overlay:IsShown() then return false end
	for _, t in ipairs(Navi.Line.frame.textures or {}) do
		if t.shown then return true end
	end
	return false
end

-- where a spot on the ground so many yards ahead is drawn by Navi, less where it is: pixels across and up
local function wrong(yards)
	local yaw = client.camera.yaw
	local x, y = client.player.x + yards * math.cos(yaw), client.player.y + yards * math.sin(yaw)
	local tx, ty = client.project(x, y, 0)
	local sx, sy = Camera.Screen(Camera.View(x, y, 0))
	return sx - tx, sy - ty
end

-- how far down Navi takes the camera to look
local function tilt()
	local _, _, level = Camera.View(0, 0, 0)
	local _, _, up = Camera.View(0, 0, 1)
	return -math.asin(up - level)
end

-- walks from the grave to within reach. pitch(t) is the camera's tilt, swing how far it is turned off the way.
-- each(t), if given, runs before every frame and may return a turn of the camera alone, as with the left button.
-- upstairs is the height the body lies at, when not on the ground; known that Navi was told of it at the death
-- Returns the seconds walked and hidden after the first, and the most the drawing moved against the ground in a frame,
-- and the most the tilt was out, in degrees. With the height known, both from a second after the marker is first read:
-- until then the tilt is the one the game saved.
local function walk(body, grave, pitch, swing, each, upstairs, known)
	h.start({ quests = {} })
	client, Navi, Camera = h.client, h.Navi, h.Camera
	client.ground = function(map, x, y) return Navi.Terrain.Height(map, x, y) or 0 end
	client.maps[1415] = { continent = 0, north = 5000, west = 17000, size = 34000 }
	client.ghostMarker = "corpse"
	local flashes, flash = 0, Navi.Prompt.Flash
	Navi.Prompt.Flash = function(...) flashes = flashes + 1 return flash(...) end
	h.place(body[1], body[2])
	client.die()
	client.corpse.z = upstairs
	if known then NaviCharDB.died = { map = 0, x = body[1], y = body[2], z = upstairs } end
	run(1.5)
	client.release(grave[1], grave[2])
	client.camera.pitch, client.camera.zoom = pitch(0), 15
	client.mouse.right = true
	for _ = 1, 200 do
		if leading() then break end
		run(0.1)
	end
	assert(leading(), "never led")
	local path, next = h.Trip.Snapshot().path, 1
	local x, y = client.player.x, client.player.y
	local head = math.atan2(path[2].y - y, path[2].x - x)
	local walked, hidden, jump, wasX, wasY = 0, 0, 0, nil, nil
	local out, read = 0, nil
	for frame = 1, 60 * 120 do
		local to = path[next]
		while to and (to.x - x) ^ 2 + (to.y - y) ^ 2 < 9 do
			next = next + 1
			to = path[next]
		end
		if not (to and leading()) then break end
		local turn = (math.atan2(to.y - y, to.x - x) - head + math.pi) % (2 * math.pi) - math.pi
		head = head + math.max(-0.05, math.min(0.05, turn))
		x, y = x + math.cos(head) * 0.146, y + math.sin(head) * 0.146
		h.place(x, y)
		local yaw = head + swing * math.sin(frame / 90)
		client.player.facing, client.camera.yaw, client.camera.pitch = yaw, yaw, pitch(frame / 60)
		local alone = each and each(frame / 60)
		client.mouse.left, client.mouse.right = alone ~= nil, alone == nil and not each
		client.camera.yaw = yaw + (alone or 0)
		client.step(1)
		read = read or Camera.Unread() == nil and frame or nil
		local settled = frame > 180 and (not known or read and frame > read + 60)
		if frame > 60 then
			walked = walked + 1 / 60
			if settled then out = math.max(out, math.abs(math.deg(tilt() - client.camera.pitch))) end
			if drawn() then
				local ex, ey = wrong(10)
				-- The way first goes round a bank, with the body off to the side: the tilt is only known once its marker has come
				-- into view at 1.5 s, and the line then goes to where it belongs over some frames.
				if wasX and settled then jump = math.max(jump, math.sqrt((ex - wasX) ^ 2 + (ey - wasY) ^ 2)) end
				wasX, wasY = ex, ey
			else
				hidden, wasX = hidden + 1 / 60, nil
			end
		end
	end
	is(h.errors()[1], nil)
	is(flashes, 0, "words that it cannot be drawn:")
	assert(walked > 5, "walked for " .. walked .. " s")
	assert(not known or read, "the marker was never read")
	return walked, hidden, jump, out
end

local JUMP = 3 -- pixels against the ground 10 yards ahead, in a frame

local function check(name, ...)
	local walked, hidden, jump = walk(...)
	local why = NaviDB.corpse.why
	local by = {}
	for reason, seconds in pairs(why.carried or {}) do by[#by + 1] = reason .. " " .. seconds end
	table.sort(by)
	print(string.format("     %s: hidden %.1f of %.0f s, at most %.1f px in a frame; carried: %s", name, hidden, walked, jump,
		table.concat(by, ", ")))
	assert(hidden < walked * 0.02, name .. ": hidden for " .. hidden .. " of " .. walked .. " s")
	assert(jump < JUMP, name .. ": a jump of " .. jump .. " px")
end

case("the line stays at every tilt, with the camera turning on the way", function()
	for _, tilt in ipairs({ 0.24, 0.36, 0.5, 0.61 }) do
		check("tilt " .. tilt, FIELD, GRAVE, function() return tilt end, 0.6)
	end
end)

case("the body coming into view and going out again, over the top and to the sides", function()
	check("nodding", FIELD, GRAVE, function(t) return 0.45 - 0.15 * math.cos(t) end, 0.2)
	check("turning far", FIELD, GRAVE, function() return 0.3 end, 1.5)
end)

case("a body in an inn, and one in a lake", function()
	check("inn", INN, { -9340, 170 }, function() return 0.3 end, 0.3)
	check("lake", LAKE, { -9290, -2350 }, function() return 0.3 end, 0.3)
end)

case("looking behind with the left button: the tilt is as good as before, wherever the game holds the marker", function()
	local start, behind = h.start, nil
	h.start = function(...)
		start(...)
		h.client.behind = behind
	end
	for _, real in ipairs({ 0.5, 0.6 }) do
		local usual -- how far out it is in the same walk without looking back
		for _, held in ipairs({ "never behind", "bottom", "top", "as it falls" }) do
			behind = (held == "bottom" or held == "top") and held or nil
			local least, worst = 9, 0
			walk(FIELD, { SOUTH, FIELD[2] }, function() return real end, 0, function(t)
				if t > 1.5 then least = math.min(least, tilt()) end
				if t > 9 and t < 17 then worst = math.max(worst, math.abs(tilt() - real)) end
				-- round in half a second, held, and back in another; then let go, looking back for a moment more
				if held ~= "never behind" and t > 5 and t < 8.5 then return math.pi * math.min(1, (t - 5) * 2, (8.5 - t) * 2) end
			end)
			print(string.format("     %s, %.1f: never less than %.2f, at most %.2f out afterwards", held, real, least, worst))
			usual = usual or worst
			assert(least > 0.35 and worst < usual + 0.02, held .. " " .. real .. ": " .. least .. " " .. worst)
		end
	end
	h.start = start
end)

case("a marker the game never places: the line is there from the tilt it saved", function()
	local real, valid = nil, nil
	h.start({ quests = {} })
	real = GetCVar
	GetCVar = function(name) if name == "cameraSavedPitch" then return "20.0" end return real(name) end
	local start = h.start
	h.start = function(...)
		start(...)
		h.client.markerHidden = true
	end
	check("never read", FIELD, GRAVE, function() return math.rad(20) end, 0.6)
	h.start, GetCVar = start, real
	is(NaviDB.corpse.why.carried.away, nil)
	assert(NaviDB.corpse.why.carried.invalid > 10)
end)

-- Round Stonewatch: a floor over the terrain that the walking map lacks, and a spot with floors one over another
local KEEP, TOWER = { -9416, -3048 }, { -9396, -3074 }
local ROAD = { -9300, -2900 } -- the walk from here stays on the terrain, which the pretend ghost stands on
local TWO = 2 -- degrees the tilt may be out with the height known
-- And with it not known: the marker is read from 7 yd off for each the height may be wrong by, which was 3.9 degrees out
-- here. Waiting until it could only be out by 2 carried old tilts for longer, and on a walk recorded in the game those
-- were further out.
local UNKNOWN = 4.5

local function upstairs(name, body, z, known, pitch, swing)
	local walked, hidden, jump, out = walk(body, ROAD, pitch, swing, nil, z, known)
	local why = NaviDB.corpse.why
	print(string.format("     %s: hidden %.1f of %.0f s, at most %.1f px in a frame, tilt %.1f degrees out; %s %s, unsure %s",
		name, hidden, walked, jump, out, tostring(why.from), tostring(why.z), tostring(why.unsure)))
	assert(hidden < walked * 0.02, name .. ": hidden for " .. hidden .. " of " .. walked .. " s")
	assert(jump < JUMP, name .. ": a jump of " .. jump .. " px")
	assert(out <= (known and TWO or UNKNOWN), name .. ": the tilt " .. out .. " degrees out")
	return why
end

local function level() return 0.35 end
-- not the tilt the game saved, which is where one that cannot be read starts
local function shallow() return 0.2 end

case("a body upstairs, its height not known: the tilt is not taken from a marker that would mislead", function()
	for _, swing in ipairs({ 0.3, 1.5 }) do
		upstairs("a floor only the models know, swing " .. swing, KEEP, 159.9, false, level, swing)
		upstairs("floors one over another, swing " .. swing, TOWER, 158, false, level, swing)
	end
end)

case("a body upstairs, its height remembered: read from the marker as on the ground", function()
	local why = upstairs("a floor only the models know", KEEP, 159.9, true, shallow, 1)
	is(why.from, 1, "from the death:")
	why = upstairs("floors one over another", TOWER, 158, true, shallow, 1)
	is(why.from, 1, "from the death:")
end)

h.finish()

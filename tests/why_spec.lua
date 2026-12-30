-- What NaviDB.corpse.why says about a ghost's line on the ground: the seconds it was drawn, and those it was not, each
-- under the one reason that kept it away.
jit.off()
local h = dofile("tests/questclient.lua")
local case, is, at, run = h.case, h.is, h.at, h.run

local BODY, GRAVE = { at(150, -120) }, { at(124, 420) } -- in the fields by Goldshire
local INN = { -9470, 0 } -- Goldshire's: floors one over another
local REASONS = { "combat", "nomarker", "invalid", "away", "height", "unsolved", "line", "drawn" }
local client, Navi, Camera

local function look(x, y, pitch)
	local yaw = math.atan2(y - client.player.y, x - client.player.x)
	client.player.facing, client.camera.yaw, client.camera.pitch = yaw, yaw, pitch or 0.25
end

local function leading()
	local s = h.Trip.Snapshot()
	return s.goal ~= nil and s.goal.corpse == true and s.path ~= nil
end

-- dead at the body and released at the grave, looking at the body; marker: what the game's marker is on
local function ghost(marker, body, grave, before)
	h.start({ quests = {} })
	client, Navi, Camera = h.client, h.Navi, h.Camera
	client.ground = function(map, x, y) return Navi.Terrain.Height(map, x, y) or 0 end
	client.maps[1415] = { continent = 0, north = 5000, west = 17000, size = 34000 }
	client.ghostMarker = marker or "corpse"
	body, grave = body or BODY, grave or GRAVE
	h.place(body[1], body[2])
	client.die()
	run(1.5)
	client.release(grave[1], grave[2])
	look(body[1], body[2])
	if before then before() end
	for _ = 1, 200 do
		if leading() then return end
		run(0.1)
	end
	error("never led")
end

local function why() return NaviDB.corpse.why end

local function total()
	local sum = 0
	for _, reason in ipairs(REASONS) do sum = sum + (why()[reason] or 0) end
	return sum
end

-- the seconds that go to each reason while fn runs, as "reason", when all but the first few frames go to one
local function mostly(wanted, seconds, change)
	if change then change() end
	run(0.5)
	local before = {}
	for _, reason in ipairs(REASONS) do before[reason] = why()[reason] or 0 end
	local carried, by = 0, why().carried or {}
	for _, spent in pairs(by) do carried = carried + spent end
	run(seconds or 4)
	for _, spent in pairs(why().carried or {}) do carried = carried - spent end
	assert(wanted == "drawn" or carried == 0, "carried on for " .. -carried .. " s")
	for _, reason in ipairs(REASONS) do
		local spent = (why()[reason] or 0) - before[reason]
		local want = reason == wanted and (seconds or 4) or 0
		assert(math.abs(spent - want) <= 0.21, reason .. ": " .. spent .. " s, wanted " .. want .. " of " .. wanted)
	end
	is(h.errors()[1], nil)
end

-- the same for a line drawn all the while from a camera carried on, for that reason
local function carriedOn(wanted, change)
	change()
	run(0.5)
	local drawn, before = why().drawn, {}
	for reason, spent in pairs(why().carried or {}) do before[reason] = spent end
	run(4)
	assert(math.abs(why().drawn - drawn - 4) <= 0.21, "drawn for " .. why().drawn - drawn .. " s")
	for reason, spent in pairs(why().carried) do
		local want = reason == wanted and 4 or 0
		assert(math.abs(spent - (before[reason] or 0) - want) <= 0.21, reason .. " " .. spent .. " s, wanted " .. want)
	end
	assert(why().carried[wanted], "no " .. wanted)
	is(h.errors()[1], nil)
end

case("drawn, by the corpse or by the waypoint: every second is accounted for", function()
	for _, marker in ipairs({ "corpse", "waypoint" }) do
		ghost(marker)
		local began = total()
		run(1)
		mostly("drawn")
		assert(math.abs(total() - began - 5.5) < 0.3, total())
	end
end)

-- a second of frames with a button held, the camera going down and up, each frame's mouse movement up read before it
local function tilting(button, units)
	local pitch, up = client.camera.pitch, 0
	-- the mouse's movement in a frame, as the client would give it: up is more than 0
	if units then GetCursorDelta = function() return 0, up end end
	client.mouse[button] = true
	for i = 1, 60 do
		local now = 0.25 + 0.03 * math.sin(i * 1.3) -- quick, so that a frame early or late tells
		up, pitch, client.camera.pitch = (pitch - now) * units, now, now
		client.step(1)
	end
	client.mouse[button] = false
	up = 0
	run(0.5)
end

case("the mouse's movement against the change of tilt is recorded with a button held, by the button", function()
	ghost()
	run(1)
	is(NaviDB.look.right.n, 0, "no button held:")
	tilting("right", 1000)
	local right, raw = NaviDB.look.right, NaviDB.look.right.raw
	assert(right.n >= 55 and right.n <= 60, "frames " .. right.n)
	assert(raw.some >= right.n - 3, "frames the mouse moved in " .. raw.some)
	-- the marker shows the camera of the frame before: the movement of that frame goes with the change
	assert(math.abs(raw.td1 / raw.dd + 0.001) < 0.00005, "radians a unit " .. raw.td1 / raw.dd)
	is(right.scaled.some, 0, "not given:")
	is(NaviDB.look.left.n, 0)
	tilting("left", 500)
	assert(NaviDB.look.left.n >= 55, NaviDB.look.left.n)
	is(NaviDB.look.right.n, right.n)
	is(h.errors()[1], nil)
	GetCursorDelta = nil
end)

case("no mouse movement given, or a fault in reading it: the line is drawn all the same", function()
	ghost()
	tilting("right", 0)
	GetCursorDelta = nil
	ghost()
	client.mouse.right = true
	run(1)
	assert(NaviDB.look.right.n > 0)
	is(NaviDB.look.right.raw.some, 0)
	mostly("drawn")
	GetCursorDelta = function() error("no cursor here") end
	run(1)
	local before = why().drawn
	run(2)
	assert(why().drawn - before > 1.7, "drawn for " .. why().drawn - before)
	GetCursorDelta = nil
	client.mouse.right = false
end)

case("where the body and the ghost were, in whole yards, and no names", function()
	ghost()
	run(1)
	local function whole(v) return math.floor(v + 0.5) end
	is(why().body.map .. " " .. why().body.x .. " " .. why().body.y, "0 " .. whole(BODY[1]) .. " " .. whole(BODY[2]))
	is(why().ghost.map .. " " .. why().ghost.x .. " " .. why().ghost.y, "0 " .. whole(GRAVE[1]) .. " " .. whole(GRAVE[2]))
	h.place(at(140, 300))
	run(2)
	is(why().ghost.x, whole(GRAVE[1]), "the first one stays:")
	for key, value in pairs(why()) do
		assert(type(value) ~= "string", key .. " = " .. tostring(value))
	end
end)

case("combat: hidden by the setting, whatever else holds", function()
	ghost()
	run(1)
	h.Settings.Set("hideInCombat", true)
	mostly("combat", 4, function() client.fire("PLAYER_REGEN_DISABLED") end)
	mostly("combat", 2, function() client.markerHidden = true end)
	client.markerHidden = false
	mostly("drawn", 2, function() client.fire("PLAYER_REGEN_ENABLED") end)
end)

case("killed in a fight with the line hidden in combat: it is there for the ghost, whichever event comes first", function()
	for _, order in ipairs({ "before", "after", "released" }) do
		h.start({ quests = {} })
		h.Settings.Set("hideInCombat", true)
		client, Navi, Camera = h.client, h.Navi, h.Camera
		local function peace()
			client.combat = false
			client.fire("PLAYER_REGEN_ENABLED")
		end
		client.ground = function(map, x, y) return Navi.Terrain.Height(map, x, y) or 0 end
		h.place(BODY[1], BODY[2])
		client.combat = true
		client.fire("PLAYER_REGEN_DISABLED")
		run(1)
		if order == "before" then peace() end
		client.die()
		if order == "after" then peace() end
		run(1)
		client.release(GRAVE[1], GRAVE[2])
		client.fire("PLAYER_ENTERING_WORLD")
		if order == "released" then peace() end
		look(BODY[1], BODY[2])
		run(6)
		assert(leading(), order)
		is(why().combat, nil, order)
		assert(why().drawn > 2, order)
	end
end)

case("drawn, but carried on for invalid: the game places its marker nowhere, with the state it gives", function()
	ghost()
	run(1)
	C_Navigation.GetTargetState = function() return 3 end
	carriedOn("invalid", function() client.markerHidden = true end)
	is(why().state, 3)
	is(why().kind, Enum.SuperTrackingType.Corpse)
end)

case("nomarker: the game's marker is on something else, and what", function()
	ghost("waypoint")
	run(1)
	-- one that is not let go of
	local real = C_SuperTrack.GetHighestPrioritySuperTrackingType
	mostly("nomarker", 4, function()
		C_SuperTrack.GetHighestPrioritySuperTrackingType = function() return Enum.SuperTrackingType.PartyMember end
	end)
	is(why().kind, Enum.SuperTrackingType.PartyMember)
	C_SuperTrack.GetHighestPrioritySuperTrackingType = real
end)

case("drawn, but carried on for away: the body is out of view", function()
	ghost()
	run(1)
	carriedOn("away", function() client.camera.pitch = 0.9 end)
end)

case("drawn, but carried on for height: within the yards its height is not sure for, and how many", function()
	ghost(nil, INN, { INN[1] + 90, INN[2] })
	run(1)
	carriedOn("height", function()
		h.place(INN[1] + 50, INN[2])
		look(INN[1], INN[2])
	end)
	assert(why().unsure >= 60 and why().unsure % 1 == 0, why().unsure)
	is(why().distance, 50)
end)

case("drawn, but carried on for unsolved: a marker and a height, and no camera fits them", function()
	ghost()
	run(1)
	carriedOn("unsolved", function()
		C_Navigation.GetFrame = function()
			return { GetCenter = function() return -9e6, 9e6 end, GetEffectiveScale = function() return 1 end }
		end
	end)
end)

case("line: the camera is known and no line comes of it", function()
	ghost()
	run(1)
	mostly("line", 4, function() Navi.Line.SetPath() end)
end)

case("values the game withholds raise nothing, and are said to be withheld", function()
	for _, kind in ipairs({ "position", "facing", "zoom", "marker", "waypoint", "quest", "form" }) do
		ghost()
		run(1)
		client.secret(kind)
		run(3)
		client.secret(false)
		run(1)
		is(h.errors()[1], nil, kind)
		assert(leading(), kind)
	end
	ghost()
	run(1)
	client.secret(true)
	local hidden = GetPlayerFacing()
	client.secret(false)
	C_SuperTrack.GetHighestPrioritySuperTrackingType = function() return hidden end
	C_Navigation.GetTargetState = function() return hidden end
	client.markerHidden = true
	run(3)
	is(h.errors()[1], nil)
	is(why().kind, "withheld")
	is(why().state, "withheld")
end)

case("within reach and out again, or after a reload: the same body's record goes on; another body's begins anew", function()
	ghost()
	run(3)
	local first = why().drawn
	assert(first > 2, first)
	h.place(BODY[1] + 20, BODY[2])
	run(1)
	is(leading(), false)
	h.place(BODY[1] + 80, BODY[2])
	look(BODY[1], BODY[2])
	run(4)
	assert(leading() and why().drawn > first + 1, why().drawn)
	local before, saved = why().drawn, NaviDB.corpse
	ghost(nil, nil, nil, function() NaviDB.corpse = saved end)
	run(2)
	assert(why().drawn > before + 1, why().drawn)
	is(why().ghost.x, math.floor(GRAVE[1] + 0.5))
	client.revive()
	run(1)
	h.place(at(-100, 300))
	client.die()
	run(1)
	client.release(GRAVE[1], GRAVE[2])
	run(6)
	assert(total() < 7, total())
	for _, junk in ipairs({ 5, { why = 5 }, { why = { body = 5, drawn = "x" } },
		{ why = { body = { map = 0, x = why().body.x, y = why().body.y }, carried = "x" } },
		{ why = { body = { map = 0, x = why().body.x, y = why().body.y }, carried = { away = "x", unsolved = {} } } },
		{ why = { body = { map = 0, x = why().body.x, y = why().body.y }, drawn = "x", ghost = 5 } } }) do
		ghost(nil, nil, nil, function() NaviDB.corpse = junk end)
		run(2)
		assert(why().drawn > 0.5)
		is(h.errors()[1], nil)
	end
end)

case("the height used, where from and how sure, and the game's distance beside the flat one at a few moments", function()
	ghost()
	run(1)
	local at_ = why()
	assert(at_.from == 2 or at_.from == 3, "from " .. tostring(at_.from)) -- the ground: a floor on it, or the terrain
	assert(type(at_.z) == "number" and at_.unsure % 1 == 0, tostring(at_.z) .. " " .. tostring(at_.unsure))
	local x, y = client.player.x, client.player.y
	for i = 1, 40 do
		h.place(x + (BODY[1] - x) * i / 45, y + (BODY[2] - y) * i / 45)
		run(0.2)
	end
	local far = why().far
	is(#far, 5, "moments:")
	for i = 2, #far do assert(far[i].flat < far[i - 1].flat - 20, "not spread: " .. far[i].flat) end
	for _, moment in ipairs(far) do assert(moment.told >= moment.flat and moment.told < moment.flat + 20, moment.told .. " " .. moment.flat) end
	is(h.errors()[1], nil)
end)

case("a distance the game withholds, or has none of, is not recorded", function()
	for _, told in ipairs({ "withheld", "none", "junk" }) do
		ghost(nil, nil, nil, function()
			local ask = C_Navigation.GetDistance
			if told == "none" then
				C_Navigation.GetDistance = nil
			elseif told == "junk" then
				client.told = "a long way"
			else
				C_Navigation.GetDistance = function()
					client.secret(true)
					local v = ask()
					client.secret(false)
					return v
				end
			end
		end)
		run(2)
		is(why().far, nil, told .. ":")
		is(h.errors()[1], nil, told .. ":")
	end
end)

case("bounded and rounded, and only for a body", function()
	ghost()
	run(5)
	local n = 0
	for key, value in pairs(why()) do
		n = n + 1
		if type(value) == "number" then assert(math.abs(value * 10 - math.floor(value * 10 + 0.5)) < 1e-6, key .. " " .. value) end
	end
	assert(n <= 15, n .. " fields")
	client.revive()
	run(1)
	h.Trip.Start({ map = 0, x = at(400, 0), y = select(2, at(400, 0)) })
	run(3)
	is(NaviDB.report.why, nil)
end)

h.finish()

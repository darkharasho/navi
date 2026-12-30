-- The way back to your body: the whole addon over the real maps, with a pretend player who dies, is released, walks
-- back and lives again, for each thing the game's marker may be on meanwhile.
jit.off() -- the game's Lua has no compiler, and the planning budget is timed
local h = dofile("tests/questclient.lua")
local case, is, at, run = h.case, h.is, h.at, h.run

local WORDS = "Follow the line to your body"
local CANNOT = "I can't draw the line here, follow the map"
local BODY = { at(150, -120) } -- in the fields by Goldshire
local GRAVE = { at(124, 420) }
local client, Navi, Trip, Camera, Engine
local states, flashes, arrivals

local function hear()
	client, Navi, Trip, Camera, Engine = h.client, h.Navi, h.Trip, h.Camera, h.Navi.Engine
	client.ground = function(map, x, y) return Navi.Terrain.Height(map, x, y) or 0 end
	-- a level of its own for the whole continent, as the game has
	client.maps[1415] = { continent = 0, north = 5000, west = 17000, size = 34000 }
	states, flashes, arrivals = {}, {}, 0
	Trip.OnChange(function(s)
		states[#states + 1] = s.state .. (s.text and ": " .. s.text or "")
		if s.state == "arrived" then arrivals = arrivals + 1 end
	end)
	local flash = Navi.Prompt.Flash
	Navi.Prompt.Flash = function(text, seconds)
		flashes[#flashes + 1] = text
		return flash(text, seconds)
	end
end

local function start(options)
	h.start(options or {})
	hear()
end

local function snap() return Trip.Snapshot() end
local function words() return Navi.Prompt.frame:IsShown() and Navi.Prompt.look.title:GetText() or nil end

local function quads()
	if not Camera.overlay:IsShown() then return 0 end
	local n = 0
	for _, t in ipairs(Navi.Line.frame.textures or {}) do
		if t.shown then n = n + 1 end
	end
	return n
end

local function updating()
	local n = 0
	for _, frame in ipairs(client.frames) do
		if frame.scripts.OnUpdate and frame:IsVisible() and frame ~= NaviEngineJourneyDriver then n = n + 1 end
	end
	return n
end

local function until_(seconds, fn, what)
	for _ = 1, seconds * 10 do
		if fn() then return end
		run(0.1)
	end
	error("never: " .. what .. "\n" .. table.concat(states, "\n"), 2)
end

local function look(x, y)
	local yaw = math.atan2(y - client.player.y, x - client.player.x)
	client.player.facing, client.camera.yaw, client.camera.pitch = yaw, yaw, 0.25
end

local function leading()
	local s = snap()
	return s.goal ~= nil and s.goal.corpse == true and s.path ~= nil
end

local function die(x, y, graveX, graveY)
	h.place(x or BODY[1], y or BODY[2])
	run(0.1)
	client.die()
	run(1.5)
	client.release(graveX or GRAVE[1], graveY or GRAVE[2])
	look(x or BODY[1], y or BODY[2])
end

local function led() until_(20, leading, "the line to the body") end

local function mapLines()
	local n = 0
	for _, line in ipairs(Navi.Map.layer.lines or {}) do
		if line.shown then n = n + 1 end
	end
	return n
end

local function miniLines()
	local n = 0
	for _, line in ipairs(Navi.Minimap.frame.lines or {}) do
		if line.shown then n = n + 1 end
	end
	return n
end

local function clean()
	is(h.errors()[1], nil, "an error:")
end

local function gone()
	is(quads(), 0, "on the ground:")
	is(miniLines(), 0, "on the minimap:")
	is(words(), nil, "words:")
	is(updating(), 0, "frames updating:")
	is(Camera.Owns(), false, "the waypoint is Navi's:")
	is(client.waypoint, nil, "a waypoint left:")
	clean()
end

---------------------------------------------------------------- 1: the line
for _, which in ipairs({ "corpse", "waypoint", "quest", "nothing" }) do
	case("released: a line to the body on ground, map and minimap (the marker: " .. which .. ")", function()
		start()
		client.ghostMarker = which
		h.place(BODY[1], BODY[2])
		client.die()
		run(1.5)
		is(snap().goal, nil, "before release:")
		client.release(GRAVE[1], GRAVE[2])
		look(BODY[1], BODY[2])
		led()
		is(Trip.Active(), false)
		is(math.floor(snap().goal.x - BODY[1] + 0.5) .. " " .. math.floor(snap().goal.y - BODY[2] + 0.5), "0 0")
		local path = snap().path
		assert((path[#path].x - BODY[1]) ^ 2 + (path[#path].y - BODY[2]) ^ 2 < 25, "it ends elsewhere")
		run(1)
		is(words(), WORDS)
		is(quads() > 0, which ~= "nothing", "on the ground:")
		assert(miniLines() > 0, "nothing on the minimap")
		client.openMap(h.ELWYNN)
		run(0.2)
		assert(mapLines() > 0, "nothing on the map")
		is(Navi.Map.marker:IsShown(), true, "the end on the map:")
		client.closeMap()
		run(5)
		is(words(), which == "nothing" and CANNOT or nil, "words after a while:")
		is(leading(), true)
		is(NaviDB.corpse.marker, which == "quest" and "corpse" or which == "nothing" and "waypoint" or which)
		clean()
	end)
end

case("the end sign stands over the body", function()
	start()
	die()
	led()
	h.place(at(150, -40))
	look(BODY[1], BODY[2])
	run(1)
	is(Navi.Marker.frame:IsShown(), true, "the sign:")
	is(Navi.Marker.title:GetText(), "Your body")
	is(Navi.Marker.detail:GetText(), "80 yards left")
	local x, y = client.project(BODY[1], BODY[2],
		Navi.Terrain.Height(0, BODY[1], BODY[2]) - Navi.Terrain.Height(0, client.player.x, client.player.y))
	local scale = Navi.Marker.frame.scale
	assert(math.abs(Navi.Marker.frame.point[4] * scale - x) < 25, "beside it")
	assert(Navi.Marker.frame.point[5] * scale > y, "under it")
	clean()
end)

case("a body never in view, or looked away from: the line is there, and no words that it cannot be", function()
	start()
	die()
	client.camera.pitch = 0.9
	led()
	run(20)
	assert(quads() > 0, "none with the body never seen")
	is(#flashes, 0)
	assert(miniLines() > 0)
	start()
	die()
	led()
	run(2)
	assert(quads() > 0)
	client.player.facing = client.player.facing + math.pi
	client.camera.yaw = client.player.facing
	look(snap().path[#snap().path - 1].x, snap().path[#snap().path - 1].y)
	client.camera.pitch = 0.9
	run(20)
	assert(quads() > 0, "none looking down")
	is(#flashes, 0)
	clean()
end)

---------------------------------------------------------------- 2: the end
case("alive again, however it comes: gone the next moment", function()
	for _, how in ipairs({ "at the body", "at the graveyard", "on the way" }) do
		start()
		die()
		led()
		run(1)
		if how == "at the body" then
			h.place(BODY[1], BODY[2])
			run(0.5)
		elseif how == "on the way" then
			h.place(at(140, 100))
			run(0.5)
		end
		client.revive()
		client.step(2)
		is(snap().state, "idle", how)
		is(quads() + miniLines(), 0, how)
		run(1)
		gone()
		is(arrivals, 0)
	end
end)

case("raised before the release: nothing was ever shown", function()
	start()
	h.place(BODY[1], BODY[2])
	client.die()
	run(3)
	client.revive()
	run(3)
	is(#states, 0)
	gone()
end)

---------------------------------------------------------------- 3: what ran before
local function trip(x, y)
	local goal = { map = 0, x = x, y = y }
	Trip.Start(goal)
	until_(30, function() return snap().path ~= nil end, "the trip's line")
	return goal
end

local function near(path)
	local least = math.huge
	for _, p in ipairs(path) do
		least = math.min(least, (p.x - client.player.x) ^ 2 + (p.y - client.player.y) ^ 2)
	end
	return least < 15 ^ 2
end

local function toward(path, goal)
	local last = path[#path]
	return (last.x - goal.x) ^ 2 + (last.y - goal.y) ^ 2 < 10 ^ 2
end

-- frame by frame until there is a line again: until then none at all, and it goes to the goal from here
local function back(goal, seconds)
	for _ = 1, (seconds or 20) * 60 do
		client.step(1)
		local path = snap().path
		if path then
			assert(toward(path, goal), "the line leads elsewhere")
			assert(near(path), "not planned from here")
			return
		end
		is(quads() + miniLines(), 0, "a line with no path:")
	end
	error("never: the line again\n" .. table.concat(states, "\n"), 2)
end

-- alive again somewhere the walk to the body does not begin at
local ELSEWHERE = { at(-150, 420) }
local function reviveElsewhere(fighting)
	h.place(ELSEWHERE[1], ELSEWHERE[2])
	if fighting then
		client.combat = true
		client.fire("PLAYER_REGEN_DISABLED")
	end
	client.revive()
end

local function peace()
	client.combat = false
	client.fire("PLAYER_REGEN_ENABLED")
end

local AFTER_FIGHT = "I'll find the way after this fight"

case("the player's own trip waits, and is planned again from where they live again", function()
	start()
	local goal = trip(at(-700, 100))
	h.place(BODY[1], BODY[2])
	run(1)
	client.die()
	run(1.5)
	is(snap().state, "paused")
	client.release(GRAVE[1], GRAVE[2])
	led()
	is(Trip.Active(), true)
	is(Trip.Goal(), goal)
	run(2)
	reviveElsewhere()
	is(leading(), false)
	is(snap().goal, goal)
	back(goal)
	run(3)
	assert(toward(snap().path, goal))
	assert(miniLines() > 0)
	is(arrivals, 0)
	Trip.Cancel()
	run(1)
	gone()
end)

case("a trip near its end has not arrived for dying there, passing it as a ghost, or rising on the spot", function()
	start()
	h.place(at(0, 0))
	local goal = trip(at(60, 0))
	h.place(at(45, 0))
	run(0.5)
	client.die()
	run(1.5)
	client.release(GRAVE[1], GRAVE[2])
	run(3)
	h.place(goal.x, goal.y)
	run(3)
	is(arrivals, 0, "as a ghost:")
	is(Trip.Active(), true)
	client.revive()
	run(4)
	is(arrivals, 0, "on rising:")
	is(Trip.Active(), true)
	is(snap().goal, goal)
	h.place(goal.x + 5, goal.y)
	run(2)
	is(arrivals, 1, "once under way again:")
	clean()
end)

case("alive again in a fight: no line until it is over, and the usual words", function()
	-- (40 yards on from the second is a rock nobody gets up: a line there ends at the foot of it)
	for _, spot in ipairs({ { at(-700, 100) }, { at(-1800, 1160) } }) do
		start()
		local goal = trip(spot[1], spot[2])
		die()
		led()
		run(6)
		reviveElsewhere(true)
		for _ = 1, 8 * 60 do
			client.step(1)
			is(snap().path, nil, "a path in the fight:")
			is(quads() + miniLines(), 0, "a line in the fight:")
			is(words(), AFTER_FIGHT)
		end
		is(snap().goal, goal)
		peace()
		back(goal)
		run(2)
		assert(words() ~= AFTER_FIGHT)
		is(arrivals, 0)
		clean()
	end
end)

case("out of a dungeon alive and in a fight: the line in hand is there, and no words about the fight", function()
	start()
	h.place(at(0, 0))
	local goal = trip(at(400, 0))
	assert(quads() > 0)
	client.instance, client.instanceID, client.placeless = true, STOCKADE, true
	client.fire("PLAYER_ENTERING_WORLD")
	run(3)
	is(snap().state, "paused")
	client.combat = true
	client.fire("PLAYER_REGEN_DISABLED")
	client.instance, client.instanceID, client.placeless = false, 0, false
	client.fire("PLAYER_ENTERING_WORLD")
	run(3)
	is(snap().goal, goal)
	is(snap().state, "walking")
	assert(words() ~= AFTER_FIGHT, AFTER_FIGHT)
	assert(quads() > 0, "no line")
	client.combat = false
	client.fire("PLAYER_REGEN_ENABLED")
	run(3)
	is(snap().state, "walking")
	clean()
end)

case("alive again in a fight within reach of the body: the same", function()
	start()
	local goal = trip(at(-700, 100))
	die()
	led()
	h.place(BODY[1] + 20, BODY[2])
	run(1)
	client.combat = true
	client.revive()
	for _ = 1, 3 * 60 do
		client.step(1)
		is(words(), AFTER_FIGHT)
		is(snap().path, nil)
	end
	peace()
	back(goal)
	clean()
end)

case("alive again in a fight with no trip: nothing", function()
	start()
	die()
	led()
	reviveElsewhere(true)
	client.step(1)
	is(quads() + miniLines(), 0)
	run(1)
	gone()
end)

local function questing(saved)
	h.start({ saved = saved, quests = {
		{ id = 1, title = "Kobold Candles", level = 18, objectives = { { text = "Candle: 0/8" } } } },
		places = { [1] = { objectives = { { { at(-400, 100) } } }, finisher = { "William", at(0, 400) } } } })
	hear()
end

case("the quest mode carries on, and takes neither the walk nor its own trip for the player's", function()
	questing()
	h.follow()
	is(h.headed(), "-400 100")
	die()
	led()
	is(#h.notes, 1)
	run(5)
	reviveElsewhere()
	back(Trip.Goal())
	is(h.headed(), "-400 100")
	-- still the mode's own: it lets go at the place
	h.place(at(-390, 100))
	run(3)
	is(Trip.Active(), false, "still a trip there:")
	is(Navi.Settings.Get("followQuests"), true)
	clean()
end)

case("the quest mode's trip after a revival in a fight", function()
	questing()
	h.follow()
	die()
	led()
	run(6)
	reviveElsewhere(true)
	for _ = 1, 5 * 60 do
		client.step(1)
		is(snap().path, nil)
		is(quads() + miniLines(), 0)
	end
	peace()
	run(1)
	until_(20, function() return snap().path ~= nil end, "the way to the quest")
	assert(near(snap().path) and toward(snap().path, Trip.Goal()))
	is(h.headed(), "-400 100")
	clean()
end)

case("a place picked while a ghost waits until you live", function()
	start()
	die()
	led()
	local goal = { map = 0, x = at(-700, 100), y = select(2, at(-700, 100)) }
	Trip.Start(goal)
	run(2)
	is(leading(), true)
	reviveElsewhere()
	back(goal)
	is(snap().goal, goal)
	clean()
end)

-- Auberdine, where the boat to Stormwind leaves
local DOCK, INLAND, FARTHER = { 6341, 557 }, { 6400, 350 }, { 6250, 300 }

-- aboard the boat of this leg, from its leaving until so many yards out
local function sail(leg, yards)
	local ns = NaviPathData.ns
	local route = ns.Routes[leg.route]
	local anchor = { epoch = ns.NowMs() - (leg.boarding.depart - 5000), seen = GetServerTime() }
	ns.db.anchors = { [leg.route] = anchor }
	ns.Timetable.Sighted(leg.route, anchor)
	local departs = anchor.epoch + leg.boarding.depart
	until_(120, function()
		local gone = ns.NowMs() - departs
		if gone < 0 then return false end
		local phase = (leg.boarding.depart + gone) % route.period
		for i, a in ipairs(route.frames) do
			local b = route.frames[i + 1]
			if b and phase >= a[1] and phase < b[1] then
				local t = math.max(0, (phase - a[2]) / (b[1] - a[2]))
				h.place(a[4] + (b[4] - a[4]) * t, a[5] + (b[5] - a[5]) * t, a[3])
			end
		end
		return (client.player.x - leg.from.x) ^ 2 + (client.player.y - leg.from.y) ^ 2 > yards ^ 2
	end, "out at sea")
end

for _, where in ipairs({ "at its stop", "aboard" }) do
	for _, fight in ipairs({ false, true }) do
		case("a trip that was " .. where .. (fight and ", alive again in a fight" or "") .. ": to the stop again", function()
			start()
			h.place(DOCK[1], DOCK[2], 1)
			local goal = { map = 0, x = -8850, y = 650 }
			Trip.Start(goal)
			until_(120, function() return snap().path ~= nil and not Engine.Status() end, "the way to the boat")
			local leg
			for _, l in ipairs(Engine.Plan().legs) do leg = leg or l.mode == "boat" and l end
			local from = { map = 1, x = leg.from.x, y = leg.from.y }
			h.place(from.x, from.y, 1)
			run(2)
			is(snap().state, "waiting")
			if where == "aboard" then
				sail(leg, 300)
				is(snap().state, "riding")
			end
			client.die()
			run(1.5)
			is(snap().state, "paused")
			client.release(INLAND[1], INLAND[2])
			run(6)
			if where == "at its stop" then is(leading(), true) end
			is(Trip.Goal(), goal)
			h.place(FARTHER[1], FARTHER[2], 1)
			client.combat = fight
			client.revive()
			if fight then
				for _ = 1, 3 * 60 do
					client.step(1)
					is(snap().path, nil)
					is(snap().state, "planning")
					is(words(), AFTER_FIGHT)
				end
				peace()
			end
			back(from, 60)
			is(snap().state, "walking")
			is(snap().goal, goal)
			is(arrivals, 0)
			clean()
		end)
	end
end

---------------------------------------------------------------- 4: at the body
case("within reach of the body the line goes and nothing is said; farther off it is back", function()
	start()
	die()
	led()
	run(6)
	local before = #states
	h.place(BODY[1], BODY[2] + 36)
	run(1)
	is(leading(), false)
	is(quads() + miniLines(), 0)
	is(words(), nil)
	h.place(BODY[1], BODY[2] + 42)
	run(1)
	is(leading(), false, "just beyond:")
	h.place(BODY[1], BODY[2] + 60)
	until_(5, leading, "the line again")
	is(words(), nil, "said again:")
	client.fire("CORPSE_IN_RANGE")
	run(0.1)
	is(leading(), false, "the game says it is in reach:")
	client.fire("CORPSE_OUT_OF_RANGE")
	until_(5, leading, "the line, out of reach")
	for i = before + 1, #states do assert(not states[i]:find(":"), states[i]) end
	is(#flashes, 0)
	clean()
end)

case("released within reach of the body: nothing at all", function()
	start()
	die(BODY[1], BODY[2], BODY[1] + 20, BODY[2])
	run(5)
	is(#states, 0)
	is(words(), nil)
	client.revive()
	run(1)
	gone()
end)

---------------------------------------------------------------- 5: how a ghost goes
local function length(path)
	local total = 0
	for i = 2, #path do total = total + math.sqrt((path[i].x - path[i - 1].x) ^ 2 + (path[i].y - path[i - 1].y) ^ 2) end
	return total
end

-- Lake Everstill, north shore to south shore
local NORTH, SOUTH = { -9290, -2350 }, { -9560, -2500 }

case("over a lake it goes straight, where the living would go round", function()
	start()
	die(SOUTH[1], SOUTH[2], NORTH[1], NORTH[2])
	led()
	local straight = math.sqrt((NORTH[1] - SOUTH[1]) ^ 2 + (NORTH[2] - SOUTH[2]) ^ 2)
	print(string.format("     %.0f yd, straight %.0f", length(snap().path), straight))
	assert(length(snap().path) < straight * 1.12, "it goes round")
	assert(Engine.Swims(snap().path), "not over water")
	-- the line lies on the water, and so do the feet
	h.place(-9425, -2425)
	look(SOUTH[1], SOUTH[2])
	run(2)
	assert(quads() > 0, "no line on the lake")
	assert(math.abs(Navi.Line.feet - Engine.Feet(0, client.player.x, client.player.y)) < 1.5, "not on the water")
	client.revive()
	h.place(NORTH[1], NORTH[2])
	run(1)
	trip(SOUTH[1], SOUTH[2])
	until_(20, function() return not Engine.Status() end, "the plan")
	print(string.format("     alive %.0f yd", length(snap().path)))
	assert(length(snap().path) > straight * 1.12, "alive it goes over the water too")
	clean()
end)

case("no ride is ever offered", function()
	start()
	die(BODY[1], BODY[2], at(2800, 500)) -- by Ironforge's side of the mountains, or as far as there is a way
	run(20)
	for _, state in ipairs(states) do assert(state:find("^walking") or state:find("^idle"), state) end
	clean()
end)

case("left behind by 15 yards, it is planned again", function()
	start()
	die()
	led()
	local path = snap().path
	h.place(at(300, 300))
	until_(8, function() return snap().path ~= path end, "a new way")
	assert(near(snap().path), "not from here")
	clean()
end)

---------------------------------------------------------------- 6: dungeons and nothing known
local STOCKADE = 34
local function dieInside(kind, id)
	h.place(-8764, 846)
	client.instance, client.instanceType, client.instanceID = true, kind, id
	client.die()
	run(1.5)
	client.instance, client.instanceID = false, 0
	client.release(-8935, 500)
	client.corpse = { map = id, x = 100, y = 100 }
end

case("a body in a dungeon: to its door, all the way", function()
	start()
	dieInside("party", STOCKADE)
	led()
	local door = NaviPathData.ns.Entrances[STOCKADE]
	is(snap().goal.x, door.x)
	is(snap().goal.y, door.y)
	h.place(door.x + 15, door.y)
	run(1)
	is(leading(), true, "15 yards from the door:")
	client.fire("CORPSE_IN_RANGE")
	run(0.5)
	is(leading(), true)
	-- in: alive
	client.instance, client.instanceID = true, STOCKADE
	client.revive()
	run(1)
	client.instance, client.instanceID = false, 0
	gone()
	-- the next death is outdoors again
	die()
	led()
	is(math.floor(snap().goal.x + 0.5), math.floor(BODY[1] + 0.5))
end)

case("dead in a dungeon with a trip under way, and alive again in it: the trip is there on leaving", function()
	start()
	h.place(at(0, 0))
	local goal = trip(at(-700, 100))
	dieInside("party", STOCKADE)
	led()
	client.instance, client.instanceID = true, STOCKADE
	h.place(50, 50, STOCKADE)
	client.revive()
	run(12)
	is(leading(), false)
	is(Trip.Active(), true, "in the dungeon:")
	client.instance, client.instanceID = false, 0
	h.place(-8764, 846)
	back(goal, 30)
	is(snap().goal, goal)
	is(arrivals, 0)
	clean()
end)

case("an error in it puts the line away and leaves the trip waiting", function()
	start()
	local goal = trip(at(-700, 100))
	die()
	led()
	local follow = Engine.Follow
	Engine.Follow = function() error("broken") end
	run(1)
	is(leading(), false)
	is(#h.errors(), 1)
	Engine.Follow = follow
	client.revive()
	until_(20, function() return snap().path ~= nil end, "the trip")
	is(snap().goal, goal)
	NaviDB.errors = nil
end)

case("no place known, or no way: nothing drawn, nothing said", function()
	for _, why in ipairs({ "unknown", "no way" }) do
		start()
		if why == "unknown" then client.corpseKnown = false end
		if why == "no way" then
			NaviPathData.ns.Path.Find = function(_, _, _, fn)
				local job = {}
				C_Timer.After(0, function() fn(nil, "unreachable", job) end)
				return job
			end
		end
		die()
		run(20)
		is(#states, 0, why)
		is(words(), nil)
		is(#flashes, 0)
		client.revive()
		run(1)
		gone()
	end
end)

case("the place comes a moment late", function()
	start()
	client.corpseKnown = false
	die()
	run(4)
	is(#states, 0)
	client.corpseKnown = true
	led()
	clean()
end)

case("in a battleground or an arena: nothing", function()
	for _, kind in ipairs({ "pvp", "arena" }) do
		start()
		client.instance, client.instanceType, client.instanceID = true, kind, 489
		die()
		run(6)
		is(#states, 0)
		is(client.attempts, 0)
		client.revive()
		run(1)
		gone()
	end
end)

case("values the game withholds: nothing, and no error", function()
	for _, kind in ipairs({ "dead", "corpse", "position", "marker", "facing" }) do
		start()
		client.secret(kind)
		die()
		run(6)
		client.secret(false)
		client.revive()
		run(2)
		gone()
	end
end)

---------------------------------------------------------------- 7: again
case("dying again somewhere else leads there", function()
	start()
	die()
	led()
	client.revive()
	run(0.2)
	local x, y = at(-150, 300)
	die(x, y)
	led()
	is(math.floor(snap().goal.x - x + 0.5), 0)
	run(1)
	is(words(), WORDS)
	clean()
end)

local function reload()
	local saved = h.disk()
	local was = client
	h.start({ saved = saved, before = function()
		h.client.dead, h.client.ghost, h.client.corpse = was.dead, was.ghost, was.corpse
		h.client.player, h.client.ghostMarker = was.player, was.ghostMarker
		h.client.waypoint, h.client.tracked, h.client.quest = was.waypoint, was.tracked, was.quest
	end })
	hear()
end

case("a reload as a ghost: the line again, and then the trip from before", function()
	start()
	local goal = trip(at(-700, 100))
	die()
	led()
	reload()
	look(BODY[1], BODY[2])
	led()
	run(3)
	assert(quads() > 0)
	is(leading(), true)
	reviveElsewhere()
	back(goal)
	is(snap().goal.x, goal.x)
	is(arrivals, 0)
	Trip.Cancel()
	run(1)
	gone()
end)

case("the player's quest focus and own waypoint come back, through a reload as a ghost too", function()
	for _, which in ipairs({ "corpse", "waypoint", "quest" }) do
		for _, tracked in ipairs({ true, false, "none" }) do
			for _, loads in ipairs({ 0, 1, 2 }) do
				local what = ("%s, own waypoint tracked %s, %d reloads: "):format(which, tostring(tracked), loads)
				start()
				client.ghostMarker = which
				if tracked ~= "none" then
					C_Map.SetUserWaypoint(UiMapPoint.CreateFromCoordinates(h.ELWYNN, 0.3, 0.4))
					C_SuperTrack.SetSuperTrackedUserWaypoint(tracked)
				end
				client.quest = 77
				die()
				led()
				run(2)
				for _ = 1, loads do
					reload()
					look(BODY[1], BODY[2])
					led()
					run(2)
				end
				client.revive()
				run(1)
				is(client.quest, 77, what .. "the quest:")
				if tracked == "none" then
					is(client.waypoint, nil, what)
				else
					is(client.waypoint and client.waypoint.position.x, 0.3, what)
					is(client.waypoint.position.y, 0.4, what)
					is(client.tracked, tracked, what)
				end
				clean()
			end
		end
	end
end)

case("a reload as a ghost on the way to a quest: still the quest mode's trip", function()
	questing()
	h.follow()
	die()
	led()
	local saved, was = h.disk(), client
	h.start({ saved = saved, quests = was.quests,
		places = { [1] = { objectives = { { { at(-400, 100) } } }, finisher = { "William", at(0, 400) } } },
		before = function()
			h.client.dead, h.client.ghost, h.client.corpse, h.client.player = false, true, was.corpse, was.player
		end })
	hear()
	led()
	run(6)
	reviveElsewhere()
	back(Trip.Goal())
	h.place(at(-390, 100))
	run(3)
	is(Trip.Active(), false, "taken for the player's own:")
	clean()
end)

case("a reload after dying in a dungeon still knows the door", function()
	start()
	dieInside("party", STOCKADE)
	led()
	reload()
	led()
	is(snap().goal.x, NaviPathData.ns.Entrances[STOCKADE].x)
end)

---------------------------------------------------------------- the height you died at
local BRIDGE = { -9340, -2271 } -- Lakeshire's, high over the ground under it

local function died() return NaviCharDB.died end

local ROAD = { -9200, -2214 } -- the road from Lakeshire: one floor
-- Stonewatch: a floor over the terrain that the walking map lacks, and a spot with floors one over another
local KEEP, TOWER = { -9416, -3048 }, { -9396, -3074 }
local OUTSIDE = { -9300, -2900 }

-- walks along the trip's way, the line drawn under the feet, towards a spot at a height, stopping so many yards short
-- of it, before the trip has arrived
local function walkTo(x, y, z, short)
	Trip.Start({ map = 0, x = x, y = y, z = z, label = "there" })
	until_(20, function() return snap().path and #snap().path > 1 end, "a way there")
	local px, py = client.player.x, client.player.y
	for _, p in ipairs(snap().path) do
		while (p.x - px) ^ 2 + (p.y - py) ^ 2 > 1 and (x - px) ^ 2 + (y - py) ^ 2 > short ^ 2 do
			local yaw = math.atan2(p.y - py, p.x - px)
			px, py = px + math.cos(yaw) * 0.5, py + math.sin(yaw) * 0.5
			h.place(px, py)
			client.player.facing, client.camera.yaw, client.camera.pitch = yaw, yaw, 0.3
			client.step(4)
		end
	end
	run(1)
	assert(Navi.Line.fedAt and Navi.Line.fedAt > GetTime() - 0.5, "no line under the feet")
end

-- walked onto the bridge from the road
local function dieOnBridge()
	start()
	h.place(ROAD[1], ROAD[2])
	walkTo(BRIDGE[1], BRIDGE[2], 71.6, 12)
	local under = Navi.Terrain.Height(0, client.player.x, client.player.y)
	assert(Navi.Line.feet > under + 8, "not on the bridge: " .. Navi.Line.feet)
end

case("died on a bridge with a line drawn: its height is kept, through a reload, and gone when alive", function()
	dieOnBridge()
	local feet = Navi.Line.feet
	client.die()
	run(1.5)
	assert(died() and math.abs(died().z - feet) < 1, "kept " .. tostring(died() and died().z) .. " of " .. feet)
	is(died().map, 0)
	client.release(-9200, -2214) -- on the road from Lakeshire
	led()
	reload()
	assert(died() and math.abs(died().z - feet) < 1, "lost by the reload")
	led()
	reviveElsewhere()
	is(died(), nil, "alive again:")
	clean()
end)

case("died with nothing to tell the floor by, or off the ground: no height is kept", function()
	for _, how in ipairs({ "with no trip", "falling", "swimming", "just after a fall" }) do
		if how == "with no trip" then
			start()
			h.place(BRIDGE[1], BRIDGE[2])
			run(2)
		else
			dieOnBridge()
			if how == "falling" or how == "just after a fall" then client.falling = true end
			if how == "swimming" then client.swimming = true end
			run(how == "just after a fall" and 0.2 or 0)
			if how == "just after a fall" then client.falling = false run(0.1) end
		end
		client.die()
		run(1.5)
		is(died(), nil, how .. ":")
		client.falling, client.swimming = false, false
		is(h.errors()[1], nil, how .. ":")
	end
end)

case("upstairs, walked to from outside: the height is kept, and the ghost's line drawn by it", function()
	start()
	h.place(OUTSIDE[1], OUTSIDE[2])
	walkTo(TOWER[1], TOWER[2], 158, 10)
	local x, y, feet = client.player.x, client.player.y, Navi.Line.feet
	assert(feet > Navi.Terrain.Height(0, x, y) + 8, "not upstairs: " .. feet)
	client.die()
	run(1.5)
	assert(died() and math.abs(died().z - feet) < 1, "kept " .. tostring(died() and died().z))
	client.release(OUTSIDE[1], OUTSIDE[2])
	look(x, y)
	led()
	run(3)
	is(NaviDB.corpse.why.from, 1, "from the death:")
	assert(math.abs(NaviDB.corpse.why.z - feet) < 1, "drawn by " .. NaviDB.corpse.why.z)
	assert(quads() > 0, "no line")
	clean()
end)

case("upstairs with a trip that leads elsewhere: no wrong height is kept", function()
	local function set(x, y, z)
		start()
		h.place(OUTSIDE[1], OUTSIDE[2])
		Trip.Start({ map = 0, x = x, y = y, z = z, label = "there" })
		until_(20, function() return snap().path and #snap().path > 1 end, "a way there")
	end
	set(TOWER[1], TOWER[2], 158)
	local way = {}
	for i, p in ipairs(snap().path) do way[i] = { x = p.x, y = p.y, z = p.z } end
	set(OUTSIDE[1] + 200, OUTSIDE[2] + 200)
	local sure = false
	for i = 2, #way do
		local a, b = way[i - 1], way[i]
		local n = math.max(1, math.ceil(math.sqrt((b.x - a.x) ^ 2 + (b.y - a.y) ^ 2) / 0.5))
		for k = 1, n do
			h.place(a.x + (b.x - a.x) * k / n, a.y + (b.y - a.y) * k / n)
			local yaw = math.atan2(b.y - a.y, b.x - a.x)
			client.player.facing, client.camera.yaw, client.camera.pitch = yaw, yaw, 0.3
			client.step(4)
			sure = sure or Navi.Line.sure
		end
	end
	assert(sure, "outside the floor is known")
	run(0.3)
	client.die()
	run(0.2)
	local real = way[#way].z
	assert(not died() or math.abs(died().z - real) < 1, "kept " .. tostring(died() and died().z) .. " of " .. real)
	clean()
end)

case("a line begun where floors lie one over another: which is yours is a guess, and no height is kept", function()
	for _, spot in ipairs({ KEEP, TOWER, BRIDGE }) do
		start()
		h.place(spot[1], spot[2])
		trip(at(124, -2400))
		look(snap().path[#snap().path].x, snap().path[#snap().path].y)
		until_(20, function() return quads() > 0 and Navi.Line.feet end, "a line")
		run(2)
		client.die()
		run(1.5)
		is(died(), nil, spot[1] .. " " .. spot[2] .. ":")
		clean()
	end
end)

-- what may have put you on another floor than the line has: a height again only after a spot with one floor
local BREAKS = {
	["a loading screen"] = function() client.fire("PLAYER_ENTERING_WORLD") end,
	["a fall"] = function() client.falling = true run(1.5) client.falling = false end,
	["swimming"] = function() client.swimming = true run(0.3) client.swimming = false end,
	["a jump of place"] = function()
		local x, y = client.player.x, client.player.y
		h.place(x + 30, y)
		run(0.1)
		h.place(x, y)
	end,
	["a new trip"] = function() Trip.Start({ map = 0, x = ROAD[1], y = ROAD[2], label = "back" }) end,
}
case("on the bridge after a loading screen, a fall, a swim, a jump of place or a new trip: no height", function()
	for name, happen in pairs(BREAKS) do
		dieOnBridge()
		client.die()
		assert(died(), name .. ": none even before it")
		client.revive()
		run(0.5)
		happen()
		run(4)
		assert(Navi.Line.fedAt > GetTime() - 0.5, name .. ": no line")
		client.die()
		run(1.5)
		is(died(), nil, name .. ":")
		clean()
	end
end)

case("a hop on the bridge is no fall: the height is kept", function()
	dieOnBridge()
	client.falling = true
	run(0.7)
	client.falling = false
	run(4)
	client.die()
	run(1.5)
	assert(died(), "lost by a hop")
end)

case("moved by the game as you die: the height the line was drawn from is not of this place", function()
	dieOnBridge()
	h.place(client.player.x + 40, client.player.y)
	client.die()
	run(1.5)
	is(died(), nil)
end)

case("a height kept from somewhere else than where the game says the body is, is not used", function()
	for _, far in ipairs({ 3, 20 }) do
		start()
		die()
		NaviCharDB.died = { map = 0, x = BODY[1] + far, y = BODY[2], z = Navi.Terrain.Height(0, BODY[1], BODY[2]) }
		led()
		run(1)
		is(NaviDB.corpse.why.from == 1, far == 3, far .. " yards off:")
	end
end)

---------------------------------------------------------------- 8: the switch
case("switched off nothing is shown and the trip waits as before; switched on again it leads", function()
	start()
	is(Navi.Settings.Get("wayToBody"), true, "on by default:")
	Navi.Settings.Set("wayToBody", false)
	trip(at(-700, 100))
	die()
	run(6)
	is(snap().state, "paused")
	is(words(), nil)
	Navi.Settings.Set("wayToBody", true)
	led()
	Navi.Settings.Set("wayToBody", false)
	run(0.1)
	is(snap().state, "paused")
	client.revive()
	until_(20, function() return snap().path ~= nil end, "the trip")
	is(arrivals, 0)
	clean()
end)

case("/navi, or an Alt-click on its end, puts the line away until the next death; the trip still waits", function()
	for _, how in ipairs({ "/navi", "map" }) do
		start()
		local goal = trip(at(-700, 100))
		die()
		led()
		if how == "/navi" then
			h.slash("")
		else
			client.openMap(h.ELWYNN)
			run(0.2)
			local x, y = Navi.Map.marker:GetCenter()
			client.cursor.x, client.cursor.y = x, y
			client.keys.alt = true
			client.click()
			client.keys.alt = false
			client.closeMap()
		end
		run(3)
		is(leading(), false, how)
		is(Trip.Goal(), goal)
		client.revive()
		until_(20, function() return snap().path ~= nil end, "the trip")
		die()
		led()
		clean()
	end
end)

case("/navi or an Alt-click within reach of the body does nothing to the trip that waits, nor to the quest mode", function()
	start()
	local goal = trip(at(-700, 100))
	die()
	led()
	h.place(BODY[1] + 20, BODY[2])
	run(1)
	is(leading(), false)
	h.slash("")
	run(1)
	is(Trip.Goal(), goal)
	is(#h.printed, 0)
	-- nor does it put the line away
	h.place(BODY[1] + 70, BODY[2])
	until_(5, leading, "the line, farther off")
	h.place(BODY[1] + 20, BODY[2])
	run(1)
	client.revive()
	back(goal)

	questing()
	h.follow()
	die()
	led()
	h.place(BODY[1] + 20, BODY[2])
	run(1)
	h.slash("")
	run(1)
	is(Navi.Settings.Get("followQuests"), true)
	is(h.headed(), "-400 100")
	-- alive it is the trip's again
	client.revive()
	back(Trip.Goal())
	h.slash("")
	is(Navi.Settings.Get("followQuests"), false)
	clean()
end)

---------------------------------------------------------------- the body's height
local INN = { -9470, 62 - 62 } -- Goldshire's inn: a cellar, the ground floor and one above

-- a ghost so many yards north of a body, looking at it
local function off(body, yards)
	h.place(body[1] + yards, body[2])
	run(5) -- a new walk from here
	look(body[1], body[2])
	run(1)
end

local function onMaps()
	assert(miniLines() > 0, "nothing on the minimap")
	client.openMap(h.ELWYNN)
	run(0.2)
	assert(mapLines() > 0, "nothing on the map")
	client.closeMap()
end

case("near a body that may be on any of several floors the line is there all the same", function()
	start()
	die(INN[1], INN[2])
	led()
	off(INN, 90)
	is(Camera.Marker(), "corpse")
	assert(quads() > 0, "none from afar")
	off(INN, 52)
	assert(quads() > 0, "none near it")
	is(leading(), true)
	run(8)
	is(#flashes, 0, "to one who stays there:")
	onMaps()
	off(INN, 90)
	assert(quads() > 0, "not back from afar")
	client.revive()
	run(1)
	gone()
end)

case("near a body on the open ground, or by a waypoint of its own, the line is there", function()
	start()
	die()
	led()
	off(BODY, 52)
	is(Camera.Marker(), "corpse")
	assert(quads() > 0, "on open ground")
	start()
	client.ghostMarker = "waypoint"
	die(INN[1], INN[2])
	led()
	off(INN, 52)
	is(Camera.Marker(), "waypoint")
	assert(quads() > 0, "by a waypoint")
	clean()
end)

case("the farther its height may be out, the farther off the line on the ground stops", function()
	start()
	dieInside("party", STOCKADE) -- floors 27 and 38 yards over the ground at the door
	led()
	local door = snap().goal
	-- drawn half way between the ground and the highest floor, out by 19 yards at most either way
	is(door.Rise(0, door.x - 100, door.y), nil, "100 yards off:")
	assert(door.Rise(0, door.x - 200, door.y), "200 yards off")
	clean()
end)

case("the height given for the body: the ground's, or the floor's where one is known", function()
	start()
	die()
	led()
	local goal, x, y = snap().goal, BODY[1] + 52, BODY[2]
	local under = Navi.Terrain.Height(0, x, y)
	Navi.Line.feet = nil
	assert(math.abs(goal.Rise(0, x, y) - (Navi.Terrain.Height(0, BODY[1], BODY[2]) - under)) < 1)
	-- with the floors known, a surface of the walking map that is the ground after all is not another floor
	local height = Navi.Terrain.Height(0, INN[1], INN[2])
	Navi.Terrain.Floor = function() return height + 1.5, true, true end
	Navi.Terrain.Levels = function() return height + 1.5, height + 1.5 end
	client.revive()
	die(INN[1], INN[2])
	led()
	goal, x, y = snap().goal, INN[1] + 52, INN[2]
	h.place(x, y)
	run(1)
	Navi.Line.feet = nil
	local rise = goal.Rise(0, x, y)
	local feet = Engine.Feet(0, x, y)
	local ground = Navi.Terrain.Height(0, x, y)
	assert(rise, "no height")
	assert(math.min(math.abs(rise - (height + 1.5 - ground)), math.abs(rise - (height + 1.5 - feet))) < 0.1, rise)
	clean()
end)

case("a body in Goldshire's inn, upstairs or down: the floor over the walking map's height is one of the two", function()
	start()
	local x, y = -9454, 17
	local down, up = 58, 68.2 -- the inn's floors there; the walking map says 64.3
	die(x, y)
	led()
	for _, z in ipairs({ down, up }) do
		local fine = Navi.Terrain.Floor(0, x, y, z, 1)
		assert(math.abs(fine - z) < 0.2, fine)
	end
	local goal = snap().goal
	goal.Rise(0, x + 100, y)
	assert(goal.unsure > 5, "sure of the floor at " .. goal.height)
	is(goal.Rise(0, x + 5, y), nil, "a line on the ground 5 yards off:")
	clean()
end)

case("a body in the water: a line to it from afar and near it, though it may lie on the bed", function()
	start()
	local body = { -9425, -2425 } -- the middle of Lake Everstill
	die(body[1], body[2], NORTH[1], NORTH[2])
	led()
	assert(toward(snap().path, { x = body[1], y = body[2] }))
	run(1)
	assert(quads() > 0, "none from the shore")
	off(body, 52)
	is(leading(), true)
	assert(quads() > 0, "none near it")
	assert(miniLines() > 0, "nothing on the minimap")
	h.place(body[1] + 30, body[2])
	run(1)
	is(leading(), false, "within reach:")
	client.revive()
	run(1)
	gone()
end)

---------------------------------------------------------------- the marker changing its mind
case("the game's marker moved to something else on the way, and back: the line stays or is soon there again", function()
	for _, own in ipairs({ false, true }) do
		start()
		if own then
			C_Map.SetUserWaypoint(UiMapPoint.CreateFromCoordinates(h.ELWYNN, 0.3, 0.4))
			C_SuperTrack.SetSuperTrackedUserWaypoint(true)
		end
		client.quest = 77
		die()
		led()
		for _, which in ipairs({ "corpse", "waypoint", "corpse", "quest", "waypoint", "quest", "corpse" }) do
			client.ghostMarker = which
			client.fire("SUPER_TRACKING_CHANGED")
			until_(5, function() return quads() > 0 and Camera.status == "ok" end, "the line by the " .. which)
			run(2)
			assert(quads() > 0, which)
		end
		is(#flashes, 0)
		client.revive()
		run(1)
		is(client.quest, 77)
		is(client.waypoint and client.waypoint.position.x, own and 0.3 or nil)
		is(client.tracked, own)
		clean()
	end
end)

case("alive and with no trip nothing runs", function()
	start()
	die()
	led()
	client.revive()
	run(10) -- the engine winds down for a few seconds after any trip
	local asked = 0
	local ask = UnitIsDeadOrGhost
	UnitIsDeadOrGhost = function() asked = asked + 1 return ask() end
	run(5)
	is(asked, 0)
	is(updating(), 0)
end)

h.finish()

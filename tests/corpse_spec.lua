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

case("a body never in view: the map is pointed to, once; one only looked away from is not worth words", function()
	start()
	die()
	client.camera.pitch = 0.9
	led()
	run(20)
	is(quads(), 0)
	is(table.concat(flashes, "/"), CANNOT)
	assert(miniLines() > 0)
	start()
	die()
	led()
	run(2)
	assert(quads() > 0)
	client.player.facing = client.player.facing + math.pi
	client.camera.yaw = client.player.facing
	run(20)
	is(quads(), 0)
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
	client.revive()
	client.step(2)
	is(leading(), false)
	is(snap().goal, goal)
	until_(20, function() return snap().path ~= nil end, "the trip again")
	assert(near(snap().path), "not planned from here")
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
	client.revive()
	until_(20, function() return snap().path ~= nil and not leading() end, "the way to the quest")
	is(h.headed(), "-400 100")
	assert(near(snap().path), "not planned from here")
	-- still the mode's own: it lets go at the place
	h.place(at(-390, 100))
	run(3)
	is(Trip.Active(), false, "still a trip there:")
	is(Navi.Settings.Get("followQuests"), true)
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
	client.revive()
	until_(20, function() return snap().path ~= nil end, "the way there")
	is(snap().goal, goal)
	clean()
end)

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
	until_(30, function() return snap().path ~= nil and near(snap().path) end, "the trip")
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
	client.revive()
	until_(20, function() return snap().path ~= nil and not leading() end, "the trip")
	is(snap().goal.x, goal.x)
	assert(near(snap().path), "not planned from here")
	is(arrivals, 0)
	Trip.Cancel()
	run(1)
	gone()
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
	client.revive()
	until_(20, function() return snap().path ~= nil and not leading() end, "the way to the quest")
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

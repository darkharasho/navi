-- A part that fails: an extra is switched off until the next trip and the line goes on; without the camera, the line or
-- the trip itself the trip ends, says so in chat, and gives everything back. And saved data that is damaged.
jit.off() -- the game's Lua has no compiler
local h = dofile("tests/questclient.lua")
local case, is, at, run = h.case, h.is, h.at, h.run

local SORRY = "Navi: something went wrong, so this trip has ended."
local client, Navi, Trip

local function begin(saved)
	h.start({ saved = saved, quests = {} })
	client, Navi, Trip = h.client, h.Navi, h.Trip
	client.player.facing, client.camera.yaw = 0, 0
end

local function go(north, west)
	local x, y = at(north or 120, west or 0)
	Trip.Start({ map = 0, x = x, y = y })
end

local function shown(textures)
	local n = 0
	for _, t in ipairs(textures or {}) do
		if t.shown then n = n + 1 end
	end
	return n
end
local function quads() return Navi.Camera.overlay:IsShown() and shown(Navi.Line.frame.textures) or 0 end
local function mapLines() return shown(Navi.Map.layer.lines) end
local function miniLines() return shown(Navi.Minimap.frame.lines) end

-- what is printed and what reaches the game's error window, while fn runs
local function heard(fn)
	local printed, thrown, say, handler = {}, {}, print, geterrorhandler
	print = function(text) printed[#printed + 1] = text end
	geterrorhandler = function() return function(problem) thrown[#thrown + 1] = problem end end
	local ok, problem = pcall(fn)
	print, geterrorhandler = say, handler
	if not ok then error(problem, 0) end
	return printed, thrown
end

local function count(needle)
	local n = 0
	for _, message in ipairs(h.errors()) do
		if message:find(needle, 1, true) then n = n + 1 end
	end
	return n
end

---------------------------------------------------------------- the extras
local function boom() error("boom") end

-- name, what to break (returns a table and a key), and whether it is gone from the screen
local EXTRAS = {
	{ "the sign", function() return Navi.Marker, "Draw" end, function() return not Navi.Marker.frame:IsShown() end },
	{ "the sign's icon", function() return Navi.Icons, "Set" end, function() return not Navi.Marker.frame:IsShown() end },
	{ "the reminder", function() return Navi.Flights, "Remind" end },
	{ "the reminder's look at the flights", function() return Navi.Engine, "KnowsFlights" end },
	{ "the hills", function() return Navi.Terrain, "Blocked" end },
	{ "the message", function() return Navi.Styles[Navi.Prompt.style], "new" end, function() return not Navi.Prompt.frame:IsShown() end },
	{ "the map's drawing", function() return WorldMapFrame, "GetPinFrameLevelsManager" end,
		function() return mapLines() == 0 and not Navi.Map.marker:IsShown() end, "map" },
	{ "OpenMap's part of the map", function()
		OpenMapAPI = { major = 1, CanvasFromWorldPos = boom, IsStitched = function() return true end }
		return OpenMapAPI, "IsStitched"
	end, function() return mapLines() == 0 end, "map" },
	{ "the minimap", function() return C_Minimap, "GetViewRadius" end, function() return miniLines() == 0 end },
}

for _, extra in ipairs(EXTRAS) do
	case(extra[1] .. " fails: it is off until the next trip, recorded once, and the line goes on", function()
		begin()
		local part, name = extra[2]()
		local real, calls = part[name], 0
		part[name] = function() calls = calls + 1 boom() end
		local printed, thrown = heard(function()
			go()
			if extra[4] then client.openMap(h.ELWYNN) end
			run(4)
			-- something new for every part to show
			h.place(at(20, 0))
			Navi.Prompt.Flash("Look out", 1)
			run(2)
			if extra[4] then client.zoom(2) end
			run(2)
		end)
		assert(calls > 0, "never called")
		is(Trip.Active(), true, "the trip:")
		is(Trip.Snapshot().state, "walking")
		assert(quads() > 0, "no line")
		is(#h.errors(), 1, "recorded:")
		is(count("boom"), 1)
		is(#thrown, 0, "to the game's error window:")
		is(#printed, 0, "in chat:")
		if extra[3] then assert(extra[3](), "still on the screen") end
		if extra[1] ~= "the minimap" then assert(miniLines() > 0, "the minimap went too") end
		if not extra[4] then
			client.openMap(h.ELWYNN)
			run(0.5)
			assert(mapLines() > 0, "the map went too")
		end
		local before = calls
		run(5)
		is(calls, before, "called on:")
		-- the next trip has it back
		part[name] = real
		OpenMapAPI = nil
		go(100, 60)
		run(3)
		assert(quads() > 0)
		if extra[3] and extra[1] ~= "the message" then assert(not extra[3](), "not back on the next trip") end
		is(#h.errors(), 1)
		Trip.Cancel()
		run(1)
		is(quads() + miniLines() + mapLines(), 0, "left over:")
		client.closeMap()
	end)
end

case("the words fail while they are drawn, or move: no error a frame, and they are back on the next trip", function()
	for _, where in ipairs({ "Fill", "Distance", "Animate" }) do
		begin()
		local style = Navi.Styles[Navi.Prompt.style]
		local new, broken = style.new, true
		style.new = function(...)
			local look = new(...)
			local real = look[where]
			look[where] = function(...)
				if broken then boom() end
				return real(...)
			end
			return look
		end
		local _, thrown = heard(function()
			go()
			run(2)
			Navi.Prompt.Flash("Look out", 3)
			run(4)
			Navi.Prompt.Note("News", nil, "quest", 2)
			run(3)
		end)
		is(#thrown, 0)
		is(#h.errors(), 1, where)
		is(Navi.Prompt.frame:IsShown(), false)
		assert(Trip.Active() and quads() > 0, where)
		broken = false
		go(100, 60)
		run(1)
		Navi.Prompt.Flash("Look out", 3)
		run(1)
		is(Navi.Prompt.frame:IsShown() and Navi.Prompt.look.title:GetText(), "Look out", where)
	end
end)

case("with no words, the steps of a journey by boat still show on the maps", function()
	begin()
	h.place(6341, 557, 1)
	Navi.Styles[Navi.Prompt.style].new = boom
	Trip.Start({ map = 0, x = -8850, y = 650 })
	for _ = 1, 120 do
		run(1)
		if Trip.Snapshot().path and not Navi.Engine.Status() then break end
	end
	local boat
	for _, leg in ipairs(Navi.Engine.Plan().legs) do boat = boat or leg.mode == "boat" and leg end
	h.place(boat.from.x, boat.from.y, 1)
	run(3)
	is(Trip.Snapshot().state, "waiting")
	is(count("boom"), 1)
	h.place(boat.from.x + 30, boat.from.y, 1)
	run(1)
	assert(Navi.Minimap.stop.rim:IsShown(), "no stop on the minimap")
	client.openMap(h.DARKSHORE)
	-- at the dock there is only the boat left; the walk back to it is there once the trip is planned from here
	for _ = 1, 8 do
		run(1)
		if mapLines() > 0 then break end
	end
	assert(mapLines() > 0, "nothing on the map")
	client.closeMap()
end)

case("an extra that fails with the quest mode on: the trip is not begun again and again", function()
	for _, extra in ipairs(EXTRAS) do
		h.start({ quests = { { id = 1, title = "K", level = 18, objectives = { { text = "Candle" } } } },
			places = { [1] = { objectives = { { { at(200, 0) } } }, finisher = { "W", at(0, 400) } } } })
		client, Navi, Trip = h.client, h.Navi, h.Trip
		local part, name = extra[2]()
		local real = part[name]
		part[name] = boom
		local starts, start = 0, Trip.Start
		Trip.Start = function(...) starts = starts + 1 return start(...) end
		heard(function()
			h.follow()
			if extra[4] then client.openMap(h.ELWYNN) end
			run(20)
		end)
		part[name], OpenMapAPI = real, nil
		is(starts, 1, extra[1])
		is(Trip.Active(), true, extra[1])
	end
end)

---------------------------------------------------------------- what a trip cannot do without
for _, part in ipairs({
	{ "the camera", function() return Navi.Camera, "Update" end },
	{ "the line", function() return Navi.Line, "Draw" end },
	{ "the trip", function() return Navi.Engine, "Plan" end },
	{ "the start", function() return Navi.Engine, "Go" end, true },
	{ "the camera's start", function() return Navi.Camera, "Start" end, true },
	{ "the line's new path", function() return Navi.Line, "SetPath" end, true },
	{ "the engine's word on the trip", function() return Navi.Engine, "Status" end, true },
	{ "the way back to the engine", function() return Navi.Ride, "Update" end, true },
}) do
	case(part[1] .. " fails: the trip ends with one plain sentence, and what the player had is back", function()
		for _, pins in ipairs({ "replaced", "kept" }) do
			begin()
			client.pins = pins
			C_Map.SetUserWaypoint(UiMapPoint.CreateFromCoordinates(h.ELWYNN, 0.3, 0.4))
			client.quest = 77
			C_SuperTrack.SetSuperTrackedMapPin(2, 6)
			local quest = client.quest
			local early = part[3]
			if not early then
				go()
				run(3)
			end
			local owner, name = part[2]()
			local real = owner[name]
			owner[name] = boom
			local printed = heard(function()
				if early then go() end
				run(5)
			end)
			owner[name] = real
			is(#printed, 1, "lines in chat:")
			is(printed[1], SORRY)
			is(Trip.Active(), false)
			is(quads() + miniLines(), 0)
			is(client.waypoint.position.x, 0.3)
			is(client.mapPin and client.mapPin[2], 6, pins)
			is(client.quest, quest)
			go()
			run(3)
			assert(quads() > 0, "the next trip has no line")
		end
	end)
end

---------------------------------------------------------------- damaged saves
case("a damaged list of errors: what fails is still taken down, and recorded", function()
	for _, damaged in ipairs({ 5, "x", { NaviDB = 5 } }) do
		begin({ NaviDB = type(damaged) == "table" and 5 or { errors = damaged } })
		go()
		run(1)
		Navi.Line.Draw = boom
		local printed = heard(function() run(2) end)
		is(#printed, 1)
		is(Trip.Active(), false)
		is(type(NaviDB.errors) == "table" and #NaviDB.errors, 1)
	end
end)

case("recording that fails altogether does not keep a failed trip going", function()
	begin()
	go()
	run(1)
	NaviDB = setmetatable({}, { __newindex = boom, __index = function(_, key) if key == "errors" then boom() end end })
	Navi.Line.Draw = boom
	heard(function() run(2) end)
	NaviDB = nil
	is(Trip.Active(), false)
	is(quads(), 0)
end)

case("a character's save that is damaged: no error, and trips work", function()
	for _, damaged in ipairs({ 5, "x", { ride = 5 }, { ride = {} }, { ride = { goal = 5 } }, { ride = { goal = {}, ride = 5 } },
		{ waypoint = 5 }, { waypoint = { map = "x" } }, { quest = 5 }, { diedIn = {} } }) do
		begin()
		go(400)
		run(3)
		local saved = h.disk()
		if type(damaged) == "table" then
			for k, v in pairs(damaged) do saved.NaviCharDB[k] = v end
		else
			saved.NaviCharDB = damaged
		end
		local _, thrown = heard(function()
			begin(saved)
			run(4)
			for _ = 1, 4 do
				if quads() == 0 then run(1) end -- 400 yards north is up a cliff, and the way round takes longer to find
			end
		end)
		is(#thrown, 0)
		is(h.errors()[1], nil)
		is(Trip.Active(), true, "the trip from before the reload:")
		assert(quads() > 0, "no line")
		heard(function() h.disk() end)
	end
end)

local ENGINE = {
	NaviEngineDB = { "flownTimes", "hearthMinimumSavings", "teleportMinimumSavings", "anchors", "arrivalDistance",
		"offPathTolerance", "roadDetour", "flightAllowance", "townServiceKinds" },
	NaviEngineCharDB = { "taxi", "taxiNames", "avoided", "mapReportMarks", "bind", "floor", "progress", "journey" },
}
case("an engine's save that is damaged: only what is damaged goes, and trips work", function()
	for name, keys in pairs(ENGINE) do
		for i = 0, #keys do
			for _, junk in ipairs({ 5, "junk", { "junk", 7, x = "junk", [2] = {} } }) do
				begin()
				local saved = h.disk()
				saved.NaviEngineCharDB.taxi = { [2] = true, [6] = true }
				saved.NaviEngineCharDB.taxiNames = { [2] = "Here" }
				if i == 0 then saved[name] = junk else saved[name][keys[i]] = junk end
				local what = name .. "." .. tostring(keys[i]) .. " = " .. tostring(junk)
				local _, thrown = heard(function()
					begin(saved)
					run(1)
					go() -- 400 yards north is up a cliff, which takes 4 seconds to plan
					run(3)
				end)
				is(#thrown, 0, what)
				is(h.errors()[1], nil, what)
				is(Trip.Snapshot().state, "walking", what)
				if not (name == "NaviEngineCharDB" and (i == 0 or keys[i] == "taxi")) then
					is(NaviEngineCharDB.taxi[6], true, what .. ": the flight points")
				end
				if name == "NaviEngineDB" and i > 0 then is(type(NaviEngineDB[keys[i]]) ~= "string", true, what) end
			end
		end
	end
end)

case("an engine's save that is whole is left as it is", function()
	begin()
	go(400)
	run(3)
	local saved = h.disk()
	local paths = NaviPathData.ns.TaxiPaths
	saved.NaviEngineDB.flownTimes = { [paths[1].from .. ":" .. paths[1].to] = 100 }
	saved.NaviEngineDB.anchors = { [1] = { epoch = 5, seen = 5 } }
	saved.NaviEngineDB.somethingNew = "kept"
	saved.NaviEngineDB.teleportMinimumSavings = 3
	saved.NaviEngineCharDB.taxi = { [2] = true, [6] = true }
	saved.NaviEngineCharDB.taxiNames = { [2] = "Here" }
	saved.NaviEngineCharDB.avoided = { { kind = "flight", name = "F", ids = { "2:6" } } }
	saved.NaviEngineCharDB.bind = { name = "Inn", map = 0, x = 1, y = 2 }
	saved.NaviEngineCharDB.floor = { map = 0, x = 1, y = 2, z = 3 }
	local function same(a, b, path)
		if type(a) ~= "table" then return is(b, a, path) end
		is(type(b), "table", path)
		for k, v in pairs(a) do same(v, b[k], path .. "." .. tostring(k)) end
	end
	-- as the engine finds it: before anything of its own runs
	local seen
	h.start({ saved = saved, quests = {}, before = function()
		seen = { NaviEngineDB = NaviEngineDB, NaviEngineCharDB = NaviEngineCharDB }
		same(saved.NaviEngineDB.flownTimes, NaviEngineDB.flownTimes, "flownTimes")
		same(saved.NaviEngineDB.anchors, NaviEngineDB.anchors, "anchors")
		is(NaviEngineDB.somethingNew, "kept")
		is(NaviEngineDB.teleportMinimumSavings, 3)
		same(saved.NaviEngineCharDB, NaviEngineCharDB, "NaviEngineCharDB")
	end })
	assert(seen)
end)

h.finish()

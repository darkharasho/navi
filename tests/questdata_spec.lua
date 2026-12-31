-- "Follow my quests" against the installed Questie data, read with QuestieDB's own code: five quests of a level 17
-- Alliance druid each lead to a sensible place. Nothing is written; without the data there is nothing to check.
jit.off()
local GAME = "/var/mnt/data/Games/World of Warcraft/_forever_/Interface/AddOns/"
local toc = io.open(GAME .. "QuestieDB/QuestieDB_Forever.toc")
if not toc then
	print("skipped: no installed QuestieDB")
	os.exit(0)
end
toc:close()

local h = dofile("tests/questclient.lua")
local case, is, run, follow = h.case, h.is, h.run, h.follow
local load = dofile("tests/questiedata.lua")

local AUBERDINE = { 1, 6439, 509 }

-- the areas' zone maps and the dungeons' ways in, from the files Questie's ZoneDB reads
local function zoneData()
	local zoneDB = { private = {} }
	local modules = { ZoneDB = zoneDB, Expansions = { Era = 1, Tbc = 2, Wotlk = 3, Cata = 4, MoP = 5, Current = 1 } }
	local loader = { ImportModule = function(_, name)
		modules[name] = modules[name] or {}
		return modules[name]
	end }
	local was, side = QuestieLoader, UnitFactionGroup
	QuestieLoader = loader
	for _, file in ipairs({ "areaIdToUiMapId", "dungeons" }) do
		assert(loadfile(GAME .. "QuestieDB/support/Forever/Zones/" .. file .. ".lua"))()
	end
	QuestieLoader = was
	local function Data(v)
		if type(v) == "string" then return assert(loadstring(v))() end
		return v
	end
	local maps = Data(zoneDB.private.areaIdToUiMapId)
	for area, map in pairs(Data(zoneDB.private.areaIdToUiMapIdOverride) or {}) do maps[area] = maps[area] or map end
	local dungeons = Data(zoneDB.private.dungeons)
	return {
		GetUiMapIdByAreaId = function(_, area) return maps[area] end,
		GetDungeonLocation = function(_, area) return dungeons and dungeons[area] and dungeons[area][4] end,
	}
end

local entry = dofile("tests/questieentry.lua")

local data -- loaded once; the pretend client's globals it needs stay as they were given

-- `saved`: the files a session before left; `before`: run as the last thing before logging in
local function start(id, title, ready, from, saved, before)
	local function set()
		data = data or load(GAME .. "QuestieDB/")
		local quest, count = entry(data, id)
		local log = { id = id, title = title, level = data.Quest.questLevel(id), ready = ready, objectives = {} }
		for i = 1, count do log.objectives[i] = { text = "Objective " .. i, have = 0, need = 6 } end
		h.client.quests[1], h.client.watches = log, { id }
		local modules = h.questie.modules
		modules.ActiveQuests = { GetAll = function() return { [id] = { questId = id, quest = quest } } end }
		modules.QuestieDB = {
			QueryNPCSingle = function(npc, field) return data.Npc[field](npc) end,
			QueryObjectSingle = function(object, field) return data.Object[field](object) end,
		}
		modules.ZoneDB = zoneData()
		h.client.level, h.client.class = 17, "DRUID"
		h.place(from[2], from[3], from[1])
		if before then before() end
	end
	h.start({ quests = {}, places = {}, saved = saved, before = set })
end

-- where the trip goes, in its zone's percentages
local function check(area, mx, my, within)
	local goal = h.Trip.Goal()
	assert(goal, "no trip: " .. tostring(h.lastNote()))
	local m = h.client.maps[area]
	local gx, gy = (m.west - goal.y) / m.width * 100, (m.north - goal.x) / m.height * 100
	print(("     zone %d at %.1f, %.1f: %s"):format(area, gx, gy, h.lastNote()))
	assert(math.abs(gx - mx) <= within and math.abs(gy - my) <= within,
		("wanted about %.0f, %.0f, got %.1f, %.1f"):format(mx, my, gx, gy))
end

local DARKSHORE, STORMWIND = 1439, 1453
local LAKESHIRE = { 0, -9274, -2214 }

case("Cave Mushrooms: the cave of Cliffspring Falls in Darkshore", function()
	start(947, "Cave Mushrooms", false, AUBERDINE)
	follow()
	check(DARKSHORE, 55, 34, 6)
end)

case("Deep Ocean, Vast Sea: the wrecks north of Auberdine", function()
	start(982, "Deep Ocean, Vast Sea", false, AUBERDINE)
	follow()
	check(DARKSHORE, 39, 28, 8)
end)

case("Tharnariun's Hope: the Den Mother", function()
	start(2139, "Tharnariun's Hope", false, AUBERDINE)
	follow()
	check(DARKSHORE, 51, 38, 2)
end)

case("How Big a Threat?: a corrupt furbolg camp", function()
	start(984, "How Big a Threat?", false, AUBERDINE)
	follow()
	check(DARKSHORE, 40, 54, 5)
end)

case("Exploring the Alliance: handed in, to Randal Emerson in Stormwind", function()
	start(93963, "Exploring the Alliance", true, { 0, -8833, 628 })
	follow()
	is(h.lastNote(), "Exploring the Alliance / Turn in to " .. data.Npc.name(1748) .. " [turnin 5]")
	local goal = h.Trip.Goal()
	assert(goal, "no trip")
	assert(goal.map == 0 and math.abs(goal.x + 8800) < 600 and math.abs(goal.y - 500) < 600,
		"not in Stormwind: " .. goal.x .. " " .. goal.y)
end)

-- Its fish drop from nothing Questie knows: the one place is where its extra objective says to fish.
local function fishing(from, have)
	start(1141, "The Family and the Fishing Pole", false, from or AUBERDINE)
	h.client.quests[1].objectives[1] = { text = "Darkshore Grouper: " .. (have or 0) .. "/6", have = have or 0, need = 6 }
	follow()
end

case("The Family and the Fishing Pole: where to fish, before any fish and with 2 of 6", function()
	for _, have in ipairs({ 0, 2 }) do
		fishing(AUBERDINE, have)
		check(DARKSHORE, 35.71, 44.68, 1)
	end
end)

case("The Family and the Fishing Pole: been there, gone, and led back", function()
	fishing()
	local spot = h.Trip.Goal()
	h.place(spot.x, spot.y, spot.map)
	run(12)
	is(h.Trip.Active(), false, "there:")
	h.place(AUBERDINE[2], AUBERDINE[3], AUBERDINE[1])
	run(20)
	check(DARKSHORE, 35.71, 44.68, 1)
end)

case("The Family and the Fishing Pole: from Stormwind, by the boat", function()
	fishing({ 0, -8833, 628 }, 2)
	run(20)
	check(DARKSHORE, 35.71, 44.68, 1)
end)

case("The Family and the Fishing Pole: all caught, handed in to Gubber Blump", function()
	fishing(AUBERDINE, 2)
	local quest = h.client.quests[1]
	quest.ready, quest.objectives[1] = true, { text = "Darkshore Grouper: 6/6", finished = true, have = 6, need = 6 }
	h.event()
	run(3)
	is(h.lastNote(), "The Family and the Fishing Pole / Turn in to Gubber Blump [turnin 5]")
end)

-- Two other watched quests with Darkshore places: one a little way from the fishing spot, one far off.
local function others()
	local modules = h.questie.modules
	local all = modules.ActiveQuests.GetAll()
	for id, mx in pairs({ [9001] = 36.7, [9002] = 46 }) do
		all[id] = { questId = id, quest = { Id = id, SpecialObjectives = {}, Finisher = {},
			Objectives = { { spawnList = { { Name = "Mob", Spawns = { [148] = { { mx, 44.68 } } } } } } } } }
		table.insert(h.client.quests, { id = id, title = "Other " .. id, level = 17, objectives = { { text = "o" } } })
	end
	modules.ActiveQuests = { GetAll = function() return all end }
end

for _, focused in ipairs({ true, false }) do
	for _, off in ipairs({ 0, 55 }) do
		local name = ("fishing %s, %d yd from the mark: the count going up draws no line")
			:format(focused and "focused" or "not focused", off)
		case(name, function()
			fishing(AUBERDINE, 0)
			others()
			if focused then
				h.client.watches = { 1141, 9001, 9002 }
				C_SuperTrack.SetSuperTrackedQuestID(1141)
			end
			run(3)
			local spot = h.Trip.Goal()
			h.place(spot.x, spot.y, spot.map)
			run(12)
			h.client.watches = { 1141, 9001, 9002 }
			h.event("QUEST_WATCH_LIST_CHANGED")
			h.place(spot.x + off, spot.y, spot.map)
			run(12)
			is(h.Trip.Active(), false, "there:")
			local notes, starts, start = #h.notes, 0, h.Trip.Start
			h.Trip.Start = function(point)
				starts = starts + 1
				return start(point)
			end
			local objective = h.client.quests[1].objectives[1]
			for count = 1, 5 do
				objective.text, objective.have = "Darkshore Grouper: " .. count .. "/6", count
				h.event()
				run(40)
				is(h.Trip.Active(), false, count .. " caught:")
			end
			is(starts, 0, "trips:")
			is(#h.notes, notes, "words:")
			objective.text, objective.have, objective.finished = "Darkshore Grouper: 6/6", 6, true
			h.event() -- the game may say the objective is done before it says the quest is
			run(3)
			h.client.quests[1].ready = true
			h.event()
			run(3)
			is(h.lastNote(), "The Family and the Fishing Pole / Turn in to Gubber Blump [turnin 5]")
		end)
	end
end

---------------------------------------------------------------- Blackrock Bounty: 15 champions in a cave in Redridge
local REDRIDGE = 1433
local MOUTH = { -8674, -2286 } -- the hole in the hill on its north side
local OUTSIDE = { ["29.34 6.72"] = true, ["29.35 7.85"] = true, ["30.61 7.65"] = true }

local function bounty()
	start(128, "Blackrock Bounty", false, LAKESHIRE)
	h.client.quests[1].objectives = { { text = "Blackrock Champion slain: 0/15", have = 0, need = 15 } }
	h.client.level = data.Quest.questLevel(128)
end

local function percent(point)
	local m = h.client.maps[REDRIDGE]
	return ("%.2f %.2f"):format((m.west - point.y) / m.width * 100, (m.north - point.x) / m.height * 100)
end

local function byMouth(path)
	for _, p in ipairs(path) do
		if math.abs(p.x - MOUTH[1]) < 18 and math.abs(p.y - MOUTH[2]) < 18 then return true end
	end
	return false
end

case("Blackrock Bounty: every spot in the cave is led to on its floor by the mouth, those outside as before", function()
	bounty()
	local places
	local look = coroutine.create(function()
		local goal = h.Navi.QuestSources.Goals(h.Navi.QuestSources.Log()[1], {}, function() end)[1]
		h.Navi.Caves.Settle(goal.groups, function() end)
		places = goal.places
	end)
	for _ = 1, 1200 do
		assert(coroutine.resume(look))
		if coroutine.status(look) == "dead" then break end
		run(1 / 60)
	end
	assert(h.Navi.Engine.LoadMaps())
	local path, inside, wrong = NaviPathData.ns.Path, 0, {}
	is(#places, 24, "spots:")
	for _, place in ipairs(places) do
		local name = percent(place)
		if OUTSIDE[name] then
			is(place.z, nil, name .. " is outside:")
		else
			inside = inside + 1
			local from = { map = 0, x = LAKESHIRE[2], y = LAKESHIRE[3] }
			local to = { map = 0, x = place.x, y = place.y, z = place.z }
			local way = path.FindSync(0, from, to, nil, NaviPathData.ns.Hazards.Profile(from, to))
			local last = way and way[#way]
			if not (way and byMouth(way) and math.abs(last.x - place.x) < 6 and math.abs(last.y - place.y) < 6) then
				wrong[#wrong + 1] = name
				print(("     %s floor %s, ends %s at %s"):format(name, tostring(place.z), last and percent(last) or "nowhere", tostring(last and last.z)))
			end
		end
	end
	is(inside, 21)
	is(table.concat(wrong, ", "), "", "not by the mouth:")
end)

case("Blackrock Bounty: follow my quests draws the line in by the mouth", function()
	bounty()
	follow()
	run(30)
	local goal = assert(h.Trip.Goal(), "no trip: " .. tostring(h.lastNote()))
	local way = assert(h.Trip.Snapshot().path, "no line")
	print(("     chosen: %s, floor %s"):format(percent(goal), tostring(goal.z)))
	assert(byMouth(way), "the line ends at " .. percent(way[#way]) .. " without passing the mouth")
end)

-- Crag boars roam the hills of Dun Morogh, some of them over the wendigo caves.
case("boars on the surface over a cave are led to on the surface", function()
	start(384, "Beer Basted Boar Ribs", false, { 0, -5603, -482 })
	h.client.quests[1].objectives = { { text = "Crag Boar Rib: 0/6", have = 0, need = 6 } }
	h.client.level = data.Quest.questLevel(384)
	local goals
	local look = coroutine.create(function()
		goals = h.Navi.QuestSources.Goals(h.Navi.QuestSources.Log()[1], {}, function() end)
		for _, goal in ipairs(goals) do h.Navi.Caves.Settle(goal.groups, function() end) end
	end)
	for _ = 1, 1200 do
		assert(coroutine.resume(look))
		if coroutine.status(look) == "dead" then break end
		run(1 / 60)
	end
	assert(h.Navi.Engine.LoadMaps())
	local over, given, tried = 0, 0, 0
	for _, goal in ipairs(goals) do
		for _, place in ipairs(goal.places) do
			local seen = h.Navi.Caves.Looked(h.Navi.QuestSources.Key(place))
			if place.z then given = given + 1 end
			if seen and seen[1] and seen.top then
				over = over + 1
				if tried < 3 then
					tried = tried + 1
					local from = { map = 0, x = -5603, y = -482 }
					local to = { map = 0, x = place.x, y = place.y, z = place.z }
					local way = assert(NaviPathData.ns.Path.FindSync(0, from, to, nil,
						NaviPathData.ns.Hazards.Profile(from, to)), "no way")
					local last = way[#way]
					local ground = h.Navi.Terrain.Height(0, place.x, place.y)
					assert((last.x - place.x) ^ 2 + (last.y - place.y) ^ 2 < 36, "short of the spot")
					assert(not last.z or last.z > ground - 8, "ends under the ground: " .. tostring(last.z))
				end
			end
		end
	end
	print(("     %d spots over a floor left on top, %d given one"):format(over, given))
	assert(over > 0, "no boar over a cave: the case checks nothing")
	is(given, 0)
end)

---------------------------------------------------------------- the first look, with a full log
-- Redridge, Westfall and Elwynn quests, Blackrock Bounty first
local MANY = { 128, 20, 34, 91, 92, 115, 122, 125, 126, 127, 129, 89, 145, 150, 169, 180, 246, 219, 47, 60 }
local DEBOUNCE = 30 -- frames from the switch to the look

-- `count` of them watched, the maps already loaded, and follow my quests not yet on
local function full(count)
	start(128, "Blackrock Bounty", false, LAKESHIRE)
	assert(h.Navi.Engine.LoadMaps())
	h.client.level = 30
	local all, log = {}, {}
	for i = 1, count do
		local id = MANY[i]
		local quest, objectives = entry(data, id)
		all[id] = { questId = id, quest = quest }
		log[i] = { id = id, title = data.Quest.name(id), level = 20, objectives = {} }
		for n = 1, objectives do log[i].objectives[n] = { text = "o" .. n, have = 0, need = 6 } end
	end
	h.client.quests, h.client.watches = log, {}
	for i, quest in ipairs(log) do h.client.watches[i] = quest.id end
	h.questie.modules.ActiveQuests = { GetAll = function() return all end }
end

-- the trips started from here on, and the frames stepped until the first of them
local function trips()
	local started, real = {}, h.Trip.Start
	h.Trip.Start = function(point)
		started[#started + 1] = point
		return real(point)
	end
	local frames = 0
	return started, function(most)
		while not started[1] and frames < most do
			h.client.step(1)
			frames = frames + 1
		end
		return frames
	end
end

local function frame(count) for _ = 1, count do h.client.step(1) end end

case("20 watched quests: the first look takes a few frames, not seconds", function()
	full(20)
	local started, step = trips()
	h.Settings.Set("followQuests", true)
	local frames = step(900) - DEBOUNCE
	print(("     a trip %d frames after the debounce, to %s"):format(frames, tostring(h.lastNote())))
	assert(started[1], "no trip")
	assert(frames <= 15, frames .. " frames")
end)

case("8 watched quests, the one chosen with caves among its spots: the line is not made to wait", function()
	full(8)
	local started, step = trips()
	h.Settings.Set("followQuests", true)
	local frames = step(900) - DEBOUNCE
	assert(started[1], "no trip")
	assert(frames <= 15, frames .. " frames")
	run(20) -- the rest is found out behind the line, which stays
	is(#started, 1, "trips:")
end)

case("a spot in a cave: the line waits for its floor, and a quest selected meanwhile is the one led to", function()
	full(2)
	h.client.watches = { 128 }
	local started, step = trips()
	h.Settings.Set("followQuests", true)
	local frames = step(900) - DEBOUNCE
	print(("     a spot in a cave: a trip %d frames after the debounce"):format(frames))
	assert(started[1] and started[1].z, "no trip to the cave")
	full(2)
	h.client.watches = { 128 }
	started, step = trips()
	h.Settings.Set("followQuests", true)
	frame(DEBOUNCE + 2) -- the look is timed by the clock, and one run of it is shorter than another
	assert(not started[1], "the look was over")
	C_SuperTrack.SetSuperTrackedQuestID(20)
	step(900)
	assert(h.lastNote():find(data.Quest.name(20), 1, true), "first was " .. h.lastNote())
	is(#started, 1, "trips:")
end)

case("a quest selected while the look is on: its line is the first", function()
	full(8)
	local started, step = trips()
	h.Settings.Set("followQuests", true)
	local frames = step(900)
	local natural = h.lastNote()
	print(("     8 quests: a trip %d frames after the debounce, to %s"):format(frames - DEBOUNCE, natural))
	local wanted = natural:find("Blackrock Bounty", 1, true) and 20 or 128
	for _, after in ipairs({ 1 }) do -- a look of 2 or 3 frames; a long one is the next case
		full(8)
		started, step = trips()
		h.Settings.Set("followQuests", true)
		frame(DEBOUNCE + after)
		assert(not started[1], "the look was over after " .. after .. " frames")
		C_SuperTrack.SetSuperTrackedQuestID(wanted)
		step(900)
		assert(h.lastNote():find(data.Quest.name(wanted), 1, true), "first was " .. h.lastNote())
		is(#h.notes, 1, "announced:")
		is(#started, 1, "trips:")
	end
end)

---------------------------------------------------------------- on the hill over the cave
-- Walks the line as drawn, 14 yards a second, under a roof wherever the line is well under the terrain
local function walk(seconds, until_)
	local path, at
	for _ = 1, seconds * 4 do
		local now, p = h.Trip.Snapshot().path, h.client.player
		if now then
			if now ~= path then
				path, at = now, 1
				local least
				for i, q in ipairs(path) do
					local d = (q.x - p.x) ^ 2 + (q.y - p.y) ^ 2
					if not least or d < least then least, at = d, i end
				end
			end
			local left = 3.5
			while left > 0 and path[at] do
				local q = path[at]
				local d = math.sqrt((q.x - p.x) ^ 2 + (q.y - p.y) ^ 2)
				if d <= left then
					h.place(q.x, q.y, p.map)
					left, at = left - d, at + 1
					local ground = h.Navi.Terrain.Height(p.map, q.x, q.y)
					h.client.indoors = q.z ~= nil and (not ground or q.z < ground - 8)
				else
					h.place(p.x + (q.x - p.x) / d * left, p.y + (q.y - p.y) / d * left, p.map)
					left = 0
				end
			end
		end
		run(0.25)
		if until_() then return true end
	end
	return false
end

local HILL = { { -8825, -2191 }, { -8842, -2180 } } -- over the south end of the cave

local function onHill(x, y, before)
	bounty()
	if before then before() end
	h.place(x, y)
	h.client.indoors = false
	follow()
	run(4)
end

local groups -- the places of the goal last settled
local function watchSettling()
	local real = h.Navi.Caves.Settle
	h.Navi.Caves.Settle = function(settled, ...)
		groups = settled
		return real(settled, ...)
	end
end

-- a spot of the quest in the cave is here: on the way through, another champion's may be the first that is reached
local function atSpot(what)
	local p = h.client.player
	local floor = assert(h.Navi.Engine.Feet(0, p.x, p.y), what .. ": floor unknown where the line ended")
	for _, group in ipairs(groups) do
		for _, spot in ipairs(group) do
			if spot.z and (spot.x - p.x) ^ 2 + (spot.y - p.y) ^ 2 <= 30 ^ 2 and math.abs(floor - spot.z) <= 10 then return end
		end
	end
	error(("%s: the line ended on floor %.0f with no spot of the quest there, at %s"):format(what, floor, percent(p)))
end

-- follows the line until it ends: by the mouth, and at a spot in the cave
local function walkIn(what)
	local mouth = false
	local there = walk(500, function()
		local p = h.client.player
		mouth = mouth or math.abs(p.x - MOUTH[1]) < 18 and math.abs(p.y - MOUTH[2]) < 18
		return not h.Trip.Active()
	end)
	assert(there, what .. ": never there")
	assert(mouth, what .. ": the line ended before the mouth, at " .. percent(h.client.player))
	assert(h.client.indoors, what .. ": the line ended outside, at " .. percent(h.client.player))
	atSpot(what)
end

case("Blackrock Bounty, from the hill over the cave: the line leads round by the mouth and in", function()
	for _, from in ipairs(HILL) do
		onHill(from[1], from[2], watchSettling)
		local goal = assert(h.Trip.Goal(), "no trip on the hill: " .. tostring(h.lastNote()))
		assert(goal.z, "not led to the cave")
		run(10)
		assert(h.Trip.Active(), "the line ended on the hill")
		assert(byMouth(h.Trip.Snapshot().path), "the line does not go by the mouth")
		walkIn("from the hill")
		local p = h.client.player

		-- there: fighting about the spot, to the edge and back, brings no line
		local starts, real = 0, h.Trip.Start
		h.Trip.Start = function(point)
			starts = starts + 1
			return real(point)
		end
		local x, y = p.x, p.y
		for _, off in ipairs({ 6, -6, 12, -12, 0 }) do
			h.place(x + off, y)
			run(4)
		end
		h.Trip.Start = real
		is(starts, 0, "trips started while there:")
		is(h.Trip.Active(), false)
	end
end)

case("Blackrock Bounty, from Lakeshire: the champions outside the mouth are passed, and the way in is shown", function()
	bounty()
	watchSettling()
	follow()
	run(4)
	assert(h.Trip.Goal() and h.Trip.Goal().z, "not led to the cave")
	walkIn("from Lakeshire")
end)

case("nearest to a champion outside the mouth: led into the cave from the start, and the line does not change", function()
	bounty()
	local started = trips()
	h.place(-8640, -2390)
	h.client.indoors = false
	follow()
	run(30)
	assert(started[1], "no trip")
	assert(started[1].z, "led to the champion outside first")
	is(#started, 1, "trips:")
end)

case("begun on Lakeshire's bridge: the line starts on the bridge, not on the ground under it", function()
	bounty()
	h.place(-9340, -2271)
	h.client.indoors = false
	follow()
	run(5)
	local path = assert(h.Trip.Snapshot().path, "no line")
	assert(path[1].z and path[1].z > 68, "the line starts at " .. tostring(path[1].z))
end)

case("walking on into a cave the client calls outdoors: no line back to the hilltop", function()
	bounty()
	follow()
	run(4)
	local way = assert(h.Trip.Snapshot().path, "no line")
	local points = {}
	for i = 2, #way do
		local a, b = way[i - 1], way[i]
		local n = math.max(1, math.ceil(math.sqrt((b.x - a.x) ^ 2 + (b.y - a.y) ^ 2) / 3.5))
		for k = 1, n do
			points[#points + 1] = { x = a.x + (b.x - a.x) * k / n, y = a.y + (b.y - a.y) * k / n,
				z = (a.z or 0) + ((b.z or 0) - (a.z or 0)) * k / n }
		end
	end
	local seen = way
	local function step(q)
		h.place(q.x, q.y)
		run(0.25)
		local path, ground = h.Trip.Snapshot().path, h.Navi.Terrain.Height(0, q.x, q.y)
		if path and path ~= seen then
			seen = path
			local under = ground and q.z < ground - 8
			assert(not (under and path[1].z and path[1].z > q.z + 12),
				("a line from %.0f, over a player on floor %.0f at %s"):format(path[1].z, q.z, percent(q)))
		end
	end
	for _, q in ipairs(points) do step(q) end
	for _ = 1, 2 do
		for i = #points, #points - 40, -1 do step(points[i]) end
		for i = #points - 40, #points do step(points[i]) end
	end
end)

case("\"there\" saved on the hilltop by the version before: a line all the same", function()
	bounty()
	NaviCharDB.quest = { quest = 128, key = 1, there = true }
	h.place(HILL[1][1], HILL[1][2])
	h.client.indoors = false
	follow()
	run(5)
	assert(h.Trip.Active() and h.Trip.Goal().z, "no line into the cave")
end)

case("Skull Rock: the spots just outside the cave are left out, a camp farther off is kept", function()
	start(827, "Skull Rock", false, { 1, 1500, -4400 })
	local goal = h.Navi.QuestSources.Goals(h.client.quests[1], {}, function() end)[1]
	local settling = coroutine.create(function() h.Navi.Caves.Settle(goal.groups, function() end) end)
	while coroutine.status(settling) ~= "dead" do assert(coroutine.resume(settling)) end
	local places = h.Navi.Caves.Held(goal.places, goal.groups, function() end)
	local held = {}
	for _, list in ipairs(places.cells or { places }) do
		for _, place in ipairs(list) do held[place] = true end
	end
	local near, far, camp = 0, 0, nil
	for _, group in ipairs(goal.groups) do
		for _, spot in ipairs(group) do
			if spot.z then
				assert(held[spot], "a spot in the cave is left out")
			else
				local beside = false
				for _, others in ipairs(goal.groups) do
					for _, other in ipairs(others) do
						beside = beside or other.z and other.map == spot.map
							and (other.x - spot.x) ^ 2 + (other.y - spot.y) ^ 2 <= 150 ^ 2
					end
				end
				if beside then near = near + 1 else far, camp = far + 1, camp or spot end
				assert(not held[spot] == not not beside,
					("%s: a spot %s the cave at %.0f %.0f"):format(beside and "kept" or "left out",
						beside and "beside" or "far from", spot.x, spot.y))
			end
		end
	end
	print(("     %d spots beside the cave left out, %d farther off kept"):format(near, far))
	assert(near > 0 and far > 0, "the case checks nothing")

	-- standing by that camp: led to it at once, and the line stays when the rest has been found out
	start(827, "Skull Rock", false, { 1, camp.x + 45, camp.y })
	local started = trips()
	h.client.indoors = false
	follow()
	run(30)
	assert(started[1], "no trip")
	assert((started[1].x - camp.x) ^ 2 + (started[1].y - camp.y) ^ 2 <= 80 ^ 2, "led away from the camp")
	is(#started, 1, "trips:")
end)

-- logs out, and takes the heights out of the trip as 0.1.0 and 0.1.1 saved it: they knew of none
local function flatDisk()
	local disk = h.disk()
	local function strip(t)
		if type(t) ~= "table" then return end
		if t.x and t.y then t.z = nil end
		for _, v in pairs(t) do strip(v) end
	end
	assert(disk.NaviCharDB.quest.x and disk.NaviEngineCharDB.journey, "no trip saved")
	strip(disk.NaviEngineCharDB.journey)
	return disk
end

-- logs back in; returns the trips made since, the one brought back not among them
local function back(id, title, from, disk)
	local made = {}
	start(id, title, false, from, disk, function()
		local Trip = h.client.ns.Trip
		local real = Trip.Start
		Trip.Start = function(point)
			made[#made + 1] = point
			return real(point)
		end
	end)
	return made
end

case("a trip to the hill saved by the version before: led by the mouth from the login on", function()
	-- on the road from Lakeshire, and already on the hill over the cave
	for _, from in ipairs({ { 0, -9200, -2214 }, { 0, HILL[2][1], HILL[2][2] } }) do
		bounty()
		follow()
		run(4)
		local made = back(128, "Blackrock Bounty", from, flatDisk())
		run(10)
		local goal = assert(h.Trip.Goal(), "no trip")
		assert(goal.z, "still led to the hill over the spot")
		assert(h.Trip.Active(), "no line")
		assert(byMouth(assert(h.Trip.Snapshot().path, "no line")), "the line does not go by the mouth")
		run(30)
		is(#made, 1, "trips made:")
	end
end)

case("the same save with its spot a little off Questie's: still renewed", function()
	bounty()
	follow()
	run(4)
	local disk = flatDisk()
	disk.NaviCharDB.quest.x = disk.NaviCharDB.quest.x + 0.2
	disk.NaviEngineCharDB.journey.x = disk.NaviCharDB.quest.x
	local made = back(128, "Blackrock Bounty", { 0, -9200, -2214 }, disk)
	run(10)
	assert(assert(h.Trip.Goal(), "no trip").z, "still led to the hill over the spot")
	run(30)
	is(#made, 1, "trips made:")
end)

-- Not renewed, for its spot being a hair off, such a trip took 13 s to settle: the flight master's map was opened, and
-- no flight was picked.
case("a cave trip brought back at Stormwind's flight master is settled soon after the login", function()
	bounty()
	follow()
	run(4)
	local disk = flatDisk()
	disk.NaviCharDB.quest.x = disk.NaviCharDB.quest.x + 1e-9
	disk.NaviEngineCharDB.journey.x = disk.NaviCharDB.quest.x
	disk.NaviEngineCharDB.taxi = { [2] = true, [5] = true }
	back(128, "Blackrock Bounty", { 0, -8836, 490 }, disk)
	local Engine = h.client.ns.Engine
	run(3)
	local plan = Engine.Plan()
	assert(plan and not plan.provisional and not Engine.Status(), "not settled")
	local modes = {}
	for _, leg in ipairs(plan.legs) do modes[#modes + 1] = leg.mode end
	is(table.concat(modes, " "), "walk flight walk")
end)

case("a surface trip brought back by a login is left alone", function()
	start(1141, "The Family and the Fishing Pole", false, AUBERDINE)
	follow()
	run(4)
	local disk = flatDisk()
	local made = back(1141, "The Family and the Fishing Pole", AUBERDINE, disk)
	run(30)
	assert(h.Trip.Active() and not h.Trip.Goal().z, "no trip")
	is(#made, 0, "trips made:")
end)

---------------------------------------------------------------- the floor kept with no trip under way
-- a way as drawn, in steps of 3.5 yd
local function steps(way)
	local points = {}
	for i = 2, #way do
		local a, b = way[i - 1], way[i]
		local n = math.max(1, math.ceil(math.sqrt((b.x - a.x) ^ 2 + (b.y - a.y) ^ 2) / 3.5))
		for k = 1, n do
			points[#points + 1] = { x = a.x + (b.x - a.x) * k / n, y = a.y + (b.y - a.y) * k / n,
				z = (a.z or 0) + ((b.z or 0) - (a.z or 0)) * k / n }
		end
	end
	return points
end

local function under(q)
	local ground = h.Navi.Terrain.Height(0, q.x, q.y)
	return ground ~= nil and q.z < ground - 8
end

-- walked at 14 yd/s, under a roof where the way is under the terrain, and falling where it drops off a ledge
local height
local function walkAt(q)
	h.place(q.x, q.y)
	h.client.indoors = under(q)
	h.client.falling = height ~= nil and height - q.z > 1.8
	height = q.z
	run(0.25)
end

-- follows Blackrock Bounty from Lakeshire to the end of its first line, deep in the cave; returns the way walked
local function deepInTheCave()
	bounty()
	follow()
	run(4)
	local way = steps(assert(h.Trip.Snapshot().path, "no line"))
	assert(under(way[#way]), "the first line does not end under the ground")
	height = nil
	for _, q in ipairs(way) do walkAt(q) end
	run(10)
	return way
end

local function finish()
	local quest = h.client.quests[1]
	quest.ready = true
	quest.objectives[1] = { text = "Blackrock Champion slain: 15/15", finished = true, have = 15, need = 15 }
	local path = h.Trip.Snapshot().path
	h.event()
	for _ = 1, 40 do
		run(0.25)
		local now = h.Trip.Snapshot().path
		if now and now ~= path and h.Trip.Goal().y < -2000 and h.Trip.Goal().x < -9000 then return now end
	end
	error("no line to hand it in: " .. tostring(h.lastNote()))
end

local function startsOn(path, z, what)
	assert(path[1].z and math.abs(path[1].z - z) <= 4,
		("%s: the line starts at %s, not on floor %.0f"):format(what, tostring(path[1].z), z))
end

case("Blackrock Bounty done deep in the cave: the hand-in line starts there and leads out by the mouth", function()
	local way = deepInTheCave()
	local path = finish()
	startsOn(path, way[#way].z, "deep in the cave")
	assert(byMouth(path), "not by the mouth")
end)

-- Led in from outside, each line walked to its end, then on foot with no line to the farthest spot of the cave: the
-- next line, back to where you set out, starts on the floor you have got to. `far` is that spot.
local function ledInAndOn(id, from, far)
	start(id, "Quest " .. id, false, { 0, from[1], from[2] })
	local quest = h.client.quests[1]
	h.client.level, quest.objectives = data.Quest.questLevel(id), { quest.objectives[1] }
	follow()
	for _ = 1, 60 do
		run(0.25)
		if h.Trip.Snapshot().path then break end
	end
	height = nil
	local at
	for _ = 1, 6 do
		local path = h.Trip.Snapshot().path
		if not path then break end
		for _, q in ipairs(steps(path)) do
			walkAt(q)
			at = q
			if not h.Trip.Active() then break end
		end
		run(1)
	end
	assert(at, "not led in")
	h.Settings.Set("followQuests", false)
	run(1)
	local a, b = { map = 0, x = at.x, y = at.y, z = at.z }, { map = 0, x = far[1], y = far[2], z = far[3] }
	local on = steps(assert(NaviPathData.ns.Path.FindSync(0, a, b, nil, NaviPathData.ns.Hazards.Profile(a, b))))
	for _, q in ipairs(on) do walkAt(q) end
	local last = on[#on]
	local ground = h.Navi.Terrain.Height(0, last.x, last.y)
	assert(ground and ground - last.z > 30, "the far spot is not deep under the ground")
	h.Trip.Start({ map = 0, x = from[1], y = from[2] })
	for _ = 1, 60 do
		run(0.25)
		if h.Trip.Snapshot().path then break end
	end
	startsOn(assert(h.Trip.Snapshot().path, "no line"), last.z, "at the far end")
end

case("The Grizzled Den: led in and walked on to its far end with no line, the next starts on your floor", function()
	-- from the side of its mouth: up the hill the cave of Old Icebeard, who drops the same, is nearer
	ledInAndOn(313, { -5760, -240 }, { -5359, -230, 362 })
end)

case("Night Web's Hollow: led in and walked on to its far end with no line, the next starts on your floor", function()
	ledInAndOn(380, { 2261, 1950 }, { 2041, 1987, 100 })
end)

-- on foot by the walking map's own way, from one spot on a floor to another
local function onFoot(a, b)
	local from = { map = 0, x = a[1], y = a[2], z = a[3] or h.Navi.Terrain.Height(0, a[1], a[2]) }
	local to = { map = 0, x = b[1], y = b[2], z = b[3] or h.Navi.Terrain.Height(0, b[1], b[2]) }
	local way = steps(assert(NaviPathData.ns.Path.FindSync(0, from, to, nil, NaviPathData.ns.Hazards.Profile(from, to))))
	for _, q in ipairs(way) do walkAt(q) end
	return way
end

-- from the road, by the cave's mouth and round up onto the hill over the cave
case("walking past a cave mouth on the surface: the next line starts on the ground", function()
	local road, mouth = { -9200, -2214 }, { MOUTH[1], MOUTH[2], 160 }
	for _, led in ipairs({ false, true }) do
		local what = led and "after a line to the mouth" or "on foot"
		bounty()
		h.Settings.Set("followQuests", false)
		h.place(road[1], road[2])
		assert(h.Navi.Engine.LoadMaps())
		run(1)
		height = nil
		if led then
			-- with a line that ends at the mouth, so your floor is followed on when you go past
			h.Trip.Start({ map = 0, x = mouth[1], y = mouth[2] })
			run(4)
			for _, q in ipairs(steps(assert(h.Trip.Snapshot().path, "no line to the mouth"))) do walkAt(q) end
			run(2)
		else
			onFoot(road, mouth)
		end
		local P = h.client.player
		assert((P.x - mouth[1]) ^ 2 + (P.y - mouth[2]) ^ 2 < 30 ^ 2, "not at the mouth")
		onFoot({ P.x, P.y, mouth[3] }, HILL[1])
		h.Trip.Start({ map = 0, x = LAKESHIRE[2], y = LAKESHIRE[3] })
		run(6)
		local path = assert(h.Trip.Snapshot().path, "no line")
		startsOn(path, h.Navi.Terrain.Height(0, HILL[1][1], HILL[1][2]), what)
	end
end)

case("a reload in the cave with follow my quests off: the floor saved at the logout is followed on", function()
	bounty()
	follow()
	run(4)
	local way = steps(assert(h.Trip.Snapshot().path, "no line"))
	height = nil
	for i = 1, #way - 40 do walkAt(way[i]) end
	h.Settings.Set("followQuests", false)
	run(10)
	assert(not h.Trip.Active(), "a line still up: the case checks nothing")
	local at = way[#way - 40]
	local disk = h.disk()
	back(128, "Blackrock Bounty", { 0, at.x, at.y }, disk)
	h.client.indoors = true
	run(3)
	for i = #way - 39, #way do walkAt(way[i]) end
	h.Trip.Start({ map = 0, x = LAKESHIRE[2], y = LAKESHIRE[3] })
	run(6)
	startsOn(assert(h.Trip.Snapshot().path, "no line"), way[#way].z, "after the reload")
end)

case("done after walking about in the cave with no line: still from the floor you are on", function()
	local way = deepInTheCave()
	-- below the ledge the way comes down by: there is no walking back up that
	for _ = 1, 3 do
		for i = #way - 1, #way - 7, -1 do walkAt(way[i]) end
		for i = #way - 6, #way do walkAt(way[i]) end
	end
	for i = #way - 1, #way - 7, -1 do walkAt(way[i]) end
	startsOn(finish(), way[#way - 7].z, "a few steps back")
end)

case("done after walking out and up the hill: from the hill, not from the cave kept", function()
	local way = deepInTheCave()
	local x, y = HILL[1][1], HILL[1][2]
	local ground = h.Navi.Terrain.Height(0, x, y)
	-- on foot, out by the mouth and round: the walking map's own way, from the floor the walk ended on
	local from = { map = 0, x = way[#way].x, y = way[#way].y, z = way[#way].z }
	local to = { map = 0, x = x, y = y, z = ground }
	local out = steps(assert(NaviPathData.ns.Path.FindSync(0, from, to, nil, NaviPathData.ns.Hazards.Profile(from, to))))
	assert(byMouth(out), "the way out is not by the mouth")
	height = nil
	for _, q in ipairs(out) do walkAt(q) end
	startsOn(finish(), ground, "on the hill")
end)

case("done after a hearthstone from inside the cave: nothing of the cave's floor is kept", function()
	deepInTheCave()
	h.event("PLAYER_ENTERING_WORLD")
	h.place(-9200, -2214)
	h.client.indoors = false
	run(2)
	startsOn(finish(), h.Navi.Terrain.Height(0, -9200, -2214), "after the hearthstone")
end)

case("a reload in the cave: the floor saved at the logout is followed on", function()
	bounty()
	follow()
	run(4)
	local way = steps(assert(h.Trip.Snapshot().path, "no line"))
	height = nil
	-- logged out 40 steps short of the end, above the ledge, and walked on after
	for i = 1, #way - 40 do walkAt(way[i]) end
	run(10)
	assert(not h.Trip.Active(), "a line still up: the case checks nothing")
	local at = way[#way - 40]
	local disk = h.disk()
	back(128, "Blackrock Bounty", { 0, at.x, at.y }, disk)
	h.client.level = data.Quest.questLevel(128)
	h.client.indoors = true
	run(3)
	for i = #way - 39, #way do walkAt(way[i]) end
	startsOn(finish(), way[#way].z, "after the reload")
end)

case("done after a teleport within the map, with no loading screen: nothing kept", function()
	deepInTheCave()
	h.place(-9200, -2214)
	h.client.indoors = false
	run(2)
	startsOn(finish(), h.Navi.Terrain.Height(0, -9200, -2214), "after the teleport")
end)

case("following your floor with no trip costs next to nothing a look", function()
	bounty()
	local looks, watching = {}, false
	local real = C_Timer.NewTicker
	C_Timer.NewTicker = function(seconds, fn)
		if seconds ~= 0.2 then return real(seconds, fn) end
		return real(seconds, function(self)
			local began = debugprofilestop()
			fn(self)
			if watching and not h.Trip.Active() then looks[#looks + 1] = debugprofilestop() - began end
		end)
	end
	follow()
	run(4)
	local way = steps(assert(h.Trip.Snapshot().path, "no line"))
	height, watching = nil, true
	for _, q in ipairs(way) do walkAt(q) end
	for _ = 1, 4 do
		for i = #way - 1, #way - 7, -1 do walkAt(way[i]) end
		for i = #way - 6, #way do walkAt(way[i]) end
	end
	C_Timer.NewTicker = real
	assert(#looks > 100, "not followed: " .. #looks .. " looks")
	table.sort(looks)
	local usual, most = looks[math.ceil(#looks * 0.95)], looks[#looks]
	print(("     %d looks with no trip: half under %.3f ms, 95 in 100 under %.3f ms, the longest %.3f ms")
		:format(#looks, looks[math.ceil(#looks / 2)], usual, most))
	assert(looks[math.ceil(#looks / 2)] < 0.1, "a usual look took " .. looks[math.ceil(#looks / 2)])
end)

case("a trip of the player's own begun deep in the cave starts on its floor", function()
	local way = deepInTheCave()
	h.Settings.Set("followQuests", false)
	run(2)
	for i = #way - 1, #way - 7, -1 do walkAt(way[i]) end
	h.Trip.Start({ map = 0, x = LAKESHIRE[2], y = LAKESHIRE[3] })
	run(6)
	local path = assert(h.Trip.Snapshot().path, "no line")
	startsOn(path, way[#way - 7].z, "own trip")
	assert(byMouth(path), "not by the mouth")
end)

case("logged in inside the cave by the spot, its floor unknown: no line out to the mouth and back", function()
	bounty()
	local m = h.client.maps[REDRIDGE]
	h.place(m.north - 0.1725 * m.height, m.west - 0.2351 * m.width)
	h.client.indoors = true
	follow()
	for _ = 1, 40 do
		run(0.5)
		local path = h.Trip.Snapshot().path
		assert(not (path and byMouth(path)), "led out by the mouth")
	end
end)

case("on the surface, a spot close by: there, with no line, as before", function()
	start(1141, "The Family and the Fishing Pole", false, AUBERDINE)
	follow()
	local spot = assert(h.Trip.Goal(), "no trip")
	is(spot.z, nil)
	for _, indoors in ipairs({ false, true }) do
		h.place(spot.x + 20, spot.y, spot.map)
		h.client.indoors = indoors
		run(12)
		is(h.Trip.Active(), false, "there:")
	end
end)

---------------------------------------------------------------- caves the walking maps have not got
local ZORAM = { 1, 3950, 930 }
-- the quest is above the druid's own level
local function deepQuest(id, title, level, from)
	start(id, title, false, from, nil, function() h.client.level = level end)
	h.client.indoors = false
end

-- the line goes to where the map of the cave ends, and gets there
local function toWayIn(x, y, z)
	local goal = assert(h.Trip.Goal(), "no trip: " .. tostring(h.lastNote()))
	assert(math.abs(goal.x - x) < 1 and math.abs(goal.y - y) < 1 and goal.z and math.abs(goal.z - z) < 1,
		("led to %.0f, %.0f, %s"):format(goal.x, goal.y, tostring(goal.z)))
	local path = assert(h.Trip.Snapshot().path, "no line")
	local last = path[#path]
	assert(math.sqrt((last.x - x) ^ 2 + (last.y - y) ^ 2) < 12 and math.abs(last.z - z) < 4,
		("the line ends at %.0f, %.0f, %.0f"):format(last.x, last.y, last.z))
end

case("past the map: Researching the Corruption: to the pool in Blackfathom's cave, from the shore and from the hill over it", function()
	for _, from in ipairs({ ZORAM, { 1, 4144.8, 668.2 }, { 1, 4255.7, 665.5 } }) do
		deepQuest(1275, "Researching the Corruption", 24, from)
		follow()
		run(12)
		local goal = assert(h.Trip.Goal(), "no trip: " .. tostring(h.lastNote()))
		is(goal.z, -17)
		-- a first look from far off may end at the pool's edge; walked, the line goes on into it
		local path = assert(h.Trip.Snapshot().path, "no line")
		assert(path[#path].z < -10, "the line ends up at " .. path[#path].z)
		assert(walk(400, function() return not h.Trip.Active() end), "never there")
		local p = h.client.player
		local feet = h.Navi.Engine.Feet(1, p.x, p.y)
		print(("     from %.0f, %.0f: there at %.0f, %.0f, feet %s"):format(from[2], from[3], p.x, p.y, tostring(feet)))
		assert(math.sqrt((p.x - 4151) ^ 2 + (p.y - 896) ^ 2) <= 30 and feet and feet < -5, "the line ended elsewhere")
		run(20)
		is(h.Trip.Active(), false, "a line again, there:")
	end
end)

case("past the map: in Blackfathom's cave, beyond the map: no line back to the hill, and one again once outside", function()
	deepQuest(1275, "Researching the Corruption", 24, ZORAM)
	follow()
	run(12)
	assert(walk(300, function() return not h.Trip.Active() end), "never there")
	-- on down the tunnel and through the halls, which the client may call outdoors
	for _, indoors in ipairs({ true, false }) do
		h.client.indoors = indoors
		for _, spot in ipairs({ { 4168, 916 }, { 4203, 920 }, { 4265, 900 }, { 4281, 851 }, { 4226, 770 }, { 4256, 666 } }) do
			h.place(spot[1], spot[2], 1)
			run(6)
			is(h.Trip.Active(), false, "a line in the cave:")
		end
	end
	h.client.indoors = false
	h.place(ZORAM[2], ZORAM[3], 1)
	run(12)
	toWayIn(4151, 896, -17)
end)

case("past the map: a trip up the hill saved by an earlier version is led to the cave instead", function()
	deepQuest(1275, "Researching the Corruption", 24, { 1, 4144.8, 668.2 })
	h.client.level = 24
	follow()
	run(12)
	local files = h.disk()
	local goal = h.Trip.Goal()
	for _, spot in ipairs({ { 4255.739826464844, 665.5415887451172 }, { 4187.9, 934.1 } }) do
		local quest = files.NaviCharDB.quest
		quest.x, quest.y = spot[1], spot[2]
		files.NaviEngineCharDB.journey = { map = 1, x = spot[1], y = spot[2] }
		start(1275, "Researching the Corruption", false, { 1, 4144.8, 668.2 }, files, function() h.client.level = 24 end)
		run(30)
		toWayIn(goal.x, goal.y, -17)
	end
end)

case("past the map: the deep end of Shadow Hold and the tunnels of the Sunken Temple: to where their maps end", function()
	deepQuest(5242, "A Final Blow", 58, { 1, 5100, -340 })
	follow()
	run(20)
	toWayIn(5260, -656, 259)
	deepQuest(1475, "Into The Temple of Atal'Hakkar", 52, { 0, -10440, -3600 })
	follow()
	run(20)
	toWayIn(-10404, -3836, -41)
	deepQuest(4787, "The Ancient Egg", 50, { 0, -400, -3700 })
	follow()
	run(20)
	toWayIn(-738, -3779, 234)
end)

case("past the map: what lives outside keeps its spots over such a cave", function()
	deepQuest(1275, "Researching the Corruption", 24, ZORAM)
	local x, y = 4300, 900
	local function sources(...)
		local list = {}
		for i, spot in ipairs({ ... }) do list[i] = { map = 1, x = spot[1], y = spot[2] } end
		return h.Navi.Unmapped.WayIn(list, function() end)
	end
	assert(sources({ x, y }, { x + 9, y }), "one that lives in the cave is not led into it")
	is(sources({ x, y }, { 3600, 900 }, { 3650, 900 }), nil)
end)

---------------------------------------------------------------- heights the spawn data has
-- the place the quest leads to nearest x, y, after a look from close by
local function ledTo(id, title, level, map, x, y)
	deepQuest(id, title, level, { map, x + 60, y + 60 })
	follow()
	run(12)
	return assert(h.Trip.Goal(), title .. ": no trip: " .. tostring(h.lastNote()))
end

case("recorded: one that stands alone in a cave is led to on its own floor", function()
	for _, q in ipairs({
		{ 202, "Colonel Kurzen", 40, 0, -11337, -966, 30 },
		{ 206, "Mai'Zoth", 46, 0, -12343, -1156, 2 },
	}) do
		local goal = ledTo(unpack(q, 1, 6))
		assert(goal.z, q[2] .. ": led to the hill")
	end
end)

case("recorded: the floor of each spot, the hill where it is on the hill, and the lower or upper of two", function()
	h.start({ quests = {}, places = {} })
	h.Navi.Engine.LoadMaps()
	local function settled(map, x, y)
		local place = { map = map, x = x, y = y }
		local job = coroutine.create(function() h.Navi.Caves.Settle({ { place } }, function() end, true) end)
		repeat assert(coroutine.resume(job)) until coroutine.status(job) == "dead"
		return place.z
	end
	local function near(got, want, what)
		assert(got and math.abs(got - want) <= 4, ("%s: %s, not %d"):format(what, tostring(got), want))
	end
	near(settled(0, -11337, -966), 30, "Colonel Kurzen")
	near(settled(0, -12343, -1156), 2, "Mai'Zoth")
	near(settled(0, -4766, -1187), 503, "Emrul Riknussun")
	near(settled(0, -10573, -1499), 92, "Naraxis")
	near(settled(0, -9788, 97), 28, "a miner on the upper of two floors")
	is(settled(0, -9784, 85), nil, "a tunneler on the hill")
end)

h.finish()

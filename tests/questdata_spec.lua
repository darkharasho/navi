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

local function start(id, title, ready, from)
	h.start({ quests = {}, places = {} })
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
		places = h.Navi.QuestSources.Goals(h.Navi.QuestSources.Log()[1], {}, function() end)[1].places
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

h.finish()

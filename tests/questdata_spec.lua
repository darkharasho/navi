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

-- the quest as Questie holds it in the log: its objectives' spawn lists and whom it is handed in to
local function entry(db, id)
	local quest = { Id = id, Objectives = {}, SpecialObjectives = {}, Finisher = {} }
	local finishedBy = db.Quest.finishedBy(id) or {}
	quest.Finisher.NPC, quest.Finisher.GameObject = finishedBy[1], finishedBy[2]
	local index = 0
	local function Objective(list)
		index = index + 1
		quest.Objectives[index] = { Index = index, spawnList = list }
	end
	local function Npc(list, npc) list[npc] = { Name = db.Npc.name(npc), Spawns = db.Npc.spawns(npc) } end
	local function Object(list, object) list[object] = { Name = db.Object.name(object), Spawns = db.Object.spawns(object) } end
	local objectives = db.Quest.objectives(id) or {}
	for _, row in ipairs(objectives[1] or {}) do
		local list = {}
		Npc(list, row[1])
		Objective(list)
	end
	for _, row in ipairs(objectives[2] or {}) do
		local list = {}
		Object(list, row[1])
		Objective(list)
	end
	for _, row in ipairs(objectives[3] or {}) do
		local list = {}
		for _, npc in ipairs(db.Item.npcDrops(row[1]) or {}) do Npc(list, npc) end
		for _, object in ipairs(db.Item.objectDrops(row[1]) or {}) do Object(list, object) end
		Objective(list)
	end
	local trigger = db.Quest.triggerEnd(id)
	if trigger then Objective({ { Name = trigger[1], Spawns = trigger[2] } }) end
	return quest, index
end

local data -- loaded once; the pretend client's globals it needs stay as they were given

local function start(id, title, ready, from)
	h.start({ quests = {}, places = {} })
	data = data or load(GAME .. "QuestieDB/")
	local quest, count = entry(data, id)
	local log = { id = id, title = title, level = data.Quest.questLevel(id), ready = ready, objectives = {} }
	for i = 1, count do log.objectives[i] = { text = "Objective " .. i } end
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

h.finish()

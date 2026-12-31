-- What the quest specs share: a pretend quest log in the pretend client, a pretend Questie of the same shapes as the
-- installed one, and the helpers to play the game with both.
local h = {}

local failures = {}
function h.case(name, fn)
	-- NAVI_CASES picks cases by a pattern of their names, and with a ! before it leaves those out
	local wanted = os.getenv("NAVI_CASES")
	if wanted and (name:find((wanted:gsub("^!", ""))) ~= nil) == (wanted:sub(1, 1) == "!") then return end
	local ok, problem = pcall(fn)
	if not ok then
		failures[#failures + 1] = name
		print("FAIL " .. name .. ": " .. tostring(problem))
	else
		print("ok   " .. name)
	end
end

function h.finish()
	print(#failures == 0 and "all passed" or (#failures .. " failed"))
	os.exit(#failures == 0 and 0 or 1)
end

function h.is(got, want, what)
	if got ~= want then error((what or "") .. " wanted " .. tostring(want) .. ", got " .. tostring(got), 2) end
end

local ELWYNN, WESTFALL, DARKSHORE = 1429, 1436, 1439
h.ELWYNN, h.WESTFALL, h.DARKSHORE = ELWYNN, WESTFALL, DARKSHORE
h.AREAS = { [12] = ELWYNN, [40] = WESTFALL, [148] = DARKSHORE }
local MAPS = { [ELWYNN] = 0, [WESTFALL] = 0, [DARKSHORE] = 1 }

-- the player's start, near Goldshire; spots are given as yards north and west of it
h.HOME = { -9464, 62 }
function h.at(north, west) return h.HOME[1] + (north or 0), h.HOME[2] + (west or 0) end

local client

local function fractions(uiMap, x, y)
	local m = client.maps[uiMap]
	return (m.west - y) / m.width, (m.north - x) / m.height
end

-- a world spot as Questie writes spawns: percentages of its area's map
function h.spawn(x, y, area)
	local mx, my = fractions(h.AREAS[area or 12], x, y)
	return { mx * 100, my * 100 }
end

---------------------------------------------------------------- the quest log
-- client.quests: { id, title, level, objectives = { { text, finished } }, ready, tag, pin = { uiMap, x, y },
-- waypoint = { uiMap, x, y } }; x and y of pins are world yards
local function questLog()
	local function Find(id)
		for _, q in ipairs(client.quests) do
			if q.id == id then return q end
		end
	end
	client.reads = 0
	C_QuestLog = {
		GetNumQuestLogEntries = function() return #client.quests + 1, #client.quests end,
		GetInfo = function(i)
			client.reads = client.reads + 1
			if i == 1 then return { title = "Elwynn Forest", isHeader = true, questID = 0 } end
			local q = client.quests[i - 1]
			if not q then return end
			return { title = q.title, questID = q.id, isHeader = false, isHidden = false, level = q.level or 60,
				difficultyLevel = q.level or 60 }
		end,
		GetQuestObjectives = function(id)
			local list = {}
			for i, o in ipairs(Find(id) and Find(id).objectives or {}) do
				list[i] = { text = o.text, finished = o.finished or false, numFulfilled = o.have or 0,
					numRequired = o.need or 1, type = "monster" }
			end
			return list
		end,
		ReadyForTurnIn = function(id) return Find(id) and Find(id).ready == true end,
		IsFailed = function(id) return Find(id) and Find(id).failed == true end,
		GetQuestTagInfo = function(id)
			local q = Find(id)
			if q and q.tag then return { tagID = q.tag, tagName = "Dungeon" } end
		end,
		GetNumQuestWatches = function() return #client.watches end,
		GetQuestIDForQuestWatchIndex = function(i) return client.watches[i] end,
		GetQuestsOnMap = function(uiMap)
			local list = {}
			for _, q in ipairs(client.quests) do
				local pin = q.pin
				if pin and pin[1] == uiMap then
					local mx, my = fractions(uiMap, pin[2], pin[3])
					if client.secretPins then
						list[#list + 1] = { questID = q.id, x = client.hidden(), y = client.hidden() }
					else
						list[#list + 1] = { questID = q.id, x = mx, y = my }
					end
				end
			end
			return list
		end,
		GetNextWaypoint = function(id)
			local q = Find(id)
			local point = q and q.waypoint
			if point then
				local mx, my = fractions(point[1], point[2], point[3])
				return point[1], mx, my
			end
		end,
	}
	local info = C_Map.GetMapInfo
	C_Map.GetMapInfo = function(uiMap)
		local map = info(uiMap)
		if map then map.parentMapID = 9000 + (MAPS[uiMap] or client.maps[uiMap].continent) end
		return map
	end
	C_Map.GetMapChildrenInfo = function(parent)
		local list = {}
		for uiMap, continent in pairs(MAPS) do
			if 9000 + continent == parent then list[#list + 1] = { mapID = uiMap } end
		end
		table.sort(list, function(a, b) return a.mapID < b.mapID end)
		return list
	end
end

-- a change to the log, told as the game tells it
function h.event(event, ...) client.fire(event or "QUEST_LOG_UPDATE", ...) end

function h.quest(id)
	for i, q in ipairs(client.quests) do
		if q.id == id then return q, i end
	end
end

function h.finishObjective(id, index)
	h.quest(id).objectives[index].finished = true
	if h.questie then h.questie.sync(id) end
	h.event()
end

function h.remove(id)
	local _, i = h.quest(id)
	table.remove(client.quests, i)
	h.event("QUEST_REMOVED", id)
end

---------------------------------------------------------------- Questie
-- places: by quest id { objectives = { { spawns = { {x, y}, ... }, area } }, special = ..., finisher = { name, x, y } }
local function questie(places, options)
	local npcs, entries, ready, updates = {}, {}, {}, {}
	local q = { entries = entries, npcs = npcs, updates = updates }
	local function Spawns(list, area)
		local spawns = {}
		for _, spot in ipairs(list) do
			local a = spot[3] or area or 12
			spawns[a] = spawns[a] or {}
			table.insert(spawns[a], h.spawn(spot[1], spot[2], a))
		end
		return spawns
	end
	local npc = 0
	for id, data in pairs(places) do
		local entry = { Id = id, Objectives = {}, SpecialObjectives = {}, Finisher = {} }
		for index, spots in pairs(data.objectives or {}) do
			entry.Objectives[index] = { Index = index, spawnList = { [index] = { Name = "Mob", Spawns = Spawns(spots) } } }
		end
		for key, special in pairs(data.special or {}) do
			entry.SpecialObjectives[key] = { Description = special.words, RealObjectiveIndex = special.real,
				Type = special.type, Id = special.item,
				spawnList = { { Name = special.words, Spawns = Spawns(special.spots) } } }
		end
		if data.finisher then
			npc = npc + 1
			npcs[npc] = { name = data.finisher[1], friendlyToFaction = "A", spawns = Spawns({ { data.finisher[2], data.finisher[3] } }) }
			entry.Finisher.NPC = { npc }
		end
		entries[id] = entry
	end
	local modules = {
		ActiveQuests = { GetAll = function()
			local all = {}
			for id, entry in pairs(entries) do all[id] = { questId = id, quest = entry } end
			return all
		end },
		QuestieDB = {
			QueryNPCSingle = function(id, field) return npcs[id] and npcs[id][field] end,
			QueryObjectSingle = function() end,
		},
		ZoneDB = {
			GetUiMapIdByAreaId = function(_, area) return h.AREAS[area] end,
			GetDungeonLocation = function(_, area)
				if area == 1581 then return { { 12, unpack(h.spawn(h.at(0, 300))) } } end
			end,
		},
	}
	function q.sync() end
	q.global = {
		API = {
			isReady = not options.notReady,
			RegisterOnReady = function(fn)
				if q.global.API.isReady then return fn() end
				ready[#ready + 1] = fn
			end,
			RegisterForQuestUpdates = function(fn) updates[#updates + 1] = fn end,
		},
		db = { char = { TrackedQuests = {}, AutoUntrackedQuests = {} }, profile = {} },
	}
	-- as 12.23's _RestoreSavedFocus and FocusQuest (Modules/Tracker): the saved focus is applied by telling the game, if it
	-- tracks something else; a quest whose data is not there yet is waited for until the deadline, then unfocused
	function q.restore(canWait)
		local char = q.global.db.char
		local id = char.TrackerFocus
		if not id then return true end
		if entries[id] then
			if C_SuperTrack.GetSuperTrackedQuestID() ~= id then C_SuperTrack.SetSuperTrackedQuestID(id) end
			return true
		end
		if canWait then return false end
		char.TrackerFocus = nil
		if C_SuperTrack.GetSuperTrackedQuestID() == id then C_SuperTrack.SetSuperTrackedQuestID(0) end
		return true
	end
	-- the "follow super tracking" option: Questie's focus copies the game's super tracked quest
	if options.follows then
		q.global.db.profile.trackerFollowSuperTracking = true
		local frame = CreateFrame("Frame")
		frame:RegisterEvent("SUPER_TRACKING_CHANGED")
		frame:SetScript("OnEvent", function()
			local id = C_SuperTrack.GetSuperTrackedQuestID()
			if canaccessvalue(id) then q.global.db.char.TrackerFocus = id ~= 0 and id or nil end
		end)
	end
	function q.ready()
		q.global.API.isReady = true
		for _, fn in ipairs(ready) do fn() end
	end
	QuestieLoader = { ImportModule = function(_, name)
		modules[name] = modules[name] or {}
		return modules[name]
	end }
	Questie = q.global
	q.modules = modules
	return q
end

---------------------------------------------------------------- the game
local function copy(t)
	if type(t) ~= "table" then return t end
	local c = {}
	for k, v in pairs(t) do c[k] = copy(v) end
	return c
end

-- options: quests, places (with Questie) , saved (the files on disk), before (run before logging in)
function h.start(options)
	client = dofile("tests/client.lua")
	h.client = client
	Questie, QuestieLoader, OpenMapAPI, OpenMapCharDB = nil, nil, nil, nil
	local saved = options.saved or {}
	NaviDB, NaviCharDB = copy(saved.NaviDB), copy(saved.NaviCharDB)
	NaviEngineDB, NaviEngineCharDB = copy(saved.NaviEngineDB), copy(saved.NaviEngineCharDB)
	client.quests, client.watches = options.quests or {}, options.watches
	-- the game watches what is accepted, until the player says otherwise
	if not client.watches then
		client.watches = {}
		for i, q in ipairs(client.quests) do client.watches[i] = q.id end
	end
	client.hidden = function()
		local secret
		client.secret(true)
		secret = GetPlayerFacing()
		client.secret(false)
		return secret
	end
	-- the zones are known only once the addon is loaded, and the quest places are written in them
	local Navi = client.ns
	for _, file in ipairs(client.files("Navi/Navi.toc")) do assert(loadfile(file))("Navi", Navi) end
	client.fire("ADDON_LOADED", "Navi")
	local zones = NaviPathData.ns.Zones
	client.useZones(zones)
	questLog()
	client.player.map, client.player.x, client.player.y = 0, h.HOME[1], h.HOME[2]
	client.player.facing, client.camera.yaw = 0, 0
	client.level = 18
	h.questie = options.places and questie(options.places, options) or nil
	if options.before then options.before() end
	client.fire("PLAYER_LOGIN")
	client.fire("PLAYER_ENTERING_WORLD")
	h.Navi, h.Trip, h.Camera, h.Settings = Navi, Navi.Trip, Navi.Camera, Navi.Settings
	h.notes, h.printed = {}, {}
	local note = Navi.Prompt.Note
	Navi.Prompt.Note = function(text, sub, kind, seconds)
		h.notes[#h.notes + 1] = text .. (sub and " / " .. sub or "") .. " [" .. kind .. " " .. seconds .. "]"
		return note(text, sub, kind, seconds)
	end
	h.run(4) -- past the wait that follows a loading screen
end

function h.run(seconds)
	for _ = 1, math.floor(seconds * 60 + 0.5) do client.step(1) end
end

function h.follow(on)
	h.Settings.Set("followQuests", on ~= false)
	h.run(2)
end

function h.place(x, y, map)
	client.player.map, client.player.x, client.player.y = map or 0, x, y
end

-- where the trip is headed, as yards north and west of home, rounded; nil with no trip
function h.headed()
	local goal = h.Trip.Active() and h.Trip.Goal()
	if not goal then return end
	local function round(v) return math.floor(v + 0.5) end
	return round(goal.x - h.HOME[1]) .. " " .. round(goal.y - h.HOME[2])
end

function h.lastNote() return h.notes[#h.notes] end

function h.slash(message)
	local say = print
	print = function(text) h.printed[#h.printed + 1] = text end
	SlashCmdList.NAVI(message or "")
	print = say
end

function h.errors() return NaviDB and NaviDB.errors or {} end

function h.disk()
	client.fire("PLAYER_LOGOUT")
	return { NaviDB = copy(NaviDB), NaviCharDB = copy(NaviCharDB), NaviEngineDB = copy(NaviEngineDB),
		NaviEngineCharDB = copy(NaviEngineCharDB) }
end

return h

-- The quest log as the game has it, and where each quest's objectives are: from Questie when it is loaded and ready,
-- else from the game's own quest pins. Questie's tables are only read, and nothing of its shape is taken on trust.
local _, Navi = ...

local Engine = Navi.Engine
local Usable = Engine.Usable

local CHUNK = 100 -- spawns turned into places between looks at the clock
local ZONE = 3 -- Enum.UIMapType.Zone
local CELL = 40 -- yards to a side of the squares spawns are sorted into, so that the nearest is quickly found
local DUNGEON_TAGS = { [62] = true, [81] = true, [88] = true, [89] = true } -- raid, dungeon, raid 10 and 25

local Sources = {}
Navi.QuestSources = Sources

local recorded -- Questie's surprise, noted once

local function Plain(v, kind)
	if Usable(v) and type(v) == kind then return v end
end
local function Number(v) return Plain(v, "number") end
local function Text(v)
	v = Plain(v, "string")
	return v ~= "" and v or nil
end
local function True(v) return Plain(v, "boolean") == true end

---------------------------------------------------------------- the log
local function Objectives(id)
	local list, raw = {}, C_QuestLog.GetQuestObjectives(id)
	if not Plain(raw, "table") then return list end
	for i, objective in ipairs(raw) do
		local known = Plain(objective, "table")
		local finished = known ~= nil and True(known.finished)
		list[i] = { text = known and Text(known.text), finished = finished,
			started = finished or known ~= nil and (Number(known.numFulfilled) or 0) > 0 }
	end
	return list
end

local function Group(id)
	local tag = C_QuestLog.GetQuestTagInfo and C_QuestLog.GetQuestTagInfo(id)
	local kind = Plain(tag, "table") and Number(tag.tagID)
	return kind ~= nil and DUNGEON_TAGS[kind] == true
end

-- the quests in the log, in its order
function Sources.Log()
	local list = {}
	local count = Number((C_QuestLog.GetNumQuestLogEntries()))
	for i = 1, count or 0 do
		local info = Plain(C_QuestLog.GetInfo(i), "table")
		local id = info and not True(info.isHeader) and not True(info.isHidden) and Number(info.questID)
		if id and id > 0 then
			local level = Number(info.difficultyLevel)
			list[#list + 1] = {
				id = id,
				title = Text(info.title) or "Quest",
				level = level and level > 0 and level or Number(info.level),
				ready = True(C_QuestLog.ReadyForTurnIn(id)),
				failed = C_QuestLog.IsFailed ~= nil and True(C_QuestLog.IsFailed(id)),
				group = Group(id),
				objectives = Objectives(id),
			}
		end
	end
	return list
end

---------------------------------------------------------------- Questie
-- Questie, once it says it is ready
function Sources.Questie()
	local questie = Questie
	local api = type(questie) == "table" and questie.API
	if type(api) == "table" and api.isReady == true then return questie end
end

local function Surprise(problem)
	if recorded then return end
	recorded = true
	Navi.Record("questie: " .. tostring(problem))
end

local function Table(v, what)
	if type(v) ~= "table" then error(what .. " is " .. type(v), 0) end
	return v
end

local function Module(name)
	return Table(Table(QuestieLoader, "QuestieLoader"):ImportModule(name), name)
end

local function Setting(questie, part)
	local db = type(questie.db) == "table" and questie.db[part]
	return type(db) == "table" and db or nil
end

-- the quest focused in Questie's tracker
function Sources.QuestieFocus()
	local questie = Sources.Questie()
	local char = questie and Setting(questie, "char")
	local focus = char and char.TrackerFocus
	if type(focus) == "string" then focus = tonumber(focus:match("^%d+")) end
	return type(focus) == "number" and focus or nil
end

-- whether Questie changes its focus when the game's super tracked quest changes
function Sources.QuestieFollows()
	local questie = Sources.Questie()
	local profile = questie and Setting(questie, "profile")
	return profile ~= nil and profile.trackerFollowSuperTracking == true
end

-- the quests of the log that are watched in the tracker in use
function Sources.Watched(log)
	local watched = {}
	local questie = Sources.Questie()
	local profile, char = questie and Setting(questie, "profile"), questie and Setting(questie, "char")
	if profile and char and profile.trackerEnabled == true then
		local auto = profile.autoTrackQuests == true
		local set = auto and char.AutoUntrackedQuests or char.TrackedQuests
		if type(set) == "table" then
			for _, quest in ipairs(log) do
				if (set[quest.id] ~= nil and set[quest.id] ~= false) ~= auto then watched[quest.id] = true end
			end
			return watched
		end
	end
	for i = 1, Number(C_QuestLog.GetNumQuestWatches()) or 0 do
		local id = Number(C_QuestLog.GetQuestIDForQuestWatchIndex(i))
		if id then watched[id] = true end
	end
	return watched
end

local function HasItem(id)
	local count = C_Item and C_Item.GetItemCount or GetItemCount
	if not (count and type(id) == "number") then return false end
	return (Number(count(id)) or 0) > 0
end

local function Spawned(goal, spawnList)
	for _, data in pairs(Table(spawnList, "spawnList")) do
		local spawns = Table(Table(data, "spawn").Spawns, "Spawns")
		goal.sources[#goal.sources + 1] = { spawns = spawns, name = Text(data.Name) }
	end
end

-- the NPCs and objects a quest is handed in to
local function Finishers(goal, finisher)
	local db, faction = Module("QuestieDB"), UnitFactionGroup("player")
	local side = Usable(faction) and faction == "Horde" and "H" or "A"
	for _, kind in ipairs({ { "NPC", "QueryNPCSingle" }, { "GameObject", "QueryObjectSingle" } }) do
		local query = db[kind[2]]
		for _, id in pairs(Table(finisher, "Finisher")[kind[1]] or {}) do
			local friends = kind[1] == "NPC" and query(id, "friendlyToFaction")
			if not friends or friends:find(side) then
				local spawns = query(id, "spawns")
				if spawns then
					goal.sources[#goal.sources + 1] = { spawns = Table(spawns, "spawns"), name = Text(query(id, "name")) }
				end
			end
		end
	end
end

-- Questie's own table of a quest in the log: in ActiveQuests, or in older versions on QuestiePlayer
local function Entry(id)
	local active = Module("ActiveQuests")
	if type(active.GetAll) == "function" then
		local logged = Table(active.GetAll(), "ActiveQuests")[id]
		return logged and Table(logged, "acceptance").quest
	end
	local entry = Table(Module("QuestiePlayer").currentQuestlog, "currentQuestlog")[id]
	return type(entry) ~= "number" and entry or nil
end

-- what is left of a quest as Questie knows it, each with the spawn tables of its places; nil when it has no entry
local function Read(quest)
	local entry = Entry(quest.id)
	if entry == nil then return end
	Table(entry, "quest")
	local goals, byKey = {}, {}
	local function Goal(key, words)
		local goal = byKey[key]
		if not goal then
			goal = { key = key, words = words, sources = {} }
			byKey[key], goals[#goals + 1] = goal, goal
		end
		return goal
	end
	if quest.ready then
		Finishers(Goal("turnin"), entry.Finisher)
		return goals
	end
	local function Open(index)
		local objective = quest.objectives[index]
		return objective ~= nil and not objective.finished and objective
	end
	local open, started = #quest.objectives == 0, false
	for _, objective in ipairs(quest.objectives) do
		open, started = open or not objective.finished, started or objective.started
	end
	for index, objective in pairs(Table(entry.Objectives, "Objectives")) do
		local wanted = type(index) == "number" and Open(index)
		if wanted then Spawned(Goal(index, wanted.text), Table(objective, "objective").spawnList or {}) end
	end
	-- places Questie knows beside the game's objectives: where to use an item, or where to get one that is needed
	local beside = {}
	for key, special in pairs(Table(entry.SpecialObjectives or {}, "SpecialObjectives")) do
		Table(special, "special objective")
		local real = special.RealObjectiveIndex
		local done = special.Needed and special.Needed == special.Collected
			or special.Type == "item" and HasItem(special.Id)
		if special.spawnList and not done then
			if real and quest.objectives[real] then
				local wanted = Open(real)
				if wanted then Spawned(Goal(real, wanted.text), special.spawnList) end
			else
				beside[key] = special
			end
		end
	end
	local own = false -- whether anything still open has a place of its own
	for _, goal in ipairs(goals) do
		for _, source in ipairs(goal.sources) do
			own = own or next(source.spawns) ~= nil
		end
	end
	-- beside the objectives: a required item is wanted for as long as it is missing; any other such place before any
	-- progress, or when they are all done and the quest still is not, or when it is all there is to offer (`only`).
	-- While an objective is open, a visit is enough (`once`).
	for key, special in pairs(beside) do
		local item = special.Type == "item"
		if item or not own or not (open and started) then
			local goal = Goal("special" .. tostring(key), Text(special.Description))
			goal.once, goal.only = open and not item, open and not item and not own
			Spawned(goal, special.spawnList)
		end
	end
	table.sort(goals, function(a, b) return tostring(a.key) < tostring(b.key) end)
	return goals
end

---------------------------------------------------------------- places
local frames = {} -- by zone map, how its fractions lie in the world

local function World(uiMap, x, y)
	local f = frames[uiMap]
	if not f then
		local map, x0, y0 = Engine.MapPoint(uiMap, 0, 0)
		local _, ax, ay = Engine.MapPoint(uiMap, 1, 0)
		local _, bx, by = Engine.MapPoint(uiMap, 0, 1)
		if not (map and ax and bx) then return end
		f = { map = map, x = x0, y = y0, ax = ax - x0, ay = ay - y0, bx = bx - x0, by = by - y0 }
		frames[uiMap] = f
	end
	return f.map, f.x + f.ax * x + f.bx * y, f.y + f.ay * x + f.by * y
end

-- a spot as Questie writes it, an area and percentages of its map, as a place in the world
local function Placed(zones, area, x, y, name)
	if type(x) ~= "number" or type(y) ~= "number" or x < 0 or y < 0 then return end
	local ok, uiMap = pcall(zones.GetUiMapIdByAreaId, zones, area)
	if not (ok and type(uiMap) == "number" and uiMap > 0) then return end
	local map, wx, wy = World(uiMap, x / 100, y / 100)
	if not map then return end
	return { map = map, x = wx, y = wy, name = name }
end

local function Add(places, place)
	local map = place.map
	places[#places + 1] = place
	local cx, cy = math.floor(place.x / CELL), math.floor(place.y / CELL)
	local key = map .. ":" .. cx .. ":" .. cy
	local cell = places.index[key]
	if not cell then
		cell = { map = map, x = cx * CELL, y = cy * CELL }
		places.index[key], places.cells[#places.cells + 1] = cell, cell
	end
	cell[#cell + 1] = place
end

-- where the map of a cave ends, once for all that is past it
local function AddWayIn(places, cave, name)
	places.ways = places.ways or {}
	if places.ways[cave] then return end
	places.ways[cave] = true
	Add(places, { map = cave.map, x = cave.x, y = cave.y, z = cave.z, name = name, cave = cave })
end

local function Within(list, map, x, y, skip, open, best, least)
	for i = 1, #list do
		local place = list[i]
		local d = (place.x - x) ^ 2 + (place.y - y) ^ 2
		if place.map == map and (not least or d < least) and not (open and place.z) and not (skip and skip[Sources.Key(place)]) then
			best, least = place, d
		end
	end
	return best, least
end

function Sources.Key(place)
	return place.map .. ":" .. place.x .. ":" .. place.y
end

-- the nearest of the places on this map and how far it is; `skip` holds the keys of places to leave out, and `open`
-- leaves out those in a cave
function Sources.Nearest(places, map, x, y, skip, open)
	local best, least
	if not places.cells then
		best, least = Within(places, map, x, y, skip, open)
	else
		-- the closest square first, then only those that could hold something nearer
		local first, near
		for _, cell in ipairs(places.cells) do
			if cell.map == map then
				local dx, dy = math.max(cell.x - x, 0, x - cell.x - CELL), math.max(cell.y - y, 0, y - cell.y - CELL)
				cell.d = dx * dx + dy * dy
				if not near or cell.d < near then first, near = cell, cell.d end
			end
		end
		if first then best, least = Within(first, map, x, y, skip, open) end
		for _, cell in ipairs(places.cells) do
			if cell.map == map and cell ~= first and (not least or cell.d < least) then
				best, least = Within(cell, map, x, y, skip, open, best, least)
			end
		end
	end
	return best, least and math.sqrt(least)
end

local turns = {} -- of the places about the player, which way each lies

-- Whether a spot is among the places: some within `reach` yards on every side of it, so that no half of the way round is
-- without one. `open` leaves out those in a cave.
function Sources.Among(places, map, x, y, reach, open)
	local n = 0
	local function Look(list)
		for i = 1, #list do
			local place = list[i]
			local dx, dy = place.x - x, place.y - y
			if place.map == map and dx * dx + dy * dy <= reach * reach and not (open and place.z) then
				n = n + 1
				turns[n] = math.atan2(dy, dx)
			end
		end
	end
	if places.cells then
		for _, cell in ipairs(places.cells) do
			if cell.map == map and cell.x - x <= reach and x - cell.x - CELL <= reach and cell.y - y <= reach
				and y - cell.y - CELL <= reach then Look(cell) end
		end
	else
		Look(places)
	end
	for i = #turns, n + 1, -1 do turns[i] = nil end
	if n < 3 then return false end
	table.sort(turns)
	local gap = turns[1] + 2 * math.pi - turns[n]
	for i = 2, n do gap = math.max(gap, turns[i] - turns[i - 1]) end
	return gap < math.pi
end

local function Convert(goal, zones, pause)
	local places, seen = { cells = {}, index = {} }, 0
	local groups = {}
	for _, source in ipairs(goal.sources) do
		local own = {} -- this monster's or object's own places
		for area, spawns in pairs(source.spawns) do
			if type(spawns) ~= "table" then
				Surprise("Spawns of area " .. tostring(area) .. " is " .. type(spawns))
			else
				for _, spawn in pairs(spawns) do
					if type(spawn) ~= "table" then
						Surprise("a spawn is " .. type(spawn))
					elseif spawn[1] == -1 then
						-- inside a dungeon: the way in
						local ok, ways = pcall(zones.GetDungeonLocation, zones, area)
						for _, way in pairs(ok and type(ways) == "table" and ways or {}) do
							local door = type(way) == "table" and Placed(zones, way[1], way[2], way[3], source.name)
							local cave = door and Navi.Unmapped.Door(door.map, door.x, door.y)
							if cave then AddWayIn(places, cave, source.name) elseif door then Add(places, door) end
						end
					else
						own[#own + 1] = Placed(zones, area, spawn[1], spawn[2], source.name)
					end
					seen = seen + 1
					if seen % CHUNK == 0 then pause() end
				end
			end
		end
		local cave, apart = Navi.Unmapped.WayIn(own, pause), {}
		groups[#groups + 1] = apart
		for i, place in ipairs(own) do
			if cave and Navi.Unmapped.Past(cave, place.map, place.x, place.y) then
				AddWayIn(places, cave, place.name)
			else
				Add(places, place)
				apart[#apart + 1] = place
			end
			if i % CHUNK == 0 then pause() end
		end
	end
	-- which of them are in a cave is found for the goal that is chosen (Navi.Caves.Settle)
	goal.places, goal.groups, goal.sources = places, groups, nil
end

-- Questie's goals for a quest that have a place, or nothing
local function FromQuestie(quest, pause)
	if not Sources.Questie() then return end
	local ok, goals = pcall(Read, quest)
	if not ok then return Surprise(goals) end
	if not goals then return end
	local found, zones = pcall(Module, "ZoneDB")
	if not found then return Surprise(zones) end
	local placed = {}
	for _, goal in ipairs(goals) do
		Convert(goal, zones, pause)
		if goal.places[1] then placed[#placed + 1] = goal end
		pause()
	end
	return placed[1] and placed or nil
end

---------------------------------------------------------------- the game's own pins
local function Point(uiMap, x, y)
	if not (Number(uiMap) and Number(x) and Number(y)) or x < 0 or x > 1 or y < 0 or y > 1 then return end
	local map, wx, wy = World(uiMap, x, y)
	if map then return { map = map, x = wx, y = wy } end
end

-- the pins of the player's zone and the others of its continent, by quest
local function Pins(pause)
	local pins = {}
	local here = Number(C_Map.GetBestMapForUnit("player"))
	if not (here and C_QuestLog.GetQuestsOnMap) then return pins end
	local maps = { here }
	local info = Plain(C_Map.GetMapInfo(here), "table")
	local parent = info and Number(info.parentMapID)
	if parent and C_Map.GetMapChildrenInfo then
		for _, child in ipairs(Plain(C_Map.GetMapChildrenInfo(parent, ZONE), "table") or {}) do
			local id = Number(child.mapID)
			if id and id ~= here then maps[#maps + 1] = id end
		end
	end
	for _, uiMap in ipairs(maps) do
		for _, pin in ipairs(Plain(C_QuestLog.GetQuestsOnMap(uiMap), "table") or {}) do
			local id = Number(pin.questID)
			local point = id and not pins[id] and Point(uiMap, pin.x, pin.y)
			if point then pins[id] = point end
		end
		pause()
	end
	return pins
end

local function FromGame(quest, scan, pause)
	local key, words
	if quest.ready then
		key, words = "turnin", "Ready to turn in"
	else
		for i, objective in ipairs(quest.objectives) do
			if not objective.finished then
				key, words = i, objective.text
				break
			end
		end
		key = key or (#quest.objectives == 0 and "go" or nil)
	end
	if not key then return {} end
	scan.pins = scan.pins or Pins(pause)
	local point = scan.pins[quest.id]
	if not point and C_QuestLog.GetNextWaypoint then
		local uiMap, x, y = C_QuestLog.GetNextWaypoint(quest.id)
		point = Point(uiMap, x, y)
	end
	if not point then return {} end
	return { { key = key, words = words, places = { point }, pinned = true } }
end

-- What is left to do of a quest and where. `scan` is a table shared by the quests of one look; `pause` is called
-- where the work may be put off to the next frame.
function Sources.Goals(quest, scan, pause)
	local goals = FromQuestie(quest, pause) or FromGame(quest, scan, pause)
	if quest.ready then
		for _, goal in ipairs(goals) do
			local name = goal.places[1].name
			if name then goal.words = "Turn in to " .. name end
		end
	end
	return goals
end

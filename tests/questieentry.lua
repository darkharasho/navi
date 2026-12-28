-- A quest as Questie holds it in the log, built from the database as its GetQuest and PopulateObjective do: the
-- objectives in the log's order with their spawn lists, the places beside them, and whom it is handed in to.
return function(db, id)
	local quest = { Id = id, Objectives = {}, SpecialObjectives = {}, Finisher = {} }
	local finishedBy = db.Quest.finishedBy(id) or {}
	quest.Finisher.NPC, quest.Finisher.GameObject = finishedBy[1], finishedBy[2]

	local function Npc(list, npc) list[npc] = { Name = db.Npc.name(npc), Spawns = db.Npc.spawns(npc) or {} } end
	local function Object(list, object)
		list["o" .. object] = { Name = db.Object.name(object), Spawns = db.Object.spawns(object) or {} }
	end
	local function Item(list, item)
		for _, npc in ipairs(db.Item.npcDrops(item) or {}) do Npc(list, npc) end
		for _, npc in ipairs(db.Item.vendors(item) or {}) do
			local friends = db.Npc.friendlyToFaction(npc)
			if friends and friends:find("A") then Npc(list, npc) end
		end
		for _, object in ipairs(db.Item.objectDrops(item) or {}) do Object(list, object) end
	end
	local Of = { monster = Npc, object = Object, item = Item }

	local rows = {} -- spawn lists, one for each row of the quest log
	local function Row(list, kind)
		local first = db.ObjectiveFirst and db.ObjectiveFirst[kind]
		table.insert(rows, first and first[id] and 1 or #rows + 1, list)
	end
	local function Listed(of, subject, kind)
		local list = {}
		of(list, subject)
		Row(list, kind)
	end

	local objectives = db.Quest.objectives(id) or {}
	for _, row in ipairs(objectives[1] or {}) do Listed(Npc, row[1]) end
	for _, row in ipairs(objectives[2] or {}) do Listed(Object, row[1]) end
	for _, row in ipairs(objectives[3] or {}) do Listed(Item, row[1]) end
	if objectives[4] then Row({}) end
	for _, row in ipairs(objectives[5] or {}) do
		local list = {}
		for _, npc in ipairs(row[1]) do Npc(list, npc) end
		Row(list, "killCreditObjectiveFirst")
	end
	for _, row in ipairs(objectives[6] or {}) do
		local list = {}
		if row[3] then Item(list, row[3]) end
		Row(list, "spellObjectiveFirst")
	end
	local trigger = db.Quest.triggerEnd(id)
	if trigger then Row({ { Name = trigger[1], Spawns = trigger[2] } }, "eventObjectiveFirst") end

	for _, item in ipairs(db.Quest.requiredSourceItems(id) or {}) do
		local counted = false
		for _, row in ipairs(objectives[3] or {}) do counted = counted or row[1] == item end
		if not counted then
			local list = {}
			Item(list, item)
			quest.SpecialObjectives[item] = { Type = "item", Id = item, Description = db.Item.name(item), spawnList = list }
		end
	end

	for index, extra in ipairs(db.Quest.extraObjectives(id) or {}) do
		local special = { Description = extra[3], RealObjectiveIndex = extra[4] }
		if extra[1] then special.spawnList = { { Name = extra[3], Spawns = extra[1] } } end
		if extra[5] then
			special.Type, special.Id = extra[5][1][1], extra[5][1][2]
			special.spawnList = {}
			for _, ref in pairs(extra[5]) do
				if Of[ref[1]] then Of[ref[1]](special.spawnList, ref[2]) end
			end
		end
		if extra[4] == #rows + 1 then
			rows[extra[4]] = special.spawnList or {}
		else
			quest.SpecialObjectives[index] = special
		end
	end

	for index, list in ipairs(rows) do quest.Objectives[index] = { Index = index, spawnList = list } end
	return quest, #rows
end

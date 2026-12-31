-- "Follow my quests": while it is on and the player has no trip of their own, a trip to the next thing their quests
-- ask for. It picks the objective, stays with it until it is done, and lets the line go while they are there.
local _, Navi = ...

local Engine, Trip, Camera, Prompt, Sources = Navi.Engine, Navi.Trip, Navi.Camera, Navi.Prompt, Navi.QuestSources
local Caves, Terrain = Navi.Caves, Navi.Terrain
local Usable = Engine.Usable

local NEAR, AWAY = 30, 80 -- yards from a spawn where the line goes, and beyond which it comes back
local AREA, SPREAD = 3, 100 -- spawns that make an area of an objective; yards within which they lie all round you in it
local ABOUT = 120 -- and how far from all of those the line comes back
local STEPS = 25 -- yards out of the area before it counts as left
local EDGE = 150 -- yards from a spawn within which the game's own word for the quest's area is taken
local REAIM = 100 -- yards a spawn must be nearer than the one being walked to
local STOREY, LEFT = 10, 25 -- yards in height from a spot in a cave where it is reached, and beyond which it is left
local READ, STEPPED = 2, 6 -- seconds a line waits for the walking map where you stand; yards after which it is asked again
local OVER = 150 -- yards from a spot in a cave within which you may be on the hill over it
local SAME = 1 -- yards: a place read back from disk is not to the last digit where it was
local ABOVE = 4 -- levels over the player's that a quest may be and still be picked
local TICK, AGAIN, MOVED = 1, 10, 10 -- seconds between looks; and between new searches while moved this many yards
local DEBOUNCE, SETTLE, QUESTIE_WAIT = 0.5, 3, 15
local RESUME = 3 -- seconds after the player's own trip before the line comes back
local JUST_ACCEPTED = 5 -- seconds in which a quest accepted may be watched by itself
local ACCEPTING = 0.1 -- seconds between accepting a quest and the game tracking it of itself: the same moment
local OTHER_SPAWNS = 3 -- tried after one no way leads to, before the objective is given up
local SPOT, AWAY_FROM_IT = 30, 100 -- yards: the same ground; and far enough that what failed there is forgotten
local FORGOTTEN, SUSPECT = 120, 300 -- seconds a failure is remembered; longer when the ground was to blame
local HELD = 60 -- seconds a place that failed again is left alone, wherever the player goes
local SAID_FOR = 5
local MOMENT = 2 -- seconds between a focus being let go and its quest leaving the log, for the two to be one thing
local SLICE = 0.6 -- ms of searching in a frame
local TRAM = 369
local NOTHING = "No quest objectives nearby that I know the way to"
local PICK = "Pick your next quest and I'll lead you there"
local OFF = "Navi: no longer following your quests. Right-click its minimap button to start again."
local EVENTS = { "QUEST_LOG_UPDATE", "QUEST_ACCEPTED", "QUEST_REMOVED", "QUEST_TURNED_IN", "QUEST_WATCH_LIST_CHANGED",
	"QUEST_WATCH_UPDATE", "QUEST_POI_UPDATE", "SUPER_TRACKING_CHANGED", "PLAYER_REGEN_ENABLED", "PLAYER_LEVEL_UP",
	"ZONE_CHANGED_NEW_AREA", "BAG_UPDATE_DELAYED" }

local Quests = {}
Navi.Quests = Quests

local on = false
local current -- the objective being followed: quest, key, title, words, places, there, fresh, aimed (a trip is made)
local mine -- the destination of the trip made for it
local saved -- what a reload left, until its trip is taken back
local suspended -- while the player's own trip runs
local failed = {} -- by objective, the spawns no way was found to, each with where the player stood and when
local told = {} -- where and when the player has been told there is no way: once a spot, and not twice in two minutes
local last, stuck -- the newest failure; the ground two in a row were blamed on
local announced = {} -- by objective, when its words were last shown
local visited = {} -- places beside the objectives that the player has been to and left
local beside -- the one they are at now: key, places
local gone = {} -- quests handed in, abandoned or otherwise out of the log
local accepted = {} -- by quest, when
local chosen, lastQuestie, lastGame -- the focus, and what Questie and the game each last said it was
local said -- what there was last to say about having nothing to do
local waiting -- for the player to pick: their focused quest left the log, or they let go of the one being followed
local unwatched -- by quest of the log, whether it was not watched at the last look
local dropped -- the focus last let go: quest, at
local picked -- a quest the player has selected, to take over from a trip of their own
local own -- that trip's end
local restoring -- Questie's saved focus, until it has told the game of it
local echo -- the same, heard from the game but not yet from the camera: quest, at
local heard, questieWas -- whether the focus has been looked at, and whether Questie could say then
local ticker, pending, job, dirty, owed
local settleAt, resumeAt, holdUntil, scannedAt, scannedFrom, lastFocus = 0, 0, 0, 0, nil, nil
local hooked -- on Questie's callbacks
local events = CreateFrame("Frame")

local Request

local function Guarded(fn, ...)
	local ok, problem = pcall(fn, ...)
	if not ok then Navi.Record("quests: " .. tostring(problem)) end
end

---------------------------------------------------------------- the player
local function Unable()
	local dead, instance, taxi = UnitIsDeadOrGhost("player"), IsInInstance(), UnitOnTaxi("player")
	if Usable(dead) and dead or Usable(taxi) and taxi then return true end
	if not (Usable(instance) and instance) then return false end
	local id = select(8, GetInstanceInfo())
	return not (Usable(id) and id == TRAM)
end

-- the trip the engine brought back after a reload is the one made before it
local function Adopt()
	local goal = Trip.Goal()
	if goal and saved and saved.x and goal.map == saved.map and goal.x == saved.x and goal.y == saved.y then
		mine, saved = goal, nil
		goal.brought = true -- from before the reload, not made since
	end
end

local function Foreign()
	Adopt()
	return Trip.Active() and Trip.Goal() ~= mine
end

-- the quest the player has focused, in Questie or in the game: whichever was chosen last, and when that one ends, the
-- other if it still says one
local function Focus()
	local questie, ready = Sources.QuestieFocus(), Sources.Questie() ~= nil
	local game, again = Camera.Focus(), Camera.Picked()
	local raw = C_SuperTrack.GetSuperTrackedQuestID()
	if canaccessvalue and not canaccessvalue(raw) then game = lastGame end -- not told is not let go
	-- Questie applies the focus it saved some time after login, and tells the game
	local kept = type(Questie) == "table" and type(Questie.db) == "table" and type(Questie.db.char) == "table" and Questie.db.char.TrackerFocus or nil
	if restoring == nil then restoring = kept or false end
	if restoring and (kept ~= restoring or GetTime() > settleAt + 90) then restoring = false end
	local theirs = restoring and heard and (again == restoring or game == restoring and game ~= lastGame)
	if echo and (again or GetTime() - echo.at > 1) then
		if again == echo.quest then again = nil end
		echo = nil
	end
	if theirs then
		if not again then echo = { quest = restoring, at = GetTime() } end
		restoring, again = false, nil
	end
	-- what is first heard, or heard while loading, is what was there already
	local news = heard and GetTime() >= settleAt
	-- let go in Questie's tracker while Navi held the game's marker: not to be given back either
	if lastQuestie and not questie and Sources.Questie() and not Sources.QuestieFollows() then
		Camera.DropFocus(lastQuestie)
	end
	local was = chosen
	local function Heard(now, before, selected)
		if now and gone[now] then now = nil end
		if now ~= before and (now or chosen == before) then chosen = now end
		if now and now ~= before and selected then picked = now end
		return now
	end
	local before = lastGame
	lastGame = Heard(game, lastGame, news and not theirs)
	lastQuestie = Heard(questie, lastQuestie, news and questieWas and not (Sources.QuestieFollows() and questie == before))
	if not news then again = nil end
	if again and again == lastGame then chosen, picked = again, again end
	chosen = chosen or lastQuestie or lastGame
	heard, questieWas = true, ready
	if was and not chosen then dropped = { quest = was, at = GetTime() } end
	return chosen
end

-- a quest out of the log is focused no more
local function Gone(quest)
	for key in pairs(announced) do
		if key:match("^(%d+):") == tostring(quest) then announced[key] = nil end
	end
	gone[quest] = true
	Camera.DropFocus(quest)
	for key in pairs(visited) do
		if key:match("^%d+") == tostring(quest) then visited[key] = nil end
	end
end

local function Wait(wanted)
	waiting = wanted or nil
	if type(NaviCharDB) == "table" then NaviCharDB.questWait = waiting end
end

-- A quest that was followed leaves the log. When it was the focus and no other stands, the next is the player's to
-- pick. The game and Questie may let go of it a moment before it is heard to be gone.
local function Ended(quest)
	Focus()
	local focused = chosen == quest or dropped and dropped.quest == quest and GetTime() - dropped.at <= MOMENT
	Gone(quest)
	local letGo = dropped and dropped.quest == quest -- the wait may have begun with the letting go
	if not focused or waiting and not letGo or Focus() then return end
	Wait(true)
	current, said, announced[PICK] = nil, nil, nil
end

-- The quest the player has started to watch since the last look. One just accepted is watched by itself, and several at
-- once are a list that has only now been read.
local function Taken(log)
	local watched, before, taken, count = Sources.Watched(log), unwatched, nil, 0
	unwatched = {}
	for _, quest in ipairs(log) do
		local id = quest.id
		unwatched[id] = not watched[id]
		local new = accepted[id] and GetTime() - accepted[id] <= JUST_ACCEPTED
		if before and before[id] and watched[id] and not new then taken, count = id, count + 1 end
	end
	return count == 1 and taken or nil
end

-- The game super tracks a quest by itself as it is accepted, when nothing else is tracked (Blizzard_QuestSuperTracking;
-- handing in and completing only ever let go). That is no choice of the player's, so it is undone.
local function Undo()
	local quest = Camera.Focus()
	if not (quest and accepted[quest] and GetTime() - accepted[quest] <= ACCEPTING) then return end
	Camera.DropFocus(quest)
	local now = C_SuperTrack.GetSuperTrackedQuestID()
	if Usable(now) and now == quest then C_SuperTrack.SetSuperTrackedQuestID(0) end
end

local function Save()
	if type(NaviCharDB) ~= "table" then return end
	NaviCharDB.quest = current and { quest = current.quest, key = current.key, there = current.there or nil,
		stood = current.stood or nil,
		map = mine and mine.map, x = mine and mine.x, y = mine and mine.y } or nil
end

---------------------------------------------------------------- failures
-- A route may fail for where the player stands as well as for where it goes.
local function Within(a, yards, map, x, y)
	return a.map == map and (a.x - x) ^ 2 + (a.y - y) ^ 2 <= yards ^ 2
end

local function Told(map, x, y)
	local now = GetTime()
	for _, spot in ipairs(told) do
		if now - spot.at < FORGOTTEN or Within(spot, SPOT, map, x, y) then return true end
	end
	return false
end

-- What is known against the places of an objective as it now reads: `hard`, those found unreachable from about here,
-- and `all`, with those that are only suspect (blamed on the ground, or tried from elsewhere). `count` is of failures
-- not blamed on the ground, `tried` of all of them.
local function Failures(quest, goal)
	local record = failed[quest .. ":" .. goal.key]
	if not (record and record.words == (goal.words or true)) then return end
	local map, x, y = Engine.Position()
	local known = { hard = {}, all = {}, count = 0, tried = 0 }
	for key, failure in pairs(record.spots) do
		known.all[key], known.tried = true, known.tried + 1
		if not failure.blamed then
			known.count = known.count + 1
			if map and Within(failure, SPOT, map, x, y) then known.hard[key] = true end
		end
		if GetTime() < failure.held then known.hard[key] = true end
	end
	return known
end

-- the first of the places not in `skip`
local function Untried(places, skip)
	for _, place in ipairs(places) do
		if not skip[Sources.Key(place)] then return place end
	end
end

-- the nearest place to go to: one nothing is known against, else a suspect one
local function Aim(places, known, map, x, y)
	local near, d = Sources.Nearest(places, map, x, y, known and known.all)
	if known and not near then near, d = Sources.Nearest(places, map, x, y, known.hard) end
	return near, d
end

-- Forgets what was learnt far from here or long ago, and stops blaming the ground once it is left.
local function Forget()
	local map, x, y = Engine.Position()
	if not map then return end
	local now, changed = GetTime(), false
	for _, record in pairs(failed) do
		for key, failure in pairs(record.spots) do
			if failure.held > 0 and now >= failure.held then failure.held, changed = 0, true end
			if now >= failure.held and not Within(failure, AWAY_FROM_IT, map, x, y)
				or now - failure.at >= (failure.blamed and SUSPECT or FORGOTTEN) then
				record.spots[key], changed = nil, true
			end
		end
	end
	if stuck and (not Within(stuck, SPOT, map, x, y) or now - stuck.at >= FORGOTTEN) then
		stuck, changed = nil, true
		-- with nothing but suspect places in hand, another objective comes first
		local known = current and Failures(current.quest, current)
		if known and (known.tried > OTHER_SPAWNS or not Untried(current.places, known.all)) then current = nil end
	end
	if changed then Request() end
end

-- no way was found to this place
local function Block(place)
	if not (current and place) then return end
	local map, x, y = Engine.Position()
	if not map then return end
	local objective, key, now = current.quest .. ":" .. current.key, Sources.Key(place), GetTime()
	local record = failed[objective]
	if not record or record.words ~= (current.words or true) then
		record = { words = current.words or true, spots = {}, tried = {} }
		failed[objective] = record
	end
	-- when it was tried only lately from somewhere else, the next try can wait
	local before = record.tried[key]
	local failure = { map = map, x = x, y = y, at = now, held = before and now - before < SUSPECT and now + HELD or 0 }
	record.spots[key], record.tried[key] = failure, now
	if not place.quiet then told[#told + 1] = failure end
	-- two in a row from the same ground, to different places: it is the ground
	if last and last.key ~= key and now - last.failure.at < FORGOTTEN and Within(last.failure, SPOT, map, x, y) then
		last.failure.blamed, failure.blamed = true, true
		stuck, last = failure, nil
	else
		last = { key = key, failure = failure }
	end
	-- the message is left up before anything else is tried
	resumeAt = now + SAID_FOR
	local known = Failures(current.quest, current)
	if known.count > OTHER_SPAWNS or not Untried(current.places, known.hard) then current = nil end
end

---------------------------------------------------------------- the trip
local function Abandon()
	local was = mine
	mine = nil
	if was and Trip.Active() and Trip.Goal() == was then Trip.Cancel() end
end

local function Outdoors() return IsOutdoors and IsOutdoors() or false end

-- the game's own word for whether the player is in the quest's area
local function Inside(quest)
	local inside = C_Minimap and C_Minimap.IsInsideQuestBlob and C_Minimap.IsInsideQuestBlob(quest)
	return Usable(inside) and inside == true
end

-- Whether the player is in the area an objective is spread over, though no spawn is close by: spawns all round them, or
-- the game's own area for the quest. That one is for all its objectives, so it counts only with a spawn not far off; but
-- where the one place known is the game's own pin, it is all there is to go by.
local function InArea(d, map, x, y, open)
	local places = current.places
	if current.key == "turnin" then return false end
	local within
	if current.pinned then
		within = Inside(current.quest)
	else
		within = places[AREA] ~= nil and d <= EDGE and (Sources.Among(places, map, x, y, SPREAD, open) or Inside(current.quest))
	end
	local was = current.within
	if within then
		current.within = { map = map, x = x, y = y }
	elseif current.there and was and was.map == map and (was.x - x) ^ 2 + (was.y - y) ^ 2 <= STEPS ^ 2 then
		return true -- to and fro over its edge
	end
	return within
end

-- Whether the player is at the nearest of the places, `d` yards off, or in the area they make up. A spot in a cave is
-- reached on its own storey only. Where the storey is not known, being under a roof has to do, as it does for the
-- engine's own arrival.
local function There(near, d, map, x, y)
	-- Past where a cave's map ends nothing says which storey you are on but having come that way, or a roof. The way
	-- back to where it ends would start on the hill overhead.
	if near.cave and Navi.Unmapped.Past(near.cave, map, x, y) and (current.there or not Outdoors()) then
		return true, current.stood
	end
	local reach = current.there and (current.places[AREA] and not near.z and ABOUT or AWAY) or NEAR
	if d > reach then
		-- among spots in a cave only by those in the open, and by all of them where its storey is the player's
		local below = near.z and not current.stood
		if below then d = select(2, Sources.Nearest(current.places, map, x, y, nil, true)) end
		local within = d ~= nil and InArea(d, map, x, y, below)
		return within, within and not below and near.z ~= nil or nil
	end
	if not near.z then return true end
	local feet = Engine.Feet(map, x, y)
	if feet and math.abs(feet - near.z) <= (current.there and LEFT or STOREY) then return true, true end
	-- once there on its storey, not knowing the storey does not end it
	if not feet and (current.stood or not Outdoors()) then return true, true end
	local _, open = Sources.Nearest(current.places, map, x, y, nil, true)
	return open and open <= reach or false
end

-- The client does not say which storey you are on. Over a cave the engine then starts the walk from whichever is
-- cheapest, the cave's floor under your feet: the line would be over at once. In the open air you are on the ground,
-- so it is told that before a trip to a spot in a cave. False while the walking map there is still being read.
local function Grounded(followed, place, map, x, y)
	if not place.z or followed.stood or Trip.Active() or Engine.Feet(map, x, y) or not Outdoors() then return true end
	-- farther off you are where the engine takes you to be: on a bridge, say, not on the ground under it
	if place.map ~= map or (place.x - x) ^ 2 + (place.y - y) ^ 2 > OVER ^ 2 then return true end
	local ground = Terrain.Height(map, x, y)
	if not ground then return true end
	local asked = followed.grounding
	if not asked or (asked.x - x) ^ 2 + (asked.y - y) ^ 2 > STEPPED ^ 2 then
		asked = { x = x, y = y, till = GetTime() + READ }
		followed.grounding = asked
		Engine.StandOn({ map = map, x = x, y = y, z = ground })
	end
	return Engine.Feet(map, x, y) ~= nil or GetTime() >= asked.till
end

-- For the next report of a line where none is wanted: the last lines begun near a quest's own places.
local NOTED = 8
local function Note(place, map, x, y)
	local d = place.map == map and math.sqrt((place.x - x) ^ 2 + (place.y - y) ^ 2) or math.huge
	if d > 2 * EDGE or type(NaviDB) ~= "table" then return end
	local list = type(NaviDB.nearby) == "table" and NaviDB.nearby or {}
	NaviDB.nearby = list
	table.insert(list, 1, { quest = current.quest, key = current.key, yards = math.floor(d), places = #current.places,
		pinned = current.pinned, inside = Inside(current.quest), x = math.floor(x), y = math.floor(y) })
	for i = #list, NOTED + 1, -1 do list[i] = nil end
end

local function Go(place)
	mine = { map = place.map, x = place.x, y = place.y, z = place.z }
	local map, x, y = Engine.Position()
	mine.quiet = map and Told(map, x, y) or nil
	saved, current.aimed, current.grounding = nil, true, nil
	Note(place, map, x, y)
	Trip.Start(mine)
end

-- An objective picked up again soon after needs no telling, unless the player asked for it or was away on a trip.
local function Announce()
	local key, now = current.quest .. ":" .. current.key, GetTime()
	local lately = current.fresh ~= "asked" and announced[key]
	current.fresh = nil
	if lately and now - lately < FORGOTTEN then return end
	announced[key] = now
	Prompt.Note(current.title, current.words, current.key == "turnin" and "turnin" or "quest", SAID_FOR)
end

-- A place beside the objectives is done with once the player has been there and gone away again. Dying is not leaving.
local function Left()
	local map, x, y = Engine.Position()
	if not (beside and map) or Unable() then return end
	local _, d = Sources.Nearest(beside.places, map, x, y)
	if d and d <= AWAY then return end
	visited[beside.key] = true
	if current and current.quest .. ":" .. current.key == beside.key then
		current = nil
		Abandon()
		Request()
	end
	beside = nil
end

-- makes the trip match the objective and where the player stands
local function Drive()
	Left()
	if not on or suspended or Foreign() or GetTime() < resumeAt then return end
	if not current then
		Abandon()
		return Save()
	end
	-- one kept through a reload has no places until it has been looked for
	if not current.places[1] then return end
	local map, x, y = Engine.Position()
	if not map or Unable() or Trip.Snapshot().state == "riding" then return end
	local near, d = Sources.Nearest(current.places, map, x, y)
	local there, stood
	if d then there, stood = There(near, d, map, x, y) end
	current.stood = stood
	if there then
		if current.fresh then Announce() end
		current.there = true
		if current.once then beside = { key = current.quest .. ":" .. current.key, places = current.places } end
		Abandon()
		return Save()
	end
	if current.fresh then Announce() end
	current.there = nil
	-- on ground no way leads from, nothing is tried until it is left
	if stuck then return Save() end
	local known = Failures(current.quest, current)
	if known then near, d = Aim(current.places, known, map, x, y) end
	local to = near or known and (Untried(current.places, known.all) or Untried(current.places, known.hard))
		or current.places[1]
	-- a trip on its way to this objective is left alone, unless its end is no longer one of the places or another is
	-- much nearer
	local flat -- one brought back from a version that knew no caves: to the hill over its spot
	if mine and Trip.Active() and current.aimed then
		if mine.brought and not mine.z then
			local place, at = Sources.Nearest(current.places, mine.map, mine.x, mine.y)
			flat = at and at < (place.cave and REAIM or SAME) and place.z
		end
		local _, off = Sources.Nearest(current.places, mine.map, mine.x, mine.y)
		local walking = mine.map == map and math.sqrt((mine.x - x) ^ 2 + (mine.y - y) ^ 2) or math.huge
		if not flat and off and off <= REAIM and not (d and walking - d > REAIM) then return Save() end
	end
	if not flat and mine and Trip.Active() and current.aimed and Sources.Key(mine) == Sources.Key(to) then return Save() end
	-- ended first, so that the engine is told where you are as before any new trip
	if flat and not InCombatLockdown() then Abandon() end
	-- planning waits out combat, so nothing new is begun in it
	if not InCombatLockdown() and Grounded(current, to, map, x, y) then Go(to) end
	Save()
end

---------------------------------------------------------------- choosing
-- whether an objective is not to be picked: no way was found to it, or it has been seen to. `again`: a place seen to
-- that is all its quest has may be picked after all.
local function Blocked(quest, goal, again)
	local known = Failures(quest, goal)
	if known and (known.count > OTHER_SPAWNS or goal.places[1] and not Untried(goal.places, known.hard)) then return true end
	return goal.once and visited[quest .. ":" .. goal.key] and not (again and goal.only)
end

local function Make(quest, goal)
	return { quest = quest.id, key = goal.key, title = quest.title, words = goal.words, places = goal.places,
		once = goal.once, only = goal.only, groups = goal.groups, pinned = goal.pinned }
end

-- whether the objective being followed is still to be done
local function Standing(followed, quest)
	if not quest or quest.failed then return false end
	if followed.key == "turnin" then return quest.ready end
	if quest.ready then return false end
	if type(followed.key) ~= "number" then return true end
	local objective = quest.objectives[followed.key]
	if not objective then return #quest.objectives == 0 end
	return not objective.finished
end

-- the objective in hand, brought up to date; nil when it is over
local function Keep(followed, quest, scan, pause)
	if not Standing(followed, quest) then return end
	local fresh
	for _, goal in ipairs(Sources.Goals(quest, scan, pause)) do
		if goal.key == followed.key then fresh = goal end
	end
	if fresh then
		followed.title, followed.words, followed.places = quest.title, fresh.words, fresh.places
		followed.once, followed.only, followed.groups, followed.pinned = fresh.once, fresh.only, fresh.groups, fresh.pinned
	elseif type(followed.key) == "string" and followed.key:find("^special") or not followed.title then
		return
	end
	if Blocked(followed.quest, followed) then return end
	return followed
end

-- The player has let go of the quest being followed: its line goes, with nothing to say about it, until they pick one.
local function LetGo()
	Wait(true)
	current, said = nil, PICK
end

-- the nearest thing to do among the watched quests; the focused quest alone when there is one, which nothing rules out
local function Choose(log, focus, scan, pause, map, x, y, again)
	local watched = not focus and Sources.Watched(log)
	local level = UnitLevel("player")
	level = Usable(level) and level
	local best, least, elsewhere, suspect, suspectLeast
	for _, quest in ipairs(log) do
		local wanted
		if focus then
			wanted = quest.id == focus
		else
			wanted = watched[quest.id] and not quest.group
				and not (level and quest.level and quest.level > level + ABOVE)
		end
		if wanted and not quest.failed then
			for _, goal in ipairs(Sources.Goals(quest, scan, pause)) do
				if not Blocked(quest.id, goal, again) then
					local known = Failures(quest.id, goal)
					local _, d = Sources.Nearest(goal.places, map, x, y, known and known.all)
					-- so many spawns tried in vain that other objectives come first, whoever was to blame
					if known and known.tried > OTHER_SPAWNS then d = nil end
					local doubted
					if known and not d then
						_, doubted = Sources.Nearest(goal.places, map, x, y, known.hard)
					end
					if d then
						if not least or d < least then best, least = Make(quest, goal), d end
					elseif doubted then
						if not suspectLeast or doubted < suspectLeast then suspect, suspectLeast = Make(quest, goal), doubted end
					else
						elsewhere = elsewhere or Make(quest, goal)
					end
				end
			end
			pause()
		end
	end
	return best or suspect or elsewhere
end

-- the next thing to do; when there is nothing new, back to a place that is all its quest has
local function Pick(log, focus, scan, pause, map, x, y)
	local choice = Choose(log, focus, scan, pause, map, x, y)
	if choice then return choice end
	choice = Choose(log, focus, scan, pause, map, x, y, true)
	if choice then visited[choice.quest .. ":" .. choice.key] = nil end
	return choice
end

-- Which of the chosen goal's places are in a cave, before any line is drawn to one of them. Reading the walking maps
-- there takes frames, so where the place the line would go to has open ground under it, the line is not made to wait:
-- the rest is found out behind it (`later`).
local function Settle(goal, pause, map, x, y)
	if not (goal and goal.groups) then return end
	local near = Aim(goal.places, Failures(goal.quest, goal), map, x, y)
	-- nor where it may be one just outside a cave, which is then not gone to at all
	goal.later = near and not near.z and Caves.Open(near) and not Caves.MayDrop(near, goal.groups, pause) or nil
	if not goal.later then
		Caves.Settle(goal.groups, pause, true)
		goal.places = Caves.Held(goal.places, goal.groups, pause)
	end
end

local function Search(pause)
	Forget()
	local focus, before = Focus(), lastFocus
	-- the player's own choice is worth a try, even from ground that has failed
	if focus ~= lastFocus then stuck, announced, failed = nil, {}, {} end
	lastFocus = focus
	local log, byID = Sources.Log(), {}
	for _, quest in ipairs(log) do
		byID[quest.id], gone[quest.id] = quest, nil
	end
	while focus and log[1] and not byID[focus] do
		if current and current.quest == focus then Ended(focus) else Gone(focus) end
		focus = Focus()
		lastFocus = focus
	end
	if focus and byID[focus] then Wait(false) end
	local watched = Sources.Watched(log)
	-- untracking the quest being followed lets go of it, focused or not
	local let = current and current.watched and byID[current.quest] and not watched[current.quest]
	if let and focus == current.quest then
		Camera.DropFocus(focus)
		focus = Focus()
		lastFocus = focus
	end
	local taken = Taken(log)
	if waiting then
		-- nothing to let go of
	elseif not focus and before and byID[before] then
		-- unfocused by the player; the game itself lets go of a quest as it is completed
		local heading = current and current.quest == before and current.key == "turnin"
		if heading or not byID[before].ready then LetGo() end
	elseif not focus and let then
		LetGo()
	end
	-- letting go of one and tracking another may come in one look
	if waiting and taken then Wait(false) else taken = nil end
	local map, x, y = Engine.Position()
	local scan = {}
	scannedAt, scannedFrom = GetTime(), { map = map, x = x, y = y }
	local choice
	if current and (focus == current.quest or not focus and watched[current.quest]) then
		choice = Keep(current, byID[current.quest], scan, pause)
	end
	if not waiting then choice = choice or Pick(log, focus or taken, scan, pause, map, x, y) end
	local same = current and choice and choice.quest == current.quest and choice.key == current.key
	if same then choice.there, choice.stood = current.there, current.stood end
	if not waiting then
		-- finding the nearest of thousands of spots takes a good part of a frame: each time in one of its own
		pause()
		Settle(choice, pause, map, x, y)
		pause()
		-- here, where selecting another quest still ends the look, and not after the words are up
		while choice and not choice.later and not InCombatLockdown() do
			local at, px, py = Engine.Position()
			local near = at and Aim(choice.places, Failures(choice.quest, choice), at, px, py)
			if not near or Grounded(choice, near, at, px, py) then break end
			coroutine.yield()
		end
	end
	if waiting then choice = nil end -- the wait may have begun while this was being looked for
	if not on or suspended then return end
	if choice ~= current then
		if choice and not same then choice.fresh = true end
		current = choice
	end
	if current then
		said, current.watched = nil, watched[current.quest]
		return
	end
	local unpicked = not focus
	for _, quest in ipairs(log) do unpicked = unpicked and not watched[quest.id] end
	local words = (waiting or unpicked) and PICK or NOTHING
	if said == words then return end
	said = words
	local lately = announced[words]
	if lately and GetTime() - lately < FORGOTTEN then return end
	announced[words] = GetTime()
	Prompt.Note(words, nil, "quest", SAID_FOR)
end

---------------------------------------------------------------- a trip of the player's own
-- What is selected by the time one is begun is older than it. The way to your body is not the player's choosing.
local function Suspend()
	local goal = Trip.Goal()
	if goal and not goal.corpse and not (own and own.map == goal.map and own.x == goal.x and own.y == goal.y) then
		own = { map = goal.map, x = goal.x, y = goal.y }
		Focus()
		picked = nil
	end
	suspended, mine = true, nil
end

-- a quest selected since ends it, and the line goes there
local function TakeOver()
	if not (suspended and picked) then return end
	local goal = Trip.Goal()
	if goal and goal.corpse then return end
	if picked == chosen then
		suspended, mine, own, resumeAt = nil, nil, nil, 0
		current, stuck, said, announced, failed = nil, nil, nil, {}, {}
		Wait(false)
		if Trip.Active() then Trip.Cancel() end
		Request()
	end
	picked = nil
end

---------------------------------------------------------------- when to search
local function Waiting()
	if InCombatLockdown() or Unable() or not Engine.Position() then return true end
	-- a trip from before a reload that the engine has yet to bring back
	if not Trip.Active() and type(NaviEngineCharDB) == "table" and NaviEngineCharDB.journey then return true end
	return GetTime() < holdUntil and not Sources.Questie()
end

local Start, Run
local begun -- whether the search has looked at the focus yet

local function Step()
	if not job then return end
	-- a quest selected while the look is on: this one would lead to another first
	if begun and Focus() ~= lastFocus then
		job, dirty = nil, nil
		return Start()
	end
	local ok, problem = coroutine.resume(job)
	begun = true
	if not ok then
		job = nil
		return Navi.Record("quests: " .. tostring(problem))
	end
	if coroutine.status(job) ~= "dead" then return C_Timer.After(0, Step) end
	job = nil
	-- not from inside the search: the engine takes being in a coroutine for being in its own
	Guarded(Drive)
	if dirty then
		dirty = nil
		Request()
	elseif current and current.later then
		local goal = current
		Run(function(pause)
			Caves.Settle(goal.groups, pause)
			goal.places = Caves.Held(goal.places, goal.groups, pause) -- the spot the line goes to stays
			goal.later = nil
		end)
		C_Timer.After(0, Step) -- not in the frame that has just made the trip
	end
end

function Run(work)
	begun = false
	job = coroutine.create(function()
		local began = debugprofilestop()
		work(function()
			if debugprofilestop() - began > SLICE then
				coroutine.yield()
				began = debugprofilestop()
			end
		end)
	end)
end

function Start()
	pending = nil
	if not on then return end
	if job then
		dirty = true
		return
	end
	if Foreign() then Suspend() end
	if suspended then return end
	local now = GetTime()
	if now < settleAt or now < resumeAt then return Request(math.max(settleAt, resumeAt) - now) end
	if Waiting() then
		owed = true
		return
	end
	owed = nil
	Run(Search)
	Step()
end

function Request(delay)
	if pending or not on then return end
	pending = true
	C_Timer.After(delay or DEBOUNCE, function() Guarded(Start) end)
end

local function Tick()
	if owed then Request(0) end
	Forget()
	Left()
	local untracked = current and current.watched
		and not Sources.Watched({ { id = current.quest } })[current.quest]
	if suspended then
		-- heard at once: when the player's own trip ends, the camera gives the focus back
		Focus()
		if untracked then
			Camera.DropFocus(current.quest)
			LetGo()
		end
		TakeOver()
		return
	end
	if Focus() ~= lastFocus then Request() end
	-- watching and unwatching in Questie are told to nobody
	if waiting and not job then Request(0) end
	if untracked then Request() end
	if current and not job then Drive() end
	local map, x, y = Engine.Position()
	local from = scannedFrom
	if map and from and GetTime() - scannedAt >= AGAIN
		and (map ~= from.map or (x - from.x) ^ 2 + (y - from.y) ^ 2 > MOVED ^ 2) then
		Request(0)
	end
end

local function Hook()
	local questie = Questie
	local api = type(questie) == "table" and questie.API
	if hooked or type(api) ~= "table" then return end
	hooked = true
	if not api.isReady then holdUntil = GetTime() + QUESTIE_WAIT end
	Guarded(function()
		api.RegisterOnReady(function()
			Request()
			if api.RegisterForQuestUpdates then api.RegisterForQuestUpdates(function() Request() end) end
		end)
	end)
end

---------------------------------------------------------------- the switch
function Quests.SetOn(wanted)
	wanted = wanted and true or false
	if wanted == on then return end
	on = wanted
	current, beside, suspended, said, owed, dirty, job, resumeAt, failed = nil, nil, nil, nil, nil, nil, nil, 0, {}
	told, last, stuck, announced, dropped, unwatched = {}, nil, nil, {}, nil, nil
	picked, own, heard, questieWas = nil, nil, nil, nil
	if not on then
		Wait(false)
		Caves.Forget()
		for _, event in ipairs(EVENTS) do events:UnregisterEvent(event) end
		if ticker then ticker:Cancel() end
		ticker, saved = nil, nil
		Abandon()
		return Save()
	end
	saved = type(NaviCharDB) == "table" and type(NaviCharDB.quest) == "table" and NaviCharDB.quest or nil
	waiting = type(NaviCharDB) == "table" and NaviCharDB.questWait == true or nil
	if waiting then said = PICK end -- said when the wait began
	-- a trip to the quest that ended may still come back: it is known for the mode's own by what was saved, and let go
	if not waiting and saved and saved.quest and saved.key then
		current = { quest = saved.quest, key = saved.key, there = saved.there, stood = saved.stood, places = {},
			aimed = saved.x ~= nil }
	end
	-- the walking maps tell the caves from the hills over them, and every trip needs them: loaded now, at the switch or
	-- the loading screen, and not in the middle of a search
	Engine.LoadMaps()
	for _, event in ipairs(EVENTS) do pcall(events.RegisterEvent, events, event) end
	ticker = C_Timer.NewTicker(TICK, function() Guarded(Tick) end)
	Hook()
	Request()
end

-- /navi or an Alt-click on the marker: true when the trip was for a quest, which turns the mode off
function Quests.Cancel()
	if not (on and mine and Trip.Active() and Trip.Goal() == mine) then return false end
	Navi.Settings.Set("followQuests", false)
	print(OFF)
	return true
end

-- the player's own trip has ended
local function TakeUp()
	suspended, mine, own = nil, nil, nil
	resumeAt = GetTime() + RESUME
	if current then current.fresh, current.there = "asked", nil end
	Request(RESUME)
end

local ENDED = { arrived = true, failed = true }

local function Changed(s)
	if not on then return end
	local goal = s.goal
	if goal and goal.corpse then return end -- what waits behind the way to your body is heard of after it
	Adopt()
	if not goal then
		if suspended then
			TakeUp()
		elseif mine and not Trip.Active() then
			-- ended by something else, such as an error: not to be started straight again
			Block(mine)
			mine = nil
			Request(SAID_FOR)
		end
	elseif goal == mine then
		if s.state ~= "failed" and s.state ~= "planning" then last = nil end -- a way was found
		if s.state == "arrived" then
			mine = nil
			if current then current.there = true end
		elseif s.state == "failed" then
			Block(mine)
			mine = nil
			Request(SAID_FOR)
		end
	elseif ENDED[s.state] then
		TakeUp()
	else
		Suspend()
	end
end

Trip.OnChange(function(s) Guarded(Changed, s) end)

local function Deferred()
	local focus = Focus()
	TakeOver()
	if focus ~= lastFocus then Request() end
end

events:RegisterEvent("PLAYER_ENTERING_WORLD")
events:SetScript("OnEvent", function(_, event, quest)
	if event == "PLAYER_ENTERING_WORLD" then
		settleAt = GetTime() + SETTLE
		if on then Hook() end
		return Request(SETTLE)
	end
	if event == "QUEST_ACCEPTED" and Usable(quest) then
		accepted[quest], gone[quest] = GetTime(), nil
		Guarded(Undo)
	elseif event == "SUPER_TRACKING_CHANGED" then
		Guarded(Undo)
		-- Navi's own marker changes this too. It is read a frame later: the game may be tracking a quest it has not
		-- yet said was accepted.
		return C_Timer.After(0, function() Guarded(Deferred) end)
	elseif (event == "QUEST_TURNED_IN" or event == "QUEST_REMOVED") and Usable(quest) then
		Ended(quest)
		if beside and beside.key:match("^%d+") == tostring(quest) then beside = nil end
	end
	Request()
end)

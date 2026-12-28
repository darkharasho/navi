-- "Follow my quests" with a pretend Questie of the installed one's shapes.
jit.off() -- the game's Lua has no compiler, and the planning budget is timed
local h = dofile("tests/questclient.lua")
local case, is, at, run, follow, headed = h.case, h.is, h.at, h.run, h.follow, h.headed

-- Kobolds 200 yd north, wolves 500 yd south, the hand-ins to the west
local function world()
	return {
		quests = {
			{ id = 1, title = "Kobold Candles", level = 18, objectives = { { text = "Candle: 0/8" } } },
			{ id = 2, title = "Wolves", level = 18, objectives = { { text = "Wolf slain: 0/10" } } },
		},
		places = {
			[1] = { objectives = { { { at(200, 0) }, { at(260, 0) } } }, finisher = { "William", at(0, 400) } },
			[2] = { objectives = { { { at(-500, 0) } } }, finisher = { "Eagan", at(0, -400) } },
		},
	}
end

local function with(changes)
	local options = world()
	for k, v in pairs(changes or {}) do options[k] = v end
	h.start(options)
	return options
end

case("off by default: nothing is led anywhere, and nothing is said", function()
	with()
	run(12)
	is(h.Settings.Get("followQuests"), false)
	is(h.Trip.Active(), false)
	is(#h.notes, 0)
end)

case("on: a trip to the nearest spawn of the nearest objective, with its words for 5 seconds", function()
	with()
	follow()
	is(headed(), "200 0")
	is(#h.notes, 1)
	is(h.notes[1], "Kobold Candles / Candle: 0/8 [quest 5]")
	is(h.Navi.Prompt.look.title:GetText(), "Kobold Candles")
	is(h.Navi.Prompt.look.icon.atlas, "QuestNormal")
	run(6)
	is(h.Navi.Prompt.frame:IsShown(), false, "nothing standing while walking:")
	is(NaviCharDB.followQuests, true, "per character")
	is(NaviDB.settings and NaviDB.settings.followQuests, nil, "not for the account")
end)

case("only watched quests count; with none watched, all do", function()
	with({ watches = { 2 } })
	follow()
	is(headed(), "-500 0")
end)

case("Questie's tracker says what is watched when it is the tracker", function()
	with({ before = function()
		h.questie.global.db.profile.trackerEnabled = true
		h.questie.global.db.profile.autoTrackQuests = true
		h.questie.global.db.char.AutoUntrackedQuests = { [1] = true }
	end })
	follow()
	is(headed(), "-500 0")
end)

case("the game's focused quest is followed, whatever its level", function()
	local o = world()
	o.quests[2].level = 30
	o.before = function() h.client.quest = 2 end
	h.start(o)
	follow()
	is(headed(), "-500 0")
end)

case("Questie's focus comes before the nearest", function()
	with({ before = function() h.questie.global.db.char.TrackerFocus = 2 end })
	follow()
	is(headed(), "-500 0")
end)

case("left to itself it skips quests too high, dungeons, other continents and objectives with no place", function()
	local o = world()
	o.quests = {
		{ id = 1, title = "Too high", level = 23, objectives = { { text = "a" } } },
		{ id = 2, title = "Dungeon", level = 18, tag = 81, objectives = { { text = "b" } } },
		{ id = 3, title = "Across the sea", level = 18, objectives = { { text = "c" } } },
		{ id = 4, title = "Nowhere known", level = 18, objectives = { { text = "d" } } },
		{ id = 5, title = "Just right", level = 22, objectives = { { text = "e" } } },
	}
	o.places = {
		[1] = { objectives = { { { at(100, 0) } } } },
		[2] = { objectives = { { { at(110, 0) } } } },
		[3] = { objectives = { { { 6300, 500, 148 } } } },
		[5] = { objectives = { { { at(900, 0) } } } },
	}
	h.start(o)
	follow()
	is(headed(), "900 0")
	is(h.lastNote(), "Just right / e [quest 5]")
end)

case("another continent when there is nothing on this one", function()
	local o = world()
	o.quests = { o.quests[1] }
	o.places = { [1] = { objectives = { { { 6300, 500, 148 } } } } }
	h.start(o)
	follow()
	is(h.Trip.Goal() and h.Trip.Goal().map, 1)
end)

case("a spawn inside a dungeon leads to the way in", function()
	local o = world()
	o.quests = { o.quests[1] }
	h.start(o)
	h.questie.entries[1].Objectives[1].spawnList = { { Name = "Boss", Spawns = { [1581] = { { -1, -1 } } } } }
	follow()
	is(headed(), "0 300")
end)

case("it stays with its objective when another comes nearer, and follows a nearer spawn of its own", function()
	local o = world()
	o.places[1].objectives[1] = { { at(200, 0) }, { at(420, 0) } }
	h.start(o)
	follow()
	h.place(at(-320, 0))
	h.event()
	run(12)
	is(headed(), "200 0")
	-- far past the other end of the kobolds' camp
	h.place(at(470, 0))
	run(12)
	is(headed(), "420 0")
end)

case("focusing another quest switches, and unfocusing keeps it", function()
	with()
	follow()
	C_SuperTrack.SetSuperTrackedQuestID(2)
	run(2)
	is(headed(), "-500 0")
	is(h.lastNote(), "Wolves / Wolf slain: 0/10 [quest 5]")
	h.place(at(-480, 0)) -- at the wolves, where the game has the marker again
	run(2)
	is(h.client.quest, 2)
	C_SuperTrack.SetSuperTrackedQuestID(0)
	run(2)
	h.place(at(100, 0)) -- the kobolds are much nearer now
	run(12)
	is(headed(), "-500 0")
end)

case("unfocusing in Questie keeps it too", function()
	with()
	local q = h.questie.global
	follow()
	q.db.char.TrackerFocus = 2
	C_SuperTrack.SetSuperTrackedQuestID(2)
	run(3)
	is(headed(), "-500 0")
	q.db.char.TrackerFocus = nil
	run(3)
	h.place(at(100, 0))
	run(12)
	is(headed(), "-500 0")
end)

case("done: the next by itself; a finished quest leads to whom it is handed in", function()
	with()
	follow()
	local q = h.quest(1)
	q.ready = true
	h.finishObjective(1, 1)
	run(2)
	is(headed(), "0 400")
	is(h.lastNote(), "Kobold Candles / Turn in to William [turnin 5]")
	is(h.Navi.Prompt.look.icon.atlas, "QuestTurnin")
	h.remove(1)
	run(2)
	is(headed(), "-500 0")
end)

case("there: the line goes, stays away around the spawns, and comes back beyond them", function()
	with()
	follow()
	h.place(at(175, 0))
	run(2)
	is(h.Trip.Active(), false, "within 30 yd:")
	h.place(at(130, 0))
	run(3)
	is(h.Trip.Active(), false, "70 yd off:")
	h.place(at(100, 0))
	run(3)
	is(headed(), "200 0", "100 yd off:")
	is(#h.notes, 1, "the same objective is not announced again")
end)

case("there and done: on to the next", function()
	with()
	follow()
	h.place(at(200, 0))
	run(2)
	is(h.Trip.Active(), false)
	h.finishObjective(1, 1)
	run(2)
	is(headed(), "-500 0")
end)

case("already there when picked: no line, only the words", function()
	with({ before = function() h.place(at(190, 0)) end })
	follow()
	is(h.Trip.Active(), false)
	is(h.lastNote(), "Kobold Candles / Candle: 0/8 [quest 5]")
end)

case("the player's own trip wins, and arriving there takes the quests up again", function()
	with()
	follow()
	local x, y = at(0, 100)
	h.Trip.Start({ map = 0, x = x, y = y })
	run(12)
	h.event()
	run(2)
	is(headed(), "0 100")
	h.place(x, y)
	run(8)
	is(headed(), "200 0")
	is(#h.notes, 2, "said again, as the line comes back:")
	is(h.Settings.Get("followQuests"), true)
end)

case("a trip of the player's already under way is left alone when the mode is turned on", function()
	with()
	local x, y = at(0, 300)
	h.Trip.Start({ map = 0, x = x, y = y })
	follow()
	is(headed(), "0 300")
	h.Trip.Cancel()
	run(6)
	is(headed(), "200 0")
end)

case("/navi during a quest trip turns the mode off and says so once", function()
	with()
	follow()
	h.slash()
	run(12)
	is(h.Trip.Active(), false)
	is(h.Settings.Get("followQuests"), false)
	is(#h.printed, 1)
	is(h.printed[1], "Navi: no longer following your quests. Right-click its minimap button to start again.")
	h.event()
	run(5)
	is(h.Trip.Active(), false)
end)

case("turning it off takes the line away", function()
	with()
	follow()
	follow(false)
	is(h.Trip.Active(), false)
	is(C_Map.HasUserWaypoint(), false)
	is(NaviCharDB.quest, nil)
end)

case("nothing to do: said once, then quiet until there is something", function()
	with({ quests = {}, places = {} })
	follow()
	is(h.lastNote(), "No quest objectives nearby that I know the way to [quest 5]")
	h.event()
	run(30)
	is(#h.notes, 1)
	h.client.quests[1] = { id = 1, title = "Late", level = 18, objectives = { { text = "x", finished = false } },
		pin = { h.ELWYNN, at(300, 0) } }
	h.event("QUEST_ACCEPTED", 1)
	run(2)
	is(headed(), "300 0")
end)

case("after a reload it resumes the same objective, without saying it again", function()
	with()
	follow()
	h.place(at(-400, 0)) -- the wolves are now nearer
	run(1)
	local disk = h.disk()
	with({ saved = disk, before = function() h.place(at(-400, 0)) end })
	run(12)
	is(headed(), "200 0")
	is(#h.notes, 0)
	h.slash()
	is(h.Settings.Get("followQuests"), false, "the resumed trip is still a quest trip:")
end)

case("after a reload while there, the line stays away", function()
	with()
	follow()
	h.place(at(180, 0))
	run(2)
	h.place(at(150, 0))
	run(2)
	with({ saved = h.disk(), before = function() h.place(at(150, 0)) end })
	run(12)
	is(h.Trip.Active(), false)
	h.place(at(100, 0))
	run(3)
	is(headed(), "200 0")
end)

case("after a reload the player's own trip comes back and is not replaced", function()
	with()
	follow()
	local x, y = at(0, 100)
	h.Trip.Start({ map = 0, x = x, y = y })
	run(2)
	with({ saved = h.disk() })
	run(12)
	is(headed(), "0 100")
end)

case("in combat no new target is taken until the fight is over", function()
	with()
	follow()
	h.client.combat = true
	h.finishObjective(1, 1)
	run(3)
	is(headed(), "200 0")
	h.client.combat = false
	h.event("PLAYER_REGEN_ENABLED")
	run(2)
	is(headed(), "-500 0")
end)

case("dead: nothing is changed", function()
	with()
	follow()
	local dead = UnitIsDeadOrGhost
	UnitIsDeadOrGhost = function() return true end
	h.place(at(-490, 0))
	h.event()
	run(15)
	is(h.Trip.Goal() and math.floor(h.Trip.Goal().x - h.HOME[1] + 0.5), 200)
	UnitIsDeadOrGhost = dead
	run(3)
	is(headed(), "200 0")
end)

---------------------------------------------------------------- the player's own quest focus
case("the focused quest is as it was once the mode is off", function()
	with({ before = function() h.client.quest = 2 end })
	follow()
	run(3)
	is(h.client.quest, 0, "Navi's marker leads:")
	is(C_SuperTrack.IsSuperTrackingUserWaypoint(), true)
	follow(false)
	is(h.client.quest, 2)
end)

case("a quest focused while the line is drawn is taken up, the marker taken back, and given back after", function()
	with()
	follow()
	run(5)
	local changes = 0
	local watch = CreateFrame("Frame")
	watch:RegisterEvent("SUPER_TRACKING_CHANGED")
	watch:SetScript("OnEvent", function() changes = changes + 1 end)
	C_SuperTrack.SetSuperTrackedQuestID(2)
	run(10)
	is(headed(), "-500 0")
	is(h.client.quest, 0)
	assert(changes < 30, "super tracking changed " .. changes .. " times")
	h.slash()
	run(1)
	is(h.client.quest, 2)
end)

case("Questie following the game's super tracking: its focus is kept in mind, and there is no tug of war", function()
	with()
	local q = h.questie.global
	q.db.profile.trackerFollowSuperTracking = true
	local sets = 0
	local watch = CreateFrame("Frame")
	watch:RegisterEvent("SUPER_TRACKING_CHANGED")
	watch:SetScript("OnEvent", function()
		sets = sets + 1
		local id = C_SuperTrack.GetSuperTrackedQuestID()
		q.db.char.TrackerFocus = id ~= 0 and id or nil
	end)
	C_SuperTrack.SetSuperTrackedQuestID(2)
	follow()
	run(20)
	is(headed(), "-500 0")
	assert(sets < 40, "super tracking changed " .. sets .. " times")
	follow(false)
	is(h.client.quest, 2)
	is(q.db.char.TrackerFocus, 2)
end)

case("a focus let go in Questie is not given back", function()
	with()
	local q = h.questie.global
	q.db.char.TrackerFocus = 2
	C_SuperTrack.SetSuperTrackedQuestID(2)
	follow()
	run(3)
	q.db.char.TrackerFocus = nil
	run(3)
	follow(false)
	is(h.client.quest, 0)
end)

---------------------------------------------------------------- the most recent choice
case("a focus made in the game beats Questie's older one, and the other way round", function()
	with()
	local q = h.questie.global
	q.db.char.TrackerFocus = 1
	C_SuperTrack.SetSuperTrackedQuestID(1)
	follow()
	is(headed(), "200 0")
	C_SuperTrack.SetSuperTrackedQuestID(2) -- on the map: Questie's focus stays where it was
	run(10)
	is(headed(), "-500 0")
	q.db.char.TrackerFocus = nil
	run(2)
	q.db.char.TrackerFocus = 1
	C_SuperTrack.SetSuperTrackedQuestID(1)
	run(3)
	is(headed(), "200 0")
end)

---------------------------------------------------------------- what the game tracks by itself
local function raid()
	return { id = 3, title = "Raid", level = 40, tag = 62, objectives = { { text = "Boss: 0/1" } },
		pin = { h.ELWYNN, at(0, 900) } }
end

-- as Blizzard_QuestSuperTracking does when nothing is super tracked, ahead of any addon's handler
local function accept(quest, order)
	table.insert(h.client.quests, quest)
	if order == "event first" then h.event("QUEST_ACCEPTED", quest.id) end
	if not C_SuperTrack.GetHighestPrioritySuperTrackingType() then C_SuperTrack.SetSuperTrackedQuestID(quest.id) end
	if order ~= "event first" then h.event("QUEST_ACCEPTED", quest.id) end
	h.event()
end

local function atTheKobolds()
	with()
	follow()
	h.place(at(190, 0))
	run(3)
	is(h.Trip.Active(), false)
end

for _, order in ipairs({ "tracked first", "event first" }) do
	case("a quest the game tracks on accepting it is no choice (" .. order .. ")", function()
		atTheKobolds()
		accept(raid(), order)
		run(5)
		is(h.client.quest, 0, "what the game did by itself is undone:")
		is(h.Trip.Active(), false)
		is(#h.notes, 1)
		h.finishObjective(1, 1)
		run(2)
		is(headed(), "-500 0", "not the raid:")
		follow(false)
		follow()
		is(headed(), "-500 0", "nor after turning it off and on:")
	end)
end

case("the accepted quest, chosen by the player later, is followed", function()
	atTheKobolds()
	accept(raid())
	run(5)
	C_SuperTrack.SetSuperTrackedQuestID(3) -- its pin on the map, clicked
	run(3)
	is(headed(), "0 900")
end)

case("nor when Questie follows the game's super tracking", function()
	atTheKobolds()
	local q = h.questie.global
	q.db.profile.trackerFollowSuperTracking = true
	local watch = CreateFrame("Frame")
	watch:RegisterEvent("SUPER_TRACKING_CHANGED")
	watch:SetScript("OnEvent", function()
		local id = C_SuperTrack.GetSuperTrackedQuestID()
		q.db.char.TrackerFocus = id ~= 0 and id or nil
	end)
	accept(raid())
	run(5)
	is(h.Trip.Active(), false)
	is(#h.notes, 1)
end)

case("the focus ends when its quest is handed in, the last one too", function()
	local o = world()
	o.quests = { o.quests[1] }
	o.quests[1].ready = true
	o.before = function() h.client.quest = 1 end
	h.start(o)
	follow()
	h.remove(1)
	h.event("QUEST_TURNED_IN", 1)
	run(3)
	follow(false)
	is(h.client.quest, 0)
end)

---------------------------------------------------------------- places beside the objectives
local function stone(real)
	local o = world()
	o.quests = { o.quests[1] }
	o.places[1] = { objectives = { { { at(600, 0) } } }, special = { { words = "Use the stone", spots = { { at(0, 150) } } } } }
	return o
end

case("a place beside the objectives is done once visited: the line never goes back", function()
	h.start(stone())
	follow()
	is(headed(), "0 150")
	h.place(at(0, 140))
	run(3)
	is(headed(), "600 0", "on to the candles:")
	h.place(at(400, 0))
	run(12)
	is(headed(), "600 0")
	h.place(at(590, 0))
	run(12)
	is(h.Trip.Active(), false, "among the candles:")
	h.event()
	run(12)
	is(h.Trip.Active(), false)
end)

case("progress on an objective shows the place beside it is past", function()
	local o = stone()
	o.quests[1].objectives[1] = { text = "Candle: 3/8", have = 3, need = 8 }
	h.start(o)
	follow()
	is(headed(), "600 0")
end)

case("with every objective done and the quest not ready, the place is wanted again", function()
	h.start(stone())
	follow()
	h.place(at(0, 140))
	run(3)
	h.finishObjective(1, 1)
	h.place(at(590, 0))
	run(3)
	is(headed(), "0 150")
end)

---------------------------------------------------------------- no way there
local function failing(o, fails)
	h.start(o)
	local tried = {}
	local go = h.Navi.Engine.Go
	h.Navi.Engine.Go = function(point)
		local north = math.floor(point.x - h.HOME[1] + 0.5)
		tried[#tried + 1] = north
		if fails(north) then error("no way") end
		return go(point)
	end
	return tried
end

local function quietly(fn)
	local handler = geterrorhandler
	geterrorhandler = function() return function() end end
	fn()
	geterrorhandler = handler
end

case("no way to one spawn: the next one is tried", function()
	local o = world()
	o.places[1].objectives[1] = { { at(200, 0) }, { at(260, 0) } }
	local tried = failing(o, function(north) return north == 200 end)
	quietly(function()
		follow()
		run(20)
	end)
	is(table.concat(tried, " "), "200 260")
	is(headed(), "260 0")
end)

case("after three other spawns the objective is skipped", function()
	local o = world()
	o.places[1].objectives[1] = {}
	for i = 1, 8 do o.places[1].objectives[1][i] = { at(100 + i * 40, 0) } end
	local tried = failing(o, function(north) return north > 0 end)
	quietly(function()
		follow()
		run(60)
	end)
	is(table.concat(tried, " "), "140 180 220 260 -500")
	is(headed(), "-500 0")
end)

case("no way to a spawn across the sea: the next one there is tried", function()
	local o = world()
	o.quests = { o.quests[1] }
	o.places = { [1] = { objectives = { { { 6300, 500, 148 }, { 6600, 500, 148 } } } } }
	h.start(o)
	local tried = {}
	local go = h.Navi.Engine.Go
	h.Navi.Engine.Go = function(point)
		tried[#tried + 1] = math.floor(point.x + 0.5)
		if #tried == 1 then error("no way") end
		return go(point)
	end
	quietly(function()
		follow()
		run(20)
	end)
	is(table.concat(tried, " "), "6300 6600")
	is(#h.errors(), 1, "only the engine's own:")
end)

---------------------------------------------------------------- Questie
case("places beside the game's objectives are offered too", function()
	local o = world()
	o.quests = { o.quests[1] }
	o.places[1].special = { { words = "Use the stone", spots = { { at(0, 150) } } } }
	h.start(o)
	follow()
	is(headed(), "0 150")
	is(h.lastNote(), "Kobold Candles / Use the stone [quest 5]")
end)

case("Questie not yet ready is waited for, then read", function()
	with({ notReady = true })
	follow()
	run(5)
	is(h.Trip.Active(), false)
	h.questie.ready()
	run(2)
	is(headed(), "200 0")
end)

case("Questie never ready: the game's own pins after a while", function()
	local o = world()
	o.notReady = true
	o.quests[1].pin = { h.ELWYNN, at(250, 0) }
	h.start(o)
	follow()
	run(20)
	is(headed(), "250 0")
end)

case("Questie's updates are listened to", function()
	with()
	follow()
	assert(h.questie.updates[1], "not registered")
end)

local broken = {
	["no quests at all"] = function(q) q.modules.ActiveQuests.GetAll = function() return 5 end end,
	["objectives that are not a table"] = function(q) q.entries[1].Objectives = 5 end,
	["a spawn list that is not a table"] = function(q) q.entries[1].Objectives[1].spawnList = "x" end,
	["a spawn list with no spawns"] = function(q) q.entries[1].Objectives[1].spawnList = { {} } end,
	["spawns that are numbers"] = function(q) q.entries[1].Objectives[1].spawnList = { { Spawns = { [12] = 5 } } } end,
	["spawns of strings"] = function(q) q.entries[1].Objectives[1].spawnList = { { Spawns = { [12] = { "a", {} } } } } end,
	["a zone lookup that errors"] = function(q) q.modules.ZoneDB.GetUiMapIdByAreaId = function() error("boom") end end,
	["a loader that errors"] = function() QuestieLoader.ImportModule = function() error("boom") end end,
}
for name, damage in pairs(broken) do
	case("Questie broken (" .. name .. "): the game's pins, noted once, no error", function()
		local o = world()
		o.quests = { o.quests[1] }
		o.quests[1].pin = { h.ELWYNN, at(250, 0) }
		h.start(o)
		damage(h.questie)
		follow()
		h.event()
		run(12)
		is(headed(), "250 0")
		local noted = 0
		for _, line in ipairs(h.errors()) do
			if line:find("^questie:") then noted = noted + 1 end
			assert(not line:find("^quests:"), line)
		end
		assert(noted <= 1, "noted " .. noted .. " times")
	end)
end

case("an older Questie's quest log on QuestiePlayer is read too", function()
	with()
	local entries = h.questie.entries
	h.questie.modules.ActiveQuests = nil
	h.questie.modules.QuestiePlayer = { currentQuestlog = entries }
	follow()
	is(headed(), "200 0")
end)

---------------------------------------------------------------- cost
case("a burst of quest events makes one search", function()
	with()
	follow()
	run(2)
	h.client.reads = 0
	for _ = 1, 50 do h.event() end
	run(2)
	is(h.client.reads, 3, "one read of the three entries:")
end)

case("the trip is started outside the search, which the engine would take for its own planning", function()
	with()
	local start, inside = h.Trip.Start, nil
	h.Trip.Start = function(point)
		local thread, main = coroutine.running()
		inside = thread ~= nil and not main
		return start(point)
	end
	follow()
	is(inside, false)
end)

-- what the mode itself takes, without the trip it starts, which is the engine's
case("12000 spawns: no frame of the search, and no look once a second, takes 1 ms", function()
	local o = world()
	local spots = {}
	for i = 1, 12000 do spots[i] = { at(200 + i % 97 * 3, i % 89 * 3) } end
	o.places[1].objectives[1] = spots
	h.start(o)
	local inTrip, look = 0, 0
	local function Timed(name)
		local real = h.Trip[name]
		h.Trip[name] = function(...)
			local began = debugprofilestop()
			real(...)
			inTrip = inTrip + debugprofilestop() - began
		end
	end
	Timed("Start")
	Timed("Cancel")
	local ticker = C_Timer.NewTicker
	C_Timer.NewTicker = function(seconds, fn)
		return ticker(seconds, function(self)
			local began = debugprofilestop()
			inTrip = 0
			fn(self)
			look = math.max(look, debugprofilestop() - began - inTrip)
		end)
	end
	collectgarbage()
	h.Settings.Set("followQuests", true)
	C_Timer.NewTicker = ticker
	local frames, worst = 0, 0
	repeat
		inTrip = 0
		h.client.step(1)
		frames, worst = frames + 1, math.max(worst, h.client.frameMs - inTrip)
	until h.Trip.Active() or frames > 600
	assert(h.Trip.Active(), "no trip")
	h.run(8)
	print(("     %d frames of search, the longest %.2f ms; the longest look %.2f ms"):format(frames, worst, look))
	assert(worst < 1, "a frame took " .. worst)
	assert(look < 1, "a look took " .. look)
end)

h.finish()

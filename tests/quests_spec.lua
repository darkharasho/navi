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

case("a flight point or the like tracked on the map is no focused quest, and is tracked again afterwards", function()
	for _, pins in ipairs({ "replaced", "kept" }) do
		for _, before in ipairs({ true, false }) do
			h.start(world())
			local client = h.client
			client.pins = pins
			-- the ID is that of a quest in the log
			local function track() C_SuperTrack.SetSuperTrackedMapPin(Enum.SuperTrackingMapPinType.TaxiNode, 2) end
			local headed
			if before then track() end
			follow()
			if not before then
				headed = h.headed()
				track()
			end
			run(8)
			is(h.Camera.Focus(), nil, pins)
			assert(h.headed(), "no trip")
			if headed then is(h.headed(), headed, pins) end
			headed = h.headed()
			is(h.Camera.status, "ok", pins)
			local trackings = client.trackings
			run(5)
			is(client.trackings, trackings, "tugging at it:")
			follow(false)
			is(client.mapPin and client.mapPin[2], 2, pins .. ", afterwards:")
			-- without it the choice is the same
			client.mapPin = nil
			follow()
			is(h.headed(), headed)
		end
	end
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

case("focusing another quest switches, and unfocusing takes the line away", function()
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
	h.place(at(100, 0))
	run(12)
	is(h.Trip.Active(), false)
end)

case("so does unfocusing in Questie", function()
	with()
	local q = h.questie.global
	follow()
	q.db.char.TrackerFocus = 2
	C_SuperTrack.SetSuperTrackedQuestID(2)
	run(3)
	is(headed(), "-500 0")
	q.db.char.TrackerFocus = nil
	run(3)
	is(h.Trip.Active(), false)
	h.place(at(100, 0))
	run(12)
	is(h.Trip.Active(), false)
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

-- one objective spread over spawns 85 yd to every side of a middle that has none
local function spread(places, setup)
	local o = world()
	o.quests, o.watches = { o.quests[1] }, { 1 }
	o.places = { [1] = { objectives = { places } } }
	o.before = setup
	h.start(o)
	follow()
end
local RING = { { at(415, 0) }, { at(500, 85) }, { at(500, -85) }, { at(585, 0) } }

case("in a large area the line is gone between its spawns too, and back outside", function()
	spread(RING)
	assert(h.Trip.Active(), "no line on the way there")
	h.place(at(500, 0))
	run(3)
	is(h.Trip.Active(), false, "85 yd from every spawn, among them:")
	h.place(at(460, 45))
	run(3)
	is(h.Trip.Active(), false, "at the edge of them:")
	h.place(at(285, 0))
	run(3)
	is(h.Trip.Active(), true, "130 yd outside:")
end)

case("to and fro over the edge of the game's area: no line until it is left", function()
	local edge = 300
	spread(RING, function() C_Minimap.IsInsideQuestBlob = function()
		return h.client.player.x >= h.at(edge, 0)
	end end)
	h.place(at(edge + 1, 0))
	run(3)
	for i = 1, 10 do
		h.place(at(edge + (i % 2 == 0 and 1 or -1), 0))
		run(2)
		is(h.Trip.Active(), false, "step " .. i .. ":")
	end
	h.place(at(edge - 40, 0))
	run(3)
	is(h.Trip.Active(), true, "40 yd out:")
end)

case("a quest known only by the game's pin: no line anywhere in the game's area for it", function()
	local inside = false
	local o = world()
	o.quests = { { id = 1, title = "Kobold Candles", level = 5, objectives = { { text = "Candle: 0/8" } },
		pin = { h.ELWYNN, at(500, 0) } } }
	o.places, o.watches = {}, { 1 }
	o.before = function() C_Minimap.IsInsideQuestBlob = function() return inside end end
	h.start(o)
	follow()
	assert(h.Trip.Active(), "no line on the way there")
	h.place(at(300, 0))
	inside = true
	run(3)
	is(h.Trip.Active(), false, "in it, 200 yd from the pin:")
	inside = false
	h.place(at(200, 0))
	run(3)
	is(h.Trip.Active(), true, "out of it:")
end)

case("the game's own area for the quest counts, but not far from this objective's spawns nor for a single one", function()
	local function inside() C_Minimap.IsInsideQuestBlob = function(id) return id == 1 end end
	spread(RING, inside)
	h.place(at(300, 0))
	run(3)
	is(h.Trip.Active(), false, "in the area, 115 yd off:")
	h.place(at(200, 0))
	run(3)
	is(h.Trip.Active(), true, "215 yd off, by another objective of it:")
	spread({ { at(500, 0) } }, inside)
	h.place(at(400, 0))
	run(3)
	is(h.Trip.Active(), true, "one spawn, 100 yd off:")
	spread(RING, function() C_Minimap.IsInsideQuestBlob = function() return h.client.hidden() end end)
	h.place(at(300, 0))
	run(3)
	is(h.Trip.Active(), true, "the game does not say:")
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
	with({ quests = { { id = 2, title = "Nowhere", level = 18, objectives = { { text = "n" } } } }, places = {} })
	follow()
	is(h.lastNote(), "No quest objectives nearby that I know the way to [quest 5]")
	h.event()
	run(30)
	is(#h.notes, 1)
	h.client.quests[1] = { id = 1, title = "Late", level = 18, objectives = { { text = "x", finished = false } },
		pin = { h.ELWYNN, at(300, 0) } }
	h.client.watches = { 2, 1 }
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
	table.insert(h.client.watches, quest.id)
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

case("at a place beside the objectives the line goes; on leaving it is done, and never gone back to", function()
	h.start(stone())
	follow()
	is(headed(), "0 150")
	h.place(at(0, 125)) -- 25 yards short of the stone
	run(12)
	is(h.Trip.Active(), false, "there, as at any objective:")
	is(#h.notes, 1)
	h.place(at(0, 220)) -- still around it
	run(12)
	is(h.Trip.Active(), false)
	h.place(at(400, 0))
	run(3)
	is(headed(), "600 0", "left: on to the candles:")
	h.place(at(590, 0))
	run(3)
	h.place(at(0, 300))
	run(12)
	is(headed(), "600 0")
end)

case("progress made at the place moves on at once", function()
	h.start(stone())
	follow()
	h.place(at(0, 140))
	run(3)
	h.quest(1).objectives[1] = { text = "Candle: 1/8", have = 1, need = 8 }
	h.event()
	run(3)
	is(headed(), "600 0")
end)

case("a place left while another quest is followed is done too", function()
	local o = stone()
	o.quests[2] = world().quests[2]
	o.places[2] = world().places[2]
	h.start(o)
	follow()
	h.place(at(0, 140))
	run(3)
	C_SuperTrack.SetSuperTrackedQuestID(2)
	run(3)
	h.place(at(-400, 0))
	run(3)
	C_SuperTrack.SetSuperTrackedQuestID(1)
	run(3)
	is(headed(), "600 0")
end)

case("a place for a required item is not done with by a visit or by progress while the item is missing", function()
	local o = stone()
	o.places[1].special[1] = { words = "Flint", type = "item", item = 777, spots = { { at(0, 150) } } }
	o.quests[1].objectives[1] = { text = "Candle: 3/8", have = 3, need = 8 }
	h.start(o)
	local held = 0
	C_Item.GetItemCount = function(id) return id == 777 and held or 0 end
	follow()
	is(headed(), "0 150")
	h.place(at(0, 125))
	run(12)
	is(h.Trip.Active(), false)
	h.place(at(400, 0))
	run(12)
	is(headed(), "0 150", "back for it:")
	held = 1
	h.event("BAG_UPDATE_DELAYED")
	run(3)
	is(headed(), "600 0")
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

-- no objective of it has a place of its own: the special places are all there is
local function onlySpecial(spots)
	local o = stone()
	o.places[1] = { objectives = {}, special = {} }
	for i, spot in ipairs(spots or { { at(0, 150) } }) do o.places[1].special[i] = { words = "Fish " .. i, spots = { spot } } end
	return o
end

case("the only place of a quest stays offered with progress made", function()
	local o = onlySpecial()
	o.quests[1].objectives[1] = { text = "Fish: 2/6", have = 2, need = 6 }
	h.start(o)
	follow()
	is(headed(), "0 150")
end)

case("and a visit does not end it", function()
	h.start(onlySpecial())
	follow()
	h.place(at(0, 140))
	run(3)
	is(h.Trip.Active(), false)
	h.place(at(400, 0))
	run(3)
	is(headed(), "0 150")
	local starts, start = 0, h.Trip.Start
	h.Trip.Start = function(point)
		starts = starts + 1
		return start(point)
	end
	for _ = 1, 4 do -- searched again as the player walks
		h.place(at(400, 30))
		run(12)
		h.place(at(400, 0))
		run(12)
	end
	is(starts, 0, "the trip is kept:")
end)

case("several such places are gone through in turn", function()
	h.start(onlySpecial({ { at(0, 150) }, { at(0, 700) } }))
	follow()
	h.place(at(0, 140))
	run(3)
	h.place(at(0, 300))
	run(3)
	is(headed(), "0 700")
	h.place(at(0, 690))
	run(3)
	h.place(at(0, 500))
	run(3)
	assert(headed(), "no line once both are visited")
end)

case("another quest with something to do comes before going back", function()
	local o = onlySpecial()
	o.quests[2], o.places[2] = world().quests[2], world().places[2]
	h.start(o)
	follow()
	h.place(at(0, 140))
	run(3)
	h.place(at(0, 300))
	run(3)
	is(headed(), "-500 0")
end)

for _, focused in ipairs({ true, false }) do
	for _, off in ipairs({ 0, 55 }) do
		case(("kills counted %d yd from the spawn, %s: no line"):format(off, focused and "focused" or "not focused"),
			function()
				local o = world()
				o.quests[1].objectives[1] = { text = "Candle: 0/8", have = 0, need = 8 }
				o.quests[3] = { id = 3, title = "Near", level = 18, objectives = { { text = "n" } } }
				o.places = { [1] = { objectives = { { { at(200, 0) } } } }, [2] = o.places[2],
					[3] = { objectives = { { { at(200, 90) } } } } }
				o.watches = { 1 }
				h.start(o)
				follow()
				if focused then C_SuperTrack.SetSuperTrackedQuestID(1) end
				h.place(at(200, 0))
				run(3)
				h.client.watches = { 1, 2, 3 }
				h.event("QUEST_WATCH_LIST_CHANGED")
				h.place(at(200 + off, 0))
				run(3)
				local notes = #h.notes
				for count = 1, 7 do
					h.quest(1).objectives[1] = { text = "Candle: " .. count .. "/8", have = count, need = 8 }
					h.event()
					run(20)
					is(h.Trip.Active(), false, count .. " killed:")
				end
				is(#h.notes, notes, "words:")
			end)
	end
end

---------------------------------------------------------------- a quest selected during the player's own trip
-- the installed Questie's focus button (12.23): it unfocuses the old one, then sets its focus and the super tracking
local function button(id)
	local c = h.questie.global.db.char
	local function unfocus()
		local f = c.TrackerFocus
		if not f then return end
		c.TrackerFocus = nil
		if C_SuperTrack.GetSuperTrackedQuestID() == f then C_SuperTrack.SetSuperTrackedQuestID(0) end
	end
	if c.TrackerFocus == id then
		unfocus()
	else
		unfocus()
		c.TrackerFocus = id
		if C_SuperTrack.GetSuperTrackedQuestID() ~= id then C_SuperTrack.SetSuperTrackedQuestID(id) end
	end
	run(2)
end

local function game(id)
	C_SuperTrack.SetSuperTrackedQuestID(id)
	run(2)
end

local function ownTrip(yards)
	h.Trip.Start({ map = 0, x = h.HOME[1], y = h.HOME[2] + (yards or 300) })
	run(3)
	is(headed(), "0 " .. (yards or 300))
end

local ways = { ["in the game"] = game, ["in Questie"] = function(id)
	h.questie.global.db.char.TrackerFocus = id
	run(2)
end, ["with Questie's button"] = button }

for name, select in pairs(ways) do
	case("a quest selected " .. name .. " ends the player's own trip at once, and is announced", function()
		with()
		follow()
		ownTrip()
		local notes = #h.notes
		select(2)
		is(headed(), "-500 0")
		is(h.lastNote(), "Wolves / Wolf slain: 0/10 [quest 5]")
		is(#h.notes, notes + 1)
	end)
end

case("the same quest selected again, off and on, counts", function()
	for _, select in ipairs({ button, function(id) game(0) game(id) end }) do
		with()
		follow()
		select(1)
		ownTrip()
		if select == button then button(1) end
		select(1)
		is(headed(), "200 0")
	end
end)

case("selected on after nothing counts, the one already followed too", function()
	with()
	follow()
	is(headed(), "200 0")
	ownTrip()
	game(1)
	is(headed(), "200 0")
end)

case("a quest the camera keeps, selected again in the game, is selected", function()
	with({ before = function()
		h.questie.global.db.char.TrackerFocus = 1
		h.client.quest = 2
	end })
	follow()
	is(headed(), "200 0", "Questie's at login:")
	game(2)
	is(headed(), "-500 0")
	game(1)
	game(2)
	ownTrip()
	game(2)
	is(headed(), "-500 0", "and during an own trip:")
end)

case("an own trip started after selecting a quest still wins", function()
	with()
	follow()
	button(2)
	ownTrip()
	run(20)
	is(headed(), "0 300")
	h.Trip.Start({ map = 0, x = h.HOME[1], y = h.HOME[2] + 400 })
	run(10)
	is(headed(), "0 400")
end)

case("focus let go or gone does not end the own trip", function()
	for _, how in ipairs({ "unfocused", "handed in", "abandoned" }) do
		local o = world()
		o.before = function()
			h.questie.global.db.char.TrackerFocus = 1
			h.client.quest = 2
		end
		h.start(o)
		follow()
		game(0)
		game(2)
		ownTrip()
		if how == "unfocused" then
			game(0)
		else
			h.remove(2)
			if how == "handed in" then h.event("QUEST_TURNED_IN", 2) end
		end
		run(10)
		is(headed(), "0 300", how .. ":")
	end
end)

case("a quest accepted and tracked by the game does not end the own trip", function()
	for _, order in ipairs({ "tracked first", "event first" }) do
		with()
		follow()
		ownTrip()
		accept(raid(), order)
		if not h.client.quest or h.client.quest == 0 then C_SuperTrack.SetSuperTrackedQuestID(0) end
		run(5)
		is(headed(), "0 300", order .. ":")
	end
end)

case("accepted with no line up, then tracked by the game itself: the own trip stays", function()
	with()
	ownTrip()
	follow()
	h.client.tracked = false
	accept(raid())
	run(5)
	is(headed(), "0 300")
end)

case("tracking or watching a quest does not end the own trip", function()
	with({ watches = { 1 } })
	follow()
	ownTrip()
	h.client.watches = { 1, 2 }
	h.event("QUEST_WATCH_LIST_CHANGED")
	run(5)
	is(headed(), "0 300")
end)

case("focus restored after a reload, by the game, the kept waypoint or Questie late: the own trip comes back", function()
	for _, how in ipairs({ "game", "kept", "Questie late" }) do
		local o = with()
		follow()
		if how == "game" then game(2) elseif how == "kept" then game(2) else button(2) end
		ownTrip()
		local options = world()
		options.saved, options.notReady = h.disk(), how == "Questie late"
		if how ~= "kept" then
			options.before = function()
				if how == "game" then h.client.quest = 2 else h.questie.global.db.char.TrackerFocus = 2 end
			end
		end
		h.start(options)
		run(6)
		if how == "Questie late" then h.questie.ready() end
		run(10)
		is(headed(), "0 300", how .. ":")
		is(NaviCharDB.followQuests, true)
	end
end)

case("in combat the choice is kept and followed after the fight", function()
	with()
	follow()
	ownTrip()
	h.client.combat = true
	game(2)
	run(5)
	h.client.combat = false
	h.event("PLAYER_REGEN_ENABLED")
	run(3)
	is(headed(), "-500 0")
end)

case("while the way to your body leads, the quest waits, and is taken up after it", function()
	with()
	follow()
	ownTrip()
	h.client.die()
	h.client.release(at(0, 100))
	run(3)
	game(2)
	run(3)
	is(h.Trip.Snapshot().goal.corpse, true)
	is(h.Trip.Active(), false, "their own trip ends at once:")
	h.client.revive()
	run(5)
	is(headed(), "-500 0")
end)

-- a reload during an own trip, with a quest focused in Questie
local function reloaded(tracked, notReady)
	with()
	follow()
	button(2)
	ownTrip()
	local options = world()
	options.saved, options.notReady = h.disk(), notReady
	options.before = function()
		h.questie.global.db.char.TrackerFocus = 2
		h.client.quest = tracked
	end
	h.start(options)
	if notReady then h.questie.ready() end
end

case("Questie restoring its saved focus after a reload, early or late, keeps the own trip", function()
	for _, after in ipairs({ 0.5, 4, 18, 50 }) do
		for _, tracked in ipairs({ 0, 1 }) do
			for _, notReady in ipairs({ false, true }) do
				reloaded(tracked, notReady)
				run(after)
				is(h.questie.restore(true), true)
				run(10)
				local what = ("after %s s, game on %d%s:"):format(after, tracked, notReady and ", not ready" or "")
				is(headed(), "0 300", what)
			end
		end
	end
end)

case("a restore that changes the game's quest, heard twice, keeps the own trip", function()
	for _, after in ipairs({ 0.5, 4.5, 18, 50 }) do
		for _, ready in ipairs({ "from the start", "before the restore", "after the restore" }) do
			with()
			follow()
			button(2)
			game(1)
			ownTrip()
			local options = world()
			options.saved, options.notReady = h.disk(), ready ~= "from the start"
			options.before = function()
				h.questie.global.db.char.TrackerFocus = 2
				h.client.quest = 1
			end
			h.start(options)
			if ready == "before the restore" then h.questie.ready() end
			run(after)
			is(h.questie.restore(true), true)
			run(2)
			if ready == "after the restore" then h.questie.ready() end
			run(10)
			local what = ("after %s s, ready %s:"):format(after, ready)
			is(headed(), "0 300", what)
			game(1)
			is(headed(), "200 0", what .. " selected then:")
		end
	end
end)

case("once the restore has been heard, selecting Questie's saved quest counts again", function()
	reloaded(0)
	run(4)
	h.questie.restore(true)
	run(5)
	game(0)
	game(2)
	is(headed(), "-500 0")
end)

case("Questie's button on its saved quest is heard before any restore", function()
	reloaded(0)
	run(4)
	button(2) -- off
	is(headed(), "0 300")
	button(2)
	is(headed(), "-500 0")
end)

case("a quest given back by the game while loading does not end the own trip", function()
	with()
	follow()
	ownTrip()
	h.client.fire("PLAYER_ENTERING_WORLD")
	game(2)
	run(5)
	is(headed(), "0 300")
	game(0)
	game(2)
	is(headed(), "-500 0", "selected after loading:")
end)

case("Questie following super tracking: dying and rising does not end the own trip", function()
	with({ follows = true, before = function() h.client.quest = 2 end })
	follow()
	ownTrip()
	h.client.die()
	run(3)
	h.client.release(at(0, 100))
	run(5)
	h.client.revive()
	run(10)
	is(headed(), "0 300")
	game(1)
	is(headed(), "200 0", "a quest selected then:")
end)

case("a super tracked quest that cannot be read for a moment is not selected anew", function()
	with()
	follow()
	game(2)
	ownTrip()
	h.client.secret("quest")
	run(3)
	h.client.secret(false)
	run(5)
	is(headed(), "0 300")
end)

case("a session with Questie's button: focus, own trip, focus again, and so on", function()
	with()
	follow()
	button(2)
	is(headed(), "-500 0")
	ownTrip()
	button(1)
	is(headed(), "200 0")
	ownTrip(350)
	button(1) -- off: nothing selected
	is(headed(), "0 350")
	button(1)
	is(headed(), "200 0")
	ownTrip()
	button(2)
	is(headed(), "-500 0")
	follow(false)
	is(h.client.quest, 2, "and it is the game's again:")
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

-- Routes that fail where `bad` says so, by where the player stands or by the spot (yards north and west of home).
-- Returns what was tried, and how often "I can't find a way there" was put up.
local function routes(o, bad)
	h.start(o)
	local tried, said = {}, { n = 0 }
	local go = h.Navi.Engine.Go
	h.Navi.Engine.Go = function(point)
		local north, west = math.floor(point.x - h.HOME[1] + 0.5), math.floor(point.y - h.HOME[2] + 0.5)
		tried[#tried + 1] = north .. " " .. west
		if bad(h.client.player.x - h.HOME[1], h.client.player.y - h.HOME[2], north, west) then error("no way") end
		return go(point)
	end
	h.Trip.OnChange(function(state)
		if state.text == "I can't find a way there" then said.n = said.n + 1 end
	end)
	return tried, said
end

case("after three other spawns, tried as the player moves, the objective is skipped", function()
	local o = world()
	o.places[1].objectives[1] = {}
	for i = 1, 8 do o.places[1].objectives[1][i] = { at(100 + i * 40, 0) } end
	local tried = routes(o, function(_, _, north) return north > 0 end)
	quietly(function()
		follow()
		run(20)
		is(table.concat(tried, ", "), "140 0, 180 0", "two, then it is the spot that is blamed:")
		h.place(at(0, 40))
		run(30)
		h.place(at(0, 80))
		run(30)
	end)
	is(table.concat(tried, ", "), "140 0, 180 0, 220 0, 260 0, -500 0")
	is(headed(), "-500 0")
end)

case("a spot no route leads out of: said once, and the line is there again a little further on", function()
	for _, yards in ipairs({ 40, 200 }) do
		local o = world()
		o.quests = { o.quests[1] }
		o.places[1].objectives[1] = { { at(400, 0) } }
		local tried, said = routes(o, function(north, west) return north ^ 2 + west ^ 2 < 25 ^ 2 end)
		quietly(function()
			follow()
			run(30)
			is(headed(), nil)
			is(said.n, 1)
			h.place(at(0, yards))
			run(20)
		end)
		is(headed(), "400 0", yards .. " yards on:")
		is(#tried, 2)
	end
end)

case("from one bad spot not every place of every quest is tried and written off", function()
	local o = world()
	o.places[1].objectives[1] = { { at(200, 0) }, { at(260, 0) }, { at(320, 0) } }
	o.places[2].objectives[1] = { { at(-500, 0) }, { at(-560, 0) } }
	local bad = true
	local tried, said = routes(o, function() return bad end)
	quietly(function()
		follow()
		run(40)
		is(#tried, 2, "tried:")
		is(said.n, 1, "said:")
		bad = false
		h.place(at(0, 40))
		run(20)
	end)
	is(h.Trip.Active(), true)
end)

case("two places with no way and a third that has one: it is reached", function()
	for _, how in ipairs({ "moving", "waiting" }) do
		local o = world()
		o.quests = { o.quests[1] }
		o.places[1].objectives[1] = { { at(200, 0) }, { at(260, 0) }, { at(600, 0) } }
		routes(o, function(_, _, north) return north < 500 end)
		quietly(function()
			follow()
			run(20)
			if how == "moving" then h.place(at(0, 40)) else run(130) end
			run(20)
		end)
		is(headed(), "600 0", how .. ":")
	end
end)

case("the player's own trip says there is no way each time", function()
	local _, said = routes(world(), function() return true end)
	quietly(function()
		for _ = 1, 2 do
			h.Trip.Start({ map = 0, x = h.HOME[1] + 100, y = h.HOME[2] })
			run(8)
		end
	end)
	is(said.n, 2)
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

case("a failed spawn far nearer than the one walked to does not restart the trip", function()
	local o = world()
	o.quests = { o.quests[1] }
	o.places[1].objectives[1] = { { at(200, 0) }, { at(500, 0) } }
	local tried = failing(o, function(north) return north == 200 end)
	quietly(function()
		follow()
		run(32)
	end)
	is(table.concat(tried, " "), "200 500")
end)

---------------------------------------------------------------- the newer focus ends
local function three()
	local o = world()
	o.quests[3] = { id = 3, title = "Near", level = 18, objectives = { { text = "n" } } }
	o.places[3] = { objectives = { { { at(50, 50) } } } }
	o.quests[2].ready = false
	return o
end

local function twoFocuses()
	h.start(three())
	h.questie.global.db.char.TrackerFocus = 1
	follow()
	C_SuperTrack.SetSuperTrackedQuestID(2)
	run(3)
	is(headed(), "-500 0")
end

case("the newer focus handed in: back to the one still shown", function()
	twoFocuses()
	h.remove(2)
	h.event("QUEST_TURNED_IN", 2)
	run(3)
	is(headed(), "200 0")
end)

case("the newer focus abandoned: back to the one still shown, and not held on to", function()
	twoFocuses()
	h.remove(2)
	run(3)
	is(headed(), "200 0")
	follow(false)
	is(h.client.quest, 0)
end)

case("the newer focus gone without a word: back to the other", function()
	twoFocuses()
	local _, i = h.quest(2)
	table.remove(h.client.quests, i)
	h.event()
	run(3)
	is(headed(), "200 0")
end)

case("an abandoned last quest's focus is cleared", function()
	local o = world()
	o.quests = { o.quests[1] }
	o.before = function() h.client.quest = 1 end
	h.start(o)
	follow()
	h.remove(1)
	run(3)
	follow(false)
	is(h.client.quest, 0)
end)

---------------------------------------------------------------- clicks after accepting
for _, wait in ipairs({ 0.5, 1.5 }) do
	case("a click " .. wait .. " s after accepting is the player's", function()
		atTheKobolds()
		accept(raid())
		run(wait)
		C_SuperTrack.SetSuperTrackedQuestID(3)
		run(3)
		is(headed(), "0 900")
	end)

	case("and " .. wait .. " s after accepting with a line drawn", function()
		with()
		follow()
		accept(raid())
		run(wait)
		C_SuperTrack.SetSuperTrackedQuestID(3)
		run(3)
		is(headed(), "0 900")
	end)
end

case("walking on with no way to the only thing to do: neither the words nor the search over and over", function()
	for _, focused in ipairs({ false, true }) do
		local o = world()
		if not focused then o.quests = { o.quests[1] } end
		o.places[1].objectives[1] = { { at(400, 0) } }
		local tried = routes(o, function(_, _, north) return north == 400 end)
		if focused then C_SuperTrack.SetSuperTrackedQuestID(1) end
		quietly(function()
			follow()
			for second = 1, 130 do
				h.place(at(0, second * 7))
				run(1)
			end
		end)
		local often = {}
		for _, note in ipairs(h.notes) do often[note] = (often[note] or 0) + 1 end
		for note, times in pairs(often) do
			assert(times <= 2, ("%d times in 130 s (focused: %s): %s"):format(times, tostring(focused), note))
		end
		assert(#tried <= 5, #tried .. " searches, focused: " .. tostring(focused))
	end
end)

---------------------------------------------------------------- no churn
-- Over a minute of standing or walking with no change of progress or focus: at most 2 trips are started that have a
-- way, and no spot is tried twice from within 100 yards. (Spots with no way are not counted among the 2.)
local function quiet(name, options, from, to, fails)
	case("no churn: " .. name, function()
		h.start(options)
		local starts, tried, again = 0, {}, nil
		local start, go = h.Trip.Start, h.Navi.Engine.Go
		h.Trip.Start = function(point)
			local key = math.floor(point.x) .. " " .. math.floor(point.y)
			starts = starts + 1
			local px, py, from = h.client.player.x, h.client.player.y, tried[key]
			if fails and from and (from[1] - px) ^ 2 + (from[2] - py) ^ 2 < 100 ^ 2 then again = key end
			tried[key] = { px, py }
			return start(point)
		end
		h.Navi.Engine.Go = function(point)
			if fails and fails(math.floor(point.x - h.HOME[1] + 0.5)) then
				starts = starts - 1
				error("no way")
			end
			return go(point)
		end
		local x, y = at(from[1], from[2])
		h.place(x, y)
		quietly(function()
			h.Settings.Set("followQuests", true)
			for second = 1, 60 do
				h.place(at(from[1] + (to[1] - from[1]) * second / 60, from[2] + (to[2] - from[2]) * second / 60))
				run(1)
			end
		end)
		assert(starts <= 2, starts .. " trips started")
		is(again, nil, "tried twice:")
	end)
end

local function one(spots)
	local o = world()
	o.quests = { o.quests[1] }
	o.places[1].objectives[1] = spots
	return o
end
local function flint()
	local o = stone()
	o.places[1].special[1] = { words = "Flint", type = "item", item = 777, spots = { { at(0, 150) } } }
	return o
end

quiet("standing", world(), { 0, 0 }, { 0, 0 })
quiet("walking to the objective", world(), { 0, 0 }, { 195, 0 })
quiet("walking away", world(), { 0, 0 }, { 0, 300 })
quiet("standing, spawns at 200 (no way) and 500", one({ { at(200, 0) }, { at(500, 0) } }), { 0, 0 }, { 0, 0 },
	function(north) return north == 200 end)
quiet("walking, spawns at 200 (no way) and 500", one({ { at(200, 0) }, { at(500, 0) } }), { 0, 0 }, { 190, 0 },
	function(north) return north == 200 end)
quiet("standing, no way to any", one({ { at(140, 0) }, { at(180, 0) }, { at(220, 0) }, { at(260, 0) }, { at(300, 0) } }),
	{ 0, 0 }, { 0, 0 }, function(north) return north > 0 end)
quiet("standing at the stone", stone(), { 0, 140 }, { 0, 140 })
quiet("walking past the stone", stone(), { 0, 0 }, { 0, 300 })
quiet("standing at the flint", flint(), { 0, 140 }, { 0, 140 })
quiet("walking past the flint", flint(), { 0, 0 }, { 0, 300 })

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

-- What the mode itself takes, without the trip it starts, which is the engine's. The whole search is timed three times and
-- the best counts: a frame the machine was busy in does not come back, one that is slow in itself is slow in all three.
case("12000 spawns: no frame of the search, and no look once a second, takes 1 ms", function()
	local spots = {}
	for i = 1, 12000 do spots[i] = { at(200 + i % 97 * 3, i % 89 * 3) } end
	local function search()
		local o = world()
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
		-- the walking maps are the engine's too, loaded once a session as the mode is switched on: the load and what it
		-- leaves to collect are no part of a search
		assert(h.Navi.Engine.LoadMaps())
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
		return worst, look
	end
	local worst, look = math.huge, math.huge
	for _ = 1, 3 do
		local frame, one = search()
		worst, look = math.min(worst, frame), math.min(look, one)
	end
	assert(worst < 1, "a frame took " .. worst)
	assert(look < 1, "a look took " .. look)
end)

---------------------------------------------------------------- one long session, the brief's points in turn
case("a session: accept, a special place, an item, a kill, a focus, a trip, a fight, a reload, a hand-in", function()
	local o = {
		quests = { { id = 2, title = "Wolves", level = 18, objectives = { { text = "Wolf slain: 0/10" } } } },
		places = {
			[1] = { objectives = { { { at(600, 0) } } }, finisher = { "William", at(0, 400) },
				special = { { words = "Use the stone", spots = { { at(0, 150) } } },
					{ words = "Flint", type = "item", item = 777, spots = { { at(300, 0) } } } } },
			[2] = { objectives = { { { at(-500, 0) } } }, finisher = { "Eagan", at(0, -400) } },
		},
	}
	h.start(o)
	local held = 0
	C_Item.GetItemCount = function(id) return id == 777 and held or 0 end
	local function step(what, line, note)
		run(3)
		is(headed(), line, what .. ":")
		if note then is(h.lastNote(), note, what .. ":") end
	end

	follow()
	step("the only quest", "-500 0", "Wolves / Wolf slain: 0/10 [quest 5]")
	h.place(at(-480, 0))
	step("among the wolves", nil)
	h.place(at(0, 0))
	step("away from them again", "-500 0")
	h.finishObjective(2, 1)
	h.quest(2).ready = true
	h.event()
	step("killed them all", "0 -400", "Wolves / Turn in to Eagan [turnin 5]")
	h.remove(2)
	h.event("QUEST_TURNED_IN", 2)
	step("handed in, nothing left", nil, "Pick your next quest and I'll lead you there [quest 5]")

	accept({ id = 1, title = "Kobold Candles", level = 18, objectives = { { text = "Candle: 0/8" } } })
	step("accepted: the stone is nearest", "0 150", "Kobold Candles / Use the stone [quest 5]")
	is(h.client.quest, 0)
	h.place(at(0, 130))
	step("at the stone", nil)
	h.place(at(0, 20))
	step("left it: the flint", "300 0", "Kobold Candles / Flint [quest 5]")
	h.place(at(290, 0))
	step("at the flint", nil)
	held = 1
	h.event("BAG_UPDATE_DELAYED")
	step("flint got: the candles", "600 0", "Kobold Candles / Candle: 0/8 [quest 5]")

	accept({ id = 3, title = "Near", level = 18, objectives = { { text = "n" } } })
	h.questie.entries[3] = { Objectives = { { spawnList = { { Name = "n", Spawns = { [12] = { h.spawn(at(350, 80)) } } } } } },
		SpecialObjectives = {}, Finisher = {} }
	h.event()
	step("a nearer one does not take over", "600 0")
	C_SuperTrack.SetSuperTrackedQuestID(3)
	step("focused", "350 80", "Near / n [quest 5]")
	C_SuperTrack.SetSuperTrackedQuestID(1)
	step("focused back", "600 0")

	h.Trip.Start({ map = 0, x = h.HOME[1], y = h.HOME[2] + 200 })
	step("the player's own trip", "0 200")
	h.place(at(0, 200))
	run(8)
	step("arrived: the quest again", "600 0")

	h.client.combat = true
	h.place(at(590, 0))
	step("fighting among the candles", nil)
	h.place(at(300, 0))
	h.client.combat = false
	h.event("PLAYER_REGEN_ENABLED")
	step("out of it, away", "600 0")

	local saved = h.disk()
	o.saved, o.quests = saved, h.client.quests
	o.places[3] = { objectives = { { { at(350, 80) } } } }
	o.before = function() C_Item.GetItemCount = function(id) return id == 777 and 1 or 0 end end
	h.place(at(0, 0))
	h.start(o)
	run(6)
	is(NaviCharDB.followQuests, true)
	is(headed(), "600 0", "after the reload:")

	h.quest(1).objectives[1].finished = true
	h.quest(1).ready = true
	h.event()
	step("all candles", "0 400", "Kobold Candles / Turn in to William [turnin 5]")
	h.remove(1)
	h.event("QUEST_TURNED_IN", 1)
	step("handed in the focused one: the pick is the player's", nil, "Pick your next quest and I'll lead you there [quest 5]")
	C_SuperTrack.SetSuperTrackedQuestID(3)
	step("picked the last one", "350 80", "Near / n [quest 5]")
end)

---------------------------------------------------------------- random play
-- Seeded sessions of what a player does, with some spawns no route leads to and some ground no route leads from.
local function session(seed)
	local state = seed
	local function random(n) -- the same everywhere
		state = (state * 1103515245 + 12345) % 2147483648
		return math.floor(state / 65536) % n + 1
	end

	local places, noway, offered = {}, {}, {}
	for id = 1, 4 do
		local objectives = {}
		for i = 1, random(2) do
			local spots = {}
			for j = 1, random(3) do
				local north, west = (random(7) - 4) * 100 + id * 7, (random(7) - 4) * 100 + i * 7 + j * 3
				spots[j] = { at(north, west) }
				if random(4) == 1 then noway[north .. " " .. west] = true end
			end
			objectives[i] = spots
		end
		places[id] = { objectives = objectives, finisher = { "F" .. id, at(id * 40, 400) } }
		offered[id] = #objectives
	end

	h.start({ quests = {}, places = places })
	geterrorhandler = function() return function() end end -- the player's own trips may find no way
	local log, q = h.client.quests, h.questie.global
	local go = h.Navi.Engine.Go
	local function badGround(x, y) return math.floor((x - h.HOME[1]) / 150) % 4 == 1 and math.floor((y - h.HOME[2]) / 150) % 3 == 1 end
	local starts = {}
	h.Navi.Engine.Go = function(point)
		local key = math.floor(point.x - h.HOME[1] + 0.5) .. " " .. math.floor(point.y - h.HOME[2] + 0.5)
		if noway[key] or badGround(h.client.player.x, h.client.player.y) then error("no way") end
		starts[#starts + 1] = key
		return go(point)
	end
	h.Settings.Set("followQuests", true)

	local function spotsOf(quest)
		if quest.ready then return { { at(quest.id * 40, 400) } } end
		local spots = {}
		for i, objective in ipairs(quest.objectives) do
			if not objective.finished then
				for _, spot in ipairs(places[quest.id].objectives[i]) do spots[#spots + 1] = spot end
			end
		end
		return spots
	end
	local function pick() return log[1] and log[random(#log)] end
	local acts = {
		function() -- accept
			local id = random(4)
			if h.quest(id) then return end
			local objectives = {}
			for i = 1, offered[id] do objectives[i] = { text = "o" .. i } end
			accept({ id = id, title = "Q" .. id, level = 18, objectives = objectives })
		end,
		function()
			local quest = pick()
			if not quest or quest.ready then return end
			quest.objectives[random(#quest.objectives)].finished = true
			local all = true
			for _, objective in ipairs(quest.objectives) do all = all and objective.finished end
			quest.ready = all
			h.event()
		end,
		function()
			local quest = pick()
			if not quest then return end
			h.remove(quest.id)
			if quest.ready then h.event("QUEST_TURNED_IN", quest.id) end
		end,
		function() C_SuperTrack.SetSuperTrackedQuestID(pick() and pick().id or 0) end,
		function() q.db.char.TrackerFocus = pick() and pick().id or nil end,
		function() q.db.char.TrackerFocus = nil end,
		function() h.place(at((random(9) - 5) * 100, (random(9) - 5) * 100)) end,
		function()
			local goal = h.Trip.Active() and h.Trip.Goal()
			if goal then h.place(goal.x, goal.y) end
		end,
		function()
			h.Trip.Start({ map = 0, x = h.HOME[1] + (random(9) - 5) * 100, y = h.HOME[2] })
			run(3)
			if random(2) == 1 then h.slash() else h.place(h.Trip.Goal() and h.Trip.Goal().x or h.HOME[1], h.HOME[2]) end
		end,
		function()
			h.client.combat = true
			run(2)
			h.client.combat = false
			h.event("PLAYER_REGEN_ENABLED")
		end,
		function()
			h.Settings.Set("followQuests", false)
			run(1)
			h.Settings.Set("followQuests", true)
		end,
	}

	local trace = {}
	for step = 1, 14 do
		local act = step <= 2 and 1 or random(#acts)
		trace[#trace + 1] = act
		acts[act]()
		run(9)
		local where = "seed " .. seed .. " after " .. table.concat(trace, " ") .. ": "
		-- quiet: nothing is started over and over
		local before = #starts
		run(12)
		local seen = {}
		for i = before + 1, #starts do
			assert(not seen[starts[i]], where .. "started again: " .. starts[i])
			seen[starts[i]] = true
		end
		assert(h.Settings.Get("followQuests"), where .. "the mode went off")

		-- never silent: when something of the focused quest, or of any, can be reached and is not near, walking a
		-- little brings the line
		local focused = {}
		local game, tracker = h.client.quest, q.db.char.TrackerFocus
		if h.quest(game) then focused[game] = true end
		if tracker and h.quest(tracker) then focused[tracker] = true end
		local reachable, near = {}, false
		local px, py = h.client.player.x, h.client.player.y
		for _, quest in ipairs(log) do
			for _, spot in ipairs(spotsOf(quest)) do
				local north, west = math.floor(spot[1] - h.HOME[1] + 0.5), math.floor(spot[2] - h.HOME[2] + 0.5)
				near = near or (spot[1] - px) ^ 2 + (spot[2] - py) ^ 2 < 200 ^ 2
				if not noway[north .. " " .. west] then reachable[quest.id] = true end
			end
		end
		assert(not (NaviCharDB.questWait and h.Trip.Active()), where .. "led on while waiting for a pick")
		local owed = next(reachable) ~= nil and not near and not NaviCharDB.questWait
		for id in pairs(focused) do owed = owed and reachable[id] == true end
		-- (with one quest focused and its objective in hand, another of its objectives may be the reachable one)
		if owed and not h.Trip.Active() then
			local x, y = h.client.player.x, h.client.player.y
			while badGround(x, y) or badGround(x + 40, y) do x = x + 150 end
			for move = 1, 8 do
				h.place(x + (move % 2) * 40, y)
				run(12)
				if h.Trip.Active() then break end
			end
			assert(h.Trip.Active(), where .. "silent with something to reach")
		end
	end
	for _, problem in ipairs(h.errors()) do
		assert(problem:find("no way"), "seed " .. seed .. ": " .. problem)
	end
end

case("random play: no restarts, no silence, no errors", function()
	local began = os.clock()
	for _, seed in ipairs({ 30, 1, 8 }) do session(seed) end
	print(("     %.1f s"):format(os.clock() - began))
end)

h.finish()

-- "Follow my quests": after the focused quest, the next one is the player's to pick.
jit.off()
local h = dofile("tests/questclient.lua")
local case, is, at, run, follow, headed = h.case, h.is, h.at, h.run, h.follow, h.headed

local PICK = "Pick your next quest and I'll lead you there [quest 5]"

local function world()
	return {
		quests = {
			{ id = 1, title = "Kobold Candles", level = 18, objectives = { { text = "Candle: 0/8" } } },
			{ id = 2, title = "Wolves", level = 18, objectives = { { text = "Wolf slain: 0/10" } } },
			{ id = 3, title = "Boars", level = 18, objectives = { { text = "Boar slain: 0/4" } } },
		},
		watches = { 1, 2, 3 },
		places = {
			[1] = { objectives = { { { at(200, 0) } } } },
			[2] = { objectives = { { { at(-500, 0) } } } },
			[3] = { objectives = { { { at(100, 100) } } } },
			[4] = { objectives = { { { at(60, 0) } } } },
		},
	}
end

local starts
local function start(options)
	h.start(options)
	starts = 0
	local go = h.Trip.Start
	h.Trip.Start = function(point)
		starts = starts + 1
		return go(point)
	end
end

local function picks()
	local count = 0
	for _, note in ipairs(h.notes) do
		if note == PICK then count = count + 1 end
	end
	return count
end

-- the owner's Questie: its tracker, watching every quest not untracked by hand
local function auto(options)
	options.watches = {}
	options.before = function()
		h.questie.global.db.profile.trackerEnabled = true
		h.questie.global.db.profile.autoTrackQuests = true
		h.questie.global.db.char.AutoUntrackedQuests = { [965] = true }
	end
	return options
end

local function focusQuestie(id) h.questie.global.db.char.TrackerFocus = id end
local function focusGame(id) C_SuperTrack.SetSuperTrackedQuestID(id) end

-- handed in as the game does it: it lets go of its own super tracking first
local function handIn(id)
	local _, i = h.quest(id)
	table.remove(h.client.quests, i)
	if h.client.quest == id then C_SuperTrack.SetSuperTrackedQuestID(0) end
	h.event("QUEST_TURNED_IN", id)
	h.event("QUEST_REMOVED", id)
	h.event()
end

local function waits(message)
	local before = starts
	run(60)
	is(starts, before, message .. ": trips started:")
	is(h.Trip.Active(), false, message .. ":")
end

for name, how in pairs({ Questie = { auto, focusQuestie }, ["the game's tracker"] = { function(o) return o end, focusGame } }) do
	local setUp, focus = how[1], how[2]
	local function focused(options)
		start(setUp(options or world()))
		follow()
		focus(2)
		run(3)
		is(headed(), "-500 0")
	end

	case(name .. ": the focused quest handed in, it waits for a pick", function()
		focused()
		handIn(2)
		waits("handed in")
		is(picks(), 1, "said:")
		focus(3)
		run(3)
		is(headed(), "100 100", "picked:")
	end)

	case(name .. ": abandoned, the same", function()
		focused()
		h.remove(2)
		waits("abandoned")
		is(picks(), 1)
		focus(1)
		run(3)
		is(headed(), "200 0")
	end)

	case(name .. ": the wait survives a reload", function()
		focused()
		handIn(2)
		run(3)
		local options = setUp(world())
		options.quests, options.saved = h.client.quests, h.disk()
		start(options)
		waits("after the reload")
		is(picks(), 0, "not said again:")
		focus(3)
		run(3)
		is(headed(), "100 100")
		is(NaviCharDB.questWait, nil)
	end)

	case(name .. ": a reload at the moment the quest is abandoned does not bring its line back", function()
		focused()
		h.remove(2)
		run(0.1)
		local options = setUp(world())
		options.quests, options.saved = h.client.quests, h.disk()
		start(options)
		waits("after the reload")
		focus(3)
		run(3)
		is(headed(), "100 100")
	end)

	case(name .. ": the player's own trip ending does not end the wait", function()
		focused()
		handIn(2)
		run(3)
		h.Trip.Start({ map = 0, x = h.HOME[1] + 40, y = h.HOME[2] })
		run(2)
		h.place(at(40, 0))
		run(5)
		waits("arrived")
		is(picks(), 1)
	end)

	case(name .. ": handed in during the player's own trip", function()
		focused()
		h.Trip.Start({ map = 0, x = h.HOME[1] + 40, y = h.HOME[2] })
		run(2)
		handIn(2)
		run(2)
		h.Trip.Cancel()
		waits("cancelled")
	end)

	for _, order in ipairs({ "tracked first", "event first" }) do
		case(name .. ": a follow-up accepted at the hand-in does not end the wait (" .. order .. ")", function()
			focused()
			handIn(2)
			table.insert(h.client.quests, { id = 4, title = "Follow-up", level = 18, objectives = { { text = "f" } } })
			table.insert(h.client.watches, 4)
			if order == "event first" then h.event("QUEST_ACCEPTED", 4) end
			C_SuperTrack.SetSuperTrackedQuestID(4) -- the game, by itself
			if order ~= "event first" then h.event("QUEST_ACCEPTED", 4) end
			h.event()
			waits("follow-up")
			is(picks(), 1)
		end)
	end

	case(name .. ": off and on again ends the wait, and the nearest watched is taken", function()
		focused()
		handIn(2)
		run(3)
		follow(false)
		is(NaviCharDB.questWait, nil)
		follow()
		run(3)
		is(headed(), "100 100")
	end)
end

case("never focused: the nearest of the watched quests, and no other", function()
	local o = world()
	o.watches = { 2 }
	start(o)
	follow()
	is(headed(), "-500 0")
end)

case("none watched: nothing, said once", function()
	local o = world()
	o.watches = {}
	start(o)
	follow()
	waits("none watched")
	is(picks(), 1)
	is(#h.notes, 1)
end)

case("untracked: its line goes, nothing is said, and tracking a quest brings the line to that one", function()
	start(world())
	follow()
	is(headed(), "100 100")
	local said = #h.notes
	h.client.watches = { 1, 2 }
	h.event("QUEST_WATCH_LIST_CHANGED")
	run(1)
	waits("untracked")
	is(#h.notes, said)
	h.client.watches = { 1 }
	h.event("QUEST_WATCH_LIST_CHANGED")
	waits("another untracked")
	h.client.watches = { 1, 2 }
	h.event("QUEST_WATCH_LIST_CHANGED")
	run(3)
	is(headed(), "-500 0", "tracked:")
end)

case("untracked and another tracked right after, as one switches quests", function()
	for _, delay in ipairs({ 0.1, 0.3, 0.6, 0.8, 1, 1.5 }) do
		local o = world()
		o.watches = { 1, 3 }
		start(o)
		follow()
		is(headed(), "100 100")
		h.client.watches = { 1 }
		h.event("QUEST_WATCH_LIST_CHANGED")
		run(delay)
		h.client.watches = { 1, 2 }
		h.event("QUEST_WATCH_LIST_CHANGED")
		run(4)
		is(headed(), "-500 0", delay .. " s:")
	end
end)

case("a watch list read late is no choice of the player's", function()
	local o = world()
	o.watches = {}
	o.saved = { NaviCharDB = { followQuests = true, questWait = true } }
	start(o)
	run(6)
	h.client.watches = { 1, 2, 3 }
	h.event("QUEST_WATCH_LIST_CHANGED")
	waits("read late")
end)

case("untracked during the player's own trip: no line to it afterwards", function()
	for _, setUp in ipairs({ auto, function(o) return o end }) do
		start(setUp(world()))
		follow()
		focusGame(2)
		run(3)
		is(headed(), "-500 0")
		h.Trip.Start({ map = 0, x = h.HOME[1] + 400, y = h.HOME[2] })
		run(3)
		h.client.watches = { 1, 3 }
		h.questie.global.db.char.AutoUntrackedQuests = { [2] = true }
		h.event("QUEST_WATCH_LIST_CHANGED")
		run(2)
		h.Trip.Cancel()
		waits("the trip over")
	end
end)

case("the focused quest untracked: its line goes too", function()
	start(world())
	follow()
	focusGame(2)
	run(3)
	is(headed(), "-500 0")
	h.client.watches = { 1, 3 }
	h.event("QUEST_WATCH_LIST_CHANGED")
	run(1)
	waits("untracked")
	is(picks(), 0)
	is(h.client.quest or 0, 0, "given back:")
	focusGame(3)
	run(3)
	is(headed(), "100 100")
end)

case("the same in Questie, which tells nobody", function()
	start(auto(world()))
	follow()
	is(headed(), "100 100")
	local off = h.questie.global.db.char.AutoUntrackedQuests
	off[3] = true
	run(3)
	waits("untracked")
	off[3] = nil
	run(4)
	is(headed(), "100 100", "tracked again:")
end)

case("a quest accepted after that, which the game or Questie tracks by itself, draws no line", function()
	for _, setUp in ipairs({ auto, function(o) return o end }) do
		start(setUp(world()))
		follow()
		focusGame(2)
		run(3)
		h.place(at(-480, 0)) -- there, where the game has its marker again
		run(3)
		focusGame(0)
		run(3)
		h.client.quests[4] = { id = 4, title = "New", level = 18, objectives = { { text = "New: 0/1" } } }
		h.event("QUEST_ACCEPTED", 4)
		run(1)
		h.client.watches[#h.client.watches + 1] = 4
		h.event("QUEST_WATCH_LIST_CHANGED")
		waits("accepted")
	end
end)

case("unfocused by hand: the line goes, on the way to its hand-in too, and stays away after a reload", function()
	for _, ready in ipairs({ false, true }) do
		local o = world()
		o.places[2].finisher = { "Eagan", at(0, -400) }
		o.quests[2].ready = ready
		start(o)
		follow()
		focusGame(2)
		run(3)
		is(headed(), ready and "0 -400" or "-500 0")
		h.place(at(ready and 0 or -480, ready and -385 or 0))
		run(3)
		focusGame(0)
		run(3)
		h.place(at(0, 0))
		waits("unfocused")
		is(picks(), 0)
		local again = world()
		again.saved = h.disk()
		start(again)
		waits("after a reload")
	end
end)

case("the game letting go of a quest as it is completed is no unfocusing: on to the hand-in", function()
	local o = world()
	o.places[2].finisher = { "Eagan", at(0, -400) }
	start(o)
	follow()
	focusGame(2)
	run(3)
	h.place(at(-480, 0)) -- there, where the game has its marker again
	run(3)
	h.quest(2).ready = true
	h.finishObjective(2, 1)
	run(1)
	focusGame(0)
	run(4)
	is(headed(), "0 -400")
end)

case("a saved wait of the wrong kind is no wait", function()
	local o = world()
	o.saved = { NaviCharDB = { followQuests = true, questWait = "yes" } }
	start(o)
	run(3)
	is(headed(), "100 100")
end)

h.finish()

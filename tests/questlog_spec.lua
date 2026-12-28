-- "Follow my quests" with nothing but the game's own quest data.
jit.off()
local h = dofile("tests/questclient.lua")
local case, is, at, run, follow, headed = h.case, h.is, h.at, h.run, h.follow, h.headed

local function world()
	return { quests = {
		{ id = 1, title = "Kobold Candles", level = 18, objectives = { { text = "Candle: 0/8" }, { text = "Wax: 0/2" } },
			pin = { h.ELWYNN, at(200, 0) } },
		{ id = 2, title = "Wolves", level = 18, objectives = { { text = "Wolf slain: 0/10" } },
			pin = { h.ELWYNN, at(-500, 0) } },
	} }
end

local function with(change)
	local options = world()
	if change then change(options) end
	h.start(options)
	return options
end

case("on: a trip to the nearest quest pin, in the game's words", function()
	with()
	follow()
	is(headed(), "200 0")
	is(h.lastNote(), "Kobold Candles / Candle: 0/8 [quest 5]")
end)

case("an objective done: the quest's next one; all done: the turn-in", function()
	with()
	follow()
	h.finishObjective(1, 1)
	run(2)
	is(h.lastNote(), "Kobold Candles / Wax: 0/2 [quest 5]")
	h.quest(1).ready = true
	h.quest(1).pin = { h.ELWYNN, at(0, 350) }
	h.finishObjective(1, 2)
	run(2)
	is(headed(), "0 350")
	is(h.lastNote(), "Kobold Candles / Ready to turn in [turnin 5]")
end)

case("a pin that moves is followed", function()
	with()
	follow()
	h.quest(1).pin = { h.ELWYNN, at(600, 0) }
	h.event("QUEST_POI_UPDATE")
	run(2)
	is(headed(), "600 0")
	is(#h.notes, 1)
end)

case("a pin in another zone of the continent is found", function()
	with(function(o)
		o.quests = { o.quests[1] }
		o.quests[1].pin = { h.WESTFALL, -10629, 1037 }
	end)
	follow()
	is(h.Trip.Goal() and math.floor(h.Trip.Goal().x + 0.5), -10629)
end)

case("with no pin, the game's next waypoint", function()
	with(function(o)
		o.quests = { o.quests[1] }
		o.quests[1].pin = nil
		o.quests[1].waypoint = { h.ELWYNN, at(0, 120) }
	end)
	follow()
	is(headed(), "0 120")
end)

case("there, away again, and focus: as with Questie", function()
	with()
	follow()
	h.place(at(180, 0))
	run(2)
	is(h.Trip.Active(), false)
	h.place(at(90, 0))
	run(3)
	is(headed(), "200 0")
	C_SuperTrack.SetSuperTrackedQuestID(2)
	run(3)
	is(headed(), "-500 0")
	follow(false)
	is(h.client.quest, 2)
end)

case("watched quests, the level limit and dungeon quests", function()
	with(function(o) o.watches = { 2 } end)
	follow()
	is(headed(), "-500 0")
	with(function(o) o.quests[1].tag = 62 end)
	follow()
	is(headed(), "-500 0")
	with(function(o) o.quests[1].level = 23 end)
	follow()
	is(headed(), "-500 0")
end)

case("places the game withholds are not known, and nothing errors", function()
	with(function(o) o.before = function() h.client.secretPins = true end end)
	follow()
	is(h.Trip.Active(), false)
	is(h.lastNote(), "No quest objectives nearby that I know the way to [quest 5]")
	is(#h.errors(), 0)
end)

case("a withheld super tracked quest is not an error", function()
	with()
	follow()
	h.client.secret("quest")
	h.event()
	run(12)
	h.client.secret(false)
	is(headed(), "200 0")
	is(#h.errors(), 0)
end)

case("a quest that fails is left for another", function()
	with()
	follow()
	h.quest(1).failed = true
	h.event()
	run(2)
	is(headed(), "-500 0")
end)

case("an abandoned quest is left for another", function()
	with()
	follow()
	h.remove(1)
	run(2)
	is(headed(), "-500 0")
end)

case("a place no way can be found to is not tried over and over", function()
	with(function(o) o.quests = { o.quests[1] } end)
	local tries = 0
	local start = h.Trip.Start
	h.Trip.Start = function(point)
		tries = tries + 1
		return start(point)
	end
	h.Navi.Engine.Go = function() error("no way") end
	local handler = geterrorhandler
	geterrorhandler = function() return function() end end
	follow()
	run(60)
	geterrorhandler = handler
	is(tries, 1)
end)

h.finish()

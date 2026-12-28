-- The message near the top of the screen in each of its four styles: icon, size, entrance, distance, tint, the choice
-- of style and its sample. The whole addon, no trip.
jit.off()

local client, Navi, Prompt, Settings, frame

local MEDIA = "Interface\\AddOns\\Navi\\Media\\"
local STYLES = { "fairy", "plaque", "gps", "floating" }
local MOST = 680
local LONG = "Benutze das Portal nach Donnerfels-Hochlandversammlungsplatz und sprich dort mit dem Flugmeister"

local function is(got, want, message)
	if got ~= want then
		error((message or "") .. " wanted " .. tostring(want) .. ", got " .. tostring(got), 2)
	end
end

local failures = {}
local function case(name, fn)
	local ok, problem = pcall(fn)
	if not ok then
		failures[#failures + 1] = name
		print("FAIL " .. name .. ": " .. tostring(problem))
	else
		print("ok   " .. name)
	end
end

local function start(saved)
	client = dofile("tests/client.lua")
	NaviDB, NaviCharDB, NaviEngineDB, NaviEngineCharDB, OpenMapCharDB = saved, nil, nil, nil, nil
	Navi = client.login()
	Prompt, Settings = Navi.Prompt, Navi.Settings
	frame = Prompt.frame
	client.player.map, client.player.x, client.player.y = 0, 0, 0
end

local function each(name, fn)
	for _, style in ipairs(STYLES) do
		case(style .. ": " .. name, function()
			start()
			Settings.Set("topMessage", style)
			Prompt.Hide()
			client.step(1)
			-- the sample that choosing shows is over
			for _ = 1, 5 * 60 do client.step(1) end
			fn(style)
		end)
	end
end

local function run(seconds)
	for _ = 1, math.floor(seconds * 60 + 0.5) do client.step(1) end
end

local function look() return Prompt.look end
local function ahead(yards, map) return { map = map or 0, x = client.player.x + yards, y = client.player.y } end
local function distance()
	local d = look().distance
	return d:IsShown() and (d.text:match("%d+ yd")) or nil
end
local function animating() return Prompt.anim:IsShown() end
local function top() return look().top end
local function y() return frame.point[#frame.point] end
local function idle(message)
	is(frame:IsShown(), false, message)
	is(frame.scripts.OnUpdate, nil, message)
	is(Prompt.anim.scripts.OnUpdate, nil, message)
end

-- every shown string lies inside the message, by its width
local function fits()
	local l = look()
	assert(frame.width <= MOST, "too wide: " .. frame.width)
	for _, s in ipairs({ l.title, l.detail, l.distance }) do
		if s:IsShown() then
			local width = s.width or s:GetUnboundedStringWidth()
			assert(width <= frame.width, "wider than the message: " .. width .. " in " .. frame.width)
		end
	end
	local words = l.title:GetStringHeight() + (l.detail:IsShown() and l.detail:GetStringHeight() or 0)
	assert(frame.height >= words + 16, "over the edge: " .. words .. " in " .. frame.height)
end

case("nothing saved: floating words, hidden, at the top, and no other style built", function()
	start()
	is(Settings.Get("topMessage"), "floating")
	idle()
	is(frame.point[1], "TOP")
	assert(not frame.mouse, "it takes the mouse")
	is(Prompt.look, nil, "a style built before it is used:")
	Prompt.Show("Take the lift")
	is(next(Prompt.looks), "floating")
	is(next(Prompt.looks, "floating"), nil)
end)

case("an existing NaviDB simply gets the default; an unknown style too", function()
	for _, saved in ipairs({ { settings = { opacity = 50 } }, { settings = { topMessage = "neon" } },
		{ settings = { topMessage = 4 } } }) do
		start(saved)
		is(Settings.Get("topMessage"), "floating")
		Prompt.Show("Take the lift")
		is(Prompt.look, Prompt.looks.floating)
	end
	start({ settings = { topMessage = "gps" } })
	is(frame:IsShown(), false, "a sample at login:")
	Prompt.Show("Take the lift")
	is(Prompt.look, Prompt.looks.gps)
	Settings.Set("topMessage", "neon")
	is(Settings.Get("topMessage"), "gps")
end)

each("boat: its icon, the words, the distance", function()
	Prompt.Show("Take the boat to Menethil Harbor", "leaves in about 2 min", { kind = "boat", place = ahead(37) })
	run(1)
	is(look().icon.file, MEDIA .. "IconBoat")
	is(look().title.text, "Take the boat to Menethil Harbor")
	is(look().detail.text, "leaves in about 2 min")
	is(distance(), "35 yd")
	assert(look().title.fontSize >= 23, "small: " .. look().title.fontSize)
	assert(look().title.width >= look().title:GetUnboundedStringWidth(), "wrapped needlessly")
	fits()
end)

each("flight, tram, and the other kinds", function()
	for kind, file in pairs({ flight = "IconFlight", tram = "IconTram", zeppelin = "IconZeppelin", lift = "IconLift",
		portal = "IconPortal", passage = "IconPassage", teleport = "IconTeleport", message = "IconMessage" }) do
		Prompt.Show("Do " .. kind, nil, { kind = kind })
		is(look().icon.file, MEDIA .. file, kind .. ":")
		is(look().detail:IsShown(), false)
		is(distance(), nil)
		assert(io.open("Navi/Media/" .. file .. ".tga"), "no file " .. file)
	end
	Prompt.Show("I can't find a way there")
	is(look().icon.file, MEDIA .. "IconMessage", "no kind:")
	fits()
end)

each("a warning: the triangle and amber, over a standing instruction and back without an entrance", function()
	Prompt.Show("Take the boat", "leaves in under a minute", { kind = "boat", place = ahead(50) })
	run(3)
	local calm = { unpack(look().accent.color) }
	local title = { unpack(look().title.textColor) }
	Prompt.Flash("I can't draw the line here, follow the map", 3)
	is(look().title.text, "I can't draw the line here, follow the map")
	is(look().icon.file, MEDIA .. "IconWarn")
	is(look().detail:IsShown(), false)
	is(distance(), nil)
	assert(look().accent.color[1] > 0.9 and look().accent.color[2] > 0.4 and look().accent.color[3] < 0.3,
		"no amber")
	is(animating(), true)
	fits()
	run(3.5)
	is(look().title.text, "Take the boat")
	is(look().icon.file, MEDIA .. "IconBoat")
	is(distance(), "50 yd")
	is(look().accent.color[1], calm[1])
	is(look().title.textColor[3], title[3])
	is(animating(), false, "an entrance on the way back:")
end)

each("long text wraps inside the widest it may be", function()
	Prompt.Show(LONG, LONG, { kind = "portal", place = ahead(100) })
	is(frame.width, MOST)
	assert(look().title:GetStringHeight() > look().title.fontSize, "not wrapped")
	fits()
	local tall = frame.height
	Prompt.Show("Take the lift")
	assert(frame.height < tall, "kept the height")
	assert(frame.width >= 300, "narrower than the least: " .. frame.width)
end)

-- the highest and lowest of everything shown, in units down from the top of the screen
local function reach()
	local highest, lowest = math.huge, -math.huge
	local function visit(region)
		if not region.shown then return end
		for _, list in ipairs({ region.textures or {}, region.strings or {} }) do
			for _, r in ipairs(list) do
				if r.shown and (not r.font or (r.text or "") ~= "") then
					local _, t, _, b = client.box(r)
					highest, lowest = math.min(highest, t), math.max(lowest, b)
				end
			end
		end
		for _, child in ipairs(region.children or {}) do visit(child) end
	end
	visit(frame)
	return highest, lowest
end

local function full(title, stop)
	return title, "leaves in about 2 min", { kind = "boat", place = stop, leaves = client.clock + 100, period = 200,
		next = "Then: walk to Thelsamar" }
end

for _, letter in ipairs({ 0.5, 0.65 }) do
	local font = letter > 0.5 and ", in a font 30% wider" or ""

	each("sits above the game's errors and the name of a new zone" .. font, function()
		client.letter = letter
		Prompt.Show(full("Take the boat to Menethil Harbor", ahead(37)))
		run(3)
		local one = look().title:GetStringHeight() == look().title.fontSize
		-- in a much wider font the usual title may take a second line, and is then held to the long one's edge
		assert(one or letter > 0.5, "the usual title wraps")
		local highest, lowest = reach()
		assert(highest >= 12, "too high: " .. highest)
		assert(lowest <= (one and 120 or 165), "too low: " .. lowest)
		Prompt.Show(full(LONG, ahead(37)))
		run(3)
		assert(look().title:GetStringHeight() > look().title.fontSize, "not wrapped")
		highest, lowest = reach()
		assert(highest >= 12 and lowest <= 165, "long: " .. highest .. " to " .. lowest)
		fits()
	end)

	each("the distance on one line up to 12345 yd, the width holding as it comes and goes" .. font, function()
		client.letter = letter
		local stop = ahead(40)
		Prompt.Show(full("Take the boat to Menethil Harbor", stop))
		run(1)
		local width, height = frame.width, frame.height
		client.player.x = stop.x - 3
		run(0.3)
		is(distance(), nil)
		is(frame.width, width, "width:")
		is(frame.height, height, "height:")
		for _, yards in ipairs({ 1035, 12345 }) do
			client.player.x = stop.x - yards
			run(0.3)
			is(distance(), yards .. " yd")
			is(frame.width, width, "width at " .. yards .. ":")
			local d = look().distance
			is(d.wraps, false, "the distance wraps:")
			is(d.width, nil, "the distance is held to a width:")
			local left, _, right = client.box(d)
			local l, _, r = client.box(look().holder or look().frame)
			assert(left >= l and right <= r, ("%d yd over the edge: %d..%d in %d..%d"):format(yards, left, right, l, r))
			local _, t, _, b = client.box(look().detail)
			local dl, dt, dr, db = client.box(d)
			local al, _, ar = client.box(look().detail)
			assert(db <= t or dt >= b or dr <= al or dl >= ar, "on the second line's words")
		end
		fits()
	end)
end

each("one entrance and one glow for a new instruction, none for anything else", function()
	Prompt.Show("Take the lift")
	is(animating(), true)
	run(0.1)
	assert(y() > top(), "not sliding in: " .. y())
	assert(frame.alpha > 0.1 and frame.alpha < 0.9, "not fading in: " .. frame.alpha)
	run(3)
	is(animating(), false, "still moving:")
	is(y(), top())
	is(frame.alpha, 1)
	is(Prompt.anim.scripts.OnUpdate, nil)
	is(frame.scripts.OnUpdate, nil)
	Prompt.Show("Take the lift")
	Prompt.Show("Take the lift", "leaves in about 2 min")
	Prompt.Show("Take the lift", "leaves in under a minute")
	is(animating(), false, "for a second line:")
	Prompt.Show("Take the boat to Theramore")
	is(animating(), true, "new words:")
	is(frame.alpha, 1)
	run(3)
	Prompt.Hide()
	run(1)
	idle("hidden:")
	Prompt.Show("Take the boat to Theramore")
	is(animating(), true, "back after nothing:")
end)

each("the distance: rounded, live, gone close by, elsewhere, in the tram and when withheld", function()
	local stop = ahead(137)
	Prompt.Show("Take the boat", nil, { kind = "boat", place = stop })
	is(distance(), "135 yd")
	run(3)
	for _, at in ipairs({ { 37.4, "35 yd" }, { 23, "25 yd" }, { 19.4, "19 yd" }, { 9, "9 yd" }, { 8, false },
		{ 30, "30 yd" } }) do
		client.player.x = stop.x - at[1]
		run(0.3)
		is(distance(), at[2] or nil, at[1] .. " yd:")
	end
	is(animating(), false, "an entrance for the distance:")
	client.secret("position")
	run(0.3)
	is(distance(), nil, "withheld:")
	client.secret(false)
	Prompt.Show("Use your Hearthstone", nil, { kind = "teleport" })
	is(distance(), nil)
	Prompt.Show("Take the boat", nil, { kind = "boat", place = ahead(50, 1) })
	is(distance(), nil, "another map:")
	client.player.map = 369
	Prompt.Show("Take the tram", nil, { kind = "tram", place = ahead(50, 369) })
	is(distance(), nil, "in the tram:")
end)

each("watching the distance allocates nothing while you stand", function()
	Prompt.Show("Take the lift", nil, { kind = "lift", place = ahead(50), leaves = client.clock + 100,
		period = 200 })
	run(3)
	local update = assert(frame.scripts.OnUpdate, "not watching")
	collectgarbage()
	collectgarbage("stop")
	local before = collectgarbage("count")
	for _ = 1, 600 do update(frame, 1 / 60) end
	local grown = collectgarbage("count") - before
	collectgarbage("restart")
	assert(grown < 1, "allocated " .. grown .. " KB")
end)

each("the line's colour, live; in combat as ever; nothing left running when hidden", function()
	Prompt.Show("Take the lift", nil, { kind = "lift", place = ahead(50) })
	Settings.Set("lineColor", { 0.2, 0.9, 0.1 })
	is(look().accent.color[2], 0.9)
	Settings.Set("hideInCombat", true)
	client.combat = true
	client.fire("PLAYER_REGEN_DISABLED")
	run(1)
	is(frame:IsShown(), true)
	is(frame.alpha, 1)
	is(frame.parent, UIParent)
	Prompt.Show("Take the boat")
	run(0.05)
	Prompt.Hide()
	run(0.5)
	idle("hidden mid-glow:")
	is(animating(), false)
	Prompt.Show("Take the lift")
	Prompt.Hide()
	run(3)
	idle("shown and hidden within a frame:")
end)

case("switching during a standing instruction changes its style, with no sample and no entrance", function()
	start()
	Prompt.Show("Take the boat", "leaves in under a minute", { kind = "boat", place = ahead(50) })
	run(3)
	for _, style in ipairs({ "fairy", "plaque", "gps", "floating" }) do
		local was = look()
		Settings.Set("topMessage", style)
		is(Prompt.look, Prompt.looks[style])
		if was ~= look() then is(was.frame:IsShown(), false, "the old style stays:") end
		is(look().frame:IsShown(), true)
		is(look().title.text, "Take the boat")
		is(distance(), "50 yd")
		is(animating(), false, style .. ": an entrance:")
		is(frame.alpha, 1)
		run(5)
		is(look().title.text, "Take the boat", style .. ": a sample:")
	end
end)

case("choosing a style with nothing to say shows a sample for about 4 s", function()
	start()
	Settings.Set("topMessage", "plaque")
	is(Prompt.look, Prompt.looks.plaque)
	is(look().title.text, "Take the boat to Menethil Harbor")
	is(distance(), "35 yd")
	run(3.5)
	is(frame:IsShown(), true)
	run(1.2)
	idle("after the sample:")
	Settings.Set("topMessage", "plaque")
	is(frame:IsShown(), false, "the same style again:")
	Settings.Set("topMessage", "gps")
	run(1)
	Prompt.Show("Take the lift")
	is(look().title.text, "Take the lift", "a real instruction over the sample:")
	is(distance(), nil)
	run(6)
	is(look().title.text, "Take the lift")
	Prompt.Hide()
	run(1)
	idle("the sample came back:")
end)

case("a style chosen while a warning is up shows no sample, then or after it", function()
	start()
	Prompt.Flash("Look out", 3)
	Settings.Set("topMessage", "plaque")
	is(look().title.text, "Look out")
	run(3.3)
	idle("after the warning:")
	run(4)
	idle("later:")
end)

case("GPS: the bar only for a known departure, running down; the next step only when there is one", function()
	start()
	Settings.Set("topMessage", "gps")
	run(5)
	Prompt.Show("Take the boat", nil, { kind = "boat" })
	is(look().bar:IsShown(), false)
	is(look().strip:IsShown(), false)
	is(look().after:IsShown(), false)
	local low = frame.height
	Prompt.Show("Take the boat", "leaves in about 2 min", { kind = "boat", leaves = client.clock + 100,
		period = 200, next = "Then: walk to Thelsamar" })
	is(look().bar:IsShown(), true)
	is(look().after.text, "Then: walk to Thelsamar")
	is(look().after:IsShown(), true)
	assert(frame.height > low + 10, "no room for them")
	local words = look().title:GetStringHeight() + look().detail:GetStringHeight()
	assert(frame.height >= words + 30 + 8, "over the words: " .. frame.height)
	local full = look().bar.width
	run(50)
	assert(look().bar.width < full * 0.6, "not running down: " .. look().bar.width .. " of " .. full)
	run(60)
	is(look().bar:IsShown(), false, "after it left:")
end)

case("Fairy: flies in, bobs and settles; the distance follows the second line", function()
	start()
	Settings.Set("topMessage", "fairy")
	run(5)
	Prompt.Show("Take the boat", "leaves in about 2 min", { kind = "boat", place = ahead(35) })
	local fairy = look().fairy
	local from = fairy.point[#fairy.point - 1]
	run(0.6)
	assert(fairy.point[#fairy.point - 1] > from, "not flying in")
	assert(math.abs(fairy.rotation) > 0.01, "not bobbing")
	run(3)
	is(fairy.rotation, 0)
	assert(look().distance.text:find("35 yd", 1, true))
	assert(look().distance.text ~= "35 yd", "no dot after the second line")
	Prompt.Show("Take the boat", nil, { kind = "boat", place = ahead(35) })
	is(look().distance.text, "35 yd")
end)

each("news of a quest: the game's quest mark, two lines, no amber, gone after its seconds", function()
	Prompt.Show("Take the lift")
	local calm = { unpack(look().title.textColor or {}) }
	Prompt.Hide()
	run(1)
	Prompt.Note("Cave Mushrooms", "Scaber Stalk: 0/5", "quest", 5)
	run(1)
	is(look().icon.atlas, "QuestNormal")
	is(look().title.text, "Cave Mushrooms")
	is(look().detail.text, "Scaber Stalk: 0/5")
	is((look().title.textColor or {})[2], calm[2], "a warning's colour:")
	fits()
	run(5)
	idle("after its seconds:")
	Prompt.Note("Cave Mushrooms", "Turn in to Barithras", "turnin", 5)
	is(look().icon.atlas, "QuestTurnin")
	Prompt.Show("Take the boat", nil, { kind = "boat" })
	run(6)
	is(look().icon.file, MEDIA .. "IconBoat")
	is(look().icon.atlas, nil, "the mark is left behind:")
end)

assert(#failures == 0, #failures .. " case(s) failed")

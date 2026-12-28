-- The card near the top of the screen: its icon, size, pulse, distance and tint. The whole addon, no trip.
jit.off()

local client, Navi, Prompt, frame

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

local function start()
	client = dofile("tests/client.lua")
	NaviDB, NaviCharDB, NaviEngineDB, NaviEngineCharDB, OpenMapCharDB = nil, nil, nil, nil, nil
	Navi = client.login()
	Prompt = Navi.Prompt
	frame = Prompt.frame
	client.player.map, client.player.x, client.player.y = 0, 0, 0
end

local function run(seconds)
	for _ = 1, math.floor(seconds * 60 + 0.5) do client.step(1) end
end

-- a stop `yards` north of the player
local function ahead(yards, map)
	return { map = map or 0, x = client.player.x + yards, y = client.player.y }
end

local function distance()
	return Prompt.distance:IsShown() and Prompt.distance.text or nil
end

local function pulsing() return Prompt.glow:IsShown() end

local function y() return frame.point[#frame.point] end

local LONG = "Benutze das Portal nach Donnerfels-Hochlandversammlungsplatz und sprich dort mit dem Flugmeister"

case("hidden at first: nothing runs, no mouse, at the top", function()
	start()
	is(frame:IsShown(), false)
	is(frame.scripts.OnUpdate, nil)
	is(Prompt.glow.scripts.OnUpdate, nil)
	assert(not frame.mouse and not Prompt.glow.mouse, "it takes the mouse")
	is(frame.point[1], "TOP")
	is(y(), -140)
	assert(Prompt.title.fontSize >= 20, "not clearly larger: " .. Prompt.title.fontSize)
	assert(Prompt.title.fontSize > Prompt.detail.fontSize)
end)

case("an icon for each kind of thing to do, the same as on the sign", function()
	start()
	local want = { boat = "flightmasterferry", tram = "poi-door-arrow-down", lift = "poi-door-arrow-up",
		flight = "taxinode_alliance", portal = "TaxiNode_Continent_Neutral",
		passage = "questlog-questtypeicon-dungeon", teleport = "Innkeeper", message = "Waypoint-MapPin-Untracked" }
	for kind, atlas in pairs(want) do
		Prompt.Show("Do " .. kind, nil, { kind = kind })
		is(Prompt.icon.atlas, atlas, kind .. ":")
		assert(Prompt.icon.width >= 30, "small icon for " .. kind .. ": " .. Prompt.icon.width)
	end
	Prompt.Show("Take the zeppelin", nil, { kind = "zeppelin" })
	is(Prompt.icon.file, "Interface\\AddOns\\Navi\\Media\\Zeppelin")
	Prompt.Show("I can't find a way there")
	is(Prompt.icon.atlas, "Waypoint-MapPin-Untracked", "no kind:")
end)

case("sized to its text, between a least and a most width; long text wraps inside", function()
	start()
	Prompt.Show("Take the lift")
	is(frame.width, 300, "short:")
	local short = frame.height
	assert(short >= 56, "too low for the icon: " .. short)
	Prompt.Show("Take the boat to Menethil Harbor", "leaves in about 2 min")
	assert(frame.width > 300 and frame.width < 560, "not to its text: " .. frame.width)
	assert(Prompt.title.width >= Prompt.title:GetUnboundedStringWidth(), "wrapped needlessly")
	Prompt.Show(LONG, LONG)
	is(frame.width, 560, "long:")
	assert(Prompt.title:GetStringHeight() > Prompt.title.fontSize, "not wrapped")
	local text = Prompt.title:GetStringHeight() + Prompt.detail:GetStringHeight()
	assert(frame.height >= text + 20, "text over the edge: " .. frame.height .. " for " .. text)
	local left = Prompt.title.point[#Prompt.title.point - 1]
	assert(left + Prompt.title.width <= frame.width - 10, "wider than the card")
	Prompt.Show(LONG, nil, { kind = "boat", place = ahead(100) })
	assert(left + Prompt.title.width + Prompt.distance.width <= frame.width - 10, "under the distance")
end)

case("a new instruction slides in and glows once; a new second line does not", function()
	start()
	Prompt.Show("Take the lift")
	is(pulsing(), true)
	run(0.05)
	assert(y() > -140, "not sliding: " .. y())
	run(1.2)
	is(pulsing(), false, "still glowing:")
	is(y(), -140)
	is(frame.alpha, 1)
	is(Prompt.glow.scripts.OnUpdate, nil)
	is(frame.scripts.OnUpdate, nil)
	Prompt.Show("Take the lift")
	Prompt.Show("Take the lift", "leaves in about 2 min")
	Prompt.Show("Take the lift", "leaves in under a minute")
	is(pulsing(), false, "for a second line:")
	Prompt.Show("Take the boat to Theramore")
	is(pulsing(), true, "new words:")
	run(1.2)
	is(pulsing(), false)
	Prompt.Hide()
	run(1)
	Prompt.Show("Take the boat to Theramore")
	is(pulsing(), true, "back after nothing:")
end)

case("the distance to the stop: rounded, live, and gone close by", function()
	start()
	local stop = ahead(137)
	Prompt.Show("Take the boat", nil, { kind = "boat", place = stop })
	is(distance(), "135 yd")
	run(1.2)
	for _, at in ipairs({ { 37.4, "35 yd" }, { 23, "25 yd" }, { 19.4, "19 yd" }, { 12.6, "13 yd" }, { 9, "9 yd" },
		{ 8, false }, { 2, false }, { 30, "30 yd" } }) do
		client.player.x = stop.x - at[1]
		run(0.3)
		is(distance(), at[2] or nil, at[1] .. " yd:")
	end
	is(pulsing(), false, "a pulse for the distance:")
end)

case("no distance with no place, another continent, inside the tram, or a position withheld", function()
	start()
	Prompt.Show("Use your Hearthstone", nil, { kind = "teleport" })
	is(distance(), nil)
	Prompt.Show("Take the boat", nil, { kind = "boat", place = ahead(50, 1) })
	is(distance(), nil, "another map:")
	client.player.map = 369
	Prompt.Show("Take the tram", nil, { kind = "tram", place = ahead(50, 369) })
	is(distance(), nil, "in the tram:")
	client.player.map = 0
	Prompt.Show("Take the lift", nil, { kind = "lift", place = ahead(50) })
	is(distance(), "50 yd")
	client.secret("position")
	run(0.3)
	is(distance(), nil, "withheld:")
	client.secret(false)
	run(0.3)
	is(distance(), "50 yd")
end)

case("watching the distance allocates nothing while you stand", function()
	start()
	Prompt.Show("Take the lift", nil, { kind = "lift", place = ahead(50) })
	run(2)
	local update = assert(frame.scripts.OnUpdate, "not watching")
	collectgarbage()
	collectgarbage("stop")
	local before = collectgarbage("count")
	for _ = 1, 600 do update(frame, 1 / 60) end
	local grown = collectgarbage("count") - before
	collectgarbage("restart")
	assert(grown < 1, "allocated " .. grown .. " KB")
end)

case("a warning over a standing instruction: its own tint and icon, and back without a pulse", function()
	start()
	Prompt.Show("Take the boat", "leaves in under a minute", { kind = "boat", place = ahead(50) })
	run(1.2)
	local calm = { unpack(Prompt.panel.color) }
	Prompt.Flash("I can't draw the line here, follow the map", 3)
	is(Prompt.title.text, "I can't draw the line here, follow the map")
	is(Prompt.icon.atlas, "Waypoint-MapPin-Untracked")
	is(Prompt.detail:IsShown(), false)
	is(distance(), nil)
	assert(Prompt.panel.color[1] > calm[1] + 0.1, "no warning tint")
	assert(Prompt.accent.color[1] == 1 and Prompt.accent.color[2] > 0.4, "no warning accent")
	is(pulsing(), true)
	run(3.5)
	is(Prompt.title.text, "Take the boat")
	is(Prompt.icon.atlas, "flightmasterferry")
	is(Prompt.detail.text, "leaves in under a minute")
	is(distance(), "50 yd")
	is(Prompt.panel.color[1], calm[1])
	is(pulsing(), false, "pulsed on the way back:")
end)

case("the accent is the line's colour, and changes with it", function()
	start()
	local blue = Navi.Line.BLUE
	Prompt.Show("Take the lift")
	is(Prompt.accent.color[1], blue[1])
	is(Prompt.accent.color[3], blue[3])
	Navi.Settings.Set("lineColor", { 0.2, 0.9, 0.1 })
	is(Prompt.accent.color[1], 0.2)
	is(Prompt.accent.color[2], 0.9)
	is(Prompt.glow.textures[1].color[2], 0.9)
end)

case("in combat the card stays as the words did, hide in combat or not", function()
	start()
	Navi.Settings.Set("hideInCombat", true)
	Prompt.Show("Take the lift")
	run(1)
	client.combat = true
	client.fire("PLAYER_REGEN_DISABLED")
	run(0.2)
	is(frame:IsShown(), true)
	is(frame.alpha, 1)
	is(frame.parent, UIParent)
end)

case("hidden again, nothing runs, even when hidden mid-pulse", function()
	start()
	Prompt.Show("Take the lift", nil, { kind = "lift", place = ahead(50) })
	run(0.05)
	Prompt.Hide()
	run(0.5)
	is(frame:IsShown(), false)
	is(frame.scripts.OnUpdate, nil)
	is(Prompt.glow.scripts.OnUpdate, nil)
	is(pulsing(), false)
end)

assert(#failures == 0, #failures .. " case(s) failed")

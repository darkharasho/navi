-- The world map: Alt-click, the destination marker and the route drawn there. The engine is scripted, as in
-- trip_spec, except for the last case.
jit.off() -- the game's Lua has no compiler, and the planning budget is timed

local client, Navi, Engine, Trip, Map, Camera

local script, changes

local function start(real)
	client = dofile("tests/client.lua")
	OpenMapAPI, Questie = nil, nil
	Navi = client.login()
	Engine, Trip, Map, Camera = Navi.Engine, Navi.Trip, Navi.Map, Navi.Camera
	script = { index = 1 }
	if not real then
		local listener
		Engine.OnChange = function(fn) listener = fn end
		Engine.LoadMaps = function() return true end
		Engine.Go = function(point) script.goal = point end
		Engine.Clear = function()
			local had = script.goal
			script.goal, script.legs = nil, nil
			if had and listener then listener("cleared") end
		end
		Engine.Goal = function() return script.goal end
		Engine.Plan = function()
			if script.goal and script.legs then return { legs = script.legs }, script.index end
			return nil, 1
		end
		Engine.Status = function() return script.searching == true end
		script.report = function(reason)
			listener(reason or "times")
			client.step(2)
		end
	end
	changes = {}
	Map.Init()
end

local function is(got, want, message)
	if got ~= want then
		error((message or "") .. " wanted " .. tostring(want) .. ", got " .. tostring(got), 2)
	end
end

local function near(got, want, message, slack)
	if not got or math.abs(got - want) > (slack or 1e-6) then
		error((message or "") .. " wanted " .. tostring(want) .. ", got " .. tostring(got), 2)
	end
end

local failures = {}
local function case(name, fn)
	local ok, problem = pcall(function()
		start()
		fn()
	end)
	if not ok then
		failures[#failures + 1] = name
		print("FAIL " .. name .. ": " .. tostring(problem))
	else
		print("ok   " .. name)
	end
end

local function run(seconds)
	for _ = 1, math.floor(seconds * 60 + 0.5) do client.step(1) end
end

-- zone 1429 is on continent 0, x -8000..-11000, y 1500..-1500
local function world(u, v) return -8000 - 3000 * v, 1500 - 3000 * u end

local function altClick(u, v, button)
	client.step(1) -- separate clicks are never in one frame
	client.point(u, v)
	client.keys.alt = true
	local took = client.click(button)
	client.keys.alt = false
	return took
end

local function goalIs(map, x, y)
	local goal = Trip.Snapshot().goal
	if not goal then error("no trip", 2) end
	is(goal.map, map, "map:")
	near(goal.x, x, "x:", 1e-3)
	near(goal.y, y, "y:", 1e-3)
end

local function shownLines()
	local list = {}
	for _, line in ipairs(Map.layer and Map.layer.lines or {}) do
		if line:IsShown() then list[#list + 1] = line end
	end
	return list
end

-- a line's ends as fractions of the canvas, and its length on screen
local function ends(line)
	local w, h = client.canvas:GetWidth(), client.canvas:GetHeight()
	is(line.from[1], "TOPLEFT", "start anchored")
	is(line.from[2], client.canvas, "to the canvas")
	local x1, y1, x2, y2 = line.from[3], line.from[4], line.to[3], line.to[4]
	local length = math.sqrt((x2 - x1) ^ 2 + (y2 - y1) ^ 2) * client.canvas:GetScale()
	return x1 / w, -y1 / h, x2 / w, -y2 / h, length
end

local function point(u, v, map)
	local x, y = world(u, v)
	return { map = map or 0, x = x, y = y }
end

local function walk(points, extra)
	local leg = {
		mode = "walk", from = points[1], to = points[#points], walkPoints = points, measured = true, walkDrawn = true,
	}
	for k, v in pairs(extra or {}) do leg[k] = v end
	return leg
end

local function ride(from, to) return { mode = "flight", from = from, to = to } end

local function go(legs, u, v)
	client.openMap()
	altClick(u or 0.9, v or 0.5)
	script.legs = legs
	script.report("route")
end

---------------------------------------------------------------- clicks
case("Alt-click starts a trip at the clicked world point, and marks it at once", function()
	client.openMap()
	is(altClick(0.25, 0.75), true, "the click is taken")
	goalIs(0, world(0.25, 0.75))
	is(script.goal.map, 0)
	is(Map.marker:IsVisible(), true, "marker")
	is(Map.layer:GetFrameLevel(), 10, "the route lies with the map's points of interest")
	is(Map.marker:GetFrameLevel(), 20, "the marker where the game's own waypoint pin goes")
	local x, y = Map.marker:GetCenter()
	near(x * client.canvas:GetEffectiveScale() / UIParent:GetEffectiveScale(), 100 + 250, "marker x", 1e-3)
	near(y * client.canvas:GetEffectiveScale() / UIParent:GetEffectiveScale(), 700 - 0.75 * 667, "marker y", 1e-3)
end)

case("plain, Shift, Ctrl and right clicks do nothing and are left to the map", function()
	client.openMap()
	client.point(0.5, 0.5)
	is(client.click(), false, "plain")
	for _, keys in ipairs({ { "shift" }, { "ctrl" }, { "alt", "shift" }, { "alt", "ctrl" } }) do
		for _, key in ipairs(keys) do client.keys[key] = true end
		is(client.click(), false, table.concat(keys, "+"))
		is(client.pinAction("Click"), false, table.concat(keys, "+") .. " on a pin")
		for _, key in ipairs(keys) do client.keys[key] = false end
	end
	is(altClick(0.5, 0.5, "RightButton"), false, "right")
	is(Trip.Active(), false)
	is(Map.marker:IsVisible(), false)
end)

case("Alt-click within 12 screen units of the marker cancels; farther away picks again", function()
	for _, zoom in ipairs({ 1, 3 }) do
		client.zoom(zoom)
		client.openMap()
		altClick(0.3, 0.3)
		client.cursor.x = client.cursor.x + 11.5
		client.step(1)
		client.keys.alt = true
		is(client.click(), true, "taken")
		client.keys.alt = false
		is(Trip.Active(), false, "cancelled at zoom " .. zoom)
		is(Map.marker:IsVisible(), false, "marker gone")

		altClick(0.3, 0.3)
		client.cursor.x = client.cursor.x + 12.5
		client.step(1)
		client.keys.alt = true
		client.click()
		client.keys.alt = false
		is(Trip.Active(), true, "a new trip at zoom " .. zoom)
		local x = world(0.3 + 12.5 / (1000 * zoom), 0.3)
		goalIs(0, x, select(2, world(0.3 + 12.5 / (1000 * zoom), 0.3)))
		Trip.Cancel()
	end
end)

case("a secret cursor picks nothing and errors nowhere", function()
	client.openMap()
	client.keys.alt = true
	client.point(0.5, 0.5)
	client.secret("cursor")
	is(client.click(), true, "still our click")
	client.pinAction("Click")
	is(Trip.Active(), false)

	client.secret(false)
	client.step(1)
	client.click()
	client.step(1)
	client.secret("cursor")
	client.click()
	client.secret(false)
	is(Trip.Active(), true, "an unreadable cursor is not taken for one on the marker")
end)

case("Alt-click on one of the map's own pins goes to the spot under the cursor", function()
	client.openMap()
	client.point(0.4, 0.6)
	client.keys.alt = true
	is(client.pinAction("Down"), true, "the press is taken")
	is(Trip.Active(), false, "a press picks nothing")
	is(client.pinAction("Up"), false, "the release is the map's")
	is(client.pinAction("Click"), true)
	goalIs(0, world(0.4, 0.6))
end)

case("a pin that passes its click on to the canvas picks once, in either order", function()
	for _, order in ipairs({ "pin first", "canvas first" }) do
		client.openMap()
		client.point(0.4, 0.6)
		client.step(1)
		client.keys.alt = true
		client.clickPin(order)
		is(Trip.Active(), true, order)
		client.step(1)
		client.clickPin(order)
		is(Trip.Active(), false, order .. ", the next click on the marker")
		client.keys.alt = false
	end
end)

---------------------------------------------------------------- Questie
local function icon(fields)
	local f = CreateFrame("Button", nil, client.canvas)
	f.miniMapIcon, f.data, f.UiMapID, f.x, f.y = false, {}, 1429, 62.5, 37.5
	for k, v in pairs(fields or {}) do f[k] = v end
	return f
end

local function press(focus, key)
	client.step(1)
	client.foci = { focus }
	client.keys[key or "alt"] = true
	client.fire("GLOBAL_MOUSE_DOWN", "LeftButton")
	client.keys[key or "alt"] = false
end

case("Alt-click on a Questie icon goes to the icon's own spot, not the cursor's", function()
	Questie = {} -- loaded after Navi
	client.openMap()
	client.point(0.1, 0.1)
	press(icon())
	goalIs(0, world(0.625, 0.375))
	press(icon())
	is(Trip.Active(), true, "the cursor is not on the marker, so the icon is picked again")
	client.point(0.625, 0.375)
	press(icon())
	is(Trip.Active(), false, "on the marker it cancels")
end)

case("other clicks on icons, minimap icons and other frames are left alone", function()
	Questie = {}
	client.openMap()
	press(icon(), "shift")
	press(icon(), "ctrl")
	press(icon({ miniMapIcon = true }))
	press(CreateFrame("Button", nil, client.canvas))
	client.foci = { icon() }
	client.keys.alt = true
	client.fire("GLOBAL_MOUSE_DOWN", "RightButton")
	client.keys.alt = false
	is(Trip.Active(), false)
end)

---------------------------------------------------------------- OpenMap
-- the stitched map shows a place of zone 1430 under the cursor while the hidden map underneath is 1429
local function openMap(extra)
	local api = {
		major = 1, version = 7,
		IsStitched = function() return true end,
		CursorPosition = function() return 0.3, 0.4 end,
		MapAt = function() return 1430 end,
		MapFromWorld = function(_, u, v) return u, v end,
		ArtTopLevel = function() return 300 end,
		CanvasFromWorldPos = function(map, x, y)
			if map == 0 then return (1500 - y) / 3000, (-8000 - x) / 3000 end
			return 1 + (2000 - y) / 4000, (7000 - x) / 4000
		end,
	}
	for k, v in pairs(extra or {}) do api[k] = v end
	OpenMapAPI = api -- loaded after Navi
	return api
end

case("with OpenMap's stitched map up, the point comes from OpenMap, not the hidden map", function()
	openMap()
	client.openMap(1429)
	altClick(0.9, 0.9)
	goalIs(1, 7000 - 4000 * 0.4, 2000 - 4000 * 0.3)
	is(Map.marker:IsVisible(), true, "a goal past the hidden map's edge is still marked")
	is(Map.layer:GetFrameLevel() > 300, true, "above OpenMap's art")
end)

case("with no place under OpenMap's cursor the Alt-click is swallowed", function()
	openMap({ MapAt = function() end })
	client.openMap()
	is(altClick(0.9, 0.9), true)
	is(Trip.Active(), false)
end)

case("on the stitched map the route runs on across both continents", function()
	openMap()
	go({
		walk({ point(0.5, 0.5), point(0.9, 0.5) }),
		ride(point(0.9, 0.5), { map = 1, x = 5000, y = 0 }),
	})
	local far = 0
	for _, line in ipairs(shownLines()) do
		local _, _, u = ends(line)
		far = math.max(far, u)
	end
	is(far > 1.3, true, "drawn past the hidden map's edge")
end)

-- OpenMap's icons hang off the scroll container, beside the canvas: pinRoot, a frame a set, a cell, the pin
local function pinRoot()
	if not client.pinRoot then
		client.pinRoot = CreateFrame("Frame", nil, WorldMapFrame.ScrollContainer)
	end
	return client.pinRoot
end

local function icon_of_openmap(u, v, data)
	local set = CreateFrame("Frame", nil, pinRoot())
	local cell = CreateFrame("Frame", nil, set)
	local p = CreateFrame("Button", nil, cell)
	p:SetSize(16, 16)
	p:SetFrameLevel(320)
	p.u, p.v, p.data, p.look, p.Icon = u, v, data, {}, p:CreateTexture()
	return p
end

-- one Alt-click deletes: a map pin of the player's, or the marker of the waypoint
local function pin(u, v, data)
	local p = icon_of_openmap(u, v, data)
	p.ctrlClick = true
	return p
end

local function hover(p)
	GameTooltip:SetOwner(p)
	GameTooltip:Show()
end

local function release(button)
	client.step(1)
	local shield = Map.shield
	shield.mouseOver = true
	shield:GetScript("OnMouseDown")(shield, button or "LeftButton")
	shield:GetScript("OnMouseUp")(shield, button or "LeftButton")
end

case("with Alt held over an OpenMap pin a shield takes the click, and the trip goes to the pin", function()
	openMap({ MapAt = function(u) return u < 1 and 1430 or 1429 end })
	client.openMap()
	local p = pin(0.25, 0.35, { map = 1430, x = 0.25, y = 0.35 })
	hover(p)
	is(Map.shield and Map.shield:IsShown() or false, false, "not without Alt")
	client.key("alt", true)
	client.foci = { p }
	client.key("alt", true)
	is(Map.shield:IsVisible(), true, "Alt pressed over the pin")
	is(Map.shield.over, p, "covers it")
	is(Map.shield:GetFrameLevel() > p:GetFrameLevel(), true, "and is above it")
	is(Map.shield.mouse, true, "takes the mouse")
	release()
	goalIs(1, 7000 - 4000 * 0.35, 2000 - 4000 * 0.25)
	client.key("alt", false)
	is(Map.shield:IsShown(), false, "gone with Alt")

	Trip.Cancel()
	client.keys.alt = true
	hover(p)
	is(Map.shield:IsVisible(), true, "hovered with Alt already held")
	Map.shield:GetScript("OnLeave")(Map.shield)
	is(Map.shield:IsShown(), false, "gone when the cursor leaves")
end)

case("OpenMap's other icons give way too, and the trip goes to the spot under the cursor", function()
	openMap()
	client.openMap()
	local flight = icon_of_openmap(0.25, 0.35)
	client.keys.alt = true
	hover(flight)
	is(Map.shield and Map.shield:IsVisible() or false, true, "covered")
	release()
	goalIs(1, 7000 - 4000 * 0.4, 2000 - 4000 * 0.3)
end)

case("nothing else is covered, and Ctrl is left to OpenMap", function()
	openMap()
	client.openMap()
	client.keys.alt = true
	local other = CreateFrame("Button", nil, client.canvas)
	other.u, other.v = 0.2, 0.2
	hover(other)
	is(Map.shield and Map.shield:IsShown() or false, false, "another addon's frame")
	client.keys.ctrl = true
	hover(pin(0.25, 0.35))
	is(Map.shield and Map.shield:IsShown() or false, false, "Ctrl")
end)

case("a shield left up does nothing without Alt alone, and goes", function()
	openMap()
	client.openMap()
	for _, keys in ipairs({ {}, { "alt", "shift" }, { "alt", "ctrl" } }) do
		client.keys.alt = true
		hover(pin(0.25, 0.35))
		is(Map.shield:IsShown(), true, "up")
		client.keys.alt = false -- and nothing says so
		for _, key in ipairs(keys) do client.keys[key] = true end
		release()
		is(Trip.Active(), false, "no trip with " .. table.concat(keys, "+"))
		is(Map.shield:IsShown(), false, "hidden with " .. table.concat(keys, "+"))
		for _, key in ipairs(keys) do client.keys[key] = false end
	end
end)

case("a forbidden frame under the cursor is not read", function()
	openMap()
	client.openMap()
	local forbidden = setmetatable({ IsForbidden = function() return true end }, {
		__index = function(_, key) error("read " .. key .. " of a forbidden frame") end,
	})
	client.foci = { forbidden }
	client.key("alt", true)
	hover(forbidden)
end)

---------------------------------------------------------------- the route
case("each leg is drawn in the line's blue, walks solid and rides dashed", function()
	go({
		walk({ point(0.1, 0.1), point(0.1, 0.5), point(0.3, 0.5) }),
		ride(point(0.3, 0.5), point(0.9, 0.5)),
	})
	local solid, dashes = 0, {}
	for _, line in ipairs(shownLines()) do
		for i = 1, 3 do near(line.color[i], Navi.Line.BLUE[i], "blue") end
		local u1, v1, u2, v2, length = ends(line)
		if math.abs(v1 - 0.5) < 1e-6 and math.abs(v2 - 0.5) < 1e-6 and math.min(u1, u2) >= 0.3 - 1e-6 then
			dashes[#dashes + 1] = { math.min(u1, u2), math.max(u1, u2), length }
		else
			solid = solid + length
		end
	end
	-- the walk goes round its corner, the whole of it (less what decimating cuts off the corner)
	near(solid, 0.4 * 667 + 0.2 * 1000, "walk length", 6)
	is(#dashes > 5, true, "dashes")
	table.sort(dashes, function(a, b) return a[1] < b[1] end)
	for i = 2, #dashes do is(dashes[i][1] - dashes[i - 1][2] > 0.001, true, "gap before dash " .. i) end
end)

case("legs without heights or walk points are drawn straight between their ends", function()
	go({
		{ mode = "walk", from = point(0.1, 0.2), to = point(0.5, 0.2) },
		walk({ point(0.5, 0.2), point(0.5, 0.9), point(0.7, 0.2) }, { measured = false, walkPlaceholder = true }),
		walk({ point(0.7, 0.2), point(0.7, 0.8) }),
		{ mode = "boat", from = point(0.7, 0.8), to = {} },
	})
	local total = 0
	for _, line in ipairs(shownLines()) do
		local _, v1, _, v2, length = ends(line)
		is(v1 < 0.81 and v2 < 0.81, true, "no detour")
		total = total + length
	end
	near(total, 400 + 200 + 0.6 * 667, "length", 1e-3)
end)

case("legs already done are not drawn", function()
	script.index = 2
	go({ walk({ point(0.1, 0.1), point(0.5, 0.1) }), walk({ point(0.5, 0.1), point(0.5, 0.5) }) })
	for _, line in ipairs(shownLines()) do
		local u1 = ends(line)
		near(u1, 0.5, "only the second leg")
	end
	is(#shownLines() > 0, true)
end)

case("only what falls on the open map is drawn", function()
	go({
		walk({ point(0.5, 0.5), point(1.5, 0.5) }),
		ride(point(1.5, 0.5), { map = 1, x = 5000, y = 0 }),
		walk({ { map = 1, x = 5000, y = 0 }, { map = 1, x = 4000, y = 0 } }),
	})
	local reach = 0
	for _, line in ipairs(shownLines()) do
		local u1, v1, u2, v2 = ends(line)
		for _, n in ipairs({ u1, v1, u2, v2 }) do is(n > -1e-6 and n < 1 + 1e-6, true, "on the canvas") end
		reach = math.max(reach, u1, u2)
	end
	near(reach, 1, "up to the edge")
end)

case("at most one line per 6 screen units, at any zoom", function()
	local points = {}
	for i = 0, 2000 do points[#points + 1] = point(0.1 + i / 4000, 0.5 + 0.001 * (i % 2)) end
	go({ walk(points) })
	for _, zoom in ipairs({ 1, 4 }) do
		client.zoom(zoom)
		client.step(2)
		local lines, total = shownLines(), 0
		for _, line in ipairs(lines) do
			local _, _, _, _, length = ends(line)
			is(length >= 6 - 1e-6, true, "length " .. length)
			near(line.thickness * zoom, 3, "as thick on screen")
			total = total + length
		end
		is(#lines <= total / 6, true, #lines .. " lines")
		near(total, 500 * zoom, "the whole walk", 6 * zoom)
	end
end)

case("nothing is drawn or updated while the map is closed", function()
	client.openMap()
	altClick(0.9, 0.5)
	client.closeMap()
	local looks, project = 0, Engine.Project
	Engine.Project = function(...)
		looks = looks + 1
		return project(...)
	end
	script.legs = { walk({ point(0.1, 0.5), point(0.9, 0.5) }) }
	script.report("route")
	run(2)
	is(Map.layer:IsVisible(), false)
	is(looks, 0, "projections")
	is(#shownLines(), 0, "lines")
	client.openMap()
	is(#shownLines() > 0, true, "drawn on opening")
end)

case("there is no OnUpdate on the map without a trip", function()
	client.openMap()
	client.step(5)
	is(Map.layer:GetScript("OnUpdate"), nil, "before")
	altClick(0.9, 0.5)
	is(Map.layer:GetScript("OnUpdate") ~= nil, true, "during")
	Trip.Cancel()
	is(Map.layer:GetScript("OnUpdate"), nil, "after")
	is(#shownLines(), 0)
end)

case("another map is drawn anew, and so is a newly measured walk", function()
	local leg = { mode = "walk", from = point(0.1, 0.5), to = point(0.9, 0.5) }
	go({ leg })
	client.openMap()
	WorldMapFrame.mapID = 1430
	client.step(2)
	is(#shownLines(), 0, "nothing of it is on the other continent")
	is(Map.marker:IsShown(), false, "nor the marker")
	WorldMapFrame.mapID = 1429
	client.step(2)
	leg.walkPoints, leg.measured = { point(0.1, 0.5), point(0.5, 0.9), point(0.9, 0.5) }, true
	run(0.6)
	local low = 0
	for _, line in ipairs(shownLines()) do
		local _, v = ends(line)
		low = math.max(low, v)
	end
	is(low > 0.8, true, "follows the measured walk")
end)

case("the old route stays while a new one is searched for, and goes with a new destination", function()
	go({ walk({ point(0.1, 0.5), point(0.9, 0.5) }) })
	script.legs, script.searching = nil, true
	script.report("route")
	run(0.6)
	is(#shownLines() > 0, true, "kept")
	altClick(0.2, 0.2)
	is(#shownLines(), 0, "another destination")
end)

case("arriving takes the marker and the route away", function()
	go({ walk({ point(0.1, 0.5), point(0.9, 0.5) }) })
	script.report("arrived")
	is(Trip.Active(), false)
	is(Map.marker:IsVisible(), false)
	is(#shownLines(), 0)
end)

---------------------------------------------------------------- the game's waypoint pin
local function waypointPin()
	local p = CreateFrame("Frame", nil, client.canvas)
	client.pins.WaypointLocationPinTemplate = { p }
	return p
end

-- the trip's own frames run the camera
local function camera()
	run(0.5)
	is(client.waypoint ~= nil, true, "the camera has placed its waypoint")
end

case("the camera's waypoint pin is transparent on the map while a trip runs, and restored after", function()
	local p = waypointPin()
	client.openMap()
	altClick(0.9, 0.5)
	camera()
	is(p:GetAlpha(), 0, "during")
	Trip.Cancel()
	is(p:GetAlpha(), 1, "cancelled")

	altClick(0.9, 0.5)
	client.step(2)
	is(p:GetAlpha(), 0, "a second trip")
	client.closeMap()
	script.report("arrived")
	is(p:GetAlpha(), 1, "arrived with the map closed")

	client.openMap()
	altClick(0.9, 0.5)
	client.step(2)
	Camera.Stop()
	client.step(2)
	is(p:GetAlpha(), 1, "the camera gave the waypoint back")
end)

case("a waypoint of the player's own is never hidden", function()
	local p = waypointPin()
	C_Map.SetUserWaypoint(UiMapPoint.CreateFromCoordinates(1429, 0.2, 0.2))
	client.openMap()
	client.step(5)
	is(p:GetAlpha(), 1, "no trip")
	Camera.Update = function() return false end -- it places no waypoint of its own
	altClick(0.9, 0.5)
	client.step(5)
	is(p:GetAlpha(), 1, "a trip the camera has not started for")
end)

case("OpenMap's marker of the camera's waypoint is transparent too", function()
	openMap()
	local marker = pin(0.5, 0.5)
	local saved = pin(0.6, 0.6, { map = 1430, x = 0.6, y = 0.6 })
	client.openMap()
	altClick(0.9, 0.5)
	camera()
	is(marker:GetAlpha(), 0, "marker")
	is(saved:GetAlpha(), 1, "the player's pin")
	Trip.Cancel()
	is(marker:GetAlpha(), 1, "restored")
end)

case("Alt-click on OpenMap's marker of the camera's waypoint goes to the spot under the cursor", function()
	openMap()
	local marker = pin(0.5, 0.5)
	client.openMap()
	altClick(0.9, 0.5)
	camera()
	local waypoint = C_Map.GetUserWaypoint()
	client.keys.alt = true
	hover(marker)
	is(Map.shield and Map.shield:IsVisible() or false, true, "covered")
	release()
	client.keys.alt = false
	goalIs(1, 5400, 800) -- the cursor's spot on zone 1430
	is(C_Map.GetUserWaypoint(), waypoint, "the waypoint was left alone")
end)

case("OpenMap's marker is found on its own view in combat", function()
	openMap()
	local view = CreateFrame("Frame", nil, WorldMapFrame.ScrollContainer)
	pinRoot().parent = view -- as S.Rehost moves it
	view.children = { pinRoot() }
	table.remove(WorldMapFrame.ScrollContainer.children)
	local marker = pin(0.5, 0.5)
	Camera.Owns = function() return true end
	client.openMap()
	altClick(0.9, 0.5)
	client.step(2)
	is(marker:GetAlpha(), 0, "marker")
end)

-- how often the children of a frame are asked for
local function walks(frame)
	local count = { 0 }
	local children = frame.GetChildren
	frame.GetChildren = function(self)
		count[1] = count[1] + 1
		return children(self)
	end
	return count
end

case("OpenMap's marker made with nothing more said is still found", function()
	openMap()
	pinRoot()
	Camera.Owns = function() return true end
	client.openMap()
	altClick(0.9, 0.5)
	client.step(5)
	local marker = pin(0.5, 0.5)
	run(1.1)
	is(marker:GetAlpha(), 0, "marker")
end)

case("the walk for OpenMap's marker is rare, skips the canvas, and ends once it is found", function()
	openMap()
	local root = walks(pinRoot())
	local art = walks(client.canvas)
	Camera.Owns = function() return true end
	client.openMap()
	altClick(0.9, 0.5)
	for _ = 1, 30 do
		client.fire("USER_WAYPOINT_UPDATED")
		client.step(1)
	end
	is(root[1] <= 1, true, "walks in half a second without a marker: " .. root[1])
	pin(0.5, 0.5)
	run(1.1)
	local found = root[1]
	for _ = 1, 30 do
		client.fire("USER_WAYPOINT_UPDATED")
		client.step(1)
	end
	run(2)
	is(root[1], found, "walks after it was found")
	is(art[1], 0, "walks of the canvas")
end)

---------------------------------------------------------------- with the real engine
do
	local ok, problem = pcall(function()
		start(true)
		client.useZones(NaviPathData.ns.Zones)
		client.player.map, client.player.x, client.player.y = 1, -3825, -4516
		local zone = client.maps
		client.openMap(C_Map.GetBestMapForUnit("player"))
		local m = zone[WorldMapFrame.mapID]
		local y = client.player.y
		altClick((m.west - y) / m.width, (m.north - (client.player.x + 250)) / m.height)
		is(Trip.Active(), true, "started")
		run(8)
		is(#shownLines() > 0, true, "a route is drawn")
		is(Map.marker:IsVisible(), true)
	end)
	if ok then
		print("ok   a real trip draws on the map")
	else
		failures[#failures + 1] = "real"
		print("FAIL a real trip draws on the map: " .. tostring(problem))
	end
end

if #failures > 0 then os.exit(1) end

-- The world map: Alt-click picks the destination, and the marker and route are drawn there. Everything drawn is on
-- frames of our own; of the map's and other addons' frames only the waypoint pins' transparency is changed.
local _, Navi = ...

local Engine, Trip, Camera, Line = Navi.Engine, Navi.Trip, Navi.Camera, Navi.Line
local Usable = Engine.Usable

local sqrt, max, min = math.sqrt, math.max, math.min

-- in screen units
local NEAR = 12 -- an Alt-click this close to the marker cancels
local STEP = 6 -- the shortest line drawn along a walk
local DASH, GAP = 8, 6
local THICK, MARKER, RIM = 3, 12, 16

local PRIORITY = 200 -- ahead of the map's waypoint pin (90) and OpenMap's pin dropping (100)
local LOOK = 0.5 -- seconds between looks for a plan that changed with nothing said
local ART = 10 -- frame levels over OpenMap's stitched art, past its icons
local SEEK = 1 -- seconds between walks of OpenMap's frames while its waypoint marker is not found
local CIRCLE = "Interface\\CharacterFrame\\TempPortraitAlphaMask"
local PIN = "WaypointLocationPinTemplate"

local Map = {}
Navi.Map = Map

local world -- the game's world map frame
local layer, marker, shield
local pool, used = {}, 0
local kept, keptFor -- the legs last planned, and the destination they lead to
local drawnFor -- what the drawing on the map was made from
local since = 0
local hidden = {} -- pins made transparent
local theirs -- OpenMap's marker of the waypoint, once found
local unfound = 0 -- seconds since it was last looked for in vain
local picked -- when the last pick was made

-- OpenMap's API while its stitched map is the one shown
local function Stitched()
	local api = OpenMapAPI
	if type(api) == "table" and api.major == 1 and api.IsStitched and api.CanvasFromWorldPos and api.IsStitched() == true then
		return api
	end
end

-- where the route on show leads: a trip's end, or your body
local function Goal()
	local goal = Trip.Snapshot().goal
	return goal and (Trip.Active() or goal.corpse) and goal or nil
end

---------------------------------------------------------------- picking
-- the cursor in screen units
local function Cursor()
	local x, y = GetCursorPosition()
	local scale = UIParent:GetEffectiveScale()
	if Usable(x) and Usable(y) and Usable(scale) then return x / scale, y / scale end
end

local function OnMarker()
	if not marker:IsVisible() then return false end
	local x, y = Cursor()
	local mx, my = marker:GetCenter()
	if not (x and Usable(mx) and Usable(my)) then return false end
	local k = marker:GetEffectiveScale() / UIParent:GetEffectiveScale()
	return (mx * k - x) ^ 2 + (my * k - y) ^ 2 <= NEAR ^ 2
end

local function TryPick(uiMap, x, y)
	-- a pin that passes its click on has the canvas hear it too, in the same frame
	local now = GetTime()
	if now == picked then return end
	picked = now
	if OnMarker() then
		if not (Navi.Corpse.Dismiss() or Navi.Quests.Cancel()) then Trip.Cancel() end
		return
	end
	if not (Usable(uiMap) and Usable(x) and Usable(y)) then return end
	local map, wx, wy = Engine.MapPoint(uiMap, x, y)
	if map then Trip.Start({ map = map, x = wx, y = wy }) end
end

local function Pick(...)
	local ok, problem = pcall(TryPick, ...)
	if not ok then Navi.Fail("map", problem) end
end

-- a place on OpenMap's stitched world
local function PickStitched(api, u, v)
	local uiMap = Usable(u) and Usable(v) and api.MapAt(u, v)
	if not uiMap then return Pick() end
	Pick(uiMap, api.MapFromWorld(uiMap, u, v))
end

-- the spot under the cursor; x and y are it on the map's own canvas, which OpenMap's stitched map runs past
local function PickCursor(x, y)
	local api = Stitched()
	if api then return PickStitched(api, api.CursorPosition()) end
	Pick(world:GetMapID(), x, y)
end

local function AltOnly()
	return IsAltKeyDown() and not IsShiftKeyDown() and not IsControlKeyDown()
end

local function OnCanvasClick(_, button, x, y)
	if button ~= "LeftButton" or not AltOnly() then return false end
	PickCursor(x, y)
	return true
end

-- the map's own pins take their clicks before the canvas does
local function OnPinAction(_, action, button)
	if button ~= "LeftButton" or not AltOnly() then return false end
	if action == MapCanvasMixin.MouseAction.Click then
		-- the map does arithmetic on the cursor, so look first that it can be read
		local x, y
		if Cursor() then x, y = world:GetNormalizedCursorPosition() end
		PickCursor(x, y)
	end
	return action ~= MapCanvasMixin.MouseAction.Up
end

-- Questie's icons keep their clicks to themselves, so they are heard as the button goes down
local function OnIconPress()
	if not (Questie and AltOnly() and world:IsVisible() and world.ScrollContainer:IsMouseOver()) then return end
	for _, frame in ipairs(GetMouseFoci()) do
		if not frame:IsForbidden() and frame.miniMapIcon == false and type(frame.data) == "table" then
			local uiMap, x, y = frame.UiMapID, frame.x, frame.y
			if type(uiMap) == "number" and type(x) == "number" and type(y) == "number" then
				return Pick(uiMap, x / 100, y / 100)
			end
		end
	end
end

---------------------------------------------------------------- OpenMap's icons
-- OpenMap's icons take their clicks in their own scripts, and Alt-click deletes its pins. While Alt alone is held
-- over one, a frame of ours lies over it and takes the click instead.
local function OpenMapIcon(frame)
	return type(frame) == "table" and not (frame.IsForbidden and frame:IsForbidden())
		and type(frame.u) == "number" and type(frame.v) == "number"
		and type(frame.look) == "table" and type(frame.Icon) == "table"
end

-- A pin that Alt-click would delete is itself the place; any other icon is only in the way of the spot under
-- the cursor. So is the marker of the waypoint we are using, which stands for nothing of the player's: it is
-- the one of those pins that holds no note.
local function PickIcon(icon)
	local api = OpenMapAPI
	if not api then return end
	if icon.ctrlClick and not (icon.data == nil and Camera.Owns()) then return PickStitched(api, icon.u, icon.v) end
	PickCursor()
end

local function Shield(frame)
	if not shield then
		shield = CreateFrame("Frame", nil, world:GetCanvas())
		shield:Hide()
		shield:EnableMouse(true)
		shield:SetScript("OnLeave", shield.Hide)
		shield:SetScript("OnMouseDown", function(self, button)
			-- the release of Alt may have gone unheard
			if not AltOnly() then return self:Hide() end
			self.pressed = button == "LeftButton"
		end)
		shield:SetScript("OnMouseUp", function(self, button)
			if not AltOnly() then return self:Hide() end
			if button == "LeftButton" and self.pressed and self.icon and self:IsMouseOver() then
				PickIcon(self.icon)
			end
			self.pressed = false
		end)
		Map.shield = shield
	end
	shield.icon, shield.pressed = frame, false
	shield:ClearAllPoints()
	shield:SetAllPoints(frame)
	shield:SetFrameStrata(frame:GetFrameStrata())
	shield:SetFrameLevel(frame:GetFrameLevel() + 5)
	shield:Show()
end

local function OverIcon(frame)
	if not (Stitched() and AltOnly() and OpenMapIcon(frame)) then return end
	Shield(frame)
end

local function OnModifier()
	if not AltOnly() then
		if shield then shield:Hide() end
	elseif not (shield and shield:IsShown()) then
		OverIcon(GetMouseFoci()[1])
	end
end

---------------------------------------------------------------- the waypoint pins
local function Unhide()
	for pin in pairs(hidden) do pin:SetAlpha(1) end
	wipe(hidden)
end

local function Hide(pin)
	hidden[pin] = true
	pin:SetAlpha(0)
end

-- OpenMap draws the waypoint itself: the one pin of its own that it deletes on Alt-click and holds no note.
-- Its icons hang off the scroll container, beside the canvas (on a view of its own there in combat); the canvas
-- holds only art and the map's pins.
local function FindTheirs(frame, skip)
	for _, child in ipairs({ frame:GetChildren() }) do
		if child ~= skip and not child:IsForbidden() then
			if child.ctrlClick == true and child.data == nil and child.u then return child end
			local found = FindTheirs(child, skip)
			if found then return found end
		end
	end
end

-- `elapsed` only from our OnUpdate, which is where OpenMap's marker is looked for: after every handler of the
-- event that made it, and for one made with nothing said, again after a while
local function HideWaypoint(elapsed)
	if not Camera.Owns() then return Unhide() end
	for pin in world:EnumeratePinsByTemplate(PIN) do Hide(pin) end
	if elapsed and not theirs and Stitched() then
		unfound = unfound + elapsed
		if unfound >= SEEK then
			unfound = 0
			theirs = FindTheirs(world.ScrollContainer, world:GetCanvas())
		end
	end
	if theirs then Hide(theirs) end
end

---------------------------------------------------------------- drawing
local canvas, width, height, unit -- unit: canvas units to a screen unit
local stitched, mapID
local drawnPlan

-- a world point as fractions of the canvas, or nothing when it has no place on the open map
local function Project(point)
	if not (point and Usable(point.map) and Usable(point.x) and Usable(point.y)) then return end
	if stitched then
		local u, v = stitched.CanvasFromWorldPos(point.map, point.x, point.y)
		return u, v
	end
	return Engine.Project(point, mapID)
end

local function Segment(x1, y1, x2, y2)
	used = used + 1
	local line = pool[used]
	if not line then
		line = layer:CreateLine(nil, "OVERLAY")
		line:SetColorTexture(Line.BLUE[1], Line.BLUE[2], Line.BLUE[3], 1)
		pool[used] = line
	end
	line:SetThickness(THICK * unit)
	line:SetStartPoint("TOPLEFT", canvas, x1, -y1)
	line:SetEndPoint("TOPLEFT", canvas, x2, -y2)
	line:Show()
end

-- the part of a segment on the canvas, in its fractions
local function Clip(u1, v1, u2, v2)
	local from, to, du, dv = 0, 1, u2 - u1, v2 - v1
	local function Edge(p, q)
		if p == 0 then return q >= 0 end
		local t = q / p
		if p < 0 then from = max(from, t) else to = min(to, t) end
		return from <= to
	end
	if Edge(-du, u1) and Edge(du, 1 - u1) and Edge(-dv, v1) and Edge(dv, 1 - v1) then
		return u1 + du * from, v1 + dv * from, u1 + du * to, v1 + dv * to
	end
end

-- one unbroken run of a leg, in canvas units: a line wherever it has gone STEP from the last
local function Solid(run)
	local step, n = STEP * unit, #run
	local x, y, fromX, fromY = run[1], run[2], nil, nil
	for i = 3, n, 2 do
		local nx, ny = run[i], run[i + 1]
		if (nx - x) ^ 2 + (ny - y) ^ 2 >= step ^ 2 then
			Segment(x, y, nx, ny)
			fromX, fromY, x, y = x, y, nx, ny
		end
	end
	local lastX, lastY = run[n - 1], run[n]
	if x == lastX and y == lastY then return end
	-- a short tail is taken into the line before it
	if fromX then
		used = used - 1
		Segment(fromX, fromY, lastX, lastY)
	else
		Segment(x, y, lastX, lastY)
	end
end

local function Dashed(run)
	local dash, period = DASH * unit, (DASH + GAP) * unit
	local phase = 0
	for i = 1, #run - 3, 2 do
		local x, y = run[i], run[i + 1]
		local dx, dy = run[i + 2] - x, run[i + 3] - y
		local length = sqrt(dx * dx + dy * dy)
		if length > 0 then
			local at = -phase
			while at < length do
				local a, b = max(at, 0), min(at + dash, length)
				if b > a then Segment(x + dx * a / length, y + dy * a / length, x + dx * b / length, y + dy * b / length) end
				at = at + period
			end
			phase = (phase + length) % period
		end
	end
end

local function Leg(leg)
	local points = leg.walkPoints
	if not (leg.mode == "walk" and points and #points > 1 and not leg.walkPlaceholder) then
		points = { leg.from, leg.to }
	end
	local draw = leg.mode == "walk" and Solid or Dashed
	local run = {}
	local function End()
		if #run >= 4 then draw(run) end
		run = {}
	end
	local u, v
	for i = 1, #points do
		local nu, nv = Project(points[i])
		if u and nu then
			local a, b, c, d = u, v, nu, nv
			-- the stitched map runs past its canvas; any other map ends there
			if not stitched then a, b, c, d = Clip(u, v, nu, nv) end
			if not a then
				End()
			else
				a, b, c, d = a * width, b * height, c * width, d * height
				if not (run[#run] and run[#run - 1] == a and run[#run] == b) then
					End()
					run[1], run[2] = a, b
				end
				run[#run + 1] = c
				run[#run + 1] = d
			end
		else
			End()
		end
		u, v = nu, nv
	end
	End()
end

-- the frame level the map gives a kind of pin, lifted over OpenMap's art when that is higher
local function Level(kind)
	local levels = world.GetPinFrameLevelsManager and world:GetPinFrameLevelsManager()
	local level = levels and levels:GetValidFrameLevel(kind) or canvas:GetFrameLevel() + 1
	local art = stitched and stitched.ArtTopLevel and stitched.ArtTopLevel()
	return art and max(level, art + ART) or level
end

-- the legs to draw: the last plan stays while a new one is searched for, but not past its destination
local function Legs(goal)
	if goal ~= keptFor then kept, keptFor = nil, goal end
	local plan, index = Trip.Plan()
	if plan then kept = { legs = plan.legs, from = index or 1 } end
	return kept
end

-- what a drawing depends on, to tell when it is out of date
local function State()
	local parts = { tostring(world:GetMapID()), tostring(canvas:GetWidth()), tostring(canvas:GetScale()),
		tostring(Stitched() ~= nil) }
	return table.concat(parts, " ")
end

local function Planned()
	local plan, index = Trip.Plan()
	if not plan then return "" end
	local parts = { tostring(index) }
	for _, leg in ipairs(plan.legs) do
		parts[#parts + 1] = tostring(leg) .. tostring(leg.walkPoints) .. tostring(leg.measured)
	end
	return table.concat(parts, " ")
end

local function Draw()
	used = 0
	canvas = world:GetCanvas()
	stitched, mapID = Stitched(), world:GetMapID()
	width, height = canvas:GetWidth(), canvas:GetHeight()
	local scale, screen = canvas:GetEffectiveScale(), UIParent:GetEffectiveScale()
	local goal = Goal()
	local shown = false
	if goal and Usable(mapID) and Usable(width) and Usable(height) and Usable(scale) and Usable(screen) and scale > 0 then
		unit = screen / scale
		layer:SetFrameLevel(Level("PIN_FRAME_LEVEL_AREA_POI"))
		marker:SetFrameLevel(max(Level("PIN_FRAME_LEVEL_WAYPOINT_LOCATION"), layer:GetFrameLevel() + 1))
		local route = Legs(goal)
		for i = route and route.from or 1, route and #route.legs or 0 do
			Leg(route.legs[i])
		end
		local u, v = Project(goal)
		if u and (stitched or (u >= 0 and u <= 1 and v >= 0 and v <= 1)) then
			marker:SetPoint("CENTER", canvas, "TOPLEFT", u * width, -v * height)
			marker:SetSize(RIM * unit, RIM * unit)
			marker.rim:SetSize(RIM * unit, RIM * unit)
			marker.dot:SetSize(MARKER * unit, MARKER * unit)
			shown = true
		end
		drawnPlan = Planned()
	end
	marker:SetShown(shown)
	for i = used + 1, #pool do pool[i]:Hide() end
	drawnFor = State()
end

-- Line.BLUE has changed: what is drawn and what is kept to be drawn take it
function Map.Recolor()
	local r, g, b = Line.BLUE[1], Line.BLUE[2], Line.BLUE[3]
	for _, line in ipairs(pool) do line:SetColorTexture(r, g, b, 1) end
	if marker then marker.dot:SetVertexColor(r, g, b, 1) end
end

---------------------------------------------------------------- keeping up
local Drawing = Navi.Extra("map", function()
	layer:SetScript("OnUpdate", nil)
	kept, keptFor, drawnFor = nil, nil, nil
	marker:Hide()
	for _, line in ipairs(pool) do line:Hide() end
	Unhide()
end)

-- the same function, whose errors only take the drawing away
local function Guarded(fn)
	return function(...) Drawing(fn, ...) end
end

-- runs only while a trip is on and the map is open
local OnUpdate = Guarded(function(_, elapsed)
	since = since + elapsed
	if State() ~= drawnFor then
		Draw()
	elseif since >= LOOK then
		since = 0
		if Planned() ~= drawnPlan then Draw() end
	end
	HideWaypoint(elapsed)
end)

local Refresh = Guarded(function()
	if not world:IsVisible() then return end
	Draw()
	if Goal() then HideWaypoint() end
end)

local OnTrip = Guarded(function()
	if Goal() then
		layer:SetScript("OnUpdate", OnUpdate)
	else
		layer:SetScript("OnUpdate", nil)
		kept, keptFor = nil, nil
		Unhide()
		if shield then shield:Hide() end
	end
	Refresh()
end)

local function Build()
	world = WorldMapFrame
	canvas = world:GetCanvas()
	layer = CreateFrame("Frame", nil, canvas)
	layer:SetAllPoints(canvas)
	Map.layer = layer

	marker = CreateFrame("Frame", nil, layer)
	marker:EnableMouse(false)
	marker:Hide()
	marker.rim = marker:CreateTexture(nil, "ARTWORK")
	marker.rim:SetTexture(CIRCLE)
	marker.rim:SetVertexColor(1, 1, 1, 1)
	marker.rim:SetPoint("CENTER", marker, "CENTER", 0, 0)
	marker.dot = marker:CreateTexture(nil, "OVERLAY")
	marker.dot:SetTexture(CIRCLE)
	marker.dot:SetVertexColor(Line.BLUE[1], Line.BLUE[2], Line.BLUE[3], 1)
	marker.dot:SetPoint("CENTER", marker, "CENTER", 0, 0)
	Map.marker = marker

	world:AddCanvasClickHandler(OnCanvasClick, PRIORITY)
	world:AddGlobalPinMouseActionHandler(OnPinAction, PRIORITY)

	local events = CreateFrame("Frame", nil, layer)
	events:SetScript("OnShow", function(self)
		unfound = SEEK
		-- registered anew each time, to come after the map's own waypoint pin is made
		self:RegisterEvent("USER_WAYPOINT_UPDATED")
		Refresh()
	end)
	events:SetScript("OnHide", function(self)
		self:UnregisterEvent("USER_WAYPOINT_UPDATED")
		if shield then shield:Hide() end
	end)
	events:SetScript("OnEvent", Guarded(function()
		if Goal() then HideWaypoint() end
	end))
	if events:IsVisible() then events:RegisterEvent("USER_WAYPOINT_UPDATED") end

	local input = CreateFrame("Frame")
	input:RegisterEvent("GLOBAL_MOUSE_DOWN")
	input:RegisterEvent("MODIFIER_STATE_CHANGED")
	input:SetScript("OnEvent", function(_, event, arg)
		if event == "MODIFIER_STATE_CHANGED" then
			OnModifier()
		elseif arg == "LeftButton" then
			OnIconPress()
		end
	end)
	GameTooltip:HookScript("OnShow", function(tooltip) OverIcon(tooltip:GetOwner()) end)

	Trip.OnChange(OnTrip)
	OnTrip()
end

function Map.Init()
	if not layer then Build() end
end

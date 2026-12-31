-- A fake game client. The truth it keeps (camera, player, waypoint) is what the addon has to work out.
-- World coordinates: x north, y west, yards. Heights are relative to the player's feet (flat ground).
local client = {}

local sin, cos, exp, sqrt, log, pi = math.sin, math.cos, math.exp, math.sqrt, math.log, math.pi
local W, H = 1365.33, 768
local FRAME = 1 / 60
local UI_SCALE = 0.7111 -- the overlay's effective scale; the marker's is 1

client.width, client.height = W, H
client.player = { map = 0, x = -9000, y = 100, facing = 1 }
client.camera = { yaw = 1, pitch = 0.4, zoom = 12, pivot = 1.8, collision = nil }
client.mouse = { left = false, right = false }
client.tracked, client.quest = false, 0
-- What else the player may track: { type, id } of a map pin or of content, and a vignette's GUID. Which of the two the
-- game does is not known: "replaced", where tracking any of these lets go of all else and the waypoint or a quest lets go
-- of these, or "kept", where they stay and go before the quest and the waypoint.
client.pins = "replaced"
client.mapPin, client.content, client.vignette = nil, nil, nil
client.trackings = 0 -- calls that change what is tracked
client.race, client.mounted, client.form = "Human", false, nil
client.falling, client.swimming = false, false
client.combat, client.instance = false, false
client.instanceID, client.taxi = 0, false
client.npc = nil -- the GUID of whoever you are talking to
client.onTake = nil -- hears the flight bought
client.noise = 0 -- standard deviation of the marker's position, px
client.markerHidden = false
client.late = 0 -- frames more than usual that the marker stays at the last waypoint once there is a new one
client.clock = 0
client.attempts = 0 -- calls to C_Map.SetUserWaypoint
client.uiMap = 1429
client.dead, client.ghost = false, false
client.corpse = nil -- where the body lies: map, x, y
client.corpseKnown = true -- whether the game says where
-- what the game's marker is on while a ghost: "waypoint" when one that is tracked goes before the corpse, "corpse" when
-- nothing does, "quest" when only a tracked quest does, "nothing" when it is not shown at all
client.ghostMarker = "corpse"
client.behind = nil -- the edge a marker behind the camera is held at, "top" or "bottom"; nil for where it falls
client.ground = nil -- function(map, x, y): the height of the ground, for a marker higher or lower than the player
client.level, client.faction, client.class, client.raceID = 60, "Alliance", "WARRIOR", 1

---------------------------------------------------------------- secret values
local Secret = {} -- arithmetic on these errors, as in the game
local secret = false
-- client.secret(true) hides everything; client.secret("facing") only that kind of value:
-- position, facing, zoom, marker, waypoint, quest, form, cursor, speed or radius
local function S(v, kind)
	if v ~= nil and (secret == true or secret == kind) then return setmetatable({}, Secret) end
	return v
end
function client.secret(on) secret = on end
function canaccessvalue(v) return getmetatable(v) ~= Secret end
function issecretvalue(v) return getmetatable(v) == Secret end

---------------------------------------------------------------- vectors, maps and the waypoint
local function Vector(x, y)
	return { x = x, y = y, GetXY = function(self) return self.x, self.y end }
end
function CreateVector2D(x, y) return Vector(x, y) end

local Point = { __eq = function(a, b)
	return a.uiMapID == b.uiMapID and math.abs(a.position.x - b.position.x) < 1e-9 and math.abs(a.position.y - b.position.y) < 1e-9
end }
local function NewPoint(map, x, y, z)
	return setmetatable({ uiMapID = map, position = Vector(x, y), z = z }, Point)
end
local function Copy(p) return p and NewPoint(p.uiMapID, p.position.x, p.position.y, p.z) end
UiMapPoint = { CreateFromCoordinates = NewPoint }

-- map (0,0) is the north-west corner; map x runs east (-world y), map y runs south (-world x)
client.maps = {
	[1429] = { continent = 0, north = -8000, west = 1500, size = 3000 },
	[1430] = { continent = 1, north = 7000, west = 2000, size = 4000 },
}
client.placeless = false -- set where the game gives the player no place at all, as in a dungeon
client.parents = {} -- by map, the one it is part of
local function ToWorld(uiMap, mx, my)
	local m = client.maps[uiMap]
	return m.north - (m.height or m.size) * my, m.west - (m.width or m.size) * mx
end
local function ToMap(uiMap, x, y)
	local m = client.maps[uiMap]
	return (m.west - y) / (m.width or m.size), (m.north - x) / (m.height or m.size)
end

-- the smallest map holding a world point, as the game names the zone there
local function MapAt(continent, x, y)
	local best, area
	for id, m in pairs(client.maps) do
		local mx, my = ToMap(id, x, y)
		local size = (m.width or m.size) * (m.height or m.size)
		if m.continent == continent and mx >= 0 and mx <= 1 and my >= 0 and my <= 1 and (not area or size < area) then
			best, area = id, size
		end
	end
	return best
end

-- zone maps as the game has them, from a table of world regions (the engine's Data/Zones.lua)
function client.useZones(zones)
	client.maps = {}
	for id, z in pairs(zones) do
		client.maps[id] = { continent = z.map, north = z.maxX, west = z.maxY, height = z.maxX - z.minX, width = z.maxY - z.minY }
	end
	client.uiMap = nil
end

C_Map = {
	GetBestMapForUnit = function()
		if client.placeless then return end
		return S(client.uiMap or MapAt(client.player.map, client.player.x, client.player.y), "position")
	end,
	GetMapPosFromWorldPos = function(continent, world, uiMap)
		local x, y = world:GetXY()
		uiMap = uiMap or MapAt(continent, x, y)
		local m = client.maps[uiMap]
		if m and m.continent == continent then return uiMap, Vector(ToMap(uiMap, x, y)) end
	end,
	GetMapInfo = function(uiMap)
		if client.maps[uiMap] then
			return { mapID = uiMap, mapType = 3, name = "Zone " .. uiMap, parentMapID = client.parents[uiMap] or 0 }
		end
	end,
	GetMapInfoAtPosition = function() end,
	GetWorldPosFromMapPos = function(uiMap, pos)
		if not client.maps[uiMap] then return end
		local x, y = ToWorld(uiMap, pos:GetXY())
		return client.maps[uiMap].continent, Vector(x, y)
	end,
	GetPlayerMapPosition = function(uiMap)
		if client.placeless or not client.maps[uiMap] then return end
		local mx, my = ToMap(uiMap, client.player.x, client.player.y)
		return Vector(S(mx, "position"), S(my, "position"))
	end,
	CanSetUserWaypointOnMap = function(uiMap) return client.maps[uiMap] ~= nil end,
	SetUserWaypoint = function(point)
		client.attempts = client.attempts + 1
		client.waypoint = Copy(point)
		client.fire("USER_WAYPOINT_UPDATED")
		return true
	end,
	GetUserWaypoint = function()
		local p = Copy(client.waypoint)
		if p then p.position.x, p.position.y = S(p.position.x, "waypoint"), S(p.position.y, "waypoint") end
		return p
	end,
	HasUserWaypoint = function() return client.waypoint ~= nil end,
	ClearUserWaypoint = function()
		client.waypoint, client.tracked = nil, false
		client.fire("USER_WAYPOINT_UPDATED")
	end,
}

Enum = {
	SuperTrackingType = { Quest = 0, UserWaypoint = 1, Corpse = 2, Scenario = 3, Content = 4, PartyMember = 5, MapPin = 6,
		Vignette = 7 },
	SuperTrackingMapPinType = { AreaPOI = 0, QuestOffer = 1, TaxiNode = 2, DigSite = 3, HousingPlot = 4 },
	CompressionMethod = { Zlib = 1 },
	UIMapType = { Continent = 2, Zone = 3 },
	SpellBookSpellBank = { Player = 0 },
	FlightPathState = { Current = 0, Reachable = 1, Unreachable = 2 },
}
-- whether the game's marker is on the corpse
function client.corpseTracked()
	if not (client.ghost and client.corpse) or client.ghostMarker == "nothing" then return false end
	if client.ghostMarker == "corpse" then return true end
	if client.quest ~= 0 then return false end
	return client.ghostMarker == "quest" or not client.tracked
end
C_DeathInfo = {
	-- nothing for a map the body is not on
	GetCorpseMapPosition = function(uiMap)
		local body, m = client.corpse, client.maps[uiMap]
		if not (body and m and client.corpseKnown and (client.dead or client.ghost)) or m.continent ~= body.map then return end
		local x, y = ToMap(uiMap, body.x, body.y)
		if x < 0 or x > 1 or y < 0 or y > 1 then return end
		return Vector(S(x, "corpse"), S(y, "corpse"))
	end,
}
local function OthersGo()
	if client.pins == "replaced" then client.mapPin, client.content, client.vignette = nil, nil, nil end
end
local function Tracking(name, value)
	client.trackings = client.trackings + 1
	if value and client.pins == "replaced" then
		OthersGo()
		client.tracked, client.quest = false, 0
	end
	client[name] = value
	client.fire("SUPER_TRACKING_CHANGED")
end
local function Pair(name)
	return function()
		local pair = client[name]
		if pair then return S(pair[1], "pin"), S(pair[2], "pin") end
	end
end
C_SuperTrack = {
	SetSuperTrackedMapPin = function(kind, id) Tracking("mapPin", { kind, id }) end,
	GetSuperTrackedMapPin = Pair("mapPin"),
	ClearSuperTrackedMapPin = function() Tracking("mapPin", nil) end,
	SetSuperTrackedContent = function(kind, id) Tracking("content", { kind, id }) end,
	GetSuperTrackedContent = Pair("content"),
	ClearSuperTrackedContent = function() Tracking("content", nil) end,
	SetSuperTrackedVignette = function(guid) Tracking("vignette", assert(guid)) end,
	GetSuperTrackedVignette = function() return S(client.vignette, "pin") end,
	ClearAllSuperTracked = function()
		client.mapPin, client.content, client.tracked, client.quest = nil, nil, false, 0
		Tracking("vignette", nil)
	end,
	SetSuperTrackedUserWaypoint = function(on)
		client.trackings = client.trackings + 1
		client.tracked = on and client.waypoint ~= nil or false
		if client.tracked then OthersGo() end
		client.fire("SUPER_TRACKING_CHANGED")
	end,
	IsSuperTrackingUserWaypoint = function() return client.tracked end,
	GetSuperTrackedQuestID = function() return S(client.quest, "quest") end,
	SetSuperTrackedQuestID = function(id)
		client.trackings = client.trackings + 1
		client.quest = id
		if id ~= 0 then OthersGo() end
		client.fire("SUPER_TRACKING_CHANGED")
	end,
	-- a selected quest takes the marker even while the waypoint stays tracked
	GetHighestPrioritySuperTrackingType = function()
		if client.corpseTracked() then return Enum.SuperTrackingType.Corpse end
		if client.mapPin then return Enum.SuperTrackingType.MapPin end
		if client.vignette then return Enum.SuperTrackingType.Vignette end
		if client.content then return Enum.SuperTrackingType.Content end
		if client.quest ~= 0 then return Enum.SuperTrackingType.Quest end
		if client.tracked then return Enum.SuperTrackingType.UserWaypoint end
	end,
}

---------------------------------------------------------------- frames
local frames = {}
local Region = {}
Region.__index = Region
function Region:SetScript(name, fn) self.scripts[name] = fn end
function Region:GetScript(name) return self.scripts[name] end
function Region:RegisterEvent(event) self.events[event] = true end
function Region:UnregisterEvent(event) self.events[event] = nil end
function Region:UnregisterAllEvents() self.events = {} end
function Region:IsEventRegistered(event) return self.events[event] == true end
Region.RegisterUnitEvent = Region.RegisterEvent
-- shows and hides reach OnShow and OnHide of the frame and of the frames inside it, as in the game
local function Announce(f, name)
	if f.scripts[name] then f.scripts[name](f) end
	for _, hook in ipairs(f.hooks and f.hooks[name] or {}) do hook(f) end
	for _, child in ipairs(f.children or {}) do
		if child.shown then Announce(child, name) end
	end
end
function Region:Show() self:SetShown(true) end
function Region:Hide() self:SetShown(false) end
function Region:SetShown(on)
	local was = self:IsVisible()
	self.shown = on and true or false
	local is = self:IsVisible()
	if was ~= is then Announce(self, is and "OnShow" or "OnHide") end
end
function Region:HookScript(name, fn)
	self.hooks = self.hooks or {}
	self.hooks[name] = self.hooks[name] or {}
	self.hooks[name][#self.hooks[name] + 1] = fn
end
function Region:IsShown() return self.shown end
function Region:IsVisible() return self.shown and (not self.parent or not self.parent.IsVisible or self.parent:IsVisible()) end
function Region:GetWidth() return self.width or (self.over and self.over:GetWidth()) or W end
function Region:GetHeight() return self.height or (self.over and self.over:GetHeight()) or H end
function Region:GetLeft() return self.left or (self.over and self.over:GetLeft()) or 0 end
function Region:GetTop() return self.top or (self.over and self.over:GetTop()) or 0 end
function Region:GetBottom() return 0 end
function Region:GetScale() return self.scale or 1 end
function Region:SetScale(k) self.scale = k end
function Region:GetEffectiveScale()
	local parent = self.parent and self.parent.GetEffectiveScale and self.parent:GetEffectiveScale() or UI_SCALE
	return parent * (self.scale or 1)
end
-- a frame anchored by its centre to another's top left corner, or laid over another
function Region:GetCenter()
	if self.over then return self.over:GetCenter() end
	local point = self.point
	if point and point[1] == "CENTER" and point[3] == "TOPLEFT" then
		return point[2]:GetLeft() + point[4], point[2]:GetTop() + point[5]
	end
	return self:GetLeft() + self:GetWidth() / 2, self:GetTop() - self:GetHeight() / 2
end
function Region:GetFrameLevel() return self.level or 1 end
function Region:SetFrameLevel(level) self.level = level end
function Region:GetFrameStrata() return self.strata or "MEDIUM" end
function Region:GetParent() return self.parent end
function Region:GetChildren() return unpack(self.children or {}) end
function Region:IsForbidden() return false end
function Region:IsMouseOver() return self.mouseOver == true end
function Region:SetAlpha(a) self.alpha = a end
function Region:GetAlpha() return self.alpha end
function Region:SetAllPoints(over) self.over = over end
function Region:SetPoint(...) self.point = { ... } end
function Region:ClearAllPoints() self.point, self.over = nil, nil end
function Region:SetSize(width, height) self.width, self.height = width, height end
function Region:SetFrameStrata(strata) self.strata = strata end
function Region:EnableMouse(on) self.mouse = on end
function Region:SetText(text) self.text = text end
function Region:GetText() return self.text end
-- what a minimap button is set up with
function Region:RegisterForClicks() end
function Region:RegisterForDrag() end
function Region:SetHighlightTexture() end
function Region:SetTexCoord() end
function Region:SetIconScale(k) self.iconScale = k end -- the minimap's

local function New(parent)
	return setmetatable({ parent = parent, scripts = {}, events = {}, shown = true, alpha = 1 }, Region)
end

local Texture = setmetatable({}, { __index = Region })
Texture.__index = Texture
function Texture:SetTexture(file) self.file, self.atlas = file, nil end
function Texture:SetAtlas(atlas) self.atlas, self.file = atlas, nil end
function Texture:SetTexCoord() end
function Texture:SetColorTexture(r, g, b, a) self.color = { r, g, b, a } end
function Texture:SetDrawLayer(layer, sub) self.layer, self.sublevel = layer, sub end
-- reused, so that a spec can measure what the addon itself allocates
function Texture:SetVertexColor(r, g, b, a)
	local c = self.color or {}
	c[1], c[2], c[3], c[4] = r, g, b, a
	self.color = c
end
function Texture:SetVertexOffset(i, x, y)
	local o = self.offsets[i] or {}
	o[1], o[2] = x, y
	self.offsets[i] = o
end

function Region:SetFont(font, size, flags) self.fontSize, self.fontFlags = size, flags end
STANDARD_TEXT_FONT = "Fonts\\FRIZQT__.TTF"
C_Texture = { GetAtlasInfo = function() return { width = 32, height = 32 } end }

function Region:CreateTexture(_, layer, _, sublevel)
	local t = setmetatable(New(self), Texture)
	t.offsets, t.layer, t.sublevel = {}, layer, sublevel
	self.textures = self.textures or {}
	self.textures[#self.textures + 1] = t
	return t
end

-- text measured roughly: every letter half as wide as the font is tall
local FONT_SIZES = { GameFontNormalLarge = 16, GameFontNormal = 12, GameFontHighlight = 12 }
function Region:SetWidth(width) self.width = width end
function Region:SetHeight(height) self.height = height end
function Region:SetWordWrap(on) self.wraps = on end
function Region:SetNonSpaceWrap() end
function Region:SetJustifyH() end
function Region:SetTextColor(r, g, b) self.textColor = { r, g, b } end
function Region:SetBlendMode() end
function Region:SetShadowColor() end
function Region:SetShadowOffset() end
function Region:SetTextureSliceMargins(left, top, right, bottom) self.slice = { left, top, right, bottom } end
function Region:SetRotation(radians) self.rotation = radians end
client.letter = 0.5 -- a spec may make the font wider
function Region:GetUnboundedStringWidth() return #(self.text or "") * self.fontSize * client.letter end
function Region:GetStringHeight()
	local wide = self:GetUnboundedStringWidth()
	local lines = self.width and self.width > 0 and math.ceil(wide / self.width) or 1
	return math.max(1, lines) * self.fontSize
end

function Region:CreateFontString(_, _, font)
	local s = New(self)
	s.font, s.fontSize = font, FONT_SIZES[font] or 12
	self.strings = self.strings or {}
	self.strings[#self.strings + 1] = s
	return s
end

function Region:SetClipsChildren(on) self.clips = on end

local Line = setmetatable({}, { __index = Region })
Line.__index = Line
function Line:SetThickness(t) self.thickness = t end
function Line:SetDrawLayer(layer, sub) self.layer, self.sublevel = layer, sub end
function Line:SetColorTexture(r, g, b, a) self.color = { r, g, b, a } end
function Line:SetStartPoint(point, relative, x, y) self.from = { point, relative, x, y } end
function Line:SetEndPoint(point, relative, x, y) self.to = { point, relative, x, y } end
function Region:CreateLine()
	local line = setmetatable(New(self), Line)
	self.lines = self.lines or {}
	self.lines[#self.lines + 1] = line
	return line
end

function CreateFrame(_, name, parent)
	local f = New(parent)
	frames[#frames + 1] = f
	if parent then
		parent.children = parent.children or {}
		parent.children[#parent.children + 1] = f
	end
	if name then _G[name] = f end
	return f
end
client.frames = frames

UIParent, WorldFrame, SlashCmdList = New(), New(), {}

function hooksecurefunc(object, name, hook)
	if type(object) == "string" then object, name, hook = _G, object, name end
	assert(type(object[name]) == "function", "hooksecurefunc: no function " .. tostring(name))
	local original = object[name]
	local function after(args, ...)
		hook(unpack(args, 1, args.n))
		return ...
	end
	object[name] = function(...)
		return after({ n = select("#", ...), ... }, original(...))
	end
end

function client.fire(event, ...)
	for _, f in ipairs(frames) do
		if f.events[event] and f.scripts.OnEvent then f.scripts.OnEvent(f, event, ...) end
	end
end

-- where a region lies on the screen, from its one anchor: left, top, right, bottom, y running down from the top
local ANCHORS = { TOPLEFT = { 0, 0 }, TOP = { 0.5, 0 }, TOPRIGHT = { 1, 0 }, LEFT = { 0, 0.5 }, CENTER = { 0.5, 0.5 },
	RIGHT = { 1, 0.5 }, BOTTOMLEFT = { 0, 1 }, BOTTOM = { 0.5, 1 }, BOTTOMRIGHT = { 1, 1 } }
function client.box(region)
	if region == UIParent then return 0, 0, W, H end
	if region.over then return client.box(region.over) end
	local width, height = region.width, region.height
	if region.font then
		width = width or region:GetUnboundedStringWidth()
		height = height or region:GetStringHeight()
	end
	local point, relative, at, x, y = unpack(region.point)
	local left, top, right, bottom = client.box(relative)
	local from, to = ANCHORS[point], ANCHORS[at]
	local px, py = left + (right - left) * to[1] + x, top + (bottom - top) * to[2] - y
	left, top = px - width * from[1], py - height * from[2]
	return left, top, left + width, top + height
end

---------------------------------------------------------------- the world map
-- The canvas is 1000 by 667 at a zoom of 1, its top left corner at (100, 700) on a UIParent-sized screen, and
-- the whole of it shows however far it is zoomed. The cursor is in the same screen units.
client.cursor = { x = 0, y = 0 }
client.keys = { alt = false, shift = false, ctrl = false }
client.pins = {} -- the map's own pins, by template
client.foci = {}

local MAP_LEFT, MAP_TOP = 100, 700

WorldMapFrame = CreateFrame("Frame")
WorldMapFrame.shown = false
WorldMapFrame.mapID = 1429
WorldMapFrame.ScrollContainer = CreateFrame("Frame", nil, WorldMapFrame)
WorldMapFrame.ScrollContainer.mouseOver = true
-- the canvas is the scroll container's child; other addons put frames beside it
local canvas = CreateFrame("Frame", nil, WorldMapFrame.ScrollContainer)
canvas:SetSize(1000, 667)
canvas.left, canvas.top = MAP_LEFT, MAP_TOP
client.canvas = canvas

function client.zoom(k)
	canvas.scale, canvas.left, canvas.top = k, MAP_LEFT / k, MAP_TOP / k
end

function client.openMap(uiMap)
	if uiMap then WorldMapFrame.mapID = uiMap end
	WorldMapFrame:Show()
end
function client.closeMap() WorldMapFrame:Hide() end

function WorldMapFrame:GetMapID() return self.mapID end
function WorldMapFrame:GetCanvas() return canvas end
local LEVELS = { PIN_FRAME_LEVEL_AREA_POI = 10, PIN_FRAME_LEVEL_WAYPOINT_LOCATION = 20 }
function WorldMapFrame:GetPinFrameLevelsManager()
	return { GetValidFrameLevel = function(_, kind) return LEVELS[kind] end }
end
function WorldMapFrame:GetNormalizedCursorPosition()
	local k = canvas.scale or 1
	return S((client.cursor.x - MAP_LEFT) / (1000 * k), "cursor"), S((MAP_TOP - client.cursor.y) / (667 * k), "cursor")
end
function WorldMapFrame:EnumeratePinsByTemplate(template)
	local i, list = 0, client.pins[template] or {}
	return function()
		i = i + 1
		return list[i]
	end
end

-- handlers by priority, the highest first, until one says it took the click
local function Registry()
	local list = {}
	return list, function(_, fn, priority)
		list[#list + 1] = { fn = fn, priority = priority or 0 }
		table.sort(list, function(a, b) return a.priority > b.priority end)
	end
end
local clickHandlers, pinHandlers
clickHandlers, WorldMapFrame.AddCanvasClickHandler = Registry()
pinHandlers, WorldMapFrame.AddGlobalPinMouseActionHandler = Registry()
MapCanvasMixin = { MouseAction = { Up = 1, Down = 2, Click = 3 } }

local function Invoke(list, ...)
	for _, handler in ipairs(list) do
		if handler.fn(WorldMapFrame, ...) then return true end
	end
	return false
end

-- the cursor put on a fraction of the canvas
function client.point(u, v)
	local k = canvas.scale or 1
	client.cursor.x, client.cursor.y = MAP_LEFT + u * 1000 * k, MAP_TOP - v * 667 * k
end

-- a click on the map's bare canvas where the cursor is; true when a handler took it
function client.click(button)
	local x, y = WorldMapFrame:GetNormalizedCursorPosition()
	local function Saturate(n) return canaccessvalue(n) and math.max(0, math.min(1, n)) or n end
	return Invoke(clickHandlers, button or "LeftButton", Saturate(x), Saturate(y))
end

-- a press, release or click on one of the map's own pins
function client.pinAction(action, button)
	return Invoke(pinHandlers, MapCanvasMixin.MouseAction[action], button or "LeftButton")
end

-- A whole left click on one of the map's pins, in one frame. A pin that passes its clicks on (as the
-- super-trackable ones do above zone level) sends the same click to the canvas, before or after its own handling.
function client.clickPin(passes)
	if passes == "canvas first" then client.click() end
	client.pinAction("Down")
	client.pinAction("Up")
	client.pinAction("Click")
	if passes == "pin first" then client.click() end
end

function GetCursorPosition() return S(client.cursor.x * UI_SCALE, "cursor"), S(client.cursor.y * UI_SCALE, "cursor") end
function GetMouseFoci() return client.foci end
function IsAltKeyDown() return client.keys.alt end
function IsControlKeyDown() return client.keys.ctrl end

function client.key(name, down)
	client.keys[name] = down
	client.fire("MODIFIER_STATE_CHANGED", name == "alt" and "LALT" or name == "ctrl" and "LCTRL" or "LSHIFT", down and 1 or 0)
end

GameTooltip = CreateFrame("Frame")
GameTooltip.shown = false
function GameTooltip:SetOwner(owner)
	self:Hide()
	self.owner = owner
end
function GameTooltip:GetOwner() return self.owner end

---------------------------------------------------------------- the player
function GetPlayerFacing() return S(client.player.facing % (2 * pi), "facing") end
function GetCameraZoom() return S(client.camera.zoom, "zoom") end
function GetCVar(name)
	if name == "cameraFov" then return "90" end
	if name == "rotateMinimap" then return client.rotateMinimap and "1" or "0" end
end
function UnitRace() return client.race, client.race, client.raceID end
function IsMounted() return client.mounted end
function GetShapeshiftFormID() return S(client.form, "form") end
function IsInInstance() return client.instance, client.instance and (client.instanceType or "party") or "none" end
function InCombatLockdown() return client.combat end
function UnitAffectingCombat() return client.combat end
function IsMouseButtonDown(button)
	if button == "LeftButton" then return client.mouse.left end
	if button == "RightButton" then return client.mouse.right end
	return client.mouse.left or client.mouse.right
end
function GetTime() return client.clock end
function wipe(t) for k in pairs(t) do t[k] = nil end return t end

---------------------------------------------------------------- the true camera
local zooms, eased = {}, nil
local drawn -- the camera as drawn in the newest frame

local function Snapshot()
	local c, p = client.camera, client.player
	local dist = eased or c.zoom
	if c.collision then dist = math.min(dist, c.collision) end
	return { yaw = c.yaw, pitch = c.pitch, pivot = c.pivot, dist = dist, x = p.x, y = p.y }
end

-- This is the same camera model, 0.98156 constant included, that Camera.lua assumes. Specs therefore show that
-- Camera inverts the model, not that the model matches the game; only play in the game can show that.
local function Project(c, x, y, z)
	x, y, z = x - c.x, y - c.y, z - c.pivot
	local cy, sy, cp, sp = cos(c.yaw), sin(c.yaw), cos(c.pitch), sin(c.pitch)
	local r = x * sy - y * cy
	local u = x * sp * cy + y * sp * sy + z * cp
	local d = x * cp * cy + y * cp * sy - z * sp + c.dist
	local f = 0.98156 * H
	return W / 2 + f * r / d, H / 2 + f * u / d, d
end

-- where the game would draw a world point in the newest frame: x, y in overlay units, depth
function client.project(x, y, z) return Project(drawn or Snapshot(), x, y, z) end
function client.distance() return (drawn or Snapshot()).dist end

---------------------------------------------------------------- the game's waypoint marker
local seed = 12345
local function Random()
	seed = (seed * 16807) % 2147483647
	return seed / 2147483647
end
local function Gauss() return sqrt(-2 * log(Random())) * cos(2 * pi * Random()) end

local marker = { x = 0, y = 0, valid = false, clamped = false }
local markerFrame = {
	GetCenter = function() return S(marker.x * UI_SCALE, "marker"), S(marker.y * UI_SCALE, "marker") end,
	GetEffectiveScale = function() return 1 end,
}
C_Navigation = {
	GetFrame = function() return markerFrame end,
	HasValidScreenPosition = function() return marker.valid and not client.markerHidden end,
	WasClampedToScreen = function() return marker.clamped end,
	GetTargetState = function() return 2 end,
	-- the true distance to what the marker is on; client.told stands in for what the game says instead
	GetDistance = function()
		if client.told ~= nil then return S(client.told, "marker") end
		local to, p = client.corpse, client.player
		if not (to and client.corpseTracked()) then return 0 end
		local rise = client.ground and (to.z or client.ground(p.map, to.x, to.y)) - client.ground(p.map, p.x, p.y) or 0
		return S(math.sqrt((to.x - p.x) ^ 2 + (to.y - p.y) ^ 2 + rise ^ 2), "marker")
	end,
}

SuperTrackedFrame = New()
function SuperTrackedFrame:UpdateAlpha() self:SetAlpha(1) end

local pointed -- the tracked waypoint as of the end of the last frame
local waypointSeen, waypointAt, lateness = nil, nil, 0 -- the one the marker was last at
local function Target()
	if client.corpseTracked() then return client.corpse end
	if client.ghost and client.ghostMarker == "nothing" then return end
	if client.mapPin or client.vignette or client.content then return end -- far off, on something else
	local p = client.tracked and client.quest == 0 and client.waypoint
	if not p then return end
	local x, y = ToWorld(p.uiMapID, p.position.x, p.position.y)
	if waypointAt and p ~= waypointSeen then
		if lateness < client.late then
			lateness = lateness + 1
			return waypointAt
		end
	end
	waypointSeen, waypointAt, lateness = p, { x = x, y = y }, 0
	return waypointAt
end

local function PlaceMarker()
	marker.valid = pointed ~= nil and drawn ~= nil
	if not marker.valid then return end
	local rise = 0
	if client.ground then
		local map = client.player.map
		-- a body may lie upstairs, with a height of its own
		rise = (pointed.z or client.ground(map, pointed.x, pointed.y)) - client.ground(map, drawn.x, drawn.y)
	end
	local x, y, d = Project(drawn, pointed.x, pointed.y, rise)
	marker.clamped = d < 0.3 or x < 0 or x > W or y < 0 or y > H
	x, y = math.max(0, math.min(W, x)), math.max(0, math.min(H, y))
	if d < 0.3 and client.behind then x, y = W / 2, client.behind == "bottom" and 0 or H end
	if client.noise > 0 then x, y = x + client.noise * Gauss(), y + client.noise * Gauss() end
	marker.x, marker.y = x, y
end

---------------------------------------------------------------- time
---------------------------------------------------------------- timers
local timers, sequence = {}, 0
local function Schedule(seconds, fn)
	sequence = sequence + 1
	local timer = { at = client.clock + seconds, order = sequence, fn = fn }
	timers[#timers + 1] = timer
	return timer
end

C_Timer = {
	After = function(seconds, fn) Schedule(seconds, fn) end,
	NewTicker = function(seconds, fn)
		local ticker = {}
		local function tick()
			if ticker.cancelled then return end
			fn(ticker)
			if not ticker.cancelled then Schedule(seconds, tick) end
		end
		Schedule(seconds, tick)
		function ticker:Cancel() self.cancelled = true end
		return ticker
	end,
}

-- those due this frame, in order; one scheduled by another waits for the next frame
local function RunTimers()
	local due, later = {}, {}
	for _, timer in ipairs(timers) do
		local list = timer.at <= client.clock and due or later
		list[#list + 1] = timer
	end
	if #due == 0 then return end
	timers = later
	table.sort(due, function(a, b) return a.at < b.at or (a.at == b.at and a.order < b.order) end)
	for _, timer in ipairs(due) do timer.fn() end
end

-- n frames: the marker shows the previous frame's camera, then this frame is drawn, timers and OnUpdates run.
-- client.frameMs is the real time the addon's timers and OnUpdates took in the newest frame.
function client.step(n)
	for _ = 1, n or 1 do
		client.clock = client.clock + FRAME
		PlaceMarker()
		zooms[4], zooms[3], zooms[2], zooms[1] = zooms[3], zooms[2], zooms[1], client.camera.zoom
		local target = zooms[4] or zooms[1]
		eased = eased and eased + (target - eased) * (1 - exp(-FRAME / 0.110)) or target
		drawn = Snapshot()
		SuperTrackedFrame:UpdateAlpha()
		local began = debugprofilestop()
		RunTimers()
		for i = 1, #frames do
			local f = frames[i]
			if f.scripts.OnUpdate and f:IsVisible() then f.scripts.OnUpdate(f, FRAME) end
		end
		client.frameMs = debugprofilestop() - began
		pointed = Target()
	end
end

---------------------------------------------------------------- the rest of what the engine asks about
local ffi = require("ffi")
ffi.cdef([[
typedef struct { long seconds; long nanoseconds; } navi_timespec;
int clock_gettime(int clock, navi_timespec *time);
int uncompress(unsigned char *dest, unsigned long *destLen, const unsigned char *source, unsigned long sourceLen);
int EVP_DecodeBlock(unsigned char *t, const unsigned char *f, int n);
]])
local zlib, crypto = ffi.load("z"), ffi.load("libcrypto.so.3")
local now = ffi.new("navi_timespec")

function debugprofilestop()
	ffi.C.clock_gettime(1, now) -- monotonic
	return tonumber(now.seconds) * 1000 + tonumber(now.nanoseconds) / 1e6
end

-- one buffer for everything unpacked, made once: the largest block is 58 KB
local ROOM = 262144
local buffer, room = ffi.new("unsigned char[?]", ROOM), ffi.new("unsigned long[1]")

C_EncodingUtil = {
	DecodeBase64 = function(source)
		local bare = source:gsub("=", "")
		local pad = (4 - #bare % 4) % 4
		local padded = bare .. string.rep("=", pad)
		local length = #padded / 4 * 3
		local buffer = ffi.new("unsigned char[?]", length)
		if crypto.EVP_DecodeBlock(buffer, padded, #padded) ~= length then return nil end
		return ffi.string(buffer, length - pad)
	end,
	DecompressString = function(source)
		room[0] = ROOM
		if zlib.uncompress(buffer, room, source, #source) ~= 0 then return nil end
		return ffi.string(buffer, tonumber(room[0]))
	end,
}

function GetFramerate() return 1 / FRAME end
function GetServerTime() return 1800000000 + math.floor(client.clock) end
function geterrorhandler() return function(message) error(message, 0) end end
-- the player's own speed, which a transport adds nothing to
function GetUnitSpeed() return S(client.player.speed or 0, "speed"), 7 end
function UnitPosition()
	if client.placeless then return end
	return S(client.player.x, "position"), S(client.player.y, "position"), 0, S(client.player.map, "position")
end
function UnitClass() return client.class, client.class end
function UnitFactionGroup() return client.faction end
function UnitLevel() return client.level end
function UnitName() return "Tester" end
function UnitGUID() return client.npc end
function UnitExists() return false end
function UnitIsPlayer() return false end
function UnitIsUnit() return false end
function UnitCanAttack() return false end
function UnitIsDeadOrGhost() return S(client.dead or client.ghost, "dead") end
function UnitIsGhost() return S(client.ghost, "dead") end
function client.die()
	client.dead = true
	client.corpse = { map = client.player.map, x = client.player.x, y = client.player.y }
	client.fire("PLAYER_DEAD")
end
-- the spirit released, to stand at a graveyard
function client.release(x, y)
	client.dead, client.ghost = false, true
	client.player.x, client.player.y = x, y
	client.fire("PLAYER_ALIVE")
	client.fire("SUPER_TRACKING_CHANGED")
end
function client.revive()
	local was = client.ghost
	client.dead, client.ghost, client.corpse = false, false, nil
	client.fire(was and "PLAYER_UNGHOST" or "PLAYER_ALIVE")
	client.fire("SUPER_TRACKING_CHANGED")
end
function UnitOnTaxi() return client.taxi end
function TakeTaxiNode(slot) if client.onTake then client.onTake(slot) end end
function TaxiNodeName() end
function UnitInVehicle() return false end
function IsFlying() return false end
function IsFalling() return S(client.falling, "falling") end
function JumpOrAscendStart() end
function IsSwimming() return client.swimming end
-- under a roof: a cave, a mine or a building
function IsIndoors() return client.indoors == true end
function IsOutdoors() return client.indoors ~= true end
function IsPlayerMoving() return false end
function IsShiftKeyDown() return client.keys.shift end
function IsInGroup() return false end
function IsInRaid() return false end
function GetInstanceInfo() return "", "none", 0, "", 5, 0, false, client.instanceID end
function GetBindLocation() end
UNKNOWN = "Unknown"

C_UnitAuras = { GetPlayerAuraBySpellID = function() end }
C_SpellBook = { IsSpellKnown = function() return false end, GetNumSpellBookSkillLines = function() return 0 end }
C_Spell = {
	GetSpellInfo = function() end, GetSpellName = function() end, GetSpellTexture = function() end,
	GetSpellCooldown = function() end, IsSpellInRange = function() end, IsSpellUsable = function() return false end,
}
C_Item = {
	GetItemCount = function() return 0 end, GetItemCooldown = function() return 0, 0, 1 end,
	IsEquippedItem = function() return false end, IsUsableItem = function() return false end,
	IsItemInRange = function() end, GetItemNameByID = function() end, GetItemIconByID = function() end,
}
C_MountJournal = { GetMountIDs = function() return {} end, GetMountInfoByID = function() end }
C_QuestLog = { GetQuestObjectives = function() end, GetTitleForQuestID = function() end, IsComplete = function() return false end }
-- the minimap: what it shows is set by client.viewRadius (yards), client.rotateMinimap and client.minimapShape
client.viewRadius, client.rotateMinimap, client.minimapShape = 100, false, nil
Minimap = CreateFrame("Frame")
Minimap:SetSize(140, 140)
C_Minimap = {
	IsInsideQuestBlob = function() return false end,
	GetViewRadius = function() return S(client.viewRadius, "radius") end,
}
function GetMinimapShape() return client.minimapShape or "ROUND" end
C_NamePlate = { GetNamePlates = function() return {} end }
C_TaxiMap = { GetAllTaxiNodes = function() return {} end, ShouldMapShowTaxiNodes = function() return false end }

---------------------------------------------------------------- loading the addon
client.ns = {}
function client.load(path)
	assert(loadfile(path))("Navi", client.ns)
	return client.ns
end

-- the files a TOC lists, following XML includes, in the game's order
function client.files(toc)
	local folder, list = toc:match("^(.*/)") or "", {}
	for line in io.lines(toc) do
		line = line:gsub("\\", "/"):gsub("%s+$", "")
		if line:match("%.xml$") then
			local xml = folder .. line
			for file in assert(io.open(xml)):read("*a"):gmatch('<Script file="([^"]+)"') do
				list[#list + 1] = xml:match("^(.*/)") .. file
			end
		elseif line ~= "" and line:sub(1, 1) ~= "#" then
			list[#list + 1] = folder .. line
		end
	end
	return list
end

local loaded = {}
local function LoadAddOn(name, ns)
	for _, file in ipairs(client.files(name .. "/" .. name .. ".toc")) do
		assert(loadfile(file))(name, ns)
	end
	loaded[name] = true
	client.fire("ADDON_LOADED", name)
end

C_AddOns = {
	IsAddOnLoaded = function(name) return loaded[name] == true end,
	LoadAddOn = function(name)
		if not loaded[name] then LoadAddOn(name, {}) end
		return true
	end,
}

-- loads the whole addon as the game does, then logs in
function client.login()
	LoadAddOn("Navi", client.ns)
	client.fire("PLAYER_LOGIN")
	client.fire("PLAYER_ENTERING_WORLD")
	return client.ns
end

NaviDB, NaviCharDB, NaviEngineDB, NaviEngineCharDB = nil, nil, nil, nil
return client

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
client.race, client.mounted, client.form = "Human", false, nil
client.combat, client.instance = false, false
client.noise = 0 -- standard deviation of the marker's position, px
client.markerHidden = false
client.clock = 0
client.attempts = 0 -- calls to C_Map.SetUserWaypoint
client.uiMap = 1429

---------------------------------------------------------------- secret values
local Secret = {} -- arithmetic on these errors, as in the game
local secret = false
-- client.secret(true) hides everything; client.secret("facing") only that kind of value:
-- position, facing, zoom, marker, waypoint, quest or form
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
local function ToWorld(uiMap, mx, my)
	local m = client.maps[uiMap]
	return m.north - m.size * my, m.west - m.size * mx
end
local function ToMap(uiMap, x, y)
	local m = client.maps[uiMap]
	return (m.west - y) / m.size, (m.north - x) / m.size
end

C_Map = {
	GetBestMapForUnit = function() return S(client.uiMap, "position") end,
	GetWorldPosFromMapPos = function(uiMap, pos)
		if not client.maps[uiMap] then return end
		local x, y = ToWorld(uiMap, pos:GetXY())
		return client.maps[uiMap].continent, Vector(x, y)
	end,
	GetPlayerMapPosition = function(uiMap)
		if not client.maps[uiMap] then return end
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

Enum = { SuperTrackingType = { Quest = 0, UserWaypoint = 1 } }
C_SuperTrack = {
	SetSuperTrackedUserWaypoint = function(on)
		client.tracked = on and client.waypoint ~= nil or false
		client.fire("SUPER_TRACKING_CHANGED")
	end,
	IsSuperTrackingUserWaypoint = function() return client.tracked end,
	GetSuperTrackedQuestID = function() return S(client.quest, "quest") end,
	SetSuperTrackedQuestID = function(id)
		client.quest = id
		client.fire("SUPER_TRACKING_CHANGED")
	end,
	-- a selected quest takes the marker even while the waypoint stays tracked
	GetHighestPrioritySuperTrackingType = function()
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
function Region:Show() self.shown = true end
function Region:Hide() self.shown = false end
function Region:SetShown(on) self.shown = on and true or false end
function Region:IsShown() return self.shown end
function Region:IsVisible() return self.shown and (not self.parent or not self.parent.IsVisible or self.parent:IsVisible()) end
function Region:GetWidth() return W end
function Region:GetHeight() return H end
function Region:GetLeft() return 0 end
function Region:GetBottom() return 0 end
function Region:GetEffectiveScale() return UI_SCALE end
function Region:SetAlpha(a) self.alpha = a end
function Region:GetAlpha() return self.alpha end
function Region:SetAllPoints() end
function Region:SetPoint() end
function Region:ClearAllPoints() end
function Region:SetSize() end
function Region:SetFrameStrata() end
function Region:EnableMouse() end

local function New(parent)
	return setmetatable({ parent = parent, scripts = {}, events = {}, shown = true, alpha = 1 }, Region)
end

local Texture = setmetatable({}, { __index = Region })
Texture.__index = Texture
function Texture:SetTexture(file) self.file = file end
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

function Region:CreateTexture()
	local t = setmetatable(New(self), Texture)
	t.offsets = {}
	self.textures = self.textures or {}
	self.textures[#self.textures + 1] = t
	return t
end

function CreateFrame(_, _, parent)
	local f = New(parent)
	frames[#frames + 1] = f
	return f
end
client.frames = frames

UIParent, WorldFrame, SlashCmdList = New(), New(), {}

function hooksecurefunc(object, name, hook)
	local original = object[name]
	object[name] = function(...)
		original(...)
		hook(...)
	end
end

function client.fire(event, ...)
	for _, f in ipairs(frames) do
		if f.events[event] and f.scripts.OnEvent then f.scripts.OnEvent(f, event, ...) end
	end
end

---------------------------------------------------------------- the player
function GetPlayerFacing() return S(client.player.facing % (2 * pi), "facing") end
function GetCameraZoom() return S(client.camera.zoom, "zoom") end
function GetCVar(name) if name == "cameraFov" then return "90" end end
function UnitRace() return client.race, client.race end
function IsMounted() return client.mounted end
function GetShapeshiftFormID() return S(client.form, "form") end
function IsInInstance() return client.instance end
function InCombatLockdown() return client.combat end
function IsMouseButtonDown(button)
	if button == "LeftButton" then return client.mouse.left end
	if button == "RightButton" then return client.mouse.right end
	return client.mouse.left or client.mouse.right
end
function GetTime() return client.clock end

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
}

SuperTrackedFrame = New()
function SuperTrackedFrame:UpdateAlpha() self:SetAlpha(1) end

local pointed -- the tracked waypoint as of the end of the last frame
local function Target()
	local p = client.tracked and client.quest == 0 and client.waypoint
	if not p then return end
	local x, y = ToWorld(p.uiMapID, p.position.x, p.position.y)
	return { x = x, y = y }
end

local function PlaceMarker()
	marker.valid = pointed ~= nil and drawn ~= nil
	if not marker.valid then return end
	local x, y, d = Project(drawn, pointed.x, pointed.y, 0)
	marker.clamped = d < 0.3 or x < 0 or x > W or y < 0 or y > H
	x, y = math.max(0, math.min(W, x)), math.max(0, math.min(H, y))
	if client.noise > 0 then x, y = x + client.noise * Gauss(), y + client.noise * Gauss() end
	marker.x, marker.y = x, y
end

---------------------------------------------------------------- time
-- n frames: the marker shows the previous frame's camera, then this frame is drawn and OnUpdates run
function client.step(n)
	for _ = 1, n or 1 do
		client.clock = client.clock + FRAME
		PlaceMarker()
		zooms[4], zooms[3], zooms[2], zooms[1] = zooms[3], zooms[2], zooms[1], client.camera.zoom
		local target = zooms[4] or zooms[1]
		eased = eased and eased + (target - eased) * (1 - exp(-FRAME / 0.110)) or target
		drawn = Snapshot()
		SuperTrackedFrame:UpdateAlpha()
		for i = 1, #frames do
			local f = frames[i]
			if f.scripts.OnUpdate and f:IsVisible() then f.scripts.OnUpdate(f, FRAME) end
		end
		pointed = Target()
	end
end

---------------------------------------------------------------- loading the addon
client.ns = {}
function client.load(path)
	assert(loadfile(path))("Navi", client.ns)
	return client.ns
end

NaviDB, NaviCharDB, NaviEngineDB, NaviEngineCharDB = nil, nil, nil, nil
return client

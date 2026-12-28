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
client.level, client.faction, client.class, client.raceID = 60, "Alliance", "WARRIOR", 1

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
		return S(client.uiMap or MapAt(client.player.map, client.player.x, client.player.y), "position")
	end,
	GetMapPosFromWorldPos = function(continent, world, uiMap)
		local x, y = world:GetXY()
		uiMap = uiMap or MapAt(continent, x, y)
		local m = client.maps[uiMap]
		if m and m.continent == continent then return uiMap, Vector(ToMap(uiMap, x, y)) end
	end,
	GetMapInfo = function(uiMap)
		if client.maps[uiMap] then return { mapID = uiMap, mapType = 3, name = "Zone " .. uiMap } end
	end,
	GetMapInfoAtPosition = function() end,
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

Enum = {
	SuperTrackingType = { Quest = 0, UserWaypoint = 1 },
	CompressionMethod = { Zlib = 1 },
	UIMapType = { Continent = 2, Zone = 3 },
	SpellBookSpellBank = { Player = 0 },
	FlightPathState = { Current = 0, Reachable = 1, Unreachable = 2 },
}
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
function Region:IsEventRegistered(event) return self.events[event] == true end
Region.RegisterUnitEvent = Region.RegisterEvent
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
function Region:SetPoint(...) self.point = { ... } end
function Region:ClearAllPoints() end
function Region:SetSize() end
function Region:SetFrameStrata() end
function Region:EnableMouse(on) self.mouse = on end
function Region:SetText(text) self.text = text end
function Region:GetText() return self.text end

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

function Region:CreateFontString(_, _, font)
	local s = New(self)
	s.font = font
	self.strings = self.strings or {}
	self.strings[#self.strings + 1] = s
	return s
end

function CreateFrame(_, name, parent)
	local f = New(parent)
	frames[#frames + 1] = f
	if name then _G[name] = f end
	return f
end
client.frames = frames

UIParent, WorldFrame, SlashCmdList = New(), New(), {}

function hooksecurefunc(object, name, hook)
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

---------------------------------------------------------------- the player
function GetPlayerFacing() return S(client.player.facing % (2 * pi), "facing") end
function GetCameraZoom() return S(client.camera.zoom, "zoom") end
function GetCVar(name) if name == "cameraFov" then return "90" end end
function UnitRace() return client.race, client.race, client.raceID end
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
		local buffer, size = ffi.new("unsigned char[65536]"), ffi.new("unsigned long[1]", 65536)
		if zlib.uncompress(buffer, size, source, #source) ~= 0 then return nil end
		return ffi.string(buffer, tonumber(size[0]))
	end,
}

function GetFramerate() return 1 / FRAME end
function GetServerTime() return 1800000000 + math.floor(client.clock) end
function geterrorhandler() return function(message) error(message, 0) end end
function GetUnitSpeed() return 0, 7 end
function UnitPosition()
	return S(client.player.x, "position"), S(client.player.y, "position"), 0, S(client.player.map, "position")
end
function UnitClass() return client.class, client.class end
function UnitFactionGroup() return client.faction end
function UnitLevel() return client.level end
function UnitName() return "Tester" end
function UnitGUID() end
function UnitExists() return false end
function UnitIsPlayer() return false end
function UnitIsUnit() return false end
function UnitCanAttack() return false end
function UnitIsDeadOrGhost() return false end
function UnitOnTaxi() return false end
function UnitInVehicle() return false end
function IsFlying() return false end
function IsFalling() return false end
function IsSwimming() return false end
function IsPlayerMoving() return false end
function IsShiftKeyDown() return false end
function IsInGroup() return false end
function IsInRaid() return false end
function GetInstanceInfo() return "", "none" end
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
C_Minimap = { IsInsideQuestBlob = function() return false end }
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

-- What the imported engine expects around it, standing in for Shortest Path Forever's interface and shared
-- library. Loaded before the imported files; Ready.lua is loaded after them.
local addonName, Navi = ...

local ns = {} -- the engine's own table, so its names never meet Navi's
NaviPathData = { ns = ns }

local Engine = { errors = {} }
Navi.Engine = Engine

local ERRORS_KEPT = 20

local function Record(label, message)
	local errors = Engine.errors
	if #errors < ERRORS_KEPT then errors[#errors + 1] = label .. ": " .. tostring(message) end
end
Engine.Record = Record

local function Checked(label, ok, ...)
	if not ok then Record(label, (...)) end
	return ok, ...
end

local core = {
	SafeCall = function(label, fn, ...) return Checked(label, pcall(fn, ...)) end,
	RecordError = Record,
	Attach = function() end,
}

NaviHost = {
	Register = function() return core end,
	OpenMap = function() return false end,
}

-- the journey's own reports, which Ready.lua listens in on; some imported files hook them as they load
function ns.SetJourneyRoute() end
function ns.JourneyChanged() end
function ns.JourneyReplanned() end
function ns.RefreshTracker() end

-- Upstream's JourneyGuide steers an arrow and the game's waypoint. Navi's line does the steering, so this only
-- remembers where the journey was last pointed.
local Guide = {}
ns.JourneyGuide = Guide

local active, paused = false, false
local target, path

function Guide.Start() active, paused = true, false end
function Guide.Stop() active, paused, target, path = false, false, nil, nil end
function Guide.Active() return active end
function Guide.Pause() paused = active end
function Guide.Paused() return paused end
function Guide.Yielded() return false end -- the player's waypoint never takes the journey over
function Guide.To(node, points) target, path, paused = node, points, false end
function Guide.Cast(leg) target, path, paused = leg, nil, false end
function Guide.PointsTo(node, points) return active and target == node and path == points end
function Guide.Retarget() target, path = nil, nil end
function Guide.OwnsReported() return true end
function Guide.TrackingChanged() end
function Guide.QuestGone() end
function Guide.ClearOrphan() end
function Guide.RefreshTracker() ns.RefreshTracker() end

---------------------------------------------------------------- damaged saves
-- The engine trusts what it saved, so one damaged value would stop it for good. What cannot be what was saved there is
-- dropped before the engine first looks; all else stays, known or not.
local function Numbers(value, ...)
	if type(value) ~= "table" then return false end
	for i = 1, select("#", ...) do
		if type(value[select(i, ...)]) ~= "number" then return false end
	end
	return true
end

local function Prune(saved, whole)
	if type(saved) ~= "table" then return end
	for key, value in pairs(saved) do
		if not whole(key, value) then saved[key] = nil end
	end
end

local function Sighting(route, value) return type(route) == "number" and Numbers(value, "epoch", "seen") end

-- by route, or as older versions had them, by realm and then by route
local function Sightings(key, value)
	if type(key) == "number" then return Sighting(key, value) end
	if type(value) ~= "table" or value.epoch ~= nil then return false end
	Prune(value, Sighting)
	return true
end

local function Avoided(value)
	return type(value) == "table" and type(value.kind) == "string" and type(value.ids) == "table"
end

local ACCOUNT_TABLES = { "anchors", "flownTimes", "taxiLog", "trace" }
local CHARACTER_TABLES = { "avoided", "bind", "floor", "journey", "mapReportMarks", "progress", "taxi", "taxiNames" }

local function KeepTables(saved, names)
	for _, name in ipairs(names) do
		if type(saved[name]) ~= "table" then saved[name] = nil end
	end
end

local function CleanAccount(saved)
	for key, default in pairs(ns.Defaults) do
		if type(saved[key]) ~= type(default) then saved[key] = nil end
	end
	KeepTables(saved, ACCOUNT_TABLES)
	Prune(saved.anchors, Sightings)
end

local function CleanCharacter(saved)
	KeepTables(saved, CHARACTER_TABLES)
	Prune(saved.taxi, function(id, known) return type(id) == "number" and type(known) == "boolean" end)
	Prune(saved.taxiNames, function(id, name) return type(id) == "number" and type(name) == "string" end)
	if saved.avoided then
		local whole = {} -- a list, so without gaps
		for _, value in pairs(saved.avoided) do
			if Avoided(value) then whole[#whole + 1] = value end
		end
		saved.avoided = whole
	end
	if saved.bind and not (type(saved.bind.name) == "string" and Numbers(saved.bind, "map", "x", "y")) then
		saved.bind = nil
	end
	if saved.floor and not Numbers(saved.floor, "map", "x", "y", "z") then saved.floor = nil end
end

-- this frame is made before the engine's own, so it hears of the saves first
local saves = CreateFrame("Frame")
saves:RegisterEvent("ADDON_LOADED")
saves:SetScript("OnEvent", function(self, _, name)
	if name ~= addonName then return end
	self:UnregisterEvent("ADDON_LOADED")
	if type(NaviEngineDB) ~= "table" then NaviEngineDB = nil else CleanAccount(NaviEngineDB) end
	if type(NaviEngineCharDB) ~= "table" then NaviEngineCharDB = nil else CleanCharacter(NaviEngineCharDB) end
end)

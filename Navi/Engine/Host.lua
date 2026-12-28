-- What the imported engine expects around it, standing in for Shortest Path Forever's interface and shared
-- library. Loaded before the imported files; Ready.lua is loaded after them.
local _, Navi = ...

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

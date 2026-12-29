-- A small record of the line leaving the ground: when the feet, or a spot of the line, go up or down faster than the
-- way walked explains, with what the height was taken from. It is kept in NaviDB.jumps, for finding the cause later.
local _, Navi = ...

local abs, sqrt, floor = math.abs, math.sqrt, math.floor

local KEPT = 5
local WITHIN = 0.25 -- seconds in which it is a jump of the line
local MOST = 1.5 -- yards it may move in that time, and besides them
local SLOPE = 1.25 -- yards for each yard walked: the steepest there is to walk
local LEFT = 10 -- yards between two looks that are no walk
local AHEAD = 10 -- samples of the line, about a yard each, from the player to the spot watched
local REST = 1 -- seconds between two records
local RULES = { line = "route", walk = "map floor", floor = "real floor", terrain = "terrain" }

local Camera, Air = Navi.Camera, Navi.Air
local Jumps = {}
Navi.Jumps = Jumps

-- what was drawn at the last look but one at least half of WITHIN before, and at the last such look
local before, latest = {}, {}
local lastX, lastY, lastFeet
local flying, rested

local function Mark(m, path, spot, x, y, feet, now)
	m.path, m.spot, m.z, m.x, m.y, m.feet, m.at = path, spot, path.ground and path.ground[spot], x, y, feet, now
end

local function Round(v) return type(v) == "number" and floor(v * 100 + 0.5) / 100 or nil end

local function Is(ask, unit)
	local v = ask and ask(unit)
	if canaccessvalue and not canaccessvalue(v) then return nil end
	return v and true or false
end

local function Record(entry)
	if type(NaviDB) ~= "table" then NaviDB = {} end
	if type(NaviDB.jumps) ~= "table" then NaviDB.jumps = {} end
	local jumps = NaviDB.jumps
	jumps[#jumps + 1] = entry
	while #jumps > KEPT do table.remove(jumps, 1) end
end

-- Looks at a frame of the line: the path it has, the sample the player is at, their feet and what gave their height.
function Jumps.See(path, segment, map, x, y, feet, source, doubt, walk, now)
	local falling = Air ~= nil and Air.Falling()
	local far = lastX and sqrt((x - lastX) ^ 2 + (y - lastY) ^ 2) or 0
	local fresh = not before.at or path ~= latest.path or far > LEFT or now < latest.at or now - latest.at > WITHIN
	-- a flight explains its own way up and down; what comes after it is measured from where it ended
	if not fresh and flying and not falling then
		Mark(before, path, before.spot, lastX, lastY, lastFeet, now)
		Mark(latest, path, latest.spot, lastX, lastY, lastFeet, now)
	end
	flying, lastX, lastY, lastFeet = falling, x, y, feet
	local spot = segment + AHEAD
	if fresh then
		Mark(before, path, spot, x, y, feet, now)
		Mark(latest, path, spot, x, y, feet, now)
		return
	end
	if falling then
		latest.at = now
		return
	end
	local z = path.ground and path.ground[before.spot]
	local rise = feet - before.feet
	local moved = sqrt((x - before.x) ^ 2 + (y - before.y) ^ 2)
	local shift = z and before.z and z - before.z or 0
	if (abs(rise) > MOST + SLOPE * moved or abs(shift) > MOST) and not (rested and now - rested < REST and now >= rested) then
		rested = now
		local pivot, pitch = Camera.Pose()
		Record({ at = time and time() or floor(now), map = map, x = Round(x), y = Round(y), feet = Round(feet), was = Round(before.feet),
			rule = RULES[source] or source, doubt = doubt or nil, walk = Round(walk), lineWas = Round(before.z), line = Round(z),
			camera = Round(pivot), pitch = Round(pitch), moving = moved > 0.1, jumping = Is(IsFalling),
			glide = Air and Air.Glided(now) or nil })
		Mark(before, path, spot, x, y, feet, now)
		Mark(latest, path, spot, x, y, feet, now)
	elseif now - latest.at >= WITHIN / 2 then
		before, latest = latest, before
		Mark(latest, path, spot, x, y, feet, now)
	end
end

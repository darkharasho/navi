-- The game gives addons no camera. We place its waypoint at a known spot, read where the marker lands on
-- screen, and solve the camera from that, once a frame.
-- The method and the marker and zoom timing figures come from Drawcraft's published write-up (MIT).
local _, Navi = ...

local sin, cos, tan, rad, exp, abs, max, min, sqrt, pi =
	math.sin, math.cos, math.tan, math.rad, math.exp, math.abs, math.max, math.min, math.sqrt, math.pi
local asin, atan2 = math.asin, math.atan2

local AHEAD, SIDE = 20, rad(20) -- where the waypoint goes if it shows there: yards out, and off straight ahead
local NEAREST, FARTHEST = 12, 32
local OTHERWISE = { 20, 16, 24, 14, 28, 31, 12.5 } -- other distances to try, then nearer ones when none show
local CLOSE = { 10.5, 8.5 }
local SPARE = 0.02 -- screen fraction inside the margins that a new spot must have
local EDGE_X, EDGE_Y = 0.12, 0.08
local SETTLE = 3 -- frames before the marker shows a newly placed waypoint
local LATE = 15 -- frames in which it may still be found at the last one, while the camera is known
local PLAIN = 0.5 -- as near as this to one of the two, against the other, it is on that one
local GRACE = 0.25 -- seconds the last camera stays good without a solve
local RETRY, HELD = 1, 2 -- seconds between retakes of the waypoint, and of peace before "blocked" clears
local ZOOM_EASE = 0.110
local RELEASED = 0.3 -- yards short of the zoom at which it is out again
local OFF_CENTRE = 2 -- yards to the side the waypoint must be for its marker to show the distance
local ABREAST = 7 -- yards ahead or behind below which the marker says little about how far down the camera looks
local NARROW = 3.5 -- yards to the side below which it is moved in time, with something in the way
local STAY = 0.1 -- seconds a waypoint is left for that at least
local STEEP = 0.8 -- looking down more than this, nothing better is in sight: it is left where it is
local CLEAN = 0.05 -- yards short of the zoom still counted as nothing in the way
local CREPT, FORGET = 0.12, 0.9 -- yards short in a row, each frame's part of the sum, that are a wall closing in slowly
-- where the game swings the camera round itself: how sure the tilt, the way it looks and the distance are from frame to
-- frame (radians, radians, yards), and the part of the way back behind the player it may go in one
local SURE_TILT, SURE_YAW, SURE_FAR, BACK = 0.002, 0.001, 0.4, 0.3
local SETTLING = 0.02 -- part of the difference in tilt taken up in a frame while nothing is in the way
local FOLLOWED = 23 -- degrees down to which the game brings a steeper tilt back by itself, unless set otherwise
local STRAYING, STRAYED = 0.97, 0.01 -- how much of the straying from where it could look is kept a frame, and how much is too much
local SHORT = 0.1 -- yards short of the zoom that are something in the way there
local STEADY = 0.002 -- radians off the settled pitch within which an unmeasurable distance is let pass

-- Height the camera turns about, in yards above the feet. Gnome and Night Elf are measured, others guessed.
local PIVOT = { Gnome = 0.99, NightElf = 2.26, Dwarf = 1.35, Human = 1.8, Orc = 1.9, Scourge = 1.7, Troll = 2.1, Tauren = 2.3 }
local MOUNTED = 1.17
-- how wide the character is on screen, in yards
local WIDE = { foot = 1, form = 1.6, mount = 2.2 }
local CROWN = 1.15 -- the character's height for each yard of the camera's

local LEARN_ZOOM, LEARN_STILL = 5, 1
local READINGS, MIDDLE = 100, 0.5 -- readings per sample, and how far their middle half may spread
local PLACE_SIZE, APART = 15, 30
local AGREE, PLAUSIBLE = 0.25, 0.8
local KEPT = 6
local SEARCH = rad(70) -- how far round to try next when the waypoint cannot be seen
local TILTS = { 0.35, 0.9, 1.25 } -- and how far down
local EASE = 0.15 -- seconds in which most of the difference goes when a camera carried on is put right
local TILTED = 60 -- degrees down beyond which a saved tilt is not believed, nor one that looks up
local INWARD = 0.35 -- of the screen from its middle, short of which a marker is not at the edge
local REMEMBERED = 64 -- pins of ours, so one put back later is not taken for the player's

local Camera = { status = "ok" }
Navi.Camera = Camera

local overlay = CreateFrame("Frame", nil, UIParent)
overlay:SetAllPoints(WorldFrame)
overlay:SetFrameStrata("BACKGROUND")
overlay:EnableMouse(false)
overlay:Hide()
Camera.overlay = overlay

local function Usable(v) return v ~= nil and (not canaccessvalue or canaccessvalue(v)) end
local function Wrap(a) return (a + pi) % (2 * pi) - pi end

---------------------------------------------------------------- map <-> world (yards; x north, y west)
local transforms = {}

local function Transform(uiMap)
	if transforms[uiMap] then return transforms[uiMap] end
	local function World(mx, my)
		local continent, pos = C_Map.GetWorldPosFromMapPos(uiMap, CreateVector2D(mx, my))
		if not (Usable(continent) and Usable(pos)) then return end
		local x, y = pos:GetXY()
		if Usable(x) and Usable(y) then return x, y, continent end
	end
	local x1, y1, continent = World(0.4, 0.4)
	local x2, y2 = World(0.6, 0.4)
	local x3, y3 = World(0.4, 0.6)
	if not (x1 and x2 and x3) then return end
	local a, b, d, e = (x2 - x1) * 5, (x3 - x1) * 5, (y2 - y1) * 5, (y3 - y1) * 5
	local det = a * e - b * d
	if abs(det) < 1e-6 then return end
	transforms[uiMap] = {
		uiMap = uiMap,
		continent = continent,
		World = function(mx, my)
			mx, my = mx - 0.4, my - 0.4
			return x1 + a * mx + b * my, y1 + d * mx + e * my
		end,
		Map = function(x, y)
			x, y = x - x1, y - y1
			return 0.4 + (e * x - b * y) / det, 0.4 + (a * y - d * x) / det
		end,
	}
	return transforms[uiMap]
end

local function Position()
	local uiMap = C_Map.GetBestMapForUnit("player")
	if not Usable(uiMap) then return end
	local transform = Transform(uiMap)
	local pos = transform and C_Map.GetPlayerMapPosition(uiMap, "player")
	if not Usable(pos) then return end
	local mx, my = pos:GetXY()
	if not (Usable(mx) and Usable(my)) then return end
	local x, y = transform.World(mx, my)
	return x, y, transform
end

function Camera.Player()
	local x, y, transform = Position()
	if x then return transform.continent, x, y end
end

---------------------------------------------------------------- the model
local view = { yaw = 0, pitch = 0.35, dist = 10, pivot = 1.8, wide = WIDE.foot, focal = 1, w = 1, h = 1, x = 0, y = 0 }

local function Aim(yaw, pitch)
	local cy, sy, cp, sp = cos(yaw), sin(yaw), cos(pitch), sin(pitch)
	view.yaw, view.pitch = yaw, pitch
	view.fx, view.fy, view.fz = cp * cy, cp * sy, -sp
	view.rx, view.ry = sy, -cy
	view.ux, view.uy, view.uz = sp * cy, sp * sy, cp
end
Aim(0, 0.35)

function Camera.View(x, y, z)
	x, y, z = x - view.x, y - view.y, z - view.pivot
	return x * view.rx + y * view.ry,
		x * view.ux + y * view.uy + z * view.uz,
		x * view.fx + y * view.fy + z * view.fz + view.dist
end

function Camera.Screen(right, up, depth)
	return view.w / 2 + view.focal * right / depth, view.h / 2 + view.focal * up / depth
end

function Camera.Origin()
	return view.x - view.dist * view.fx, view.y - view.dist * view.fy, view.pivot - view.dist * view.fz
end

-- how tall and how wide the character is, in yards
function Camera.Body()
	return view.pivot * CROWN, view.wide
end

-- the height the camera turns about, in yards over the feet, and how far down it looks
function Camera.Pose()
	return view.pivot, view.pitch
end

-- For the record of jumps: how the newest frame's camera stands and which way the player faces, the zoom it would have
-- with nothing in the way, whether it was read from the marker, and the seconds since our waypoint was last moved.
local lately = { read = false, zoom = 0, facing = 0, moved = nil }
function Camera.Look()
	return view.yaw, view.pitch, view.pivot, view.dist, lately.zoom, lately.facing, lately.read, lately.moved
end

-- how far down the newest frame's marker has the camera look, nil where it was not read from it
function Camera.Tilt()
	if lately.read then return lately.tilt end
end

-- the size of the picture, and the focal length in the same units
function Camera.Lens() return view.w, view.h, view.focal end

---------------------------------------------------------------- solving
-- one marker reading: what it stands on relative to the player's feet, where it was drawn, and what is taken as known
local seen = { ax = 0, ay = 0, az = 0, sx = 0, sy = 0, yaw = 0, dist = 0, pivot = 0 }

local function Miss(yaw, pitch, dist, pivot)
	local cy, sy, cp, sp = cos(yaw), sin(yaw), cos(pitch), sin(pitch)
	local x, y, z = seen.ax, seen.ay, seen.az - pivot
	local right = x * sy - y * cy
	local up = x * sp * cy + y * sp * sy + z * cp
	local depth = x * cp * cy + y * cp * sy - z * sp + dist
	if depth < 0.05 then return end
	return view.w / 2 + view.focal * right / depth - seen.sx, view.h / 2 + view.focal * up / depth - seen.sy
end

local function Angles(yaw, pitch) return Miss(yaw, pitch, seen.dist, seen.pivot) end
local function PitchAndDistance(pitch, dist) return Miss(seen.yaw, pitch, dist, seen.pivot) end
local function PitchAtDistance(pitch, dist)
	local _, ey = Miss(seen.yaw, pitch, dist, seen.pivot)
	if ey then return (dist - seen.held) * 10, ey end
end
local function PitchAndHeight(pitch, pivot) return Miss(seen.yaw, pitch, seen.dist, pivot) end

-- Newton's method on two unknowns, neither moving more than its cap in one step
local function Solve(miss, a, b, capA, capB)
	for _ = 1, 20 do
		local ex, ey = miss(a, b)
		if not ex then return end
		if abs(ex) + abs(ey) < 1e-3 then return a, b end
		local H = 1e-4
		local ax, ay = miss(a + H, b)
		local bx, by = miss(a, b + H)
		if not (ax and bx) then return end
		ax, ay, bx, by = (ax - ex) / H, (ay - ey) / H, (bx - ex) / H, (by - ey) / H
		local det = ax * by - bx * ay
		if abs(det) < 1e-6 then return end
		a = a + max(-capA, min(capA, -(by * ex - bx * ey) / det))
		b = b + max(-capB, min(capB, -(ax * ey - ay * ex) / det))
	end
end

-- a camera well below the feet is the mirrored answer
local function Believable(pitch, dist, pivot)
	return abs(pitch) <= 1.55 and pivot + dist * sin(pitch) >= -1
end

local function SolveAngles(yaw, pitch)
	local y, p = Solve(Angles, yaw, pitch, 0.3, 0.3)
	if y and Believable(p, seen.dist, seen.pivot) then return Wrap(y), p end
end

---------------------------------------------------------------- zoom
-- the drawn camera follows GetCameraZoom() three frames late, then eases
local zoom = {}

local function DrawnZoom(setting, dt)
	zoom[4], zoom[3], zoom[2], zoom[1] = zoom[3], zoom[2], zoom[1], setting
	local target = zoom[4] or zoom[1]
	zoom.eased = zoom.eased and zoom.eased + (target - zoom.eased) * (1 - exp(-dt / ZOOM_EASE)) or target
	zoom.still = zoom[2] == setting and (zoom.still or 0) + dt or 0
	return zoom.eased
end

---------------------------------------------------------------- learned height
local samples, gathering, sampleKey = {}, nil, nil

local function HeightKey()
	local _, race = UnitRace("player")
	local mounted = IsMounted()
	if not (Usable(race) and Usable(mounted)) then return end
	local form
	if GetShapeshiftFormID then form = GetShapeshiftFormID() end
	-- an unreadable form must not be taken for no form
	if canaccessvalue and not canaccessvalue(form) then return end
	local stance = mounted and "mount" or form and "form" .. form or "foot"
	local width = WIDE[mounted and "mount" or form and "form" or "foot"]
	return race .. ":" .. stance, (PIVOT[race] or 1.8) + (mounted and MOUNTED or 0), width
end

local function Height(key, guess)
	local heights = type(NaviDB) == "table" and NaviDB.height
	local learned = type(heights) == "table" and heights[key]
	return type(learned) == "number" and abs(learned - guess) <= PLAUSIBLE and learned or guess
end

local function Median(sorted)
	local n = #sorted
	return (sorted[math.floor((n + 1) / 2)] + sorted[math.ceil((n + 1) / 2)]) / 2
end

local function Apart(a, b)
	return a.map ~= b.map or (a.x - b.x) ^ 2 + (a.y - b.y) ^ 2 >= APART ^ 2
end

-- store the height once the newest sample and two from other places agree on it
local function Learn(key, guess)
	local new = samples[#samples]
	if abs(new.height - guess) > PLAUSIBLE then return end
	for i = #samples - 1, 2, -1 do
		for j = i - 1, 1, -1 do
			local a, b = samples[i], samples[j]
			local heights = { new.height, a.height, b.height }
			table.sort(heights)
			if heights[3] - heights[1] <= AGREE and abs(a.height - guess) <= PLAUSIBLE and abs(b.height - guess) <= PLAUSIBLE then
				NaviDB = NaviDB or {}
				if type(NaviDB.height) ~= "table" then NaviDB.height = {} end
				NaviDB.height[key] = heights[2]
				return
			end
		end
	end
end

local function AddReading(key, guess, map, x, y, height)
	if key ~= sampleKey then samples, gathering, sampleKey = {}, nil, key end
	if not gathering or gathering.map ~= map or (gathering.x - x) ^ 2 + (gathering.y - y) ^ 2 > PLACE_SIZE ^ 2 then
		gathering = { map = map, x = x, y = y }
	end
	gathering[#gathering + 1] = height
	if #gathering < READINGS then return end
	local place = gathering
	gathering = nil
	table.sort(place)
	if place[READINGS * 3 / 4] - place[READINGS / 4] >= MIDDLE then return end
	place.height = Median(place)
	-- one sample a place, kept where it was first taken so that running does not drag it along
	for i = #samples, 1, -1 do
		if not Apart(samples[i], place) then
			place.x, place.y = samples[i].x, samples[i].y
			table.remove(samples, i)
			break
		end
	end
	samples[#samples + 1] = place
	if #samples > KEPT then table.remove(samples, 1) end
	Learn(key, guess)
end

---------------------------------------------------------------- the waypoint
local started = false
local held -- what the player had, and gets back
local ours -- the waypoint we placed, in map terms
local anchor -- the same in world terms, while the marker can be read against it
local lastSeen = {} -- the quest and the others last seen tracked, to tell what is new
local clock, retakenAt, ownedSince = 0, nil, nil
-- When the marker last changed what the game tracks. The quest it let go of, tracked again within ECHO seconds, was
-- given back by another addon answering that (Forever Routes keeps its quest tracked), not picked by the player.
local changedAt = -math.huge
local ECHO = 1
local blocked, unreadable = false, false
local placed, newest = {}, 0 -- our recent pins, in map terms
-- Whether a tracked waypoint goes before the corpse is decided inside the client, so it is asked for and seen.
local body -- the player's corpse while they are a ghost: map, x, y, and Rise, its height over the feet at a spot
local own -- the last such, which the tilt has been levelled for
local onBody = false -- the marker stays on it whatever is tracked, so it is read there
local patience = 0 -- frames the waypoint is still given to take the marker
local known = false -- the camera is known, from the marker
local owed = false -- the player's quest was let go for the marker, and no pin of ours says so

local function PlainPoint(point)
	if not Usable(point) then return end
	local uiMap, position = point.uiMapID, point.position
	if not (Usable(uiMap) and Usable(position)) then return end
	local x, y = position.x, position.y
	if Usable(x) and Usable(y) then return uiMap, x, y, point.z end
end

local function Quest()
	local quest = C_SuperTrack.GetSuperTrackedQuestID()
	if Usable(quest) then return quest end
	if canaccessvalue and not canaccessvalue(quest) then return end
	return 0
end

local function Tracked()
	local tracked = C_SuperTrack.IsSuperTrackingUserWaypoint()
	return Usable(tracked) and tracked or false
end

local kindSeen, stateSeen -- the game's last words on what its marker is on, and on how that stands
local unread -- why the newest frame gave no camera, nil where it gave one

-- what the game's marker is on, as far as it says
local function Kind()
	local kind = C_SuperTrack.GetHighestPrioritySuperTrackingType and C_SuperTrack.GetHighestPrioritySuperTrackingType()
	kindSeen = kind
	return Usable(kind) and kind or nil
end

local function Leading()
	local kind = Kind()
	return kind == nil or kind == Enum.SuperTrackingType.UserWaypoint
end

-- What the game can track besides a quest and the waypoint, and lets us give back. A vignette has no letting go of its
-- own.
local OTHERS = {
	{ name = "mapPin", id = "mapPinID", kind = "MapPin", get = "GetSuperTrackedMapPin", set = "SetSuperTrackedMapPin",
		clear = "ClearSuperTrackedMapPin" },
	{ name = "content", id = "contentID", kind = "Content", get = "GetSuperTrackedContent", set = "SetSuperTrackedContent",
		clear = "ClearSuperTrackedContent" },
	{ name = "vignette", id = "vignetteID", kind = "Vignette", get = "GetSuperTrackedVignette",
		set = "SetSuperTrackedVignette", clear = "ClearAllSuperTracked" },
}

-- whether it could be read, and what is tracked: one value, or a type and its ID
local function Read(other)
	if not (C_SuperTrack[other.get] and C_SuperTrack[other.set]) then return false end
	local value, id = C_SuperTrack[other.get]()
	if canaccessvalue and not (canaccessvalue(value) and canaccessvalue(id)) then return false end
	return true, value, id
end

local function OnCorpse() return Kind() == Enum.SuperTrackingType.Corpse end

-- Our pins carry a mark in their last places, so that one left by a crash, which saves nothing, is still known.
local GRID, MARK_X, MARK_Y = 1e4, 0.137, 0.731

local function Mark(v, mark) return (math.floor(v * GRID) + mark) / GRID end

local function Marked(x, y)
	return abs((x * GRID) % 1 - MARK_X) < 0.005 and abs((y * GRID) % 1 - MARK_Y) < 0.005
end

local function Matches(pin, uiMap, x, y)
	return pin.uiMap == uiMap and abs(pin.x - x) < 1e-4 and abs(pin.y - y) < 1e-4
end

local function PlacedByUs(uiMap, x, y)
	for _, pin in pairs(placed) do
		if Matches(pin, uiMap, x, y) then return true end
	end
	return false
end

-- the waypoint now set, if it is one of those we placed
function Camera.Pin()
	if not started then return end
	local uiMap, x, y = PlainPoint(C_Map.GetUserWaypoint())
	if uiMap and PlacedByUs(uiMap, x, y) then return uiMap, x, y end
end

function Camera.Owns() return Camera.Pin() ~= nil end

-- the quest the player has super tracked: the one kept for them while the marker is ours
function Camera.Focus()
	local quest = Quest()
	if started and held and quest == 0 then quest = held.quest end
	return quest ~= 0 and quest or nil
end

-- the player has let go of this quest, or it is gone: it is not to be given back
function Camera.DropFocus(quest)
	if held and held.quest == quest then held.quest = 0 end
end

-- a quest tracked since we last looked, which may be the one already kept: our marker had taken its place
local picked

function Camera.Picked()
	local quest = picked
	picked = nil
	return quest
end

-- note anything the player or another addon has tracked since; says whose the waypoint is now
local function Note()
	local quest = Quest()
	if quest and quest ~= lastSeen.quest then
		if quest ~= 0 then
			held.newest = "quest"
			local echo = quest == held.quest and clock - changedAt < ECHO
			if lastSeen.quest and not echo then picked = quest end -- not what was tracked when we began
		end
		held.quest, lastSeen.quest = quest, quest
	end
	for _, other in ipairs(OTHERS) do
		local name, id = other.name, other.id
		local known, value, number = Read(other)
		if known and (value ~= lastSeen[name] or number ~= lastSeen[id]) then
			held[name], held[id], lastSeen[name], lastSeen[id] = value, number, value, number
			if value then held.newest = name end
		end
	end
	local exists = C_Map.HasUserWaypoint()
	local uiMap, x, y, z = PlainPoint(C_Map.GetUserWaypoint())
	if not uiMap then
		if not Usable(exists) or exists then return "unreadable" end
		-- cleared before we ever placed one: there is nothing to give back
		if not ours then held.map, held.x, held.y, held.z, held.tracked = nil, nil, nil, nil, false end
		return "gone"
	end
	if ours and Matches(ours, uiMap, x, y) then return "ours" end
	if PlacedByUs(uiMap, x, y) or Marked(x, y) then return "stale" end
	local new = not held.map or not Matches({ uiMap = held.map, x = held.x, y = held.y }, uiMap, x, y)
	held.map, held.x, held.y, held.z, held.tracked = uiMap, x, y, z, Tracked()
	if new and held.tracked then held.newest = "waypoint" end
	return "theirs"
end

-- what is tracked now is no news: we have just changed it
local function Seen()
	lastSeen.quest = Quest() or lastSeen.quest
	for _, other in ipairs(OTHERS) do
		local known, value, id = Read(other)
		if known then lastSeen[other.name], lastSeen[other.id] = value, id end
	end
end

-- Lets go of whatever goes before our waypoint, where it can be given back. Under one there may be another.
local function LetGo()
	for _ = 0, #OTHERS do
		if Leading() or OnCorpse() then return end
		local kind, found = Kind(), nil
		if kind == Enum.SuperTrackingType.Quest then
			changedAt = clock
			C_SuperTrack.SetSuperTrackedQuestID(0)
		else
			for _, other in ipairs(OTHERS) do
				if kind == Enum.SuperTrackingType[other.kind] then found = other end
			end
			if not (found and Read(found) and C_SuperTrack[found.clear]) then return end
			C_SuperTrack[found.clear]()
			C_SuperTrack.SetSuperTrackedUserWaypoint(true)
		end
	end
end

-- how good a spot on the ground is for the waypoint with the camera as it stands, or nil if it would not show
local function Worth(x, y)
	local right, up, depth = Camera.View(x, y, 0)
	if depth < 0.5 then return end
	local sx, sy = Camera.Screen(right, up, depth)
	sx, sy = sx / view.w, sy / view.h
	local slack = min(sx - EDGE_X, 1 - EDGE_X - sx, sy - EDGE_Y, 1 - EDGE_Y - sy)
	-- off to the side is where the marker says most about the distance to the camera
	if slack >= SPARE then return slack + min(abs(right) / depth, 0.25) end
end

local function Choose(px, py, transform, yaw)
	local function Try(distance, angle)
		local x = px + distance * cos(yaw + angle)
		local y = py + distance * sin(yaw + angle)
		local mx, my = transform.Map(x, y)
		if mx > 0 and mx < 1 and my > 0 and my < 1 then
			return { x = x, y = y, mx = mx, my = my, distance = distance }, Worth(x, y)
		end
	end
	local fallback
	for side = 1, -1, -2 do
		local spot, worth = Try(AHEAD, side * SIDE)
		if worth then return spot end
		fallback = fallback or spot
	end
	for _, distances in ipairs({ OTHERWISE, CLOSE }) do
		local best, most
		for _, distance in ipairs(distances) do
			for degrees = -180, 170, 10 do
				local spot, worth = Try(distance, rad(degrees))
				if worth and view.pitch < STEEP and abs(distance * cos(rad(degrees))) < ABREAST then worth = worth - 1 end
				if worth and (not most or worth > most) then best, most = spot, worth end
			end
		end
		if best then return best end
	end
	return fallback
end

local function Plant(px, py, transform, yaw)
	if not C_Map.CanSetUserWaypointOnMap(transform.uiMap) then
		onBody = body ~= nil and OnCorpse()
		return
	end
	local aimed = view.yaw
	Aim(yaw, view.pitch)
	local spot = Choose(px, py, transform, yaw)
	Aim(aimed, view.pitch)
	if not spot then return end
	spot.mx, spot.my = Mark(spot.mx, MARK_X), Mark(spot.my, MARK_Y)
	spot.x, spot.y = transform.World(spot.mx, spot.my)
	C_Map.SetUserWaypoint(UiMapPoint.CreateFromCoordinates(transform.uiMap, spot.mx, spot.my))
	C_SuperTrack.SetSuperTrackedUserWaypoint(true)
	changedAt = clock
	LetGo()
	patience, lately.moved = SETTLE, 0
	ours = { uiMap = transform.uiMap, x = spot.mx, y = spot.my }
	newest = newest % REMEMBERED + 1
	placed[newest] = ours
	Seen()
	local before = known and anchor and not anchor.body and (anchor.before or anchor) or nil
	if before then before.before = nil end
	anchor = {
		x = spot.x, y = spot.y, uiMap = transform.uiMap, wait = SETTLE, bad = 0, before = before, late = LATE,
		beside = abs((spot.x - px) * cos(yaw) + (spot.y - py) * sin(yaw)) < ABREAST, -- there was no better place
		nearest = min(NEAREST, spot.distance - 2),
	}
end

local function RestoreWaypoint()
	if held.map then
		C_Map.SetUserWaypoint(UiMapPoint.CreateFromCoordinates(held.map, held.x, held.y, held.z))
	else
		C_Map.ClearUserWaypoint()
	end
	C_SuperTrack.SetSuperTrackedUserWaypoint(held.map and held.tracked or false)
end

-- The game may let go of one thing for another, so the newest is given back last.
local function Restore(waypoint)
	if waypoint then RestoreWaypoint() end
	local function Track(name)
		if name == "waypoint" then
			C_SuperTrack.SetSuperTrackedUserWaypoint(held.map ~= nil and held.tracked)
		elseif name == "quest" and held.quest and held.quest ~= 0 then
			C_SuperTrack.SetSuperTrackedQuestID(held.quest)
		end
		for _, other in ipairs(OTHERS) do
			if name == other.name and held[name] and C_SuperTrack[other.set] then
				C_SuperTrack[other.set](held[name], held[other.id])
			end
		end
	end
	if held.newest ~= "quest" then Track("quest") end
	for _, other in ipairs(OTHERS) do
		if held.newest ~= other.name then Track(other.name) end
	end
	Track(held.newest)
end

-- true when the marker is to be read on the corpse, or a waypoint of ours is still given time to take it from there
local function LeftToCorpse(state)
	if not (body and OnCorpse()) then
		if onBody then onBody, anchor = false, nil end
		return false
	end
	if onBody then return true end
	if not ours or state == "unreadable" then return false end
	anchor = nil
	patience = patience - 1
	if patience <= 0 then
		RestoreWaypoint()
		ours, onBody, owed, blocked, retakenAt = nil, true, true, false, clock
	end
	return true
end

-- true when the waypoint is ours to read or to move; false while it must be left alone
local function Own()
	local state = Note()
	if LeftToCorpse(state) then
		unreadable = false
		return false
	end
	unreadable = state == "unreadable"
	if unreadable then
		anchor, ownedSince = nil, nil
		return false
	end
	-- after the corpse the waypoint is not tried again at once
	if not ours then return not (body and retakenAt and clock - retakenAt < RETRY) end
	if state == "ours" and Tracked() and Leading() then
		ownedSince = ownedSince or clock
		if clock - ownedSince >= HELD then blocked = false end
		return true
	end
	anchor, ownedSince = nil, nil
	if retakenAt and clock - retakenAt < RETRY then
		blocked = true
		return false
	end
	retakenAt = clock
	return true
end

---------------------------------------------------------------- tracking
local last -- the previous frame, which is the one the marker shows
local offset, lastPitch, pull = 0, nil, nil
local sinceSolve = 0
local tries = 0 -- places looked at without reading the waypoint
local settled -- the pitch last seen with nothing in the way
-- The camera's tilt as last known in this session. A line in the sky is worse than none, so it is never above level,
-- but for a reading from a height that is sure, and no further up than that one.
local kept
local raised = 0 -- how far up the last reading lets it be carried, 0 or less
local crept = 0 -- how far short the distance has been of late, added up
local strayed = 0 -- how far it was lately made to look from where it could
local lack -- yards the distance fell short of the zoom at the last look, where the camera swings
local swings = false -- the game turns the camera back behind the player
local holds = 0 -- the steepest tilt the game then leaves as it is
local loose = false -- the left button has turned the camera on its own since it was last known which way that looks
local source -- what the newest camera came from while the marker is on the corpse: "solved", or why it was not
local slipYaw, slipPitch = 0, 0 -- what is left of the last jump between two such cameras
local carried = false -- the newest camera is the last one known, carried on
-- how far from the middle the marker goes before the game holds it there, as far as seen, in parts of the screen
local edges = {}

local function StartOver()
	offset, pull, lastPitch, settled, known, crept, lack, strayed = 0, nil, nil, nil, false, 0, nil, 0
end

local function Forget()
	StartOver()
	anchor, last, gathering = nil, nil, nil
	sinceSolve, tries = 0, 0
	source, slipYaw, slipPitch = nil, 0, 0
	zoom = {}
end

local function Marker()
	local marker = C_Navigation.GetFrame()
	if not marker then return end
	local valid, clamped = C_Navigation.HasValidScreenPosition(), C_Navigation.WasClampedToScreen()
	if not (Usable(valid) and valid and Usable(clamped)) then return end
	local sx, sy = marker:GetCenter()
	local scale, ownScale = marker:GetEffectiveScale(), overlay:GetEffectiveScale()
	local left, bottom = overlay:GetLeft(), overlay:GetBottom()
	if not (Usable(sx) and Usable(sy) and Usable(scale) and Usable(ownScale) and Usable(left) and Usable(bottom)) then return end
	return sx * scale / ownScale - left, sy * scale / ownScale - bottom, clamped
end

local function OffCentre(yaw) return abs(seen.ax * sin(yaw) - seen.ay * cos(yaw)) end

-- With no button held the camera only swings back behind the player, or is pushed in: the tilt stays. One marker then
-- tells the way it looks and the distance both. The answers that fit it are a line, along which the likeliest is taken:
-- the tilt as settled, the way it looks between where it was and the player's back, the distance near the last one.
-- Returns yaw, pitch, and the distance if pushed in.
local function Swung(expected)
	local full = seen.dist
	local short = lack or pull and full - pull or 0
	local function At(s)
		seen.dist = full - s
		local y, p = SolveAngles(expected, settled)
		seen.dist = full
		return y, p
	end
	local other = short > 1 and short - 0.5 or short + 0.5
	local y0, p0 = At(short)
	local y1, p1 = At(other)
	if not (y0 and y1) then return end
	y0, y1 = Wrap(y0 - expected), Wrap(y1 - expected)
	local dy, dp = (y1 - y0) / (other - short), (p1 - p0) / (other - short)
	-- it turned along with the player, or stayed as they turned, or came back some of the way
	local stayed = last.turned and -last.turned or 0
	local back = -Wrap(expected - last.facing) * BACK
	local low, high = min(0, stayed, back, stayed + back), max(0, stayed, back, stayed + back)
	local function Likeliest(far)
		local wp, wy = 1 / SURE_TILT ^ 2, 1 / SURE_YAW ^ 2
		local top, bottom = wp * dp * (settled - p0), wp * dp * dp + far
		local step = bottom > 0 and top / bottom or 0
		local y = y0 + dy * step
		if y < low or y > high then
			step = (top + wy * dy * ((y < low and low or high) - y0)) / (bottom + wy * dy * dy)
		end
		return max(-short, min(full - 1 - short, step))
	end
	local step = Likeliest(1 / SURE_FAR ^ 2)
	local y = y0 + dy * step
	-- it is not where it could have got to: something came in its way at once, or went
	if abs(p0 + dp * step - settled) > 3 * SURE_TILT or y < low - 3 * SURE_YAW or y > high + 3 * SURE_YAW then
		step = Likeliest(1e-6)
	end
	local yaw, pitch = At(short + step)
	if not yaw then return end
	lack = short + step
	-- The game can tilt it too. Taken for something in the way, that has it look ever further from where it could:
	-- if at the full distance it looks where it could, it was tilted.
	y = Wrap(yaw - expected)
	strayed = strayed * STRAYING + y - max(low, min(high, y))
	if abs(strayed) > STRAYED then
		local free, tilt = At(0)
		if free and abs(Wrap(free - yaw + strayed)) < abs(strayed) / 2 then
			lack, strayed, settled, yaw, pitch = 0, 0, tilt, free, tilt
		end
	end
	if lack < RELEASED then settled = settled + (pitch - settled) * SETTLING end
	offset = Wrap(yaw - last.facing)
	return yaw, pitch, lack > SHORT and full - lack or nil
end

-- Solve the camera of the previous frame from its marker. Returns yaw and pitch, the distance if pushed in,
-- and whether the yaw, and the pitch, can be kept as the camera's own.
local function ReadCamera(left)
	local expected = last.facing + (last.right and 0 or offset)
	local yaw, pitch
	-- one marker can fit a second, far steeper camera, so one not yet known is looked for from a shallow start
	if known then yaw, pitch = SolveAngles(view.yaw, view.pitch) end
	if not yaw then yaw, pitch = SolveAngles(expected, 0.35) end
	-- the waypoint is within sight of the camera, so its bearing is a fair place to start from
	local bearing = atan2(seen.ay, seen.ax)
	if not yaw then yaw, pitch = SolveAngles(bearing - SIDE, 0.35) end
	if not yaw then yaw, pitch = SolveAngles(bearing + SIDE, 0.35) end
	-- the left button turns the camera on its own, so then there is nothing to expect; and a corpse is too far off
	-- to say how near the camera is
	if not known or left or last.left or anchor.body then return yaw, pitch, nil, true, true end
	if swings and not last.right and settled and settled >= 0 and settled <= holds then
		local y, p, dist = Swung(expected)
		if y then return y, p, dist, true, false end
	end
	lack, strayed = nil, 0

	-- Something in the way pushes the camera in without changing the zoom setting. Read the marker a second
	-- way, with the yaw we expect and the distance unknown.
	local blind = OffCentre(expected) < OFF_CENTRE
	seen.yaw, seen.held = expected, pull or seen.dist
	local p, dist = Solve(blind and PitchAtDistance or PitchAndDistance, settled, seen.held, 0.3, 3)
	if not (p and dist >= 0 and dist <= seen.dist + RELEASED and Believable(p, dist, seen.pivot)) then
		return yaw, pitch, nil, true, true
	end
	local short = seen.dist - dist
	if short <= RELEASED then
		-- Blind, the distance was not fitted. Only the game's camera follow is let through, which turns back
		-- towards the player's back with the pitch holding. The pitch is never taken as settled here.
		if blind then
			local home = yaw and abs(Wrap(yaw - last.facing)) < abs(Wrap(expected - last.facing))
			return yaw, pitch, nil, home and abs(pitch - settled) < STEADY, false
		end
		crept = crept * FORGET + short
		local clean = yaw and abs(short) < CLEAN and abs(crept) < CREPT
		return yaw, pitch, nil, clean, clean
	end
	-- A wall pulls the camera straight in and turning swings it round, and neither changes the pitch: the true
	-- reading is the one that keeps it. With the right button held the yaw is certain.
	if not yaw or last.right or abs(p - settled) <= abs(pitch - settled) then
		-- blind, the distance was only held, and the pitch takes up what it has changed by
		return Wrap(expected), p, dist, true, not blind
	end
	return yaw, pitch, nil, true, true
end

-- Which spot the marker is on just after the waypoint was moved: the new one, the last one, or nil when neither is
-- plainly where the camera carried on has it.
local function Shown(sx, sy)
	local function Off(spot)
		local right, up, depth = Camera.View(spot.x, spot.y, 0)
		if depth < 0.5 then return end
		local x, y = Camera.Screen(right, up, depth)
		return (x - sx) ^ 2 + (y - sy) ^ 2
	end
	local new, old = Off(anchor), Off(anchor.before)
	if new and (not old or new < old * PLAIN ^ 2) then return anchor end
	if old and (not new or old < new * PLAIN ^ 2) then return anchor.before end
end

-- the side the marker is off to, and how far from the middle it stands in parts of the screen
local function Side(sx, sy)
	local across, over = sx / view.w - 0.5, sy / view.h - 0.5
	if abs(over) >= abs(across) then return over > 0 and "top" or "bottom", abs(over) end
	return across > 0 and "right" or "left", abs(across)
end

local function Edge(side) return edges[side] or 0.5 end

-- the yaw at which what is seen stands so far to the right of the middle, in parts of the focal length
local function YawFor(across, pitch)
	local lean = across * cos(pitch)
	local s = across * (last.drawn - (seen.az - view.pivot) * sin(pitch))
		/ (sqrt(seen.ax ^ 2 + seen.ay ^ 2) * sqrt(1 + lean * lean))
	if abs(s) <= 1 then return atan2(seen.ay, seen.ax) + math.atan(lean) + asin(s) end
end

-- The marker is held at an edge. Where the camera carried on would show the body all the same, or have it off the edge
-- across from there, it is turned towards the nearest one that agrees. Only the side is taken from the marker: where
-- along it the game puts it is not known.
local function KeepOut(sx, sy, high, right, part)
	local yaw = last.facing + offset
	local along = seen.ax * cos(yaw) + seen.ay * sin(yaw)
	local z = seen.az - view.pivot
	local depth = along * cos(kept) - z * sin(kept) + last.drawn
	if depth < 0.5 then return end
	local across = view.focal * (seen.ax * sin(yaw) - seen.ay * cos(yaw)) / depth / view.w
	local over = view.focal * (along * sin(kept) + z * cos(kept)) / depth / view.h
	local side = Side(sx, sy)
	local beside = across > Edge("right") or across < -Edge("left")
	local beyond = over > Edge("top") or over < -Edge("bottom")
	if side == "top" or side == "bottom" then
		if not high or beside then return end
		if side == "top" and over > Edge("top") or side == "bottom" and over < -Edge("bottom") then return end
		-- the body may be behind the camera instead, and be held at the bottom for that
		if side == "bottom" and loose then return end
		local t = (side == "top" and 1 or -1) * Edge(side) * view.h / view.focal
		local a, b = along + t * z, z - t * along
		local s = t * last.drawn / sqrt(a * a + b * b)
		if abs(s) <= 1 then kept = max(raised, min(1.5, kept + Wrap(asin(s) - atan2(b, a) - kept) * part)) end
	elseif not (right or beyond) then
		if side == "right" and across > Edge("right") or side == "left" and across < -Edge("left") then return end
		local to = YawFor((side == "right" and 1 or -1) * Edge(side) * view.w / view.focal, kept)
		if to then offset = Wrap(offset + Wrap(to - yaw) * part) end
	end
end

-- corpse: the marker is on it, so that where it cannot be solved from, the camera is carried on
local function Track(px, py, transform, facing, drawn, dt, key, guess, corpse)
	local left, right = IsMouseButtonDown("LeftButton"), IsMouseButtonDown("RightButton")
	-- pressing the right button snaps the character to the camera, which is not the camera moving
	local lead = last and not (right and not last.right) and Wrap(facing - last.facing) or 0
	if left and not right then lead = 0 end
	local solved, unclear = false, false
	local wasYaw, wasPitch = view.yaw, view.pitch
	local settling = 1 - exp(-dt / EASE)
	loose = (loose or left) and not right

	if anchor and not anchor.body and anchor.uiMap ~= transform.uiMap then anchor = nil end
	if anchor then
		local spot = anchor
		if anchor.before then
			anchor.late = anchor.late - 1
			if anchor.late <= 0 or not known then anchor.before = nil end
		end
		if anchor.wait > 0 then
			anchor.wait = anchor.wait - 1
			if not anchor.before then spot = nil end
		end
		if spot then
			local sx, sy, clamped = Marker()
			if anchor.before and sx then
				-- at the edge of the screen it says nothing of where it is; in doubt it is on the new one in good time
				spot = not clamped and last and Shown(sx, sy) or anchor.wait == 0 and anchor or nil
				if spot == anchor then
					anchor.before, anchor.wait = nil, 0
					if pull then lastPitch = nil end -- what was held is put right now, which is no tilting
				end
			end
			if not spot then sx = nil end
			if spot and not sx then unread, stateSeen = "invalid", C_Navigation.GetTargetState() end
			local rise, near, sure = 0, nil, nil
			if anchor.body and last then rise, near, sure = anchor.body.Rise(transform.continent, last.x, last.y) end
			if sx and clamped then unread = "away" elseif sx and not rise then unread = "height" end
			if sx and not clamped and last and rise then
				seen.ax, seen.ay, seen.az = spot.x - last.x, spot.y - last.y, rise
				seen.sx, seen.sy, seen.dist, seen.pivot = sx, sy, last.drawn, view.pivot
				local yaw, pitch, dist, keepYaw, keepPitch = ReadCamera(left)
				if yaw then
					solved, pull = true, dist
					known, anchor.blind = true, false
					unclear = not keepYaw
					if keepPitch then settled = pitch end
					raised = sure and min(0, pitch) or 0
					kept = sure and pitch or max(0, pitch)
					lately.tilt = pitch
					if last.right then
						offset = 0 -- held, the camera is behind the player, pushed in or not
					elseif keepYaw and not dist then
						offset = Wrap(yaw - last.facing)
					end
					local nod = lastPitch and pitch - lastPitch or 0
					lastPitch = pitch
					if abs(nod) > 0.2 then nod = 0 end
					Aim(yaw + lead, pitch + 0.75 * nod)

					local setting = zoom[1]
					-- a ghost may be a wisp, or stand otherwise than in life
					if not body and right and last.right and not pull and setting >= LEARN_ZOOM and zoom.still >= LEARN_STILL
							-- the height is not the standing one while off the ground
							and not (Navi.Air and (Navi.Air.Falling() or Navi.Air.Aloft())) then
						seen.yaw = last.facing
						local p, height = Solve(PitchAndHeight, pitch, seen.pivot, 0.3, 0.5)
						if p and height > 0 and height < 8 then
							AddReading(key, guess, transform.continent, last.x, last.y, height)
						end
					end
				end
			end
			if anchor.body and sx and last then
				local side, out = Side(sx, sy)
				if solved then
					anchor.side, anchor.out = side, out
				else
					seen.ax, seen.ay, seen.az = anchor.x - last.x, anchor.y - last.y, rise or near or 0
					if clamped then
						-- just gone over it: where it last stood is where the edge is
						if anchor.side == side and anchor.out >= INWARD then edges[side] = max(edges[side] or 0, anchor.out) end
						KeepOut(sx, sy, rise ~= nil, right or last.right, settling)
					elseif not rise and not (right or last.right) then
						local yaw = YawFor((sx - view.w / 2) / view.focal, kept)
						if yaw then offset = Wrap(yaw - last.facing) end
					end
					anchor.side = nil
				end
			end
			-- pushed in, a marker near the middle says nothing about how far: move the waypoint aside
			local blind = not anchor.body and (pull or unclear) and OffCentre(view.yaw) < OFF_CENTRE
			if solved and not blind and sx > view.w * EDGE_X and sx < view.w * (1 - EDGE_X) and sy > view.h * EDGE_Y and sy < view.h * (1 - EDGE_Y) then
				anchor.bad = 0
			elseif spot == anchor then
				anchor.bad = anchor.bad + 1
			end
		end
	end

	if not solved then
		if right then offset = 0 end
		if corpse then pull = nil end
		Aim(Wrap(facing + offset), corpse and kept or view.pitch)
		lastPitch = nil
	end
	if solved then tries, unread, loose = 0, nil, false end
	carried = corpse and not solved
	if corpse then
		local from = solved and "solved" or unread
		if source and from ~= source then
			slipYaw, slipPitch = Wrap(wasYaw + lead - view.yaw), wasPitch - view.pitch
		end
		source = from
		slipYaw, slipPitch = slipYaw * (1 - settling), slipPitch * (1 - settling)
		Aim(Wrap(view.yaw + slipYaw), view.pitch + slipPitch)
	else
		source, slipYaw, slipPitch = nil, 0, 0
	end
	view.x, view.y = px, py
	view.dist = pull and min(pull, drawn) or drawn
	last = { x = px, y = py, facing = facing, drawn = drawn, left = left, right = right,
		turned = last and Wrap(facing - last.facing) }
	return solved
end

local function NeedsMove(px, py)
	if not anchor then return true end
	local gone = sqrt((anchor.x - px) ^ 2 + (anchor.y - py) ^ 2)
	if known and view.pitch < STEEP and not anchor.before and (lately.moved or 0) > STAY then
		if pull and OffCentre(view.yaw) < NARROW then return true end
		if not anchor.beside and abs((anchor.x - px) * cos(view.yaw) + (anchor.y - py) * sin(view.yaw)) < ABREAST then return true end
	end
	return gone < anchor.nearest or gone > FARTHEST or anchor.bad > 5
end

local function Settings()
	local w, h = overlay:GetWidth(), overlay:GetHeight()
	local fov = GetCVar("cameraFov")
	fov = Usable(fov) and tonumber(fov) or 90
	if not (Usable(w) and Usable(h)) then return end
	local style = GetCVar("cameraSmoothStyle")
	local slopes = GetCVar("cameraTerrainTilt") -- the camera tilting with the ground
	swings = Usable(style) and tonumber(style) ~= 0 and not (Usable(slopes) and tonumber(slopes) == 1)
	if swings then
		local limit = GetCVar("cameraPitchSmoothMax")
		limit = Usable(limit) and tonumber(limit)
		if not (limit and limit > 0 and limit < 90) then limit = FOLLOWED end
		-- it comes to rest right at the limit; style 1 only turns the camera; steeper than STEEP it cannot be read so
		holds = tonumber(style) == 1 and STEEP or min(STEEP, rad(limit + 0.5))
	end
	view.w, view.h = w, h
	view.focal = h * 0.98156 * tan(rad(27)) / tan(rad(fov * 0.3))
	return true
end

function Camera.Update(dt)
	if not started then return false end
	unread, carried = "unsolved", false
	clock = clock + dt
	lately.moved = lately.moved and lately.moved + dt
	local px, py, transform = Position()
	local facing, setting = GetPlayerFacing(), GetCameraZoom()
	local key, guess, wide = HeightKey()
	if not (px and Usable(facing) and Usable(setting) and key and Settings()) then
		Forget()
		Camera.status = "nowhere"
		return false
	end
	view.pivot, view.wide = Height(key, guess), wide
	local drawn = DrawnZoom(setting, dt)
	local owned = Own()
	-- where the marker is on neither, there is none to read
	local corpse = body ~= nil and Usable(kindSeen) and kindSeen == Enum.SuperTrackingType.Corpse
	unread = (ownedSince or corpse) and "unsolved" or "nomarker"
	if onBody and not anchor and body.map == transform.continent then
		anchor = { x = body.x, y = body.y, body = body, wait = SETTLE, bad = 0 }
	end
	local solved = Track(px, py, transform, facing, drawn, dt, key, guess, corpse)
	lately.read, lately.zoom, lately.facing = solved, drawn, facing
	if owned and NeedsMove(px, py) then
		-- a waypoint given up without ever being read: look somewhere else
		if anchor and anchor.blind and anchor.bad > 5 then
			tries = tries + 1
			view.pitch = TILTS[tries % #TILTS + 1]
		end
		-- 0, then 70 degrees left, right, 140 left, right and so on
		local turn = math.floor(tries / #TILTS)
		Plant(px, py, transform, view.yaw + math.ceil(turn / 2) * (turn % 2 == 1 and SEARCH or -SEARCH))
		if anchor then anchor.blind = not known end
	end

	sinceSolve = solved and 0 or sinceSolve + dt
	local fresh = sinceSolve <= GRACE + 1e-6
	if not fresh and corpse then
		known = false -- looked for anew, while the last one is carried on
	elseif not fresh and known then
		-- search again, starting along the way we face
		StartOver()
		anchor = nil
	end
	local usable = corpse or known and fresh and not unreadable
	Camera.status = corpse and "ok" or (blocked or unreadable) and "blocked" or not fresh and "lost" or "ok"
	return usable
end

---------------------------------------------------------------- start and stop
local hooked = false

-- a quest out of the log is not to be tracked again
local quests = CreateFrame("Frame")
quests:SetScript("OnEvent", function(_, _, quest)
	if Usable(quest) then Camera.DropFocus(quest) end
end)

local function HideMarker()
	if hooked or not (SuperTrackedFrame and SuperTrackedFrame.UpdateAlpha) then return end
	hooked = true
	hooksecurefunc(SuperTrackedFrame, "UpdateAlpha", function(marker)
		if started and not onBody then marker:SetAlpha(0) end
	end)
end

function Camera.Start()
	if started then return end
	started = true
	HideMarker()
	held, ours, lastSeen, picked = { tracked = false }, nil, {}, nil
	quests:RegisterEvent("QUEST_TURNED_IN")
	quests:RegisterEvent("QUEST_REMOVED")
	Note()
	retakenAt, ownedSince, blocked, unreadable = nil, nil, false, false
	unread, kindSeen, stateSeen = nil, nil, nil
	body, onBody, owed = nil, false, false
	Forget()
	Camera.status = "ok"
	overlay:Show()
end

function Camera.Stop()
	if not started then return end
	-- with no pin of ours nothing was changed; an unreadable one may not be ours to overwrite
	local ok, problem = true, nil
	if ours or owed then
		local noted, whose = pcall(Note)
		ok, problem = pcall(Restore, ours ~= nil and not (noted and whose == "unreadable"))
	end
	quests:UnregisterAllEvents()
	started, held, ours, blocked = false, nil, nil, false
	body, onBody, owed = nil, false, false
	Forget()
	Camera.status = "ok"
	overlay:Hide()
	if not ok then error(problem, 0) end
end

local function SavedTilt()
	local tilt = GetCVar("cameraSavedPitch")
	tilt = Usable(tilt) and tonumber(tilt)
	return tilt and tilt >= 0 and tilt <= TILTED and rad(tilt) or 0.35
end

-- The player is a ghost and their body lies there, or nil when that is over. Called after Start.
function Camera.Corpse(spot)
	if not started or spot == body then return end
	body = spot
	-- a tilt that looks up was read by the body before: not carried to another
	if body and body ~= own then own, raised, kept = body, 0, kept and max(0, kept) or SavedTilt() end
	if onBody then onBody, anchor = false, nil end
end

-- what the camera is read from: "waypoint", "corpse", or nothing yet
function Camera.Marker()
	return onBody and "corpse" or ours and "waypoint" or nil
end

local function Told(value)
	if value == nil then return "none" end
	return Usable(value) and value or "withheld"
end

-- Why the newest frame gave no camera: "nomarker", "invalid", "away", "height" or "unsolved", nil where it gave one;
-- then the game's last words on what its marker is on, and on how that stood when it was last placed nowhere; and whether
-- the last camera is carried on instead.
function Camera.Unread() return unread, Told(kindSeen), stateSeen ~= nil and Told(stateSeen) or nil, carried end

-- what was saved, less anything damaged
local function Whole(saved)
	if type(saved) ~= "table" then return end
	local function Number(key) return type(saved[key]) == "number" and saved[key] or nil end
	local whole = { map = Number("map"), x = Number("x"), y = Number("y"), z = Number("z"), tracked = saved.tracked == true,
		quest = Number("quest"), pinMap = Number("pinMap"), pinX = Number("pinX"), pinY = Number("pinY"), newest = saved.newest,
		mapPin = Number("mapPin"), mapPinID = Number("mapPinID"), content = Number("content"),
		contentID = Number("contentID"), vignette = type(saved.vignette) == "string" and saved.vignette or nil }
	if not (whole.x and whole.y) then whole.map = nil end
	if not (whole.pinX and whole.pinY) then whole.pinMap = nil end
	if not whole.mapPinID then whole.mapPin = nil end
	if not whole.contentID then whole.content = nil end
	return whole
end

local function TracksNothing()
	if Quest() ~= 0 then return false end
	for _, other in ipairs(OTHERS) do
		local known, value = Read(other)
		if known and value then return false end
	end
	return true
end

-- At login: the player's saved waypoint comes back, and a pin of ours goes, unless the player has since set their own.
function Camera.Restore(saved)
	if started then return end
	saved = Whole(saved)
	local exists = C_Map.HasUserWaypoint()
	if not Usable(exists) then return end
	if exists then
		local uiMap, x, y = PlainPoint(C_Map.GetUserWaypoint())
		if not uiMap then return end
		local pin = saved and saved.pinMap and { uiMap = saved.pinMap, x = saved.pinX, y = saved.pinY }
		if not (Marked(x, y) or pin and Matches(pin, uiMap, x, y)) then
			-- the player's own: only what else was let go for them is still to come back
			if saved and TracksNothing() then
				held = saved
				Restore(false)
				held = nil
			end
			return
		end
	elseif not saved then
		return
	end
	held = saved or { tracked = false }
	Restore(true)
	held = nil
end

function Camera.Saved()
	if not held then return end
	return { map = held.map, x = held.x, y = held.y, z = held.z, tracked = held.tracked, quest = held.quest,
		mapPin = held.mapPin, mapPinID = held.mapPinID, content = held.content, contentID = held.contentID,
		vignette = held.vignette, newest = held.newest,
		pinMap = ours and ours.uiMap, pinX = ours and ours.x, pinY = ours and ours.y }
end

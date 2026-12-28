-- The game gives addons no camera. We place its waypoint at a known spot, read where the marker lands on
-- screen, and solve the camera from that, once a frame.
-- The method and the marker and zoom timing figures come from Drawcraft's published write-up (MIT).
local _, Navi = ...

local sin, cos, tan, rad, exp, abs, max, min, sqrt, pi =
	math.sin, math.cos, math.tan, math.rad, math.exp, math.abs, math.max, math.min, math.sqrt, math.pi
local atan2 = math.atan2

local AHEAD, SIDE = 20, rad(20) -- where the waypoint goes: yards out, and off straight ahead
local NEAREST, FARTHEST = 12, 32
local EDGE_X, EDGE_Y = 0.12, 0.08
local SETTLE = 3 -- frames before the marker shows a newly placed waypoint
local GRACE = 0.25 -- seconds the last camera stays good without a solve
local RETRY, HELD = 1, 2 -- seconds between retakes of the waypoint, and of peace before "blocked" clears
local ZOOM_EASE = 0.110
local PULLED = rad(1) -- yaw disagreement that means the camera has been pushed in
local RELEASED = 0.3 -- yards short of the zoom at which it is out again
local OFF_CENTRE = 2 -- yards to the side the waypoint must be for its marker to show the distance
local CHECK = 0.5 -- seconds between tests of a pull-in from the other side
local DIFFERS = 1.5 -- yards apart the two sides may put the camera

-- Height the camera turns about, in yards above the feet. Gnome and Night Elf are measured, others guessed.
local PIVOT = { Gnome = 0.99, NightElf = 2.26, Dwarf = 1.35, Human = 1.8, Orc = 1.9, Scourge = 1.7, Troll = 2.1, Tauren = 2.3 }
local MOUNTED = 1.17

local LEARN_ZOOM, LEARN_STILL = 5, 1
local READINGS, MIDDLE = 100, 0.5 -- readings per sample, and how far their middle half may spread
local PLACE_SIZE, APART = 15, 30
local AGREE, PLAUSIBLE = 0.25, 0.8
local KEPT = 6
local SEARCH = rad(70) -- how far round to try next when the waypoint cannot be seen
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
local view = { yaw = 0, pitch = 0.35, dist = 10, pivot = 1.8, focal = 1, w = 1, h = 1, x = 0, y = 0 }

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

---------------------------------------------------------------- solving
-- one marker reading: the waypoint relative to the player, where it was drawn, and what is taken as known
local seen = { ax = 0, ay = 0, sx = 0, sy = 0, yaw = 0, dist = 0, pivot = 0 }

local function Miss(yaw, pitch, dist, pivot)
	local cy, sy, cp, sp = cos(yaw), sin(yaw), cos(pitch), sin(pitch)
	local x, y = seen.ax, seen.ay
	local right = x * sy - y * cy
	local up = x * sp * cy + y * sp * sy - pivot * cp
	local depth = x * cp * cy + y * cp * sy + pivot * sp + dist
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
	return race .. ":" .. stance, (PIVOT[race] or 1.8) + (mounted and MOUNTED or 0)
end

local function Height(key, guess)
	local learned = NaviDB and NaviDB.height and NaviDB.height[key]
	return learned or guess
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
				NaviDB.height = NaviDB.height or {}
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
local seenQuest
local clock, retakenAt, ownedSince = 0, nil, nil
local blocked, unreadable = false, false
local placed, newest = {}, 0 -- our recent pins, in map terms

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

local function Leading()
	if not C_SuperTrack.GetHighestPrioritySuperTrackingType then return true end
	local kind = C_SuperTrack.GetHighestPrioritySuperTrackingType()
	return not Usable(kind) or kind == Enum.SuperTrackingType.UserWaypoint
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

-- note anything the player or another addon has tracked since; says whose the waypoint is now
local function Note()
	local quest = Quest()
	if quest and quest ~= seenQuest then
		held.quest, seenQuest = quest, quest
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
	if PlacedByUs(uiMap, x, y) then return "stale" end
	held.map, held.x, held.y, held.z, held.tracked = uiMap, x, y, z, Tracked()
	return "theirs"
end

local function Plant(px, py, transform, yaw, first)
	if not C_Map.CanSetUserWaypointOnMap(transform.uiMap) then return end
	for turn = 1, -1, -2 do
		local side = turn * first
		local x = px + AHEAD * cos(yaw + side * SIDE)
		local y = py + AHEAD * sin(yaw + side * SIDE)
		local mx, my = transform.Map(x, y)
		if mx > 0 and mx < 1 and my > 0 and my < 1 then
			C_Map.SetUserWaypoint(UiMapPoint.CreateFromCoordinates(transform.uiMap, mx, my))
			C_SuperTrack.SetSuperTrackedUserWaypoint(true)
			if not Leading() then C_SuperTrack.SetSuperTrackedQuestID(0) end
			ours = { uiMap = transform.uiMap, x = mx, y = my }
			newest = newest % REMEMBERED + 1
			placed[newest] = ours
			seenQuest = Quest() or seenQuest
			anchor = { x = x, y = y, uiMap = transform.uiMap, side = side, wait = SETTLE, bad = 0 }
			return
		end
	end
end

local function Restore(waypoint)
	if waypoint then
		if held.map then
			C_Map.SetUserWaypoint(UiMapPoint.CreateFromCoordinates(held.map, held.x, held.y, held.z))
		else
			C_Map.ClearUserWaypoint()
		end
		C_SuperTrack.SetSuperTrackedUserWaypoint(held.map and held.tracked or false)
	end
	if held.quest and held.quest ~= 0 then C_SuperTrack.SetSuperTrackedQuestID(held.quest) end
end

-- true when the waypoint is ours to read or to move; false while it must be left alone
local function Own()
	local state = Note()
	unreadable = state == "unreadable"
	if unreadable then
		anchor, ownedSince = nil, nil
		return false
	end
	if not ours then return true end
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
local known, sinceSolve = false, 0
local search = 0 -- added to the yaw we plant along while the camera is not known
local pulledFor, proof = 0, nil -- how long pulled in, and the reading the other side has to agree with

local function StartOver()
	offset, pull, lastPitch, known = 0, nil, nil, false
	pulledFor, proof = 0, nil
end

local function Forget()
	StartOver()
	anchor, last, gathering = nil, nil, nil
	sinceSolve, search = 0, 0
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

-- Solve the camera of the previous frame from its marker. Returns yaw, pitch and, if pushed in, distance.
local function ReadCamera(left)
	local expected = last.facing + (last.right and 0 or offset)
	local yaw, pitch = SolveAngles(view.yaw, view.pitch)
	if not yaw then yaw, pitch = SolveAngles(expected, 0.35) end
	-- the waypoint is within sight of the camera, so its bearing is a fair place to start from
	local bearing = atan2(seen.ay, seen.ax)
	if not yaw then yaw, pitch = SolveAngles(bearing - SIDE, 0.35) end
	if not yaw then yaw, pitch = SolveAngles(bearing + SIDE, 0.35) end
	-- Only the left button turns the camera on its own often enough to matter here
	if not known or left or last.left then return yaw, pitch end
	if not pull and yaw then
		if abs(Wrap(yaw - expected)) <= PULLED then return yaw, pitch end
		-- turning back towards the player's back is the game's camera follow, not a wall
		if abs(Wrap(yaw - last.facing)) < abs(Wrap(expected - last.facing)) then return yaw, pitch end
	end
	-- Something in the way pushes the camera in without changing the zoom setting: the yaw then comes out
	-- wrong. Believe that only if the yaw we expect explains the marker with a clearly shorter distance.
	seen.yaw, seen.held = expected, pull or seen.dist
	local miss = OffCentre(expected) < OFF_CENTRE and PitchAtDistance or PitchAndDistance
	local p, dist = Solve(miss, view.pitch, seen.held, 0.3, 3)
	-- A wall puts the camera at the same distance whichever side the waypoint is. A camera that only turned does
	-- not, and then the direct solve was right.
	if dist and yaw and proof and anchor.side ~= proof.side and abs(dist - proof.dist) > DIFFERS then
		return yaw, pitch
	end
	if p and dist >= 0 and dist < seen.dist - RELEASED and Believable(p, dist, seen.pivot) then
		return Wrap(expected), p, dist
	end
	return yaw, pitch
end

local function Track(px, py, transform, facing, drawn, dt, key, guess)
	local left, right = IsMouseButtonDown("LeftButton"), IsMouseButtonDown("RightButton")
	-- pressing the right button snaps the character to the camera, which is not the camera moving
	local lead = last and not (right and not last.right) and Wrap(facing - last.facing) or 0
	if left and not right then lead = 0 end
	local solved = false

	if anchor and anchor.uiMap ~= transform.uiMap then anchor = nil end
	if anchor then
		if anchor.wait > 0 then
			anchor.wait = anchor.wait - 1
		else
			local sx, sy, clamped = Marker()
			if sx and not clamped and last then
				seen.ax, seen.ay = anchor.x - last.x, anchor.y - last.y
				seen.sx, seen.sy, seen.dist, seen.pivot = sx, sy, last.drawn, view.pivot
				local yaw, pitch, dist = ReadCamera(left)
				if yaw then
					solved, pull = true, dist
					if not dist or (proof and anchor.side ~= proof.side) then proof = nil end
					if not dist then pulledFor = 0 end
					known, anchor.blind = true, false
					offset = Wrap(yaw - last.facing)
					local nod = lastPitch and pitch - lastPitch or 0
					lastPitch = pitch
					if abs(nod) > 0.2 then nod = 0 end
					Aim(yaw + lead, pitch + 0.75 * nod)

					local setting = zoom[1]
					if right and last.right and not pull and setting >= LEARN_ZOOM and zoom.still >= LEARN_STILL then
						seen.yaw = last.facing
						local p, height = Solve(PitchAndHeight, pitch, seen.pivot, 0.3, 0.5)
						if p and height > 0 and height < 8 then
							AddReading(key, guess, transform.continent, last.x, last.y, height)
						end
					end
				end
			end
			-- pushed in, a marker near the middle says nothing about how far: move the waypoint aside
			local blind = pull and OffCentre(view.yaw) < OFF_CENTRE
			if solved and not blind and sx > view.w * EDGE_X and sx < view.w * (1 - EDGE_X) and sy > view.h * EDGE_Y and sy < view.h * (1 - EDGE_Y) then
				anchor.bad = 0
			else
				anchor.bad = anchor.bad + 1
			end
		end
	end

	if not solved then
		if right then offset = 0 end
		Aim(Wrap(facing + offset), view.pitch)
		lastPitch = nil
	end
	if solved then search = 0 end
	if solved and pull then pulledFor = pulledFor + dt end
	view.x, view.y = px, py
	view.dist = pull and min(pull, drawn) or drawn
	last = { x = px, y = py, facing = facing, drawn = drawn, left = left, right = right }
	return solved
end

local function NeedsMove(px, py)
	if not anchor then return true end
	local gone = sqrt((anchor.x - px) ^ 2 + (anchor.y - py) ^ 2)
	return gone < NEAREST or gone > FARTHEST or anchor.bad > 5
end

local function Settings()
	local w, h = overlay:GetWidth(), overlay:GetHeight()
	local fov = GetCVar("cameraFov")
	fov = Usable(fov) and tonumber(fov) or 90
	if not (Usable(w) and Usable(h)) then return end
	view.w, view.h = w, h
	view.focal = h * 0.98156 * tan(rad(27)) / tan(rad(fov * 0.3))
	return true
end

function Camera.Update(dt)
	if not started then return false end
	clock = clock + dt
	local px, py, transform = Position()
	local facing, setting = GetPlayerFacing(), GetCameraZoom()
	local key, guess = HeightKey()
	if not (px and Usable(facing) and Usable(setting) and key and Settings()) then
		Forget()
		Camera.status = "nowhere"
		return false
	end
	view.pivot = Height(key, guess)
	local drawn = DrawnZoom(setting, dt)
	local owned = Own()
	local solved = Track(px, py, transform, facing, drawn, dt, key, guess)
	local check = anchor and pull and not proof and pulledFor >= CHECK
	if owned and (check or NeedsMove(px, py)) then
		-- a waypoint given up without ever being read: look somewhere else
		if anchor and anchor.blind and anchor.bad > 5 then search = search + SEARCH end
		local side = 1
		if check then
			side, pulledFor, proof = -anchor.side, 0, { side = anchor.side, dist = pull }
		end
		Plant(px, py, transform, view.yaw + search, side)
		if anchor then anchor.blind = not known end
	end

	sinceSolve = solved and 0 or sinceSolve + dt
	local fresh = sinceSolve <= GRACE + 1e-6
	if not fresh and known then
		-- search again, starting along the way we face
		StartOver()
		anchor = nil
	end
	local usable = known and fresh and not unreadable
	Camera.status = (blocked or unreadable) and "blocked" or not fresh and "lost" or "ok"
	return usable
end

---------------------------------------------------------------- start and stop
local hooked = false

local function HideMarker()
	if hooked or not (SuperTrackedFrame and SuperTrackedFrame.UpdateAlpha) then return end
	hooked = true
	hooksecurefunc(SuperTrackedFrame, "UpdateAlpha", function(marker)
		if started then marker:SetAlpha(0) end
	end)
end

function Camera.Start()
	if started then return end
	started = true
	HideMarker()
	held, ours, seenQuest = { tracked = false }, nil, nil
	Note()
	retakenAt, ownedSince, blocked, unreadable = nil, nil, false, false
	Forget()
	Camera.status = "ok"
	overlay:Show()
end

function Camera.Stop()
	if not started then return end
	-- with no pin of ours nothing was changed; an unreadable one may not be ours to overwrite
	if ours then Restore(Note() ~= "unreadable") end
	started, held, ours, blocked = false, nil, nil, false
	Forget()
	Camera.status = "ok"
	overlay:Hide()
end

function Camera.Saved()
	if not held then return end
	return { map = held.map, x = held.x, y = held.y, z = held.z, tracked = held.tracked, quest = held.quest }
end

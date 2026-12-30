-- The route on the minimap: the walk ahead as a line, a dot where it ends and one at the next stop. Drawn on a frame
-- of our own over the minimap, so the game's blips and arrow cannot be drawn above it; a gap is left for the arrow.
-- Also what covers the camera's pin, which the game draws there and gives no say over.
local _, Navi = ...

local Engine, Trip, Camera, Line = Navi.Engine, Navi.Trip, Navi.Camera, Navi.Line
local Usable = Engine.Usable

local abs, max, min, sqrt, sin, cos = math.abs, math.max, math.min, math.sqrt, math.sin, math.cos

-- in the minimap's units
local THICK, EDGE = 2.5, 4.5 -- the line, and the dark edge under it
local DOT, RIM = 6, 9
local ARROW = 7 -- radius left clear round the player's arrow
-- Across the cover. The game's pin is a diamond whose corners are 9.6 from its middle in an icon 32 across; the cover is
-- solid to 31/64 of its own width. Should the game draw its icons smaller, this can be made less by as much.
local COVER = 21
local COVER_EDGE = 2 -- of the dot, dark like the line's
local EVERY = 1 / 30 -- seconds between redraws at most
local CIRCLE = "Interface\\CharacterFrame\\TempPortraitAlphaMask"
local FAIRY = "Interface\\AddOns\\Navi\\Media\\FairyPin"
local DISC = "Interface\\AddOns\\Navi\\Media\\Disc"
local DRAWN = { walking = true, waiting = true, planning = true }

local Small = {}
Navi.Minimap = Small

local frame = CreateFrame("Frame", nil, Minimap)
frame:SetAllPoints(Minimap)
frame:SetFrameLevel(Minimap:GetFrameLevel() + 1) -- under other addons' pins and buttons
Small.frame = frame

local edges, cores, used, shown = {}, {}, 0, 0
local since = 0
-- yards along the path to each of its points, as the ground line counts them, and the last point of each one's
-- unbroken run on a continent
local measured, along, ends = nil, {}, {}
-- what the drawing was made from
local drawn = {}
-- this drawing: the player, the turn, pixels a yard, and the half size of the face and whether it is square
local px, py, turnCos, turnSin, halfW, halfH, square
local scale = { x = 1, y = 1 }

local function Dot()
	local dot = {
		rim = frame:CreateTexture(nil, "OVERLAY", nil, 1),
		middle = frame:CreateTexture(nil, "OVERLAY", nil, 2),
	}
	for texture, size in pairs({ [dot.rim] = RIM, [dot.middle] = DOT }) do
		texture:SetTexture(CIRCLE)
		texture:SetSize(size, size)
		texture:Hide()
	end
	dot.rim:SetVertexColor(1, 1, 1, 1)
	return dot
end
local goalDot, stopDot = Dot(), Dot()
Small.goal, Small.stop = goalDot, stopDot

local cover = {
	fairy = frame:CreateTexture(nil, "OVERLAY", nil, 3),
	rim = frame:CreateTexture(nil, "OVERLAY", nil, 3),
	middle = frame:CreateTexture(nil, "OVERLAY", nil, 4),
}
Small.cover = cover
for name, texture in pairs(cover) do
	texture:SetTexture(name == "fairy" and FAIRY or DISC)
	texture:Hide()
end
cover.rim:SetVertexColor(0, 0, 0, 1)

local function SizeCover(k)
	cover.fairy:SetSize(COVER * k, COVER * k)
	cover.rim:SetSize(COVER * k, COVER * k)
	cover.middle:SetSize((COVER - 2 * COVER_EDGE) * k, (COVER - 2 * COVER_EDGE) * k)
end
SizeCover(1)
-- the player's icon scale in Edit Mode, which is set at login and can't be asked for
hooksecurefunc(Minimap, "SetIconScale", function(_, k)
	if Usable(k) and type(k) == "number" and k > 0 then SizeCover(k) end
end)

local function HideDot(dot)
	dot.rim:Hide()
	dot.middle:Hide()
end

local function HideLines(first)
	for i = first, shown do
		edges[i]:Hide()
		cores[i]:Hide()
	end
	shown = first - 1
end

local function Clear()
	HideLines(1)
	HideDot(goalDot)
	HideDot(stopDot)
	drawn.path, drawn.x = nil, nil
end

local function Stroke(pool, layer, x1, y1, x2, y2, thick, r, g, b, a)
	local line = pool[used]
	if not line then
		line = frame:CreateLine(nil, layer)
		pool[used] = line
	end
	line:SetThickness(thick)
	line:SetColorTexture(r, g, b, a)
	line:SetStartPoint("CENTER", frame, x1, y1)
	line:SetEndPoint("CENTER", frame, x2, y2)
	line:Show()
end

local function Piece(x1, y1, x2, y2)
	used = used + 1
	local blue = Line.BLUE
	Stroke(edges, "BACKGROUND", x1, y1, x2, y2, EDGE, 0, 0, 0, 0.6)
	Stroke(cores, "ARTWORK", x1, y1, x2, y2, THICK, blue[1], blue[2], blue[3], 1)
end

-- where a segment is within the circle of this radius about the centre, as fractions of the way along it
local function Within(x, y, dx, dy, radius)
	local a, b = dx * dx + dy * dy, x * dx + y * dy
	local root = b * b - a * (x * x + y * y - radius * radius)
	if a <= 0 or root <= 0 then return end
	root = sqrt(root)
	return (-b - root) / a, (-b + root) / a
end

-- the part of a segment on the face, less what would cover the arrow
local function Segment(x1, y1, x2, y2)
	local dx, dy = x2 - x1, y2 - y1
	local from, to = 0, 1
	local w, h = halfW - EDGE / 2, halfH - EDGE / 2
	if square then
		if dx ~= 0 then
			local a, b = (-w - x1) / dx, (w - x1) / dx
			from, to = max(from, min(a, b)), min(to, max(a, b))
		elseif abs(x1) > w then
			return
		end
		if dy ~= 0 then
			local a, b = (-h - y1) / dy, (h - y1) / dy
			from, to = max(from, min(a, b)), min(to, max(a, b))
		elseif abs(y1) > h then
			return
		end
	else
		-- an oval, should an addon stretch the minimap
		local a, b = Within(x1 / w, y1 / h, dx / w, dy / h, 1)
		if not a then return end
		from, to = max(from, a), min(to, b)
	end
	if to - from <= 1e-6 then return end
	local a, b = Within(x1, y1, dx, dy, ARROW)
	if not a or b <= from or a >= to then
		return Piece(x1 + dx * from, y1 + dy * from, x1 + dx * to, y1 + dy * to)
	end
	if a - from > 1e-6 then Piece(x1 + dx * from, y1 + dy * from, x1 + dx * a, y1 + dy * a) end
	if to - b > 1e-6 then Piece(x1 + dx * b, y1 + dy * b, x1 + dx * to, y1 + dy * to) end
end

-- a world point from the centre of the minimap: right and up
local function Place(x, y)
	local north, west = x - px, y - py
	return (north * turnSin - west * turnCos) * scale.x, (north * turnCos + west * turnSin) * scale.y
end

local function Measure(path)
	measured = path
	local length = 0
	for i, p in ipairs(path) do
		local q = path[i - 1]
		if q and q.map == p.map then length = length + sqrt((p.x - q.x) ^ 2 + (p.y - q.y) ^ 2) end
		along[i] = length
	end
	for i = #path, 1, -1 do
		local q = path[i + 1]
		ends[i] = q and q.map == path[i].map and ends[i + 1] or i
	end
end

-- The next segment (by its far point) that may be in view after one ending `far` yards out of reach: the walk cannot
-- get back within it in fewer yards.
local function Onward(i, far)
	local low, high, limit = i + 1, ends[i] + 1, along[i] + far
	while low < high do
		local middle = math.floor((low + high) / 2)
		if along[middle] < limit then low = middle + 1 else high = middle end
	end
	return low
end

-- yards along the path to its place nearest the player, for the moments a new path is not yet the ground line's
local function NearestPlace(path, map)
	local at, least = 0, math.huge
	for i = 2, #path do
		local p, q = path[i - 1], path[i]
		if p.map == map and q.map == map then
			local dx, dy = q.x - p.x, q.y - p.y
			local span = dx * dx + dy * dy
			local t = span > 0 and max(0, min(1, ((px - p.x) * dx + (py - p.y) * dy) / span)) or 0
			local off = (p.x + t * dx - px) ^ 2 + (p.y + t * dy - py) ^ 2
			if off < least then at, least = along[i - 1] + t * (along[i] - along[i - 1]), off end
		end
	end
	return at
end

-- the walk from `at` yards along it, the first piece starting at the player
local function Walk(path, map, at, reach)
	local started = false
	local xLow, xHigh, yLow, yHigh = px - reach, px + reach, py - reach, py + reach
	local i = 2
	while i <= #path do
		local p, q = path[i - 1], path[i]
		local after = i + 1
		if p.map == map and q.map == map and along[i] > at then
			local x, y = p.x, p.y
			if along[i - 1] < at then
				local t = (at - along[i - 1]) / (along[i] - along[i - 1])
				x, y = x + (q.x - x) * t, y + (q.y - y) * t
			end
			if not started then
				started = true
				Segment(0, 0, Place(x, y))
			end
			if not (x > xHigh and q.x > xHigh or x < xLow and q.x < xLow or y > yHigh and q.y > yHigh
				or y < yLow and q.y < yLow) then
				local x1, y1 = Place(x, y)
				Segment(x1, y1, Place(q.x, q.y))
			end
			local far = max(abs(q.x - px), abs(q.y - py)) - reach
			if far > 0 then after = Onward(i, far) end
		end
		i = after
	end
end

-- whether a place is on the face and at least pad from its edge
local function Inside(right, up, pad)
	local w, h = halfW - pad, halfH - pad
	if square then return abs(right) <= w and abs(up) <= h end
	return (right / w) ^ 2 + (up / h) ^ 2 <= 1
end

local function Mark(dot, map, on, x, y)
	if on == map then
		local right, up = Place(x, y)
		if Inside(right, up, RIM / 2) then
			local blue = Line.BLUE
			dot.middle:SetVertexColor(blue[1], blue[2], blue[3], 1)
			dot.rim:SetPoint("CENTER", frame, "CENTER", right, up)
			dot.middle:SetPoint("CENTER", frame, "CENTER", right, up)
			dot.rim:Show()
			dot.middle:Show()
			return
		end
	end
	HideDot(dot)
end

-- the dock, flight master or the like that the walk is leading to
local function Stop()
	local plan, index = Trip.Plan()
	local leg, walk = plan and plan.legs[index], nil
	if leg and leg.mode == "walk" then
		walk, leg = leg, plan.legs[index + 1]
	elseif leg then
		walk = plan.legs[index - 1]
	end
	if leg and leg.mode ~= "walk" and leg.mode ~= "teleport" then
		return Engine.WaitingSpot(leg, walk and walk.mode == "walk" and walk or nil)
	end
end

-- Takes in what the minimap shows now, for Place and Inside. Returns the player's continent and place, the turn, the
-- view's radius, the face's size and whether it is square; nothing while any of it is withheld.
local function Look()
	local map, x, y = Camera.Player()
	local radius, width, height = C_Minimap.GetViewRadius(), Minimap:GetWidth(), Minimap:GetHeight()
	local facing = 0
	if GetCVar("rotateMinimap") == "1" then facing = GetPlayerFacing() end
	if not (x and Usable(map) and Usable(radius) and Usable(width) and Usable(height) and Usable(facing))
		or radius <= 0 or width <= 2 * RIM or height <= 2 * RIM then
		return
	end
	px, py, turnCos, turnSin = x, y, cos(facing), sin(facing)
	square = GetMinimapShape and GetMinimapShape() == "SQUARE" or false
	halfW, halfH = width / 2, height / 2
	scale.x, scale.y = halfW / radius, halfH / radius
	return map, x, y, facing, radius, width, height, square
end

local function Draw()
	local s = Trip.Snapshot()
	if not DRAWN[s.state] then return Clear() end
	local map, x, y, facing, radius, width, height, shape = Look()
	if not map then return Clear() end
	if s.path and s.path ~= measured then Measure(s.path) end
	local at = s.path and (Line.At(x, y, GetTime(), s.revision) or NearestPlace(s.path, map)) or 0
	local goal, stop = s.goal, s.state ~= "planning" and Stop() or nil
	local stopMap, stopX, stopY = stop and stop.map, stop and stop.x, stop and stop.y
	local blue = Line.BLUE
	local r, g, b = blue[1], blue[2], blue[3]
	if x == drawn.x and y == drawn.y and map == drawn.map and facing == drawn.facing and radius == drawn.radius
		and width == drawn.width and height == drawn.height and shape == drawn.shape and at == drawn.at
		and s.path == drawn.path and goal == drawn.goal and stopMap == drawn.stopMap and stopX == drawn.stopX
		and stopY == drawn.stopY and r == drawn.r and g == drawn.g and b == drawn.b then
		return
	end
	drawn.x, drawn.y, drawn.map, drawn.facing, drawn.radius = x, y, map, facing, radius
	drawn.width, drawn.height, drawn.shape, drawn.at = width, height, shape, at
	drawn.path, drawn.goal, drawn.stopMap, drawn.stopX, drawn.stopY = s.path, goal, stopMap, stopX, stopY
	drawn.r, drawn.g, drawn.b = r, g, b

	used = 0
	if s.path then
		-- a square face shows further into its corners than the view's radius
		Walk(s.path, map, at, radius * 1.5)
	end
	HideLines(used + 1)
	shown = used
	Mark(goalDot, map, goal.map, goal.x, goal.y)
	Mark(stopDot, map, stopMap, stopX, stopY)
end

function Small.Uncover()
	for _, texture in pairs(cover) do texture:Hide() end
end

local spot = {} -- the pin covered last, and where it is in the world

-- Lays the cover over the camera's pin, or takes it away where there is none on the face. To be called in every frame
-- once the camera is done: the pin hops, and would show.
function Small.Cover()
	local uiMap, x, y = Camera.Pin()
	local map = uiMap and Look()
	if not map then return Small.Uncover() end
	if not spot.map or uiMap ~= spot.uiMap or x ~= spot.mx or y ~= spot.my then
		spot.map = nil
		spot.map, spot.x, spot.y = Engine.MapPoint(uiMap, x, y)
		spot.uiMap, spot.mx, spot.my = uiMap, x, y
	end
	if spot.map ~= map then return Small.Uncover() end
	local right, up = Place(spot.x, spot.y)
	if not Inside(right, up, 0) then return Small.Uncover() end
	local dot, blue = Navi.Settings.Get("minimapPin") == "dot", Line.BLUE
	cover.middle:SetVertexColor(blue[1], blue[2], blue[3], 1)
	for name, texture in pairs(cover) do
		texture:SetPoint("CENTER", frame, "CENTER", right, up)
		texture:SetShown((name ~= "fairy") == dot)
	end
end

local broken -- the goal of a trip whose drawing here went wrong

-- only the minimap's route is given up, until the next trip
local function GiveUp(problem)
	Navi.Record("minimap: " .. tostring(problem))
	broken = Trip.Snapshot().goal
	frame:SetScript("OnUpdate", nil)
	-- whatever the failed drawing had got as far as showing
	for _, pool in ipairs({ edges, cores }) do
		for _, line in ipairs(pool) do line:Hide() end
	end
	shown = 0
	HideDot(goalDot)
	HideDot(stopDot)
	drawn.path, drawn.x = nil, nil
end

local function OnUpdate(_, elapsed)
	since = since + elapsed
	if since < EVERY - 1e-6 then return end
	since = 0
	local ok, problem = pcall(Draw)
	if not ok then GiveUp(problem) end
end

-- takes the drawing up or down with the trip and the player's switch
function Small.Refresh()
	local s = Trip.Snapshot()
	if Navi.Settings.Get("minimap") and DRAWN[s.state] and s.goal ~= broken then
		since = EVERY -- drawn on the next frame
		frame:SetScript("OnUpdate", OnUpdate)
	else
		frame:SetScript("OnUpdate", nil)
		Clear()
	end
end

Trip.OnChange(Small.Refresh)

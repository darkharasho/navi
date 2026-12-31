-- The moving picture at the top of the settings: a character strolling along a winding road, a little off the way, and the
-- line in front of them as the settings have it. The sums are Sweep.lua's on flat, open ground, with no wall to mind.
local _, Navi = ...

local abs, max, min, sqrt, floor, ceil, sin, cos = math.abs, math.max, math.min, math.sqrt, math.floor, math.ceil, math.sin, math.cos

local Preview = {}
Navi.Preview = Preview

-- one round of the road, yards onward and to the left; the next begins at its end
local ROAD = { { 0, 0 }, { 14, 0 }, { 21, 8 }, { 35, 8 }, { 40, 1 }, { 47, 1 }, { 54, -8 }, { 70, -8 }, { 79, 0 }, { 90, 0 } }
local ROUND = 90
local PACE = 5 -- yards a second
local ASIDE, SWAY = 2.6, 26 -- yards to the side they stray at most, and onward from one side to the other and back
local FIRST, LAST = 1.5, 46 -- yards ahead of them between which the line is drawn
local FADES = 14 -- yards over which it fades out at the end
local BEHIND, BACK = 9, 11 -- yards the road is drawn from behind them, and the camera stands back
local HIGH, DOWN = 8.5, 0.36 -- and up, and how far down it looks, in radians
local WIDE = 2.6 -- yards the road is wide to either side
local CORE, GLOW = 0.22, 0.55 -- half widths of the line, as in Line.lua
local EVERY = 1 / 40 -- seconds between pictures
local FOCAL = 0.62 -- of the picture's width

---------------------------------------------------------------- the road
local onward, aside, samples = {}, {}, 0 -- a sample for about each yard along one round
do
	local left = 0
	for i = 2, #ROAD do
		local a, b = ROAD[i - 1], ROAD[i]
		local long = sqrt((b[1] - a[1]) ^ 2 + (b[2] - a[2]) ^ 2)
		while left < long do
			samples = samples + 1
			onward[samples], aside[samples] = a[1] + (b[1] - a[1]) * left / long, a[2] + (b[2] - a[2]) * left / long
			left = left + 1
		end
		left = left - long
	end
end

local function Road(i)
	local k = i % samples
	return onward[k + 1] + (i - k) / samples * ROUND, aside[k + 1]
end

-- sample i with the corners taken off, over so many yards to either side
local function Average(i, width)
	local all, x, y = 1, Road(i)
	for j = 1, ceil(width) - 1 do
		local part = 1 - j / width
		local ax, ay = Road(i - j)
		local bx, by = Road(i + j)
		x, y, all = x + part * (ax + bx), y + part * (ay + by), all + 2 * part
	end
	return x / all, y / all
end

local softX, softY, softness = {}, {}, nil
local function Soften(yards)
	if yards == softness then return end
	softness = yards
	for i = 1, samples do
		if yards >= 1 then softX[i], softY[i] = Average(i - 1, yards) else softX[i], softY[i] = Road(i - 1) end
	end
end

local function Soft(i)
	local k = i % samples
	return softX[k + 1] + (i - k) / samples * ROUND, softY[k + 1]
end

local function Between(place, at)
	local i = floor(at)
	local x, y = place(i)
	local x2, y2 = place(i + 1)
	return x + (x2 - x) * (at - i), y + (y2 - y) * (at - i)
end

local function Fade(u) return u >= 1 and 0 or 1 - u * u * (3 - 2 * u) end

-- Where the character is `at` yards along the road, and the line so many yards on from there
local function Walker(at)
	local x, y = Between(Road, at)
	return x, y + ASIDE * sin(at / SWAY * 2 * math.pi)
end

function Preview.Place(at, ahead, curve, soft, pull)
	Soften(soft)
	local x, y = Between(Soft, at + ahead)
	local px, py = Walker(at)
	local sx, sy = Between(Soft, at)
	local by = pull * Fade(ahead / curve)
	return x + (px - sx) * by, y + (py - sy) * by
end

---------------------------------------------------------------- the picture
local frame, scene, width, height
local pool, used = {}, 0
local spots, spotted = {}, 0
local camX, camY, camAt = 0, 0, nil
local down, up = sin(DOWN), cos(DOWN)

-- a spot on the ground in the picture, from its lower left, and how many units a yard is there
local function See(x, y)
	local ahead = x - camX
	local depth = ahead * up + HIGH * down
	if depth < 1 then return end
	local scale = FOCAL * width / depth
	return width / 2 - (y - camY) * scale, height * 0.70 + (ahead * down - HIGH * up) * scale, scale
end

local function Stroke(layer, x1, y1, x2, y2, thick, r, g, b, a)
	if thick < 0.5 then thick = 0.5 end
	used = used + 1
	local line = pool[used]
	if not line then
		line = scene:CreateLine(nil, "ARTWORK")
		pool[used] = line
	end
	line:SetDrawLayer("ARTWORK", layer)
	line:SetColorTexture(r, g, b, a)
	line:SetThickness(thick)
	line:SetStartPoint("BOTTOMLEFT", scene, x1, y1)
	line:SetEndPoint("BOTTOMLEFT", scene, x2, y2)
	line:Show()
end

local ROUNDED = "Interface\\CharacterFrame\\TempPortraitAlphaMask" -- a white disc
local function Disc(layer, r, g, b, a)
	local disc = scene:CreateTexture(nil, layer)
	disc:SetTexture(ROUNDED)
	disc:SetVertexColor(r, g, b, a)
	return disc
end

-- a round spot lying on the ground, so many yards wide to either side
local function Spot(level, x, y, wide, r, g, b)
	local px, py, scale = See(x, y)
	if not px or py > height + 40 then return end
	spotted = spotted + 1
	local spot = spots[spotted]
	if not spot then
		spot = Disc("BORDER", 1, 1, 1, 1)
		spots[spotted] = spot
	end
	spot:SetDrawLayer("BORDER", level)
	spot:SetVertexColor(r, g, b, 1)
	spot:ClearAllPoints()
	spot:SetPoint("CENTER", scene, "BOTTOMLEFT", px, py)
	spot:SetSize(2 * wide * scale, max(1, 2 * wide * scale * HIGH / sqrt(HIGH * HIGH + (x - camX) ^ 2)))
	spot:Show()
end

local TUFTS = 34 -- in one round
local function Tufts()
	local from = floor(camX / ROUND) * TUFTS
	for i = from, from + 2 * TUFTS do
		local k = i % TUFTS
		local x = (i - k) / TUFTS * ROUND + (k * 0.7549 % 1) * ROUND
		if x > camX and x < camX + 75 then
			Spot(0, x, ((k * 0.5698 + 0.1) % 1 - 0.5) * 70, 0.5 + k % 3 * 0.35, 0.17, 0.25, 0.12)
		end
	end
end

local function Paint(at)
	used, spotted = 0, 0
	local get = Navi.Settings.Get
	local curve, soft, pull = get("curve"), get("softness"), get("pull") / 100
	local colour, strong, thick = Navi.Line.BLUE, get("opacity") / 100, get("thickness") / 100
	Soften(soft)
	local px, py = Walker(at)
	camX, camY = px - BACK, py * 0.5 + select(2, Between(Soft, at + 12)) * 0.5
	Tufts()
	for level = 1, 2 do
		local wide = level == 1 and WIDE + 0.45 or WIDE
		for i = floor(at) - BEHIND, floor(at) + LAST + 25 do
			local x, y = Average(i, 3)
			Spot(level, x, y, wide, 0.17 + 0.13 * level, 0.15 + 0.10 * level, 0.09 + 0.07 * level)
		end
	end
	local x, y
	for step = 0, floor(LAST - FIRST) do
		local ahead = FIRST + step
		local x2, y2, scale2 = See(Preview.Place(at, ahead, curve, soft, pull))
		if x and x2 then
			local a = strong * min(1, (LAST - ahead) / FADES)
			Stroke(1, x, y, x2, y2, 2 * GLOW * thick * scale2, colour[1], colour[2], colour[3], 0.30 * a)
			Stroke(2, x, y, x2, y2, 2 * CORE * thick * scale2, 0.5 + colour[1] / 2, 0.5 + colour[2] / 2, 0.5 + colour[3] / 2, 0.85 * a)
		end
		x, y = x2, y2
	end
	for i = used + 1, #pool do pool[i]:Hide() end
	for i = spotted + 1, #spots do spots[i]:Hide() end
	-- the character: a shade on the ground, and a figure that nods as it walks
	local cx, cy, yard = See(px, py)
	if not cx then return end
	frame.shade:ClearAllPoints()
	frame.shade:SetPoint("CENTER", scene, "BOTTOMLEFT", cx, cy)
	frame.shade:SetSize(1.5 * yard, 0.6 * yard)
	frame.body:ClearAllPoints()
	frame.body:SetPoint("BOTTOM", scene, "BOTTOMLEFT", cx, cy - 0.1 * yard + 0.06 * yard * abs(sin(at * 1.6)))
	frame.body:SetSize(0.75 * yard, 1.35 * yard)
	frame.head:ClearAllPoints()
	frame.head:SetPoint("BOTTOM", frame.body, "TOP", 0, -0.12 * yard)
	frame.head:SetSize(0.6 * yard, 0.6 * yard)
end

-- Makes the picture in a panel, so wide and so high; it moves while it is shown.
function Preview.Make(panel, wide, high)
	width, height = wide, high
	frame = CreateFrame("Frame", nil, panel)
	frame:SetSize(wide, high)
	frame:SetClipsChildren(true)
	scene = CreateFrame("Frame", nil, frame) -- only what is in a frame inside it is cut off at its edges
	scene:SetAllPoints(frame)
	local ground = frame:CreateTexture(nil, "BACKGROUND")
	ground:SetAllPoints(frame)
	ground:SetColorTexture(0.13, 0.19, 0.10, 1)
	frame.shade, frame.body, frame.head = Disc("OVERLAY", 0, 0, 0, 0.45), Disc("OVERLAY", 0.86, 0.80, 0.68, 1), Disc("OVERLAY", 0.95, 0.90, 0.80, 1)
	frame.body:SetDrawLayer("OVERLAY", 1)
	frame.head:SetDrawLayer("OVERLAY", 2)
	local at, since = 0, EVERY
	local guard = Navi.Extra("preview", function() frame:Hide() end)
	frame:SetScript("OnUpdate", function(_, dt)
		since = since + dt
		if since < EVERY then return end
		at, since = at + min(since, 0.1) * PACE, 0
		guard(Paint, at)
	end)
	return frame
end

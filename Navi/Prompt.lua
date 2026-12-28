-- The message near the top of the screen: what to do when it is something other than walking, and how far off it is.
-- This decides what is shown and when; the files under Prompt/ are the four ways it can look.
local _, Navi = ...

local Engine, Styles = Navi.Engine, Navi.Styles
local abs, floor, max, min, sqrt = math.abs, math.floor, math.max, math.min, math.sqrt

local ENTER, LEAVE, DROP = 0.35, 0.2, 16 -- seconds to come in and to go, and how far above it comes from
local LOOK = 0.2 -- seconds between looks at how far off the stop is, and how soon it leaves
local NEAR = 8 -- yards within which the distance says nothing
local TRAM = 369 -- no distances in the Deeprun Tram, which has no map
local AMBER = { 1, 0.64, 0.227 }
local SAMPLE_FOR = 4

local Prompt = {}
Navi.Prompt = Prompt

local frame = CreateFrame("Frame", nil, UIParent)
frame:SetSize(1, 1)
frame:SetPoint("TOP", UIParent, "TOP", 0, -12)
frame:SetFrameStrata("HIGH")
frame:SetFrameLevel(5)
frame:EnableMouse(false)
frame:Hide()

-- runs the glow or bob of a new instruction, and is shown while it does
local anim = CreateFrame("Frame", nil, frame)
anim:EnableMouse(false)
anim:Hide()

Prompt.frame, Prompt.anim = frame, anim
Prompt.looks = {} -- by style, built when first used
Prompt.style = "floating"
Prompt.look = nil -- the one in use, once something has been shown

local standing, standingDetail, standingInfo -- what Show asked for
local flash -- the message over it, while there is one
local sample -- the made-up instruction shown when a style is chosen
local announced, flashed -- the instruction and the warning that have had their entrance
local alpha, target = 0, 0
local slid, played, waited = ENTER, 0, 0
local place, leaves, period, fixed -- of what is shown: its stop, its departure, and a sample's distance
local yards -- as shown, nil when not
local view = {} -- what the look is filled with

local function Colour()
	return flash and flash.warn and AMBER or Navi.Line.BLUE
end

-- yards to the stop as they are to be shown, or nothing
local function Away()
	if fixed then return fixed end
	if not place or place.map == TRAM then return end
	local map, x, y = Engine.Position()
	if map ~= place.map then return end
	local away = sqrt((place.x - x) ^ 2 + (place.y - y) ^ 2)
	if away <= NEAR then return end
	if away > 20 then return 5 * floor(away / 5 + 0.5) end
	return floor(away + 0.5)
end

-- the fraction of its round left before the transport goes
local function Left()
	if not (leaves and period and period > 0) then return end
	local left = leaves - GetTime()
	if left > 0 then return min(1, left / period) end
end

local function SayDistance()
	Prompt.look:Distance(yards and yards .. " yd" or nil)
end

local function Rest()
	anim:Hide()
	anim:SetScript("OnUpdate", nil)
	if Prompt.look then Prompt.look:Rest() end
end

local function Drop(look, offset)
	frame:ClearAllPoints()
	frame:SetPoint("TOP", UIParent, "TOP", 0, look.top + offset)
end

local function Gone()
	frame:Hide()
	frame:SetScript("OnUpdate", nil)
	Rest()
end

-- runs whatever draws here: an error in it takes the message away until the next trip
local Guard = Navi.Extra("message", function()
	standing, flash, sample, announced, flashed = nil, nil, nil, nil, nil
	alpha, target = 0, 0
	Gone()
end)

local function Watching()
	return place ~= nil or leaves ~= nil and Prompt.look.Progress ~= nil
end

local function Move(self, elapsed)
	if alpha ~= target then
		local step = elapsed / (target > alpha and ENTER or LEAVE)
		alpha = target > alpha and min(target, alpha + step) or max(target, alpha - step)
		if abs(alpha - target) < 1e-6 then alpha = target end
		self:SetAlpha(alpha)
		if alpha == 0 then return Gone() end
	end
	if slid < ENTER then
		slid = min(ENTER, slid + elapsed)
		local left = 1 - slid / ENTER
		Drop(Prompt.look, DROP * left * left)
	end
	local watching = Watching()
	if watching then
		waited = waited + elapsed
		if waited >= LOOK then
			waited = 0
			local away = Away()
			if away ~= yards then
				yards = away
				SayDistance()
			end
			if Prompt.look.Progress then Prompt.look:Progress(Left()) end
		end
	end
	if alpha == target and slid >= ENTER and not watching then self:SetScript("OnUpdate", nil) end
end

local function Tick(...) Guard(Move, ...) end

local function Animate(_, elapsed)
	played = played + elapsed
	if not Prompt.look:Animate(played) then Rest() end
end

local function Announce()
	slid, played = 0, 0
	Drop(Prompt.look, DROP)
	anim:Show()
	anim:SetScript("OnUpdate", function(...) Guard(Animate, ...) end)
	Prompt.look:Animate(0)
end

local function Use()
	local look = Prompt.looks[Prompt.style]
	if not look then
		look = Styles[Prompt.style].new(frame)
		Prompt.looks[Prompt.style] = look
	end
	if Prompt.look ~= look then
		if Prompt.look then
			Rest()
			Prompt.look.frame:Hide()
		end
		Prompt.look = look
		look.frame:ClearAllPoints()
		look.frame:SetPoint("TOP", frame, "TOP", 0, 0)
		look.frame:Show()
		look:Rest()
		slid = ENTER
		Drop(look, 0)
	end
	return look
end

local function Fill(text, sub, info)
	local look = Use()
	fixed = info and info.yards
	place = info and info.place
	leaves, period = info and info.leaves, info and info.period
	view.title, view.detail, view.warn = text, sub, flash ~= nil and flash.warn == true
	view.kind = view.warn and "warn" or info and info.kind or "message"
	view.colour, view.next = Colour(), info and info.next
	view.place = (place or fixed) ~= nil
	view.bar = Left() ~= nil
	yards = Away()
	local width, height = look:Fill(view)
	frame:SetSize(width, height)
	SayDistance()
	if look.Progress then look:Progress(Left()) end
end

local function Update()
	local text, sub, info = standing, standingDetail, standingInfo
	local new
	if standing then sample = nil else announced = nil end
	if flash then
		text, sub, info = flash.text, flash.sub, flash.info
		new, flashed = flash ~= flashed, flash
	elseif standing then
		new, announced = standing ~= announced, standing
	elseif sample then
		text, sub, info = sample.text, sample.sub, sample.info
		new, sample.seen = not sample.seen, true
	end
	target = text and 1 or 0
	if text then
		Fill(text, sub, info)
		frame:Show()
		if new then Announce() end
	else
		-- words stay while they fade out, and are no longer watched
		place, leaves, fixed = nil, nil, nil
		if alpha == 0 then return Gone() end
	end
	frame:SetAlpha(alpha)
	waited = 0
	-- with nothing left to move or watch, nothing runs
	frame:SetScript("OnUpdate", (alpha ~= target or slid < ENTER or Watching()) and Tick or nil)
end

-- info: the kind of thing to do, for its icon; the place it is about, for its distance; when it leaves and how long
-- its round is; and the words for what comes after
function Prompt.Show(text, sub, info)
	standing, standingDetail, standingInfo = text, sub, info
	Guard(Update)
end

-- takes the message away; a flash still runs its seconds
function Prompt.Hide()
	Prompt.Show(nil)
end

local function Over(this, seconds)
	flash = this
	Guard(Update)
	C_Timer.After(seconds, function()
		if flash == this then
			flash = nil
			Guard(Update)
		end
	end)
end

-- a warning, over whatever else is up
function Prompt.Flash(text, seconds)
	Over({ text = text, warn = true }, seconds)
end

-- takes that warning away before its time, if it is up: what it was about is over
function Prompt.Unflash(text)
	if not (flash and flash.text == text) then return end
	flash = nil
	Guard(Update)
end

-- news, over whatever else is up: a title, a second line and the kind for its icon
function Prompt.Note(text, sub, kind, seconds)
	Over({ text = text, sub = sub, info = { kind = kind } }, seconds)
end

-- the line's colour has changed
function Prompt.Recolor()
	if frame:IsShown() and target == 1 then Guard(Update) end
end

-- returns whether it changed
function Prompt.SetStyle(style)
	if style == Prompt.style then return false end
	Prompt.style = style
	if frame:IsShown() then
		if target == 1 then
			Guard(Update)
		else
			alpha = 0
			Gone()
		end
	end
	return true
end

-- a few seconds of a made-up instruction, unless a real one is up
function Prompt.Sample()
	if standing or flash then return end
	local this = { text = "Take the boat to Menethil Harbor", sub = "leaves in about 2 min",
		info = { kind = "boat", yards = 35, leaves = GetTime() + 110, period = 180, next = "Then: walk to Thelsamar" } }
	sample = this
	Guard(Update)
	C_Timer.After(SAMPLE_FOR, function()
		if sample == this then
			sample = nil
			Guard(Update)
		end
	end)
end

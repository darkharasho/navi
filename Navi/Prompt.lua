-- The card near the top of the screen: what to do when it is something other than walking, and how far off it is.
local _, Navi = ...

local Engine, Icons = Navi.Engine, Navi.Icons
local Usable = Engine.Usable
local abs, ceil, floor, max, min, sin, sqrt, pi = math.abs, math.ceil, math.floor, math.max, math.min, math.sin,
	math.sqrt, math.pi

local FADE, SLIDE, DROP = 0.2, 0.25, 16 -- seconds to fade, and to slide in from how far above
local PULSE = 0.8 -- seconds the glow lasts
local LOOK = 0.2 -- seconds between looks at how far off the stop is
local TOP = -48 -- above the game's red errors (from -122) and the name of a new zone (from about -170)
local LEAST, MOST = 300, 560 -- the card's width
local ACCENT, PAD, GAP, ICON, FAR = 4, 12, 12, 40, 112 -- FAR: the width kept for the distance
local NEAR = 8 -- yards within which the distance says nothing
local TRAM = 369 -- no distances in the Deeprun Tram, which has no map
local CALM, ALARM = { 0.04, 0.05, 0.07, 0.82 }, { 0.3, 0.13, 0.02, 0.88 } -- the panel
local AMBER = { 1, 0.62, 0.1 }

local Prompt = {}
Navi.Prompt = Prompt

local frame = CreateFrame("Frame", nil, UIParent)
frame:SetSize(LEAST, ICON + 2 * PAD)
frame:SetPoint("TOP", UIParent, "TOP", 0, TOP)
frame:SetFrameStrata("HIGH")
frame:SetFrameLevel(5)
frame:EnableMouse(false)
frame:Hide()

local panel = frame:CreateTexture(nil, "BACKGROUND")
panel:SetAllPoints(frame)
local accent = frame:CreateTexture(nil, "ARTWORK")
accent:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)
accent:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 0, 0)
accent:SetWidth(ACCENT)
local icon = frame:CreateTexture(nil, "ARTWORK")
icon:SetPoint("CENTER", frame, "LEFT", ACCENT + PAD + ICON / 2, 0)

local function Text(font, size, justify)
	local text = frame:CreateFontString(nil, "OVERLAY", font)
	text:SetFont(STANDARD_TEXT_FONT, size, "")
	text:SetJustifyH(justify)
	text:SetWordWrap(true)
	text:SetNonSpaceWrap(true)
	return text
end

local title = Text("GameFontNormalLarge", 21, "LEFT")
local detail = Text("GameFontHighlight", 14, "LEFT")
detail:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -4)
detail:SetTextColor(0.8, 0.82, 0.86)
local distance = Text("GameFontNormalLarge", 20, "RIGHT")
distance:SetPoint("RIGHT", frame, "RIGHT", -PAD, 0)
distance:SetWidth(FAR)
distance:SetWordWrap(false)
distance:SetTextColor(1, 1, 1)
distance:Hide()

-- behind the card, so that what shows of it is a soft rim
local glow = CreateFrame("Frame", nil, frame)
glow:SetAllPoints(frame)
glow:SetFrameLevel(4)
glow:EnableMouse(false)
glow:Hide()
local halo = {}
for i, ring in ipairs({ { 4, 0.6 }, { 10, 0.25 } }) do
	local reach = ring[1]
	local texture = glow:CreateTexture(nil, "BACKGROUND")
	texture:SetPoint("TOPLEFT", glow, "TOPLEFT", -reach, reach)
	texture:SetPoint("BOTTOMRIGHT", glow, "BOTTOMRIGHT", reach, -reach)
	texture:SetBlendMode("ADD")
	halo[i] = { texture = texture, strength = ring[2] }
end

Prompt.frame, Prompt.panel, Prompt.accent, Prompt.icon = frame, panel, accent, icon
Prompt.title, Prompt.detail, Prompt.distance, Prompt.glow = title, detail, distance, glow

local standing, standingDetail, standingInfo -- what Show asked for
local flash -- the message over it, while there is one
local announced, flashed -- the instruction and the warning that have had their glow
local alpha, target = 0, 0
local slid, pulsed, waited = SLIDE, 0, 0
local place -- the stop the card is about, while its distance is wanted
local yards -- as shown, nil when not

function Prompt.Recolor()
	local line = Navi.Line.BLUE
	local colour = flash and AMBER or line
	accent:SetColorTexture(colour[1], colour[2], colour[3], 1)
	for _, ring in ipairs(halo) do
		ring.texture:SetColorTexture(colour[1], colour[2], colour[3], ring.strength)
	end
end

-- yards to the stop as they are to be shown, or nothing
local function Away()
	if not place or place.map == TRAM then return end
	local map, x, y = Engine.Position()
	if map ~= place.map then return end
	local away = sqrt((place.x - x) ^ 2 + (place.y - y) ^ 2)
	if away <= NEAR then return end
	if away > 20 then return 5 * floor(away / 5 + 0.5) end
	return floor(away + 0.5)
end

local function Measure(text, most)
	local width = text:GetUnboundedStringWidth()
	return Usable(width) and ceil(width) + 1 or most
end

local function Height(text)
	local height = text:GetStringHeight()
	return Usable(height) and height or 0
end

-- sizes the card to its words, and to the distance where there is one
local function Layout()
	local left = ACCENT + PAD + ICON + GAP
	local right = PAD + (yards and FAR + GAP or 0)
	local most = MOST - left - right
	local wanted = Measure(title, most)
	if detail:IsShown() then wanted = max(wanted, Measure(detail, most)) end
	local width = max(LEAST, min(MOST, left + wanted + right))
	local column = width - left - right
	title:SetWidth(column)
	detail:SetWidth(column)
	local words = Height(title) + (detail:IsShown() and Height(detail) + 4 or 0)
	local height = max(ICON, words) + 2 * PAD
	frame:SetSize(width, height)
	title:ClearAllPoints()
	title:SetPoint("TOPLEFT", frame, "TOPLEFT", left, -(height - words) / 2)
end

local function Say(left)
	local had = yards ~= nil
	if left == yards then return end
	yards = left
	if left then distance:SetText(left .. " yd") end
	distance:SetShown(left ~= nil)
	if had ~= (left ~= nil) then Layout() end
end

local function Tick(self, elapsed)
	if alpha ~= target then
		local step = elapsed / FADE
		alpha = target > alpha and min(target, alpha + step) or max(target, alpha - step)
		if abs(alpha - target) < 1e-6 then alpha = target end
		self:SetAlpha(alpha)
		if alpha == 0 then
			self:Hide()
			glow:Hide()
			glow:SetScript("OnUpdate", nil)
			return self:SetScript("OnUpdate", nil)
		end
	end
	if slid < SLIDE then
		slid = min(SLIDE, slid + elapsed)
		local left = 1 - slid / SLIDE
		self:SetPoint("TOP", UIParent, "TOP", 0, TOP + DROP * left * left)
	end
	if place then
		waited = waited + elapsed
		if waited >= LOOK then
			waited = 0
			Say(Away())
		end
	end
	if alpha == target and slid >= SLIDE and not place then self:SetScript("OnUpdate", nil) end
end

local function Glow(self, elapsed)
	pulsed = pulsed + elapsed
	if pulsed >= PULSE then
		self:Hide()
		return self:SetScript("OnUpdate", nil)
	end
	self:SetAlpha(sin(pi * pulsed / PULSE))
end

local function Announce()
	slid, pulsed = 0, 0
	frame:SetPoint("TOP", UIParent, "TOP", 0, TOP + DROP)
	glow:SetAlpha(0)
	glow:Show()
	glow:SetScript("OnUpdate", Glow)
end

local function Update()
	local text, sub, info = standing, standingDetail, standingInfo
	local new
	if not standing then announced = nil end
	if flash then
		text, sub, info = flash.text, nil, nil
		new, flashed = flash ~= flashed, flash
	elseif standing then
		new, announced = standing ~= announced, standing
	end
	target = text and 1 or 0
	place = text and info and info.place or nil
	if text then
		-- words stay while they fade out
		title:SetText(text)
		detail:SetText(sub or "")
		detail:SetShown(sub ~= nil)
		Icons.Set(icon, info and info.kind or "message", ICON)
		local colour = flash and ALARM or CALM
		panel:SetColorTexture(colour[1], colour[2], colour[3], colour[4])
		if flash then title:SetTextColor(1, 0.85, 0.4) else title:SetTextColor(1, 1, 1) end
		Prompt.Recolor()
		yards = Away()
		if yards then distance:SetText(yards .. " yd") end
		distance:SetShown(yards ~= nil)
		Layout()
		frame:Show()
		if new then Announce() end
	end
	if not frame:IsShown() then return end
	frame:SetAlpha(alpha)
	waited = 0
	-- with nothing left to move or watch, nothing runs
	frame:SetScript("OnUpdate", (alpha ~= target or slid < SLIDE or place) and Tick or nil)
end

-- info: the kind of thing to do, for its icon, and the place it is about, for its distance
function Prompt.Show(text, sub, info)
	standing, standingDetail, standingInfo = text, sub, info
	Update()
end

-- takes the card away; a flash still runs its seconds
function Prompt.Hide()
	Prompt.Show(nil)
end

function Prompt.Flash(text, seconds)
	local this = { text = text }
	flash = this
	Update()
	C_Timer.After(seconds, function()
		if flash == this then
			flash = nil
			Update()
		end
	end)
end

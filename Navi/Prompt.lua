-- The line of text near the top of the screen: what to do when it is something other than walking.
local _, Navi = ...

local FADE = 0.2

local Prompt = {}
Navi.Prompt = Prompt

local frame = CreateFrame("Frame", nil, UIParent)
frame:SetSize(600, 40)
frame:SetPoint("TOP", UIParent, "TOP", 0, -140)
frame:SetFrameStrata("HIGH")
frame:EnableMouse(false)
frame:Hide()

local title = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
title:SetPoint("TOP", frame, "TOP", 0, 0)
local detail = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
detail:SetPoint("TOP", title, "BOTTOM", 0, -4)

local standing, standingDetail -- what Show asked for
local flash -- the message over it, while there is one
local alpha, target = 0, 0

local function Fade(self, elapsed)
	local step = elapsed / FADE
	alpha = target > alpha and math.min(target, alpha + step) or math.max(target, alpha - step)
	self:SetAlpha(alpha)
	if math.abs(alpha - target) < 1e-6 then
		alpha = target
		self:SetScript("OnUpdate", nil)
		if target == 0 then self:Hide() end
	end
end

local function Update()
	local text, sub = standing, standingDetail
	if flash then text, sub = flash.text, nil end
	target = text and 1 or 0
	if text then
		-- words stay while they fade out
		title:SetText(text)
		detail:SetText(sub or "")
		detail:SetShown(sub ~= nil)
		frame:Show()
	end
	if frame:IsShown() and alpha ~= target then
		frame:SetAlpha(alpha)
		frame:SetScript("OnUpdate", Fade)
	end
end

function Prompt.Show(text, sub)
	standing, standingDetail = text, sub
	Update()
end

-- takes the line away; a flash still runs its seconds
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

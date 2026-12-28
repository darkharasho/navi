-- "Plaque": a gold double frame on dark leather, a round badge over its left edge, the distance in a tab below.
local _, Navi = ...

local Parts = Navi.Parts
local floor, max, min = math.floor, math.max, math.min

local OVER = 34 -- how far the badge hangs out to the left
local LEFT, RIGHT, LEAST, TALL = 72, 40, 380, 74
local TITLE, DETAIL, BETWEEN = 23, 15, 6
local BADGE, ICON = 96, 44
local CREAM = { 1, 0.914, 0.659 }

local Style = { name = "Plaque" }
Navi.Styles.plaque = Style

function Style.new(parent)
	local frame = Parts.Frame(parent)
	local look = { frame = frame, top = -24 }
	local function Fill(sub, r, g, b, a)
		local texture = Parts.Texture(frame, "BACKGROUND", nil, sub)
		texture:SetColorTexture(r, g, b, a or 1)
		return texture
	end
	local shadow = Parts.Texture(frame, "BACKGROUND", "Soft", -8)
	Parts.Slice(shadow, 24)
	shadow:SetVertexColor(0, 0, 0, 0.7)
	local rim = Fill(-6, 0.49, 0.376, 0.161)
	local ring = Fill(-4, 0.102, 0.071, 0.031)
	local gold = Fill(-2, 0.69, 0.541, 0.235)
	local hide = Fill(0, 0.114, 0.078, 0.043)
	local leather = Parts.Texture(frame, "BACKGROUND", "Leather", 1)
	local glow = Parts.Texture(frame, "BORDER", "Glow")
	glow:SetSize(BADGE, BADGE)
	local badge = Parts.Texture(frame, "ARTWORK", "Badge", 1)
	badge:SetSize(BADGE, BADGE)
	local icon = Parts.Texture(frame, "OVERLAY")
	icon:SetSize(ICON, ICON)
	Parts.Tint(icon, CREAM)
	local tab = Parts.Texture(frame, "ARTWORK", "Tab", 2)
	Parts.Slice(tab, 16, 0, 16, 0)
	look.accent, look.icon, look.tab, look.badge = glow, icon, tab, badge
	look.title = Parts.Text(frame, "GameFontNormalLarge", TITLE, "LEFT")
	look.detail = Parts.Text(frame, "GameFontHighlight", DETAIL, "LEFT")
	look.detail:SetTextColor(0.937, 0.89, 0.784)
	look.distance = Parts.Yards(frame, DETAIL)

	function look:Fill(view)
		local most = Parts.MOST - OVER - LEFT - RIGHT
		local natural = Parts.Headline(self.title, view.title, TITLE, most)
		self.detail:SetShown(view.detail ~= nil)
		local second = 0
		if view.detail then
			self.detail:SetText(view.detail)
			second = Parts.Width(self.detail)
		end
		local panel = max(LEAST, LEFT + min(most, max(natural, second)) + RIGHT)
		local column = panel - LEFT - RIGHT
		self.title:SetWidth(column)
		self.detail:SetWidth(column)
		local title = Parts.Height(self.title)
		local words = title + (view.detail and BETWEEN + Parts.Height(self.detail) or 0)
		local width, height = panel + OVER, max(TALL, words + 22)
		frame:SetSize(width, height)
		Parts.Box(shadow, frame, OVER - 8, -4, panel + 16, height + 16)
		Parts.Box(rim, frame, OVER - 3, -3, panel + 6, height + 6)
		Parts.Box(ring, frame, OVER - 2, -2, panel + 4, height + 4)
		Parts.Box(gold, frame, OVER, 0, panel, height)
		Parts.Box(hide, frame, OVER + 2, 2, panel - 4, height - 4)
		Parts.Box(leather, frame, OVER + 2, 2, panel - 4, height - 4)
		for _, texture in ipairs({ glow, badge, icon }) do
			Parts.Put(texture, "CENTER", frame, "TOPLEFT", BADGE / 2 - 5, -height / 2)
		end
		local y = floor((height - words) / 2)
		Parts.Put(self.title, "TOPLEFT", frame, "TOPLEFT", OVER + LEFT, -y)
		Parts.Put(self.detail, "TOPLEFT", frame, "TOPLEFT", OVER + LEFT, -(y + title + BETWEEN))
		-- the tab straddles the bottom edge
		self.middle, self.foot = OVER + panel / 2, height + 1
		Parts.Put(tab, "CENTER", frame, "TOPLEFT", self.middle, -self.foot)
		Parts.Put(self.distance, "CENTER", frame, "TOPLEFT", self.middle, -self.foot)
		if view.warn then self.title:SetTextColor(1, 0.706, 0.361) else self.title:SetTextColor(1, 0.839, 0.361) end
		Parts.Tint(glow, view.colour)
		glow:SetAlpha(0)
		Parts.Glyph(icon, view.kind)
		return width, height
	end

	function look:Distance(text)
		Parts.Words(self, text)
		tab:SetShown(text ~= nil)
		if text then tab:SetSize(max(70, Parts.Width(self.distance) + 30), 32) end
		self.holder = tab
	end

	function look:Animate(t)
		local strength = Parts.Pulse(t)
		glow:SetAlpha(strength or 0)
		glow:SetSize(BADGE + 8 * (strength or 0), BADGE + 8 * (strength or 0))
		return strength ~= nil
	end

	function look:Rest()
		glow:SetAlpha(0)
		glow:SetSize(BADGE, BADGE)
	end

	return look
end

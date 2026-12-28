-- "Floating words": a glowing diamond with the icon, a large outlined title, a tapered rule and the second line.
-- No box; a soft dusk behind the words keeps them readable over snow and sky.
local _, Navi = ...

local Parts = Navi.Parts
local floor, max, min = math.floor, math.max, math.min

local LEAST, RULE = 440, 420
local TITLE, DETAIL = 29, 17
local DIAMOND, CANVAS, CENTRE = 36, 62, 31 -- the diamond's side, its texture, and its middle below the top
local HEAD = 55 -- the title's top: under the diamond
local OUTLINE = "OUTLINE"

local Style = { name = "Floating words" }
Navi.Styles.floating = Style

function Style.new(parent)
	local frame = Parts.Frame(parent)
	local look = { frame = frame, top = -12 }
	local shade = Parts.Texture(frame, "BACKGROUND", "Glow")
	shade:SetVertexColor(0, 0, 0, 0.55)
	local flare = Parts.Texture(frame, "BORDER", "Glow")
	flare:SetSize(CANVAS, CANVAS)
	local diamond = Parts.Texture(frame, "ARTWORK", "Diamond", 0)
	diamond:SetSize(CANVAS, CANVAS)
	local glow = Parts.Texture(frame, "ARTWORK", "DiamondGlow", 1)
	glow:SetSize(CANVAS, CANVAS)
	local icon = Parts.Texture(frame, "OVERLAY")
	icon:SetSize(24, 24)
	icon:SetVertexColor(0.906, 0.969, 1, 1)
	local rule = Parts.Texture(frame, "BORDER", "Taper")
	rule:SetVertexColor(1, 0.878, 0.541, 0.85)
	look.accent, look.icon, look.diamond = glow, icon, diamond
	look.title = Parts.Text(frame, "GameFontNormalLarge", TITLE, "CENTER", OUTLINE)
	look.detail = Parts.Text(frame, "GameFontHighlight", DETAIL, "CENTER", OUTLINE)
	look.distance = Parts.Yards(frame, DETAIL, OUTLINE)

	function look:Fill(view)
		local most = Parts.MOST - 24
		local natural = Parts.Headline(self.title, view.title, TITLE, most, OUTLINE)
		local pair, second = Parts.Second(self, view, DETAIL, most)
		local width = max(LEAST, min(most, max(natural, pair)) + 24)
		self.title:SetWidth(width - 24)
		local title = Parts.Height(self.title)
		local under = HEAD + title + 2
		local height = under + 2 + (second > 0 and 2 + second or 0)
		frame:SetSize(width, height)
		for _, texture in ipairs({ flare, diamond, glow, icon }) do
			Parts.Put(texture, "CENTER", frame, "TOPLEFT", width / 2, -CENTRE)
		end
		Parts.Put(self.title, "TOP", frame, "TOP", 0, -HEAD)
		Parts.Box(rule, frame, (width - RULE) / 2, under, RULE, 2)
		self.across, self.y = width, under + 4
		local dusk = min(width, max(natural, pair) + 140)
		Parts.Box(shade, frame, (width - dusk) / 2, HEAD - 10, dusk, height - HEAD + 10)
		if view.warn then self.title:SetTextColor(1, 0.706, 0.361) else self.title:SetTextColor(1, 0.878, 0.541) end
		Parts.Tint(glow, view.colour, 0.95)
		Parts.Tint(flare, view.colour)
		flare:SetAlpha(0)
		Parts.Glyph(icon, view.kind)
		return width, height
	end

	function look:Distance(text)
		Parts.Words(self, text)
		Parts.Place(self, self.y, nil, self.across)
	end

	function look:Animate(t)
		local strength = Parts.Pulse(t)
		flare:SetAlpha(strength or 0)
		return strength ~= nil
	end

	function look:Rest()
		flare:SetAlpha(0)
	end

	return look
end

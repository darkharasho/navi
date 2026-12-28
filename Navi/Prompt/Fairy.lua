-- "Fairy": Navi flies in beside the words, bobs twice and settles; a dark band fading out at both ends.
local _, Navi = ...

local Parts = Navi.Parts
local floor, max, min, sin, pi = math.floor, math.max, math.min, math.sin, math.pi

local LEFT, FAIRY, SPACE, RIGHT = 56, 74, 6, 70 -- across: before the fairy, the fairy, between, after the words
local LEAST, TALL = 420, 74
local TITLE, DETAIL, BETWEEN = 23, 15, 7
local FLY, BOB = 0.35, 0.9 -- seconds to fly in, and for each of the two bobs
local BAND = { 0.016, 0.071, 0.157 }

local Style = { name = "Fairy" }
Navi.Styles.fairy = Style

function Style.new(parent)
	local frame = Parts.Frame(parent)
	local look = { frame = frame, top = -24 }
	local band = Parts.Texture(frame, "BACKGROUND", "Band")
	Parts.Tint(band, BAND, 0.86)
	local above, below = Parts.Texture(frame, "BORDER", "Thread"), Parts.Texture(frame, "BORDER", "Thread")
	local halo = Parts.Texture(frame, "ARTWORK", "Glow", 0)
	halo:SetSize(96, 96)
	local fairy = Parts.Texture(frame, "ARTWORK", "FairyFly", 1)
	fairy:SetSize(FAIRY, FAIRY)
	local icon = Parts.Texture(frame, "OVERLAY")
	icon:SetSize(22, 22)
	look.accent, look.fairy, look.icon = above, fairy, icon
	look.title = Parts.Text(frame, "GameFontNormalLarge", TITLE, "LEFT")
	look.detail = Parts.Text(frame, "GameFontHighlight", DETAIL, "LEFT")
	look.detail:SetTextColor(0.81, 0.89, 0.93)
	look.distance = Parts.Yards(frame, DETAIL)

	local height = TALL

	local function Fly(x, y, turn)
		Parts.Put(fairy, "CENTER", frame, "TOPLEFT", LEFT + FAIRY / 2 + x, -height / 2 + y)
		Parts.Put(halo, "CENTER", frame, "TOPLEFT", LEFT + FAIRY / 2 + x, -height / 2 + y)
		fairy:SetRotation(turn)
	end

	function look:Fill(view)
		local most = Parts.MOST - LEFT - FAIRY - SPACE - RIGHT
		local natural = Parts.Headline(self.title, view.title, TITLE, most)
		local pair, second = Parts.Second(self, view, DETAIL, most)
		local width = max(LEAST, LEFT + FAIRY + SPACE + max(min(natural, most), pair) + RIGHT)
		local column = width - LEFT - FAIRY - SPACE - RIGHT
		self.title:SetWidth(column)
		local title = Parts.Height(self.title)
		local words = title + (second > 0 and BETWEEN + second or 0)
		height = max(TALL, words + 20)
		frame:SetSize(width, height)
		Parts.Box(band, frame, 0, 0, width, height)
		Parts.Box(above, frame, 0, 0, width, 1)
		Parts.Box(below, frame, 0, height - 1, width, 1)
		local x, y = LEFT + FAIRY + SPACE, floor((height - words) / 2)
		Parts.Put(self.title, "TOPLEFT", frame, "TOPLEFT", x, -y)
		self.across, self.x, self.y = width, x, y + title + BETWEEN
		self.title:SetTextColor(1, view.warn and 0.93 or 1, view.warn and 0.8 or 1)
		local colour = view.colour
		Parts.Tint(above, colour)
		Parts.Tint(below, colour)
		Parts.Tint(halo, colour, 0.5)
		self.distance:SetTextColor(colour[1], colour[2], colour[3])
		-- the fairy herself says who is talking; the little badge says what of
		Parts.Put(icon, "CENTER", frame, "TOPLEFT", LEFT + FAIRY - 12, -(height / 2 + 20))
		Parts.Glyph(icon, view.kind)
		Fly(0, 0, 0)
		return width, height
	end

	function look:Distance(text)
		Parts.Words(self, text)
		Parts.Place(self, self.y, self.x)
	end

	function look:Animate(t)
		if t < FLY then
			local left = (1 - t / FLY) ^ 2
			Fly(-48 * left, 0, 0)
			return true
		end
		local bobs = (t - FLY) / BOB
		if bobs >= 2 then return false end
		Fly(0, 6 * sin(pi * bobs) ^ 2, 0.09 * sin(pi * bobs))
		return true
	end

	function look:Rest()
		Fly(0, 0, 0)
	end

	return look
end

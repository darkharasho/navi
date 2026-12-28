-- "GPS": a tile in the line's colour with the icon and distance, the words beside it, a bar that runs down to
-- departure and a strip saying what comes after.
local _, Navi = ...

local Parts = Navi.Parts
local floor, max, min = math.floor, math.max, math.min

local TILE, LEFT, RIGHT, LEAST = 104, 18, 26, 430
local TITLE, DETAIL, FAR, AFTER = 23, 15, 19, 14
local ICON, BETWEEN, BAR, STRIP, LOW = 44, 5, 4, 26, 74
local CARD = { 0.047, 0.075, 0.098 }

local Style = { name = "GPS" }
Navi.Styles.gps = Style

function Style.new(parent)
	local frame = Parts.Frame(parent)
	local look = { frame = frame, top = -24 }
	local function Soft(sub)
		local texture = Parts.Texture(frame, "BACKGROUND", "Soft", sub)
		Parts.Slice(texture, 24)
		return texture
	end
	local function Rounded(layer, file, sub)
		local texture = Parts.Texture(frame, layer, file, sub)
		Parts.Slice(texture, 16)
		return texture
	end
	local shadow, glow = Soft(-8), Soft(-7)
	shadow:SetVertexColor(0, 0, 0, 0.75)
	local card = Rounded("BACKGROUND", "Round", 0)
	Parts.Tint(card, CARD, 0.94)
	local tile = Rounded("BORDER", "Tile")
	local strip = Rounded("BORDER", "Corner")
	strip:SetVertexColor(1, 1, 1, 0.08)
	local track = Parts.Texture(frame, "ARTWORK")
	track:SetColorTexture(1, 1, 1, 0.11)
	local bar = Parts.Texture(frame, "OVERLAY")
	bar:SetColorTexture(1, 0.824, 0.341, 1)
	local icon = Parts.Texture(frame, "OVERLAY")
	icon:SetSize(ICON, ICON)
	look.accent, look.icon, look.bar, look.strip = tile, icon, bar, strip
	look.title = Parts.Text(frame, "GameFontNormalLarge", TITLE, "LEFT")
	look.detail = Parts.Text(frame, "GameFontHighlight", DETAIL, "LEFT")
	look.detail:SetTextColor(0.81, 0.89, 0.93)
	look.distance = Parts.Yards(frame, FAR)
	look.after = Parts.Text(frame, "GameFontHighlight", AFTER, "LEFT")
	look.after:SetTextColor(0.725, 0.796, 0.839)
	look.after:SetWordWrap(false)

	function look:Fill(view)
		-- the tile is as wide as the longest distance needs
		local tall = view.place and ICON + 2 + FAR or ICON
		local across = max(TILE, view.place and Parts.Room(self.distance, Parts.FARTHEST) + 12 or 0)
		local most = Parts.MOST - across - LEFT - RIGHT
		local natural = Parts.Headline(self.title, view.title, TITLE, most)
		self.detail:SetShown(view.detail ~= nil)
		local wanted = natural
		if view.detail then
			self.detail:SetText(view.detail)
			wanted = max(wanted, Parts.Width(self.detail))
		end
		self.after:SetShown(view.next ~= nil)
		strip:SetShown(view.next ~= nil)
		if view.next then
			self.after:SetText(view.next)
			wanted = max(wanted, Parts.Width(self.after))
		end
		local width = max(LEAST, across + LEFT + min(most, wanted) + RIGHT)
		local column = width - across - LEFT - RIGHT
		self.title:SetWidth(column)
		self.detail:SetWidth(column)
		self.after:SetWidth(column)
		local title = Parts.Height(self.title)
		local words = title + (view.detail and BETWEEN + Parts.Height(self.detail) or 0)
		local under = (view.bar and BAR or 0) + (view.next and STRIP or 0)
		local height = max(LOW, words + 16 + under, tall + 10)
		local body = height - under
		frame:SetSize(width, height)
		Parts.Box(shadow, frame, -6, -6, width + 12, height + 12)
		Parts.Box(glow, frame, -6, -6, width + 12, height + 12)
		Parts.Box(card, frame, 0, 0, width, height)
		Parts.Box(tile, frame, 0, 0, across, height)
		local y = floor((body - words) / 2)
		Parts.Put(self.title, "TOPLEFT", frame, "TOPLEFT", across + LEFT, -y)
		Parts.Put(self.detail, "TOPLEFT", frame, "TOPLEFT", across + LEFT, -(y + title + BETWEEN))
		self.column = width - across
		track:SetShown(view.bar)
		Parts.Box(track, frame, across, body, self.column, BAR)
		Parts.Box(bar, frame, across, body, self.column, BAR)
		bar:SetShown(view.bar)
		Parts.Box(strip, frame, across, height - STRIP, self.column, STRIP)
		Parts.Put(self.after, "LEFT", frame, "TOPLEFT", across + LEFT, -(height - STRIP / 2))
		local top = floor((height - tall) / 2)
		Parts.Put(icon, "TOP", frame, "TOPLEFT", across / 2, -top)
		Parts.Put(self.distance, "TOP", frame, "TOPLEFT", across / 2, -(top + ICON + 2))
		self.holder = tile
		self.title:SetTextColor(1, 1, 1)
		local colour = view.colour
		Parts.Tint(tile, colour)
		Parts.Tint(glow, colour)
		glow:SetAlpha(0)
		Parts.Glyph(icon, view.kind)
		return width, height
	end

	function look:Distance(text)
		Parts.Words(self, text)
	end

	function look:Progress(left)
		bar:SetShown(left ~= nil)
		if left then bar:SetWidth(max(1, floor(self.column * left))) end
	end

	function look:Animate(t)
		local strength = Parts.Pulse(t)
		glow:SetAlpha(strength or 0)
		return strength ~= nil
	end

	function look:Rest()
		glow:SetAlpha(0)
	end

	return look
end

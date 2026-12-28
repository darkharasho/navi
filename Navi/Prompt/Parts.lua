-- What the four styles of the message are made of. A style is a table with these:
--   new(parent)        a look: .frame, .top, .title, .detail, .distance, .icon, .accent, and
--   look:Fill(view)    sets its words, icon and colours and sizes it; returns width and height
--   look:Distance(t)   shows the distance, or hides it; its room is kept by Fill
--   look:Progress(f)   only where there is a bar: the fraction left before departure, nil for none
--   look:Animate(t)    t seconds into a new instruction; false once it has come to rest
--   look:Rest()        puts back whatever Animate moved
-- Every region has one anchor, and nothing that shows a distance is held to a width.
local _, Navi = ...

local Usable = Navi.Engine.Usable
local ceil, floor, max, min, sin, pi = math.ceil, math.floor, math.max, math.min, math.sin, math.pi

local MEDIA = "Interface\\AddOns\\Navi\\Media\\"
local GLYPHS = { boat = "IconBoat", zeppelin = "IconZeppelin", tram = "IconTram", lift = "IconLift",
	flight = "IconFlight", portal = "IconPortal", passage = "IconPassage", teleport = "IconTeleport",
	message = "IconMessage", warn = "IconWarn" }
local PULSE = 0.8 -- seconds a glow lasts
local FARTHEST = "12345 yd" -- the distance room is kept for
local LINES, SMALLEST = 2, 16 -- a title longer than this many lines is set smaller, but not below this

local Parts = {}
Navi.Styles = { order = { "fairy", "plaque", "gps", "floating" } }
Navi.Parts = Parts

Parts.MEDIA, Parts.FARTHEST = MEDIA, FARTHEST
Parts.MOST = 680 -- no style is wider
Parts.GAP = 4 -- between the second line and the distance

function Parts.Frame(parent, level)
	local frame = CreateFrame("Frame", nil, parent)
	frame:EnableMouse(false)
	if level then frame:SetFrameLevel(level) end
	return frame
end

-- sub orders the textures of one layer
function Parts.Texture(frame, layer, file, sub)
	local texture = frame:CreateTexture(nil, layer, nil, sub)
	if file then texture:SetTexture(MEDIA .. file) end
	return texture
end

function Parts.Slice(texture, left, top, right, bottom)
	texture:SetTextureSliceMargins(left, top or left, right or left, bottom or left)
end

function Parts.Put(region, point, parent, relative, x, y)
	region:ClearAllPoints()
	region:SetPoint(point, parent, relative, x, y)
end

-- size and place in one, from the parent's top left, y running down
function Parts.Box(region, parent, x, y, width, height)
	region:SetSize(width, height)
	Parts.Put(region, "TOPLEFT", parent, "TOPLEFT", x, -y)
end

function Parts.Tint(texture, colour, alpha)
	texture:SetVertexColor(colour[1], colour[2], colour[3], alpha or 1)
end

function Parts.Text(frame, font, size, justify, flags)
	local text = frame:CreateFontString(nil, "OVERLAY", font)
	text:SetFont(STANDARD_TEXT_FONT, size, flags or "")
	text:SetShadowColor(0, 0, 0, 1)
	text:SetShadowOffset(flags and 2 or 1, flags and -2 or -1)
	text:SetJustifyH(justify)
	text:SetWordWrap(true)
	text:SetNonSpaceWrap(true)
	return text
end

-- a distance: one line, as wide as it is
function Parts.Yards(frame, size, flags)
	local text = Parts.Text(frame, "GameFontHighlight", size, "CENTER", flags)
	text:SetWordWrap(false)
	text:Hide()
	return text
end

-- the width of a string in one line, with a little to spare
function Parts.Width(text, unknown)
	local width = text:GetUnboundedStringWidth()
	return Usable(width) and ceil(width * 1.02) + 2 or unknown or Parts.MOST
end

function Parts.Height(text)
	local height = text:GetStringHeight()
	return Usable(height) and height or 0
end

-- the room a distance may come to take, by the font as it is; the string is left as it was
function Parts.Room(text, sample)
	local was = text:GetText()
	text:SetText(sample)
	local width = Parts.Width(text, 160) + 4
	text:SetText(was or "")
	return width
end

-- words at their size, or smaller where they would take more than two lines of `column`
function Parts.Headline(text, words, size, column, flags)
	text:SetFont(STANDARD_TEXT_FONT, size, flags or "")
	text:SetText(words)
	local natural = Parts.Width(text)
	if natural > LINES * column then
		text:SetFont(STANDARD_TEXT_FONT, max(SMALLEST, floor(size * LINES * column / natural * 0.92)), flags or "")
		natural = Parts.Width(text)
	end
	return natural
end

-- The second line with the distance after it, as one: measured here, placed by Place.
-- Returns the width the pair may need, and its height.
function Parts.Second(look, view, size, most)
	local detail, distance = look.detail, look.distance
	look.dotted = view.detail ~= nil
	local reserve = view.place and Parts.Room(distance, (look.dotted and "· " or "") .. FARTHEST) + Parts.GAP or 0
	detail:SetShown(view.detail ~= nil)
	local width = 0
	if view.detail then
		detail:SetText(view.detail)
		width = min(Parts.Width(detail), most - reserve)
		detail:SetWidth(width)
	end
	look.detailWidth, look.size = width, size
	local height = view.detail and Parts.Height(detail) or view.place and size or 0
	return width + reserve, height
end

-- at y down from the top of look.frame: from `left`, or centred on a frame `across` wide
function Parts.Place(look, y, left, across)
	local detail, distance, width = look.detail, look.distance, look.detailWidth
	local shown = distance:IsShown() and Parts.Width(distance) or 0
	local gap = width > 0 and shown > 0 and Parts.GAP or 0
	local x = left or floor((across - width - gap - shown) / 2)
	Parts.Put(detail, "TOPLEFT", look.frame, "TOPLEFT", x, -y)
	local under = width > 0 and Parts.Height(detail) - look.size or 0 -- level with the last line
	Parts.Put(distance, "TOPLEFT", look.frame, "TOPLEFT", x + width + gap, -(y + under))
end

function Parts.Words(look, text)
	local distance = look.distance
	if text then distance:SetText(look.dotted and "· " .. text or text) end
	distance:SetShown(text ~= nil)
end

local MARKS = { quest = "QuestNormal", turnin = "QuestTurnin" } -- the game's own quest marks

function Parts.Glyph(texture, kind)
	if MARKS[kind] then return texture:SetAtlas(MARKS[kind]) end
	texture:SetTexture(MEDIA .. (GLYPHS[kind] or GLYPHS.message))
	texture:SetTexCoord(0, 1, 0, 1) -- an atlas leaves its crop behind
end

-- the strength of a single glow t seconds in, nil once it is over
function Parts.Pulse(t)
	if t < PULSE then return sin(pi * t / PULSE) end
end

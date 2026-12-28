-- A sign standing in the world over the next place to remember: where to board, the flight master, and the end.
local _, Navi = ...

local abs, max, min, sqrt, floor = math.abs, math.max, math.min, math.sqrt, math.floor

local Camera, Line, Engine, Trip, Terrain, Air = Navi.Camera, Navi.Line, Navi.Engine, Navi.Trip, Navi.Terrain, Navi.Air

local RANGE, FADE_OVER = 150, 15 -- yards from the spot the sign shows, and over which it fades in
local ABOVE = 3 -- yards over the spot
local FULL, SMALLEST = 20, 0.6 -- yards at which it is full size, and the least it shrinks to
local CLOSE, GONE = 5, 2 -- yards within which the icon fades away, to leave the character in view
local NEAR = 0.6 -- yards in front of the camera below which nothing is drawn
local DIM, SHADE = 0.4, 6 -- strength behind a hill, and how fast it gets there, a second
local CHOOSE, WORDS, LOOK = 0.2, 0.5, 0.1 -- seconds between choosing a sign, wording it and looking for hills
local FLOOR = 4 -- yards the walking floor may be from the terrain and still be the ground
local DOORWAY = 8 -- yards the middle of a doorway may be over its floor
local TRAM = 369
local ICON = 24 -- pixels

local Marker = {}
Navi.Marker = Marker

local RIDE = { boat = "Boat to ", zeppelin = "Zeppelin to ", tram = "Tram to ", flight = "Fly to ",
	portal = "Portal to ", passage = "Go through to " }
local ATLAS = { boat = "flightmasterferry", tram = "poi-door-arrow-down", portal = "TaxiNode_Continent_Neutral",
	passage = "questlog-questtypeicon-dungeon", finish = "Waypoint-MapPin-Tracked" }
local ZEPPELIN = "Interface\\AddOns\\Navi\\Media\\Zeppelin" -- the client has no zeppelin icon

local frame = CreateFrame("Frame", nil, Line.frame) -- so that it fades out with the line
frame:SetSize(1, 1)
frame:Hide()
Marker.frame = frame

local function Text(font, size, y)
	local text = frame:CreateFontString(nil, "OVERLAY", font)
	text:SetFont(STANDARD_TEXT_FONT, size, "OUTLINE")
	text:SetPoint("BOTTOM", frame, "BOTTOM", 0, y)
	return text
end

local stem = frame:CreateTexture(nil, "ARTWORK") -- points down at the spot
stem:SetSize(2, 12)
stem:SetPoint("BOTTOM", frame, "BOTTOM", 0, 0)
local detail = Text("GameFontHighlight", 12, 15)
local title = Text("GameFontNormal", 14, 30)
local icon = frame:CreateTexture(nil, "OVERLAY")
Marker.title, Marker.detail, Marker.icon = title, detail, icon

local kind, leg, spot -- the sign chosen: "ride" or "finish", the ride's leg, and the point it stands over
local seen, chosen, worded, looked, last -- the snapshot chosen from, and when each thing was last done
local height -- of the spot's ground
local yards, art, shade, behind
local feet, feetMap -- the player's height, and on which continent
local atX, atY, under -- where the floor was last looked for without a line, and what was found

local function Art(mode)
	local name = ATLAS[mode]
	if mode == "flight" then
		local side = UnitFactionGroup("player")
		name = "taxinode_" .. ((side == "Alliance" or side == "Horde") and side:lower() or "neutral")
	end
	if art == (name or mode) then return end
	art = name or mode
	local width, tall = ICON, ICON
	if name then
		icon:SetAtlas(name)
		local info = C_Texture.GetAtlasInfo(name)
		if info then
			local k = ICON / max(info.width, info.height)
			width, tall = info.width * k, info.height * k
		end
	else
		icon:SetTexture(ZEPPELIN)
		icon:SetTexCoord(0, 1, 0, 1) -- an atlas leaves its crop behind
	end
	icon:SetSize(width, tall)
end

local function Say(text, value)
	if text:GetText() ~= value then text:SetText(value) end
	text:SetShown(value ~= nil and value ~= "")
end

-- the name and the line under it
local function Words()
	local name, under
	if kind == "ride" then
		local mode, place = leg.mode, Engine.PlaceName(leg)
		name = RIDE[mode] .. place
		if mode == "passage" and leg.to.map == TRAM then name = "Go into the Deeprun Tram" end
		under = Engine.ZoneName(leg)
		if under == place then under = nil end
		local departs = leg.route and Engine.Departs(leg)
		if departs then
			local wait = Trip.Wait(departs)
			under = under and under .. ", " .. wait or wait
		end
		Say(detail, under)
		Art(mode)
	else
		name = spot.label
		yards = nil -- so that the distance is written afresh
		Art("finish")
	end
	Say(title, name)
	icon:ClearAllPoints()
	icon:SetPoint("BOTTOM", frame, "BOTTOM", 0, title:IsShown() and 47 or 30)
	local blue = Line.BLUE
	stem:SetColorTexture(blue[1], blue[2], blue[3], 1)
end

-- which sign the plan calls for, if any, however far off
local function Choose(s)
	local nextKind, nextLeg, point
	if s.state == "walking" or s.state == "waiting" then
		local plan, index = Engine.Plan()
		local legs = plan and plan.legs
		if legs and legs[index] then
			local ride
			for i = index, #legs do
				local mode = legs[i].mode
				if mode ~= "walk" and mode ~= "lift" then
					ride = legs[i]
					break
				end
			end
			if ride then
				if RIDE[ride.mode] then
					local place = Engine.PlaceName(ride)
					if place and place ~= "" and place ~= UNKNOWN then
						nextKind, nextLeg, point = "ride", ride, ride.from
					end
				end
			elseif index == #legs and legs[index].mode == "walk" then
				nextKind, point = "finish", s.goal
			end
		end
	end
	if point ~= spot or nextLeg ~= leg then
		kind, leg, spot = nextKind, nextLeg, point
		height, worded, looked, behind, shade = nil, nil, nil, false, nil
	end
end

-- the height of the ground the sign stands on; a dock and a flight master have their own, where a portal's is that of
-- the middle of its doorway
local function Ground()
	if spot.z and (spot.kind == "dock" or spot.kind == "taxi") then return spot.z end
	local found = Line.HeightAt(spot.map, spot.x, spot.y) or height
	if found then return found end
	-- the terrain may be far under a floor indoors
	local terrain = Terrain.Height(spot.map, spot.x, spot.y)
	if terrain and (not spot.z or abs(terrain - spot.z) <= DOORWAY) then return terrain end
	return spot.z or feet
end

-- the player's feet while no line is drawn, which is what knows them otherwise
local function Stand(map, x, y, walk, now)
	-- looked for again only on moving, and now and then
	if x ~= atX or y ~= atY or chosen == now or not under then
		atX, atY = x, y
		local terrain = Terrain.Height(map, x, y)
		local near = walk or under or feet
		if terrain and (not near or abs(terrain - near) <= FLOOR) then
			under = terrain
		elseif near then
			-- a deck, a pier or a tower: the floor that goes on from the one you were on
			under = Engine.Floor(map, x, y, near, FLOOR) or near
		else
			under = 0
		end
	end
	return Air.Feet(under, feet or under, now) or under
end

function Marker.Hide()
	frame:Hide()
	kind, leg, spot, seen, feet, under, last = nil, nil, nil, nil, nil, nil, nil
end

-- map, x, y: the player; walk: the walking map's height there; drawn: the line was, so Line.feet is this frame's.
-- While the line fades at the end of a trip, only the finish sign stays.
function Marker.Draw(map, x, y, walk, drawn, fading)
	local now = GetTime()
	local dt = last and max(0, min(0.1, now - last)) or 0
	last = now
	if fading then
		if kind ~= "finish" then return frame:Hide() end
	else
		local s = Trip.Snapshot()
		if s ~= seen or not chosen or now - chosen >= CHOOSE or now < chosen then
			seen, chosen = s, now
			Choose(s)
		end
	end
	if map ~= feetMap then feet, under, feetMap = nil, nil, map end
	if drawn then
		feet, under = Line.feet, nil
	else
		feet = Stand(map, x, y, walk, now)
	end
	local away = spot and spot.map == map and sqrt((spot.x - x) ^ 2 + (spot.y - y) ^ 2)
	if not (away and away <= RANGE and feet) then return frame:Hide() end
	if not fading and (not worded or now - worded >= WORDS or now < worded) then
		worded = now
		height = Ground()
		Words()
	end
	local z = height + ABOVE
	local sx, sy, depth = Camera.View(spot.x, spot.y, z - feet)
	if depth < NEAR then return frame:Hide() end
	sx, sy = Camera.Screen(sx, sy, depth)
	local wide, tall = Camera.overlay:GetWidth(), Camera.overlay:GetHeight()
	if not (sx >= 0 and sx <= wide and sy >= 0 and sy <= tall) then return frame:Hide() end

	if not looked or now - looked >= LOOK or now < looked then
		looked = now
		local ex, ey, ez = Camera.Origin()
		-- a spot under the terrain is in a cave or a city below ground, where the ground above says nothing
		local ground = Terrain.Height(map, spot.x, spot.y)
		behind = ground ~= nil and height >= ground - FLOOR and Terrain.Blocked(map, ex, ey, ez + feet, spot.x, spot.y, z)
	end
	local want = behind and DIM or 1
	shade = shade and shade + max(-SHADE * dt, min(SHADE * dt, want - shade)) or want

	if kind == "finish" then
		local left = floor(away + 0.5)
		if left ~= yards then
			yards = left
			Say(detail, left == 1 and "1 yard left" or left .. " yards left")
		end
	end
	local scale = max(SMALLEST, min(1, sqrt(FULL / max(away, 1))))
	frame:SetScale(scale)
	frame:SetPoint("BOTTOM", Camera.overlay, "BOTTOMLEFT", sx / scale, sy / scale)
	frame:SetAlpha(shade * min(1, (RANGE - away) / FADE_OVER))
	icon:SetAlpha(max(0, min(1, (away - GONE) / (CLOSE - GONE))))
	frame:Show()
end

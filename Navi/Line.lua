-- The route drawn on the ground: a glowing ribbon with a pulse running along it, one quad per yard.
local _, Navi = ...

local abs, max, min, sqrt, floor, huge = math.abs, math.max, math.min, math.sqrt, math.floor, math.huge

local CORE, GLOW = 0.22, 0.55 -- half widths, yards
local START, REACH = 1.5, 150 -- yards of route ahead of the player the line starts and stops
local FADE_IN, FADE_OUT = 3, 12
local PULSE_EVERY, PULSE_SPEED, PULSE_HALF = 24, 14, 3
local BACK, AHEAD = 15, 25 -- samples around the last one that progress is looked for in
local SKIP = 0.1 -- yards a yard that jumping forward must gain, so a route beside itself is not taken early
local LOST, REJOIN, GAIN = 8, 5, 5 -- yards: when to look along the whole path, how near to move, how much nearer
local SEARCH_EVERY = 1 -- seconds
local TIE = 1 -- yards within which two places count as equally near
local NEAR = 0.6 -- yards in front of the camera where quads are cut off
local FADE = 0.6
local SOFT, SOFT_PX = 0.35, 4 -- the body's edge: how much of its half width, and at least how many pixels
local BESIDE = 0.8 -- yards over which a spot goes from nearer than the character to beyond them
local PIECES = 4 -- a yard of line near the body is drawn in this many
local RECHECK = 0.5 -- seconds between asking which continent we are on

local Line = { BLUE = { 0.10, 0.65, 1 } } -- the glow's colour, which the map's route shares
Navi.Line = Line

function Line.hidden() return false end

local Camera, Terrain = Navi.Camera, Navi.Terrain
local BLUE = Line.BLUE
local frame = CreateFrame("Frame", nil, Camera.overlay)
frame:SetAllPoints(Camera.overlay)

local function Usable(v) return v ~= nil and (not canaccessvalue or canaccessvalue(v)) end

local FLOOR = 4 -- yards the terrain may be from the walking height and still be the ground walked on
local STEEP = 1.5 -- yards a yard, more than can be walked up or down
local WALKABLE = 1.2 -- yards a yard, the steepest slope that can
local BLEND = 0.5 -- yards a yard, how fast the line leaves the terrain for the walking height and returns
local FILL = 80 -- samples whose terrain heights are looked up in a frame
local BUILD = 300 -- samples a new path is cut into in a frame
local SPOT = 3 -- yards of line one look for hills stands for
local LOOKS, LOOK_EVERY = 10, 0.1 -- looks a frame, and seconds a spot's answer is kept at least
local SHADE = 8 -- how fast a stretch goes behind a hill and comes out, of its strength a second
local POOL = 320 -- textures made while the game loads, so that no frame of a trip stops to make them
local LEAD = 30 -- yards past the end of the line that heights are kept ready
local KEEP = 5 -- samples behind the player that heights start from
local SIDE = 0.55 -- yards either side of the middle where the ground's slope across the line is taken
local BY = 8 -- yards off the line within which the feet go by what it does there
local MOST, EASE = 0.15, 4 -- yards the feet move in a frame at most, and a second while settling on a new height
local LEFT = 10 -- yards between frames that are a jump, not a walk
local AWAY = 0.5 -- seconds without a frame after which the feet start over

---------------------------------------------------------------- the path, a sample a yard
-- arrays: map, x, y, z (the route's height, false if unknown), arc (yards along), nx, ny (left), stretch (the first
-- and last sample on its continent), leg (which of the route's straight lines it is on). A new path is cut into
-- samples a few hundred a frame, and n of them are ready. Over terrain, ground holds the heights drawn at and on
-- whether that is the terrain; they are worked out as the player nears, from sample lo to hi.
local path
local revision
local progress -- index of the sample the player is at
local absent -- the continent the path was found to have nothing on
local searched -- when the whole path was last searched for a player who had left it
local continent, checked

-- heights for points without one, from the neighbours that have one; false where none do
local function Heights(points, along, first, last)
	local z, known = {}, nil
	for i = first, last do
		z[i] = points[i].z or false
		if z[i] then
			for j = (known or first - 1) + 1, i - 1 do
				z[j] = known and z[known] + (z[i] - z[known]) * (along[j] - along[known]) / max(along[i] - along[known], 1e-9)
					or z[i]
			end
			known = i
		end
	end
	for j = (known or last) + 1, last do z[j] = z[known] end
	return z
end

local room -- samples that may yet be made in this frame

-- Sample i, with the one after it made if its stretch has one, gets its sideways direction and is ready.
local function Ready(i)
	local stretch = path.stretch[i]
	local a, b = max(stretch.start, i - 1), min(#path.x, i + 1)
	if path.stretch[b] ~= stretch then b = i end
	local dx, dy = path.x[b] - path.x[a], path.y[b] - path.y[a]
	if dx * dx + dy * dy < 1e-6 then dx, dy = path.x[b] - path.x[i], path.y[b] - path.y[i] end
	local n = sqrt(dx * dx + dy * dy)
	if n > 0 then
		path.nx[i], path.ny[i] = -dy / n, dx / n
	else
		path.nx[i], path.ny[i] = 0, 0
	end
	path.n, stretch.stop = i, i
	room = room - 1
	if room <= 0 then coroutine.yield() end
end

-- one stretch of route on one continent, points first to last
local function Stretch(points, first, last, offset)
	local along = { [first] = 0 }
	for i = first + 1, last do
		local p, q = points[i - 1], points[i]
		along[i] = along[i - 1] + sqrt((q.x - p.x) ^ 2 + (q.y - p.y) ^ 2)
	end
	local z, length, map = Heights(points, along, first, last), along[last], points[first].map
	local head, leg = #path.x + 1, first
	local stretch = { start = head, stop = head - 1 }
	local started, newest -- the leg the newest sample is on, and its record
	local count = floor(length)
	if length - count > 1e-6 then count = count + 1 end
	for i = 0, count do
		local d = min(i, length)
		while leg < last - 1 and along[leg + 1] < d do leg = leg + 1 end
		local p, q = points[leg], points[min(leg + 1, last)]
		local span = (along[min(leg + 1, last)] - along[leg])
		local t = span > 0 and (d - along[leg]) / span or 0
		local height = z[leg] and z[leg] + (z[min(leg + 1, last)] - z[leg]) * t
		local n = #path.x + 1
		path.map[n], path.x[n], path.y[n] = map, p.x + (q.x - p.x) * t, p.y + (q.y - p.y) * t
		path.z[n], path.arc[n], path.stretch[n] = height, offset + d, stretch
		local before = newest
		if started ~= leg then
			started = leg
			local to = min(leg + 1, last)
			newest = { first = n, from = p, to = points[to], fromZ = z[leg], toZ = z[to] }
			path.legs[#path.legs + 1] = newest
		end
		newest.last, path.leg[n] = n, #path.legs
		if before and before ~= newest then before.done = true end
		if n > head then Ready(n - 1) end
	end
	newest.done = true
	Ready(#path.x)
	return offset + length
end

local function Cut(points)
	local first, offset = 1, 0
	for i = 1, #points do
		if i == #points or points[i + 1].map ~= points[i].map then
			offset = Stretch(points, first, i, offset)
			first = i + 1
		end
	end
	path.cut = nil
end

local function Resample(points)
	path = { map = {}, x = {}, y = {}, z = {}, arc = {}, nx = {}, ny = {}, stretch = {}, leg = {}, legs = {}, n = 0 }
	path.cut, path.points = coroutine.wrap(Cut), points
end

-- makes more of a new path's samples
local function Grow()
	if not path.cut then return end
	room = BUILD
	path.cut(path.points)
end

---------------------------------------------------------------- the ground
local function Near(t, z) return not z or abs(t - z) <= FLOOR end

-- whether both ends of a leg are on the terrain and it can be walked all the way between: then the whole leg is on
-- the ground, however far the straight line between its ends runs over or under it
local function Walked(leg, map)
	local from, to = Terrain.Height(map, leg.from.x, leg.from.y), Terrain.Height(map, leg.to.x, leg.to.y)
	if not (from and to and leg.fromZ and Near(from, leg.fromZ) and Near(to, leg.toZ)) then return false end
	local t, last = path.terrain, from
	for i = leg.first, leg.last do
		if not t[i] or abs(t[i] - last) > STEEP then return false end
		last = t[i]
	end
	return abs(to - last) <= STEEP
end

-- how the terrain rises to the line's left, a yard: the ribbon leans with it
local function Across(i, map)
	local x, y, nx, ny = path.x[i], path.y[i], path.nx[i] * SIDE, path.ny[i] * SIDE
	local left, right = Terrain.Height(map, x + nx, y + ny), Terrain.Height(map, x - nx, y - ny)
	if not (left and right) then return 0 end
	return max(-1, min(1, (left - right) / (2 * SIDE)))
end

local function Level(leg)
	local ground, on, z, t = path.ground, path.on, path.z, path.terrain
	local walked = Walked(leg, path.map[leg.first])
	for i = leg.first, leg.last do
		local before = i > path.lo and i > path.stretch[i].start and ground[i - 1] or nil
		on[i] = t[i] and (walked or Near(t[i], z[i])) and true or false
		if not on[i] then path.across[i] = 0 end
		if on[i] then
			ground[i] = t[i]
			-- coming back to the terrain: the samples before climb to meet it
			local short = before and not on[i - 1] and t[i] - before or 0
			local k, lift = i - 1, abs(short) - BLEND
			while lift > 0 and k >= path.lo and k >= path.stretch[i].start and not on[k] and ground[k] do
				ground[k] = ground[k] + (short > 0 and lift or -lift)
				k, lift = k - 1, lift - BLEND
			end
		elseif z[i] then
			local height = z[i]
			if before then
				local off = before - (z[i - 1] or before)
				height = height + (off > 0 and max(0, off - BLEND) or min(0, off + BLEND))
				height = max(before - STEEP, min(before + STEEP, height))
			end
			ground[i] = height
		else
			ground[i] = before or false
		end
	end
end

-- works the heights out from a little behind the player to past the end of the line, a few each frame
local function Prepare(segment, map)
	local first = max(path.stretch[segment].start, segment - KEEP)
	if not path.lo or segment < path.lo or first > path.hi + 1 then
		path.lo = path.legs[path.leg[first]].first
		path.hi, path.filled = path.lo - 1, path.lo - 1
	end
	local need, last, budget = path.arc[segment] + REACH + LEAD, path.stretch[segment].stop, FILL
	while path.hi < last and (path.hi < segment or path.arc[path.hi] < need) do
		local leg = path.legs[path.leg[path.hi + 1]]
		if not leg.done then return end -- still being cut into samples
		while path.filled < leg.last and budget > 0 do
			local i = path.filled + 1
			path.terrain[i] = Terrain.Height(map, path.x[i], path.y[i]) or false
			path.across[i] = path.terrain[i] and Across(i, map) or 0
			path.filled, budget = i, budget - 1
		end
		if path.filled < leg.last then return end
		Level(leg)
		path.hi = leg.last
	end
end

-- The height of the player's feet, which the walking map gives only to a yard and a cell of 8 yards. They stand on
-- the terrain where that is the same floor, else go by the line or the walking map, and never step.
local feetMap, feetX, feetY, feetTime, feetSource, feetTarget, feetOff

local function Feet(map, x, y, walk, segment, fraction, distance, now)
	local terrain = Terrain and Terrain.Height(map, x, y)
	local heights = path.ground or path.z
	local line, on = nil, false
	if not path.ground or (path.hi and segment >= path.lo and segment <= path.hi) then
		local a = heights[segment]
		local b = segment < path.stretch[segment].stop and (not path.ground or segment < path.hi) and heights[segment + 1]
		line = a and (b and a + (b - a) * fraction or a) or nil
		on = b and terrain and distance <= BY and path.on[segment] and path.on[segment + 1]
			and abs(terrain - line) <= FLOOR + distance -- a slope may part them, a bridge more than that
	end
	local target, source
	-- where the walking map does not know the floor, the route's height stands in for it
	if terrain and (on or Near(terrain, walk or line)) then
		target, source = terrain, "terrain"
	elseif line and distance <= BY and (not walk or abs(line - walk) <= FLOOR) then
		target, source = line, "line"
	else
		target, source = walk or line, "walk"
	end
	if not target then return 0 end

	local off = 0
	local moved = feetMap == map and sqrt((x - feetX) ^ 2 + (y - feetY) ^ 2)
	if moved and moved <= LEFT and now >= feetTime and now - feetTime <= AWAY then
		off = feetOff
		local change = target - feetTarget
		-- only ground that can be walked moves the feet fast, and only as fast as they cross it
		if source ~= feetSource or abs(change) > max(MOST, source == "terrain" and WALKABLE * moved or 0) then
			off, change = off - change, 0
		end
		local settle = min(EASE * (now - feetTime), max(MOST - abs(change), 0))
		off = off > 0 and max(0, off - settle) or min(0, off + settle)
	end
	feetMap, feetX, feetY, feetTime, feetSource, feetTarget, feetOff = map, x, y, now, source, target, off
	return target + off
end

---------------------------------------------------------------- quads
local pool, used, shown = {}, 0, 0

local function Make(i)
	local t = frame:CreateTexture(nil, "ARTWORK")
	t:SetTexture("Interface\\Buttons\\WHITE8X8")
	t:SetSize(1, 1)
	t:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 0, 0)
	t:Hide()
	pool[i] = t
	return t
end
for i = 1, POOL do Make(i) end

local function Quad(layer, r, g, b, a, x1, y1, x2, y2, x3, y3, x4, y4) -- near left, near right, far left, far right
	used = used + 1
	local t = pool[used] or Make(used)
	t:SetDrawLayer("ARTWORK", layer)
	t:SetVertexColor(r, g, b, a)
	t:SetVertexOffset(1, x3, y3 - 1) -- upper left
	t:SetVertexOffset(2, x1, y1) -- lower left
	t:SetVertexOffset(3, x4 - 1, y4 - 1) -- upper right
	t:SetVertexOffset(4, x2 - 1, y2) -- lower right
	t:Show()
end

local function HideFrom(first)
	for i = first, shown do pool[i]:Hide() end
	shown = first - 1
end

-- a cross-section of the ribbon in camera terms: its middle, and one yard to the left of it
local nearer, farther = {}, {}
local width, height = 0, 0 -- of the screen

-- the section at t of the way from sample i to the next
local function Section(s, i, t, feet)
	local j = t > 0 and i + 1 or i
	local x, y = path.x[i] + (path.x[j] - path.x[i]) * t, path.y[i] + (path.y[j] - path.y[i]) * t
	local nx, ny = path.nx[i] + (path.nx[j] - path.nx[i]) * t, path.ny[i] + (path.ny[j] - path.ny[i]) * t
	local heights = path.ground or path.z
	local z = heights[i] and heights[i] + (heights[j] - heights[i]) * t - feet or 0
	local across = path.across
	local lean = across and across[i] and across[i] + ((across[j] or across[i]) - across[i]) * t or 0
	local r, u, d = Camera.View(x, y, z)
	local lr, lu, ld = Camera.View(x + nx, y + ny, z + lean)
	s[1], s[2], s[3], s[4], s[5], s[6], s[7], s[8] = r, u, d, lr - r, lu - u, ld - d, nx, ny
end

-- one edge of the ribbon between the two sections, on screen, cut off just in front of the camera
local function Edge(offset)
	local ar, au, ad = nearer[1] + offset * nearer[4], nearer[2] + offset * nearer[5], nearer[3] + offset * nearer[6]
	local br, bu, bd = farther[1] + offset * farther[4], farther[2] + offset * farther[5], farther[3] + offset * farther[6]
	if ad < NEAR and bd < NEAR then return end
	if ad < NEAR then
		local t = (NEAR - ad) / (bd - ad)
		ar, au, ad = ar + t * (br - ar), au + t * (bu - au), NEAR
	elseif bd < NEAR then
		local t = (NEAR - bd) / (ad - bd)
		br, bu, bd = br + t * (ar - br), bu + t * (au - bu), NEAR
	end
	local x1, y1 = Camera.Screen(ar, au, ad)
	local x2, y2 = Camera.Screen(br, bu, bd)
	return x1, y1, x2, y2
end

local function Strip(layer, half, r, g, b, a)
	local x1, y1, x3, y3 = Edge(half)
	local x2, y2, x4, y4 = Edge(-half)
	if not (x1 and x2) then return end
	local left, right, bottom, top = min(x1, x2, x3, x4), max(x1, x2, x3, x4), min(y1, y2, y3, y4), max(y1, y2, y3, y4)
	if right < 0 or left > width or top < 0 or bottom > height then return end
	-- grazing the camera throws corners so far out that the quad smears across the screen
	if left < -4 * width or right > 4 * width or bottom < -4 * height or top > 4 * height then return end
	Quad(layer, r, g, b, a, x1, y1, x2, y2, x3, y3, x4, y4)
end

---------------------------------------------------------------- hills
-- The line is drawn over hills too, so each spot of it is looked for from the camera, a few spots a frame, and what
-- is behind the ground is faded out. Only terrain on both sides: under a bridge, in a cave or in a building the
-- ground above says nothing.
local shaded -- the last frame's time, for the fading

local function Look(segment, map, feet, now, onTerrain)
	local dt = shaded and max(0, min(0.1, now - shaded)) or 0
	shaded = now
	if not (path.ground and path.hi and onTerrain) then
		path.hidden = nil
		return
	end
	if not path.hidden then path.hidden, path.looked, path.shade, path.cursor = {}, {}, {}, nil end
	local first = floor(segment / SPOT)
	local last = floor(min(path.hi, segment + REACH) / SPOT)
	local ex, ey, ez = Camera.Origin()
	ez = ez + feet
	local spot = path.cursor
	if not spot or spot < first or spot > last then spot = first end
	local looks = LOOKS
	for _ = first, last do
		local i = max(1, min(path.hi, spot * SPOT + 1))
		local at = path.looked[spot]
		if not at or now - at >= LOOK_EVERY or now < at then
			if looks == 0 then break end
			looks = looks - 1
			path.looked[spot] = now
			local behind = path.on[i] and Terrain.Blocked(map, ex, ey, ez, path.x[i], path.y[i], path.ground[i]) or false
			-- a spot seen for the first time starts as it is found
			if path.hidden[spot] == nil then path.shade[spot] = behind and 0 or 1 end
			path.hidden[spot] = behind
		end
		spot = spot < last and spot + 1 or first
	end
	path.cursor = spot
	for k = first, last do
		local shade = path.shade[k]
		if shade then
			local want = path.hidden[k] and 0 or 1
			path.shade[k] = shade + max(-SHADE * dt, min(SHADE * dt, want - shade))
		end
	end
end

---------------------------------------------------------------- the character
-- The line is drawn over everything, so what lies beyond the character and behind their body on screen is faded out.
local body = { on = false } -- the body on screen: from the feet to the head, and half its width

local function Stand(x, y)
	body.on = false
	local height, wide = Camera.Body()
	if wide <= 0 then return end
	local r, u, d = Camera.View(x, y, 0)
	local hr, hu, hd = Camera.View(x, y, height)
	local ox, oy = Camera.Origin()
	local away = sqrt((x - ox) ^ 2 + (y - oy) ^ 2)
	if d < NEAR or hd < NEAR or away < 1e-6 then return end
	body.x, body.y = Camera.Screen(r, u, d)
	local headX, headY = Camera.Screen(hr, hu, hd)
	body.dx, body.dy = headX - body.x, headY - body.y
	body.radius = abs(Camera.Screen((r + hr) / 2 + wide / 2, (u + hu) / 2, (d + hd) / 2)
		- Camera.Screen((r + hr) / 2, (u + hu) / 2, (d + hd) / 2))
	body.soft = max(SOFT_PX, body.radius * SOFT)
	body.playerX, body.playerY = x, y
	body.alongX, body.alongY = (x - ox) / away, (y - oy) / away -- away from the camera, level
	body.on = true
end

-- pixels from the body's middle line
local function Off_body(sx, sy)
	local span = body.dx * body.dx + body.dy * body.dy
	local t = span > 0 and max(0, min(1, ((sx - body.x) * body.dx + (sy - body.y) * body.dy) / span)) or 0
	return sqrt((sx - body.x - t * body.dx) ^ 2 + (sy - body.y - t * body.dy) ^ 2)
end

-- the part of the line's strength left at a spot: on screen at sx, sy, on the ground at x, y
local function Clear_of_body(sx, sy, x, y)
	local ahead = (x - body.playerX) * body.alongX + (y - body.playerY) * body.alongY
	local beyond = max(0, min(1, 0.5 + ahead / BESIDE))
	if beyond == 0 then return 1 end
	local inside = max(0, min(1, (body.radius + body.soft - Off_body(sx, sy)) / (2 * body.soft)))
	return 1 - beyond * inside * inside * (3 - 2 * inside)
end

---------------------------------------------------------------- drawing
local function Continent(now)
	if not checked or now - checked >= RECHECK or now < checked then
		continent, checked = Camera.Player(), now
	end
	return continent
end

local function Off(i, x, y) return sqrt((path.x[i] - x) ^ 2 + (path.y[i] - y) ^ 2) end

-- The next sample that could be within reach, going by step. Samples are at most a yard of route apart, so one
-- d yards off has none within reach for the next d - reach.
local function Onward(i, d, reach, step)
	local k = floor(d - reach)
	if k <= 1 then return i + step end
	if step > 0 then return min(i + k, path.stretch[i].stop + 1) end
	return max(i - k, path.stretch[i].start - 1)
end

local function FirstWithin(map, x, y, i, step, reach)
	while i >= 1 and i <= path.n do
		if path.map[i] ~= map then
			i = step > 0 and path.stretch[i].stop + 1 or path.stretch[i].start - 1
		else
			local d = Off(i, x, y)
			if d <= reach then return i end
			i = Onward(i, d, reach, step)
		end
	end
end

-- The best place on the whole path within limit, and the yards to the nearest. Of places about as near as each
-- other: the earliest ahead of sample `from`, else the latest behind it.
local function Search(map, x, y, from, limit)
	local i, least, found = 1, limit, false
	while i <= path.n do
		if path.map[i] ~= map then
			i = path.stretch[i].stop + 1
		else
			local d = Off(i, x, y)
			if d <= least then least, found = d, true end
			i = Onward(i, d, least + TIE, 1)
		end
	end
	if not found then return end
	local step = 1
	i = FirstWithin(map, x, y, from + 1, 1, least + TIE)
	if not i then
		step, i = -1, FirstWithin(map, x, y, from, -1, least + TIE)
	end
	-- on to the closest sample of that place
	while i + step >= path.stretch[i].start and i + step <= path.stretch[i].stop and Off(i + step, x, y) < Off(i, x, y) do
		i = i + step
	end
	return i, least
end

-- the sample the player is at, searching the whole path only when there is no last one to start from
local function Track(map, x, y)
	if progress and path.map[progress] ~= map then progress = nil end
	if not progress then
		if absent == map then return end
		progress = Search(map, x, y, 0, huge)
		if not progress and not path.cut then absent = map end
		return progress
	end
	local best, least
	for i = max(1, progress - BACK), min(path.n, progress + AHEAD) do
		if path.map[i] == map then
			local score = Off(i, x, y)
			if i > progress + 1 then score = score + SKIP * (i - progress - 1) end
			if not least or score < least then best, least = i, score end
		end
	end
	progress = best
	return best
end

-- how far along segment i the player is, and how far from it
local function Along(i, x, y)
	local ax, ay = path.x[i], path.y[i]
	local dx, dy = path.x[i + 1] - ax, path.y[i + 1] - ay
	local span = dx * dx + dy * dy
	local t = span > 0 and max(0, min(1, ((x - ax) * dx + (y - ay) * dy) / span)) or 0
	return t, sqrt((x - ax - t * dx) ^ 2 + (y - ay - t * dy) ^ 2)
end

-- the segment (by its first sample) and fraction of it nearest the player, and the yards to it
local function Nearest(i, x, y)
	local segment, fraction, distance = i, 0, sqrt((path.x[i] - x) ^ 2 + (path.y[i] - y) ^ 2)
	for j = i - 1, i do
		if j >= 1 and path.stretch[j] == path.stretch[i] and j < path.stretch[j].stop then
			local t, d = Along(j, x, y)
			if d <= distance then segment, fraction, distance = j, t, d end
		end
	end
	return segment, fraction, distance
end

local function Near_body()
	if nearer[3] < NEAR or farther[3] < NEAR then return false end
	local x1, y1 = Camera.Screen(nearer[1], nearer[2], nearer[3])
	local x2, y2 = Camera.Screen(farther[1], farther[2], farther[3])
	local reach = body.radius + body.soft + sqrt((x2 - x1) ^ 2 + (y2 - y1) ^ 2) / 2
	return Off_body((x1 + x2) / 2, (y1 + y2) / 2) <= reach
end

-- the two strips between the sections, which lie about t of the way from sample i to the next, mid yards along
local function Paint(i, t, mid, from, to, feet, now)
	local heights = path.ground or path.z
	local x = path.x[i] + (path.x[i + 1] - path.x[i]) * t
	local y = path.y[i] + (path.y[i + 1] - path.y[i]) * t
	local z = heights[i] and heights[i] + (heights[i + 1] - heights[i]) * t or feet
	-- where the route turns straight back the two ends face opposite ways, and the quad would be a bow tie
	local twisted = nearer[7] * farther[7] + nearer[8] * farther[8] < 0
	if twisted or Line.hidden(x, y, z) then return end
	local fade = min(1, (to - mid) / FADE_OUT) * min(1, (mid - from) / FADE_IN)
	local depth = (nearer[3] + farther[3]) / 2
	if body.on and depth >= NEAR then
		local sx, sy = Camera.Screen((nearer[1] + farther[1]) / 2, (nearer[2] + farther[2]) / 2, depth)
		fade = fade * Clear_of_body(sx, sy, x, y)
	end
	if path.hidden then
		fade = fade * (path.shade[floor(i / SPOT)] or 1)
		if fade <= 0 then return end
	end
	local pulse = max(0, 1 - abs((mid - now * PULSE_SPEED) % PULSE_EVERY - PULSE_HALF) / PULSE_HALF)
	Strip(1, GLOW, BLUE[1], BLUE[2], BLUE[3], 0.30 * fade)
	Strip(2, CORE, 0.35 + 0.65 * pulse, 0.85 + 0.15 * pulse, 1, 0.85 * fade)
end

local function Ribbon(segment, fraction, feet, now)
	Line.feet = feet -- the height the line is drawn from
	local arc, last = path.arc, path.stretch[segment].stop
	local at = arc[segment]
	if fraction > 0 then at = at + fraction * (arc[segment + 1] - at) end
	local from, to = at + START, min(arc[last], at + REACH)
	local heights = path.ground or path.z
	if path.ground then last = min(last, path.hi or 0) end

	local i = segment
	while i < last and arc[i + 1] <= from do i = i + 1 end
	local joined = false -- the far section of the last segment is this one's near section
	while i < last and arc[i] < to do
		local length = arc[i + 1] - arc[i]
		local a, b = max(arc[i], from), min(arc[i + 1], to)
		if b - a > 1e-6 then
			local ta, tb = (a - arc[i]) / length, (b - arc[i]) / length
			if joined then
				nearer, farther = farther, nearer
			else
				Section(nearer, i, ta, feet)
			end
			Section(farther, i, tb, feet)
			joined = true

			-- near the body a yard is too coarse: its edge would show as steps along the line
			local pieces = body.on and Near_body() and PIECES or 1
			for k = 1, pieces do
				local t = ta + (tb - ta) * k / pieces
				if pieces > 1 then
					if k > 1 then nearer, farther = farther, nearer end
					Section(farther, i, t, feet)
				end
				local half = (tb - ta) / pieces / 2
				Paint(i, t - half, a + (b - a) * (k - 0.5) / pieces, from, to, feet, now)
			end
		else
			joined = false
		end
		i = i + 1
	end
end

function Line.Draw(x, y, feet, now)
	used = 0
	local distance
	if path then Grow() end
	local map = path and Usable(x) and Usable(y) and Usable(now) and Continent(now)
	local i = map and Track(map, x, y)
	if i then
		local segment, fraction
		segment, fraction, distance = Nearest(i, x, y)
		-- the window only follows; after a short cut the player may be somewhere else along the path altogether
		if distance > LOST and (not searched or now - searched >= SEARCH_EVERY or now < searched) then
			searched = now
			local found, least = Search(map, x, y, progress, REJOIN)
			if found and distance - least >= GAIN then
				progress = found
				segment, fraction, distance = Nearest(found, x, y)
			end
		end
		width, height = Camera.overlay:GetWidth(), Camera.overlay:GetHeight()
		if (feet == nil or Usable(feet)) and Usable(width) and Usable(height) then
			if Terrain and Terrain.Has(map) then
				if not path.ground then path.ground, path.on, path.terrain, path.across = {}, {}, {}, {} end
				Prepare(segment, map)
			end
			local standing = Feet(map, x, y, feet, segment, fraction, distance, now)
			Stand(x, y)
			Look(segment, map, standing, now, path.ground and feetSource == "terrain")
			Ribbon(segment, fraction, standing, now)
		end
	end
	HideFrom(used + 1)
	return distance
end

function Line.Hide() HideFrom(1) end

---------------------------------------------------------------- setting and clearing
-- its own frame, so that the fade finishes even if the line is no longer drawn
local fader = CreateFrame("Frame", nil, UIParent)
local faded, whenFaded = 0, nil

local function EndFade()
	local done = whenFaded
	whenFaded = nil
	fader:SetScript("OnUpdate", nil)
	frame:SetAlpha(1)
	return done
end

local function Clear()
	path, revision, progress, absent, searched, checked = nil, nil, nil, nil, nil, nil
	Line.Hide()
end

-- a new path drops a fade under way; clearing finishes it
function Line.SetPath(points, newRevision)
	if points and #points > 0 then
		if newRevision ~= nil and newRevision == revision then return end
		EndFade()
		Clear()
		Resample(points)
		revision = newRevision
	else
		local done = EndFade()
		Clear()
		if done then done() end
	end
end

local function Fade(_, dt)
	faded = faded + dt
	if faded < FADE - 1e-6 then
		frame:SetAlpha(1 - faded / FADE)
		return
	end
	local done = EndFade()
	Clear()
	if done then done() end
end

function Line.FadeOut(done)
	faded, whenFaded = 0, done
	fader:SetScript("OnUpdate", Fade)
end

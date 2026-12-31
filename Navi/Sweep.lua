-- Where the ground line is drawn, which is not quite where the route is: the route without its corners, fixed in the
-- world, and from the player one long sweep over to that. Only the drawing: progress, distances and planning stay on the route.
local _, Navi = ...

local abs, max, min, sqrt, floor, ceil = math.abs, math.max, math.min, math.sqrt, math.floor, math.ceil

local Sweep = {}
Navi.Sweep = Sweep

local STAIR = 0.8 -- yards one can step up at once
local STEP = 1.2 -- yards the ground may rise or fall in half a yard along the line
local BANK = 0.9 -- and along the softer line, which has the route to keep to instead
local WALL = 2 -- how near a wall is (Walls.Near) where there can be one in the way

---------------------------------------------------------------- the softer line
-- Every sample of the path is averaged with those on either side of it, the nearer the more. Over how many yards is up to
-- what is there: no wall, no ledge, not far from the route, and it changes slowly along the path. What has been settled is
-- never changed again, so the line lies still.
local WIDTHS = { 8, 6.5, 5, 3.5, 2.5, 1.5 } -- yards either side, the widest that will do; else the route itself
local CHANGE = 0.5 -- yards that may change by, a yard
local STRAYS = 3 -- yards it may lie from the route
local ONWARD = 0.55 -- of the yards averaged over, how many the route gets on: less, and it turns back on itself
local AHEAD = 16 -- samples ahead that have a say in a sample's width
local SETTLED = 24 -- samples behind the last one tried that nothing changes any more
local AT_ONCE = 45 -- samples ahead of the player that come before all else
local TAPER = 8 -- samples over which it goes back to the route where it is not worked out yet
local FIRST, LATER = AT_ONCE + TAPER + AHEAD + SETTLED, 8 -- samples worked out in a frame: so far past the player at once, and the rest

Sweep.needs = 0 -- yards past the end of the line that its heights have to be known for all this
local version = 0 -- of the widths: another makes the softer line anew

local function Average(path, i, width)
	local x, y = path.x, path.y
	local stretch = path.stretch[i]
	local first, last = stretch.start, stretch.stop
	local all, sx, sy = 1, x[i], y[i]
	for j = 1, ceil(width) - 1 do
		local w = 1 - j / width
		local a, b = i - j, i + j
		-- past an end it goes on as if turned about there: so the ends stay, and a corner just after one is softened too
		if a >= first then sx, sy = sx + w * x[a], sy + w * y[a]
		else sx, sy = sx + w * (2 * x[first] - x[2 * first - a]), sy + w * (2 * y[first] - y[2 * first - a]) end
		if b <= last then sx, sy = sx + w * x[b], sy + w * y[b]
		else sx, sy = sx + w * (2 * x[last] - x[2 * last - b]), sy + w * (2 * y[last] - y[2 * last - b]) end
		all = all + 2 * w
	end
	return sx / all, sy / all
end

-- whether a wall is between two spots half a yard apart at most, next to one: in small steps, or it may slip past a wall's end aslant
local FINE = 4 -- parts
local function Blocked(map, x, y, h, x2, y2, h2)
	local Between = Navi.Walls.Between
	local dx, dy, dh = (x2 - x) / FINE, (y2 - y) / FINE, (h2 - h) / FINE
	for _ = 1, FINE do
		if Between(map, x, y, h, x + dx, y + dy, h + dh) then return true end
		x, y, h = x + dx, y + dy, h + dh
	end
	return false
end

-- Whether one can walk straight from a spot at height h to another: how high they are there then, or nothing.
local function Walk(map, x, y, h, x2, y2)
	local Terrain, Walls = Navi.Terrain, Navi.Walls
	local walls = Walls and Walls.Has(map)
	local n = max(1, ceil(sqrt((x2 - x) ^ 2 + (y2 - y) ^ 2) / 0.25))
	local dx, dy, before = (x2 - x) / n, (y2 - y) / n, h
	for _ = 1, n do
		local x1, y1 = x + dx, y + dy
		local to = Terrain.Floor(map, x1, y1, h, STAIR)
		if not to or abs(to - h) > STAIR or abs(to - before) > BANK then return end
		if walls and (Walls.Near(map, x, y, h) >= WALL or Walls.Near(map, x1, y1, to) >= WALL)
			and Blocked(map, x, y, h, x1, y1, to) then return end
		x, y, h, before = x1, y1, to, h
	end
	return h
end

-- whether the floors under the path are known; elsewhere there is nothing to go by
local function Floored(path) return path.ground and Navi.Terrain.Floor and true or false end

-- The floor at a spot of the line's, or its own height where the ground may be a floor's that is missing from the data.
local function Known(map, x, y, z)
	local Floor = Navi.Terrain.Floor
	if not Floor then return z end
	local height, sure, own = Floor(map, x, y, z, STAIR)
	return height and (sure or own) and height or z
end

-- the floor under the route at sample i
local function Under(path, map, i)
	local height = path.ground[i]
	return height and Navi.Terrain.Floor(map, path.x[i], path.y[i], height, STAIR)
end

-- Whether sample i may lie at x, y, and how much higher it is there than on the route
local function Fits(path, map, i, x, y, width)
	local px, py = path.x[i], path.y[i]
	local off = (x - px) ^ 2 + (y - py) ^ 2
	if off < 1e-8 then return true, 0 end
	if off > STRAYS * STRAYS then return false end
	local stretch, n = path.stretch[i], ceil(width) - 1
	local a, b = max(stretch.start, i - n), min(stretch.stop, i + n)
	if (path.x[b] - path.x[a]) ^ 2 + (path.y[b] - path.y[a]) ^ 2 < (ONWARD * (path.arc[b] - path.arc[a])) ^ 2 then return false end
	if not Floored(path) then return true, 0 end
	local under = Under(path, map, i)
	local h = under and Walk(map, px, py, under, x, y)
	if not h then return false end
	-- no nearer to a wall than the route is, but for a yard's room
	local Walls = Navi.Walls
	if Walls and Walls.Has(map) then
		local by = Walls.Near(map, x, y, h)
		if by >= WALL and by > Walls.Near(map, px, py, under) then return false end
	end
	local _, sure, own = Navi.Terrain.Floor(map, x, y, h, 0.01)
	return true, (sure or own) and h - under or 0
end

-- the widths next to one that was lowered follow it; the first sample changed
local function Spread(soft, i)
	local wide, low = soft.wide, i
	for j = i - 1, soft.ready + 1, -1 do
		if wide[j] <= wide[j + 1] + CHANGE then break end
		wide[j], low = wide[j + 1] + CHANGE, j
	end
	for j = i + 1, soft.tried do
		if wide[j] <= wide[j - 1] + CHANGE then break end
		wide[j] = wide[j - 1] + CHANGE
	end
	return low
end

local function Narrower(width)
	for _, less in ipairs(WIDTHS) do
		if less < width - 1e-6 then return less end
	end
	return 0
end

-- puts sample i where its width has it; whether that can be walked, and on from the one before it
local function Put(path, soft, map, i)
	local width = soft.wide[i]
	local x, y, rise = path.x[i], path.y[i], 0
	if width >= 1 then
		x, y = Average(path, i, width)
		local fits
		fits, rise = Fits(path, map, i, x, y, width)
		if not fits then return false end
	end
	path.sx[i], path.sy[i], path.rises[i] = x, y, rise
	if i == soft.from or not Floored(path) then return true end
	local bx, by = path.sx[i - 1], path.sy[i - 1]
	if width < 1 and soft.wide[i - 1] < 1
		or (x - path.x[i]) ^ 2 + (y - path.y[i]) ^ 2 < 1e-8 and (bx - path.x[i - 1]) ^ 2 + (by - path.y[i - 1]) ^ 2 < 1e-8 then return true end
	local before, here = path.ground[i - 1], path.ground[i]
	if not (before and here) then return false end
	local h = Walk(map, bx, by, before + path.rises[i - 1], x, y)
	return h ~= nil and abs(h - here - rise) <= STAIR
end

-- Whether there is nothing in the way, and no ledge, for a yard to either side of the softer line at sample i.
local function Open(path, map, i)
	local height = path.ground and path.ground[i]
	if not (height and Floored(path)) then return false end
	local Terrain, Walls = Navi.Terrain, Navi.Walls
	local x, y, nx, ny = path.sx[i], path.sy[i], path.snx[i], path.sny[i]
	height = height + path.rises[i]
	if Walls and Walls.Has(map) and Walls.Near(map, x, y, height) > 0 then return false end
	local left, right = Terrain.Floor(map, x + nx, y + ny, height, STAIR), Terrain.Floor(map, x - nx, y - ny, height, STAIR)
	return left and right and abs(left - height) <= STAIR and abs(right - height) <= STAIR or false
end

-- Works more of it out, a little a frame. True once there is enough for the player's place at sample `segment`.
function Sweep.Soften(path, map, segment)
	local ground = path.ground
	local soft, stretch = path.soft, path.stretch[segment]
	local start = ground and path.lo or max(stretch.start, segment - AHEAD)
	if not start then return false end
	if not soft or soft.version ~= version or soft.stretch ~= stretch or segment < soft.from or (ground and soft.from ~= path.lo) or segment > soft.tried + AT_ONCE then
		if not path.sx then path.sx, path.sy, path.rises, path.snx, path.sny, path.open = {}, {}, {}, {}, {}, {} end
		start = max(start, stretch.start)
		soft = { version = version, stretch = stretch, from = start, tried = start - 1, put = start - 1, ready = start - 1, whole = start - 1, wide = {} }
		path.soft = soft
	end
	if soft.ready == stretch.stop and not path.cut then return true end
	-- a new path's stretch may still be growing
	local ended = not path.cut or path.stretch[path.n + 1] and path.stretch[path.n + 1] ~= stretch
	local top = ended and stretch.stop or stretch.stop - AHEAD
	if ground then
		ended = ended and path.hi >= stretch.stop
		top = min(top, path.hi)
	end
	local wide = soft.wide
	local budget = soft.ready < min(segment + AT_ONCE + TAPER, stretch.stop) and max(LATER, min(FIRST + AHEAD, segment + FIRST - soft.tried)) or LATER
	while budget > 0 and soft.tried < top do
		local i = soft.tried + 1
		local width, length = 0, stretch.stop - stretch.start
		for _, one in ipairs(WIDTHS) do
			if one <= length then
				local x, y = Average(path, i, one)
				if Fits(path, map, i, x, y, one) then
					width = one
					break
				end
			end
		end
		wide[i], soft.tried, budget = i > soft.from and min(width, wide[i - 1] + CHANGE) or width, i, budget - 1
		Spread(soft, i)
	end
	local last = ended and soft.tried == stretch.stop and stretch.stop or soft.tried - AHEAD
	while soft.put < last do
		local i = soft.put + 1
		if Put(path, soft, map, i) or wide[i] == 0 and (i - 1 <= soft.ready or wide[i - 1] == 0) then
			soft.put = i
		else
			local low = i
			if wide[i] > 0 then
				wide[i] = Narrower(wide[i])
				low = Spread(soft, i)
			end
			if i - 1 > soft.ready and wide[i - 1] > wide[i] then
				wide[i - 1] = wide[i]
				low = min(low, Spread(soft, i - 1))
			end
			soft.put = max(soft.ready, low - 1)
		end
	end
	local all = ended and soft.put == stretch.stop
	local ready = all and stretch.stop or max(soft.ready, soft.put - SETTLED)
	for i = soft.ready + 1, ready do
		local a, b = max(soft.from, i - 1), min(all and stretch.stop or soft.put, i + 1)
		local dx, dy = path.sx[b] - path.sx[a], path.sy[b] - path.sy[a]
		local n = sqrt(dx * dx + dy * dy)
		if n > 1e-3 then path.snx[i], path.sny[i] = -dy / n, dx / n else path.snx[i], path.sny[i] = path.nx[i], path.ny[i] end
		path.open[i] = Open(path, map, i)
	end
	soft.ready, soft.whole = ready, all and ready or ready - TAPER
	return all or ready >= min(segment + AT_ONCE + TAPER, stretch.stop)
end

-- how much of the way over to the softer line sample i is drawn at
local function Share(soft, i)
	if i <= soft.whole then return i >= soft.from and 1 or 0 end
	return i < soft.ready and (soft.ready - i) / TAPER or 0
end

-- The place t of the way from sample i to the next on the softer line, what it is higher than the route, and the
-- direction to its left.
local function Softly(path, i, t)
	local j = t > 0 and i + 1 or i
	local x, y, nx, ny, soft = path.x, path.y, path.nx, path.ny, path.soft
	if soft and i >= soft.from and j <= soft.whole then
		x, y, nx, ny = path.sx, path.sy, path.snx, path.sny
		local rises = path.rises
		return x[i] + (x[j] - x[i]) * t, y[i] + (y[j] - y[i]) * t, rises[i] + (rises[j] - rises[i]) * t,
			nx[i] + (nx[j] - nx[i]) * t, ny[i] + (ny[j] - ny[i]) * t
	end
	local rx, ry = x[i] + (x[j] - x[i]) * t, y[i] + (y[j] - y[i]) * t
	local rnx, rny = nx[i] + (nx[j] - nx[i]) * t, ny[i] + (ny[j] - ny[i]) * t
	if not soft or i < soft.from or i >= soft.ready then return rx, ry, 0, rnx, rny end
	local a, b = Share(soft, i) * (1 - t), Share(soft, j) * t
	rx, ry = rx + (path.sx[i] - x[i]) * a, ry + (path.sy[i] - y[i]) * a
	rnx, rny = rnx + (path.snx[i] - nx[i]) * a, rny + (path.sny[i] - ny[i]) * a
	local rise = path.rises[i] * a
	if b > 0 then
		rx, ry, rise = rx + (path.sx[j] - x[j]) * b, ry + (path.sy[j] - y[j]) * b, rise + path.rises[j] * b
		rnx, rny = rnx + (path.snx[j] - nx[j]) * b, rny + (path.sny[j] - ny[j]) * b
	end
	return rx, ry, rise, rnx, rny
end

-- how far the corners are softened, in yards either side
function Sweep.Softness(yards)
	for i, part in ipairs({ 1, 0.81, 0.63, 0.44, 0.31, 0.19 }) do WIDTHS[i] = yards > 0 and max(1, yards * part) or nil end
	STRAYS, AHEAD = max(1.5, yards * 0.375), max(4, ceil(yards * 2))
	SETTLED, version = min(24, AHEAD + 8), version + 1
	FIRST = AT_ONCE + TAPER + AHEAD + SETTLED
	Sweep.needs = AHEAD + SETTLED - 10 -- the last few fade out
end

---------------------------------------------------------------- the sweep
-- The route begins where it is nearest, which may be the other side of the street. What is drawn begins at the player:
-- it sets out along the line, moved over to them, and less and less so on from there.
local JOIN = 15 -- yards off the route within which it is drawn from the player on: past that the trip is planned again
local LONGS = { 36, 28, 21, 15, 10, 6 } -- yards ahead at which it is back on the line, the longest that can be walked
local BENDS = 2 -- the same for each yard off it, where none of those can
local LEAST = 1.5 -- and at least
local WIDER = 1.2 -- times as long a one has to be clear too, so that it is shortened before it comes to a wall
local LEAD = 1 -- yards ahead at which the player's own place beside the line is looked at, for the same reason
local GROW, SHRINK, HURRY = 4, 12, 24 -- yards a second it may move by as its length changes; the last where it is in a wall
local TRIED = 0.1 -- seconds between looks for whether it can be longer
local REST = 1 -- yards of route there have to be left for it
local TOWARDS = 3 -- a second: how fast it comes over to the player once it can
local LEAVES = 20 -- yards a second it goes back to the line at where a wall or a ledge is between
local BACK = 12 -- the same while there is another way past it
local HOLD = 0.5 -- seconds it stays there then
local AWAY = 0.5 -- seconds without a frame after which it starts over
local LEFT = 10 -- yards between frames that are a jump, not a walk
local CHASE = 18 -- yards a second its near end follows along the line where the route's nearest place skips a corner
local SKIPS = 30 -- yards of that at most: more is another part of the route
local FLOOR = 4 -- yards the ground may be from the line's height and still be the ground walked on
local MOVES = 0.89 -- yards at most it moves for each yard off, as its length changes by a part of itself

-- how long the sweep from the player is where there is room
function Sweep.Length(yards)
	for i, part in ipairs({ 1, 0.78, 0.58, 0.42, 0.28, 0.17 }) do LONGS[i] = yards * part end
	AT_ONCE = max(45, yards + 10)
	FIRST = AT_ONCE + TAPER + AHEAD + SETTLED
end

local pull = 1 -- how much of the way over to the player its near end comes
function Sweep.Pull(part) pull = part end

local anchor, long, offX, offY = 0, 0, 0, 0 -- where along the path it begins, its length, and the yards it is moved there
local lastPath, lastX, lastY, lastTime
local share, barred, want, tried = 0, nil, nil, nil -- how much of the way over it is, when it could not, the length it goes to
local leaving = false -- whether it is on its way back to the line: that is seen through, not begun again in every other frame

local function Fade(u)
	if u >= 1 then return 0 end
	return u <= 0 and 1 or 1 - u * u * (3 - 2 * u)
end

local tight = false -- whether the last one looked at came by a wall
-- whether one can walk along a sweep of that length: no wall between, no ledge, and the ground is known to go on
local function Clear(path, map, segment, length, lead)
	local Terrain, Walls, heights = Navi.Terrain, Navi.Walls, path.ground
	if not (heights and Terrain and Terrain.Floor and Terrain.Has(map)) then return true end
	local walls, arc, last = Walls and Walls.Has(map), path.arc, path.stretch[segment].stop
	local soft = path.soft
	local open, from, whole, off = path.open, soft and soft.from or 0, soft and soft.whole or 0, sqrt(offX * offX + offY * offY)
	local x, y, z, line, by
	tight = false
	local i, s = segment, anchor
	while s < anchor + lead + length do
		while i < last and arc[i + 1] <= s do i = i + 1 end
		if i >= last then break end
		local fade = Fade((s - anchor - lead) / length)
		if off * fade <= 1 and i >= from and i < whole and open[i] and open[i + 1] then
			x = nil -- nothing to look for, nor on the way to the next spot
		else
			if not (heights[i] and heights[i + 1]) then return false end
			local t = (s - arc[i]) / (arc[i + 1] - arc[i])
			local x2, y2, rise = Softly(path, i, t)
			x2, y2 = x2 + offX * fade, y2 + offY * fade
			local line2 = heights[i] + (heights[i + 1] - heights[i]) * t + rise
			local z2 = Terrain.Floor(map, x2, y2, line2, STAIR)
			if not z2 or abs(z2 - line2) > FLOOR then return false end
			local by2 = walls and Walls.Near(map, x2, y2, z2) or 0
			if x then
				-- the line itself may take a step there
				if abs(z2 - z) > STEP and abs(z2 - z - line2 + line) > STEP then return false end
				if by >= WALL or by2 >= WALL then
					tight = true
					if Blocked(map, x, y, z, x2, y2, z2) then return false end
				end
			end
			x, y, z, line, by = x2, y2, z2, line2, by2
		end
		s = s + 0.5
	end
	return true
end

-- whether one of that length will do, and will for a little while
local function Will(path, map, segment, rest, length)
	return Clear(path, map, segment, min(rest, length * WIDER), LEAD)
		and (not tight or Clear(path, map, segment, min(rest, length), 0))
end

-- the longest that is clear, shorter than number n of them: its number, or nothing
local function Longest(path, map, segment, n, rest, short)
	for k = n, #LONGS do
		if LONGS[k] > short and Will(path, map, segment, rest, LONGS[k]) then return k end
	end
	return Clear(path, map, segment, min(rest, short), LEAD) and #LONGS + 1 or nil
end

-- Lays it for this frame, from where the player is: at x, y, and nearest to the route `fraction` of the way from sample
-- `segment` to the next, `distance` yards off. Gives the sample and the fraction the line is to be drawn from.
function Sweep.Lay(path, map, x, y, segment, fraction, distance, now)
	local arc, stretch = path.arc, path.stretch[segment]
	local at = arc[segment]
	if fraction > 0 then at = at + fraction * (arc[segment + 1] - at) end
	local dt = lastTime and now - lastTime or 0
	local moved = lastX and sqrt((x - lastX) ^ 2 + (y - lastY) ^ 2) or 0
	local going = lastTime and dt >= 0 and dt <= AWAY and moved <= LEFT
	if not going then share, barred, want, tried, long, dt, leaving = 1, nil, nil, nil, 0, 0, false end
	if going and lastPath == path.x and abs(at - anchor) <= SKIPS then
		local most = CHASE * dt + 1.5 * moved
		anchor = max(arc[stretch.start], min(arc[stretch.stop], anchor + max(-most, min(most, at - anchor))))
	else
		anchor = at
	end
	lastPath, lastX, lastY, lastTime = path.x, x, y, now
	while segment > stretch.start and arc[segment] > anchor do segment = segment - 1 end
	while segment < stretch.stop - 1 and arc[segment + 1] <= anchor do segment = segment + 1 end
	fraction = segment < stretch.stop and max(0, min(1, (anchor - arc[segment]) / (arc[segment + 1] - arc[segment]))) or 0

	local before = long
	long = 0
	local rest = arc[stretch.stop] - anchor
	if distance > JOIN or rest < REST then
		if distance > JOIN then share = 0 end
		leaving = false
		return segment, fraction
	end
	if barred and now - barred < HOLD and now >= barred then return segment, fraction end
	local px, py = Softly(path, segment, fraction)
	-- what is looked at is what is drawn: only so much of the way over to the player
	offX, offY = (x - px) * pull, (y - py) * pull
	local off = sqrt(offX * offX + offY * offY)
	if off < 1e-3 then
		share, want, long, leaving = 1, 1, LONGS[1], false
		return segment, fraction
	end
	local short = max(LEAST, off / pull * BENDS)
	if want and not (LONGS[want] and LONGS[want] > short) then want = #LONGS + 1 end
	if not want then
		want = Longest(path, map, segment, 1, rest, short)
	elseif not (LONGS[want] and Will(path, map, segment, rest, LONGS[want])
		or not LONGS[want] and Clear(path, map, segment, min(rest, short), LEAD)) then
		want = Longest(path, map, segment, want + 1, rest, short)
	elseif want > 1 and (not tried or now - tried >= TRIED or now < tried) then
		tried = now
		if LONGS[want - 1] > short and Will(path, map, segment, rest, LONGS[want - 1]) then want = want - 1 end
	end
	leaving = leaving or not want
	local held = share
	if not leaving then
		share = min(1, share + TOWARDS * dt)
	else
		share = max(0, share - (going and LEAVES * dt / off or 1))
		if share == 0 then
			barred, leaving = now, false
			return segment, fraction
		end
	end
	local fullX, fullY, full = offX, offY, off
	offX, offY, off = fullX * share, fullY * share, full * share
	local goal = LONGS[want] or short
	if before > 0 then
		-- so much shorter or longer moves it by so many yards
		local part = dt / (MOVES * max(off, 1e-3))
		if before > goal then
			long = max(goal, before * max(0, 1 - SHRINK * part))
		else
			long = min(goal, before * (1 + GROW * part))
		end
		-- On the way there may be a wall that neither end of it has. It waits before one, or goes a little way back to the
		-- line; and hurries through where nothing else is left.
		if (long ~= goal or share < 1) and not Clear(path, map, segment, min(rest, long), 0) then
			local next, less = long, max(0, min(held, share) - BACK * dt / full)
			local hurried = before > goal and max(goal, before * max(0, 1 - HURRY * part)) or min(goal, before * (1 + HURRY * part))
			local found = false
			for try = leaving and 3 or 1, 5 do
				local part
				if try == 1 then part, long = held, before
				elseif try == 2 then part, long = less, before
				elseif try == 3 then part, long = share, hurried
				elseif try == 4 then part, long = less, next
				else part, long = less, hurried end
				offX, offY = fullX * part, fullY * part
				if Clear(path, map, segment, min(rest, long), 0) then
					share, found = part, true
					break
				end
			end
			if not found then long = hurried end
			offX, offY = fullX * share, fullY * share
		end
	else
		long = goal
	end
	long = max(LEAST, min(rest, long))
	return segment, fraction
end

-- Where the line is drawn t of the way from sample i to the next: x, y and its height, the direction to its left, and how
-- much it leans to that side. No height where there is none.
function Sweep.Place(path, i, t)
	local x, y, rise, nx, ny = Softly(path, i, t)
	local j = t > 0 and i + 1 or i
	local heights, across, arc = path.ground or path.z, path.lean, path.arc
	local z = heights[i] and heights[i] + (heights[j] - heights[i]) * t + rise
	local lean = across and across[i] and across[i] + ((across[j] or across[i]) - across[i]) * t or 0
	local u = long > 0 and (arc[i] + (arc[j] - arc[i]) * t - anchor) / long or 1
	if u < 1 then
		local by = Fade(u)
		x, y = x + offX * by, y + offY * by
		if path.ground and z and offX * offX + offY * offY > 1e-4 then
			z = z + (Known(path.map[i], x, y, z) - z) * min(1, by * 4)
		end
		-- it runs aslant to the line there
		local falls = u > 0 and -6 * u * (1 - u) / long or 0
		local dx, dy = ny + offX * falls, -nx + offY * falls
		local n = sqrt(dx * dx + dy * dy)
		if n > 1e-6 then nx, ny = -dy / n, dx / n end
		lean = lean * (1 - min(1, by * sqrt(offX * offX + offY * offY))) -- it is another ground that far over
	end
	return x, y, z, nx, ny, lean
end

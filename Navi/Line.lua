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
local BEHIND = 0.25 -- the part of its strength the line keeps behind the body
local BESIDE = 0.8 -- yards over which a spot goes from nearer than the character to beyond them
local PIECES = 4 -- a yard of line near the body is drawn in this many
local RECHECK = 0.5 -- seconds between asking which continent we are on
local STALE = 0.1 -- seconds after which the ground line's last place for the player is old

-- BLUE is the glow's colour, which the map's route shares; opacity and thickness are fractions of the line's own
local Line = { BLUE = { 0.10, 0.65, 1 }, opacity = 1, thickness = 1 }
Navi.Line = Line

local Camera, Terrain, Engine, Air, Hills = Navi.Camera, Navi.Terrain, Navi.Engine, Navi.Air, Navi.Hills
local BLUE = Line.BLUE
local frame = CreateFrame("Frame", nil, Camera.overlay)
frame:SetAllPoints(Camera.overlay)
Line.frame = frame

local function Usable(v) return v ~= nil and (not canaccessvalue or canaccessvalue(v)) end

local FLOOR = 4 -- yards the terrain may be from the walking height and still be the ground walked on
local STEEP = 1.5 -- yards a yard, more than can be walked up or down
local WALKED = 1.25 -- yards a yard, the steepest a floor is walked on: about 50 degrees
local CLIFF = 2 -- yards a yard, more than the terrain or the line under the player rises without a cliff
local HALF = 4 -- yards, half a cell of the walking map
local DIP = 12 -- yards along the path that a dip between its cells may be long
local ASLANT = 0.75 -- yards a yard the ground may fall to a side in one
local APART = 2 -- yards: where the terrain leaves the walking floor, it is left until this near it again
local DECODE = 0.5 -- seconds the line waits for the walking map to be decoded
local ARRIVE = 0.5 -- seconds the line takes to reach the heights of a walking map that came late
local CATCH = 6 -- a second: how much of what is left the feet make up after a drop
local SURE = 0.07 -- seconds before that: the client says it is falling a frame or so late
local BLEND = 0.5 -- yards a yard, how fast the line leaves the terrain for the walking height and returns
local FILL = 80 -- samples whose terrain heights are looked up in a frame
local BUILD = 300 -- samples a new path is cut into in a frame
local SPOT = 3 -- yards of line one look for hills stands for
local LOOKS, LOOK_EVERY = 10, 0.1 -- looks a frame, and seconds a spot's answer is kept at least
local SHADE = 8 -- how fast a stretch goes behind a hill and comes out, of its strength a second
local POOL = 320 -- textures made while the game loads, so that no frame of a trip stops to make them
local ROUND = 1.2 -- yards the walking map's heights are out by from being rounded to 2, and a little
local STAIR = 0.8 -- yards one can step up at once
local GAP = 8 -- yards without a floor, between boards or two decks, over which the one stood on is remembered
local SEEK = 8 -- yards the walking floor may be under the true one where a floor is first looked for
local LOSE = 12 -- yards from the walking floor at which the floor the feet follow is given up: a lift, not a stair
local DOUBT = 1.5 -- seconds it may say a nearer one before that
local LEAD = 30 -- yards past the end of the line that heights are kept ready
local KEEP = 5 -- samples behind the player that heights start from
local SIDE = 0.55 -- yards either side of the middle where the ground's slope across the line is taken
local BY = 8 -- yards off the line within which the feet go by what it does there
local ON = 1 -- yards off it within which the player is on the line
local MOST, EASE = 0.15, 4 -- yards the feet move in a frame at most, and a second while settling on a new height
local LEFT = 10 -- yards between frames that are a jump, not a walk
local AWAY = 0.5 -- seconds without a frame after which the feet start over
local SLACK = 6 -- yards at most that the feet are still settling by
local SWAP = 1 -- seconds the old line is kept at most while a new one is worked out

---------------------------------------------------------------- the path, a sample a yard
-- arrays: map, x, y, z (the route's height, false if unknown), arc (yards along), nx, ny (left), stretch (the first
-- and last sample on its continent), leg (which of the route's straight lines it is on). A new path is cut into
-- samples a few hundred a frame, and n of them are ready. Over terrain, ground holds the heights drawn at, on
-- whether that is the terrain, lean the ribbon's tilt, floors the walking map's height (false where it has none) and
-- rise what that changes between its cells; they are worked out as the player nears, from sample lo to hi.
local path
local coming -- a new path, while the old one is still drawn
local revision
local progress -- index of the sample the player is at
local absent -- the continent the path was found to have nothing on
local searched -- when the whole path was last searched for a player who had left it
local reached, located -- yards along the path of the place nearest the player, and when the ground line found it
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
	return { map = {}, x = {}, y = {}, z = {}, arc = {}, nx = {}, ny = {}, stretch = {}, leg = {}, legs = {}, n = 0,
		cut = coroutine.wrap(Cut), points = points }
end

-- makes more of a new path's samples
local function Grow()
	if not path.cut then return end
	room = BUILD
	path.cut(path.points)
end

---------------------------------------------------------------- the ground
-- What there is to stand on at a spot, a floor or the terrain, going on from the height followed; floored says that
-- was a floor's. The walking map says which to begin on, and to begin again where what was followed is more than far
-- from it. The second value is whether that is the answer. If not, the terrain, the walking map and the route have to
-- be weighed as below: a floor may be missing from the data, or there is a gap in it, or a cliff. The third is whether
-- it is a floor's own height.
local function True(map, x, y, followed, floored, walk, far)
	if not (Terrain and Terrain.Floor) then return end
	local height, sure, own
	floored = followed and floored
	if followed then
		height, sure, own = Terrain.Floor(map, x, y, followed)
		-- the terrain is easily followed under a floor one has got on to, a floor only left for good reason
		if walk and not (height and abs(height - walk) <= (own and far or APART)) then
			local other, _, real = Terrain.Floor(map, x, y, walk)
			-- out of a gap one may drop, but not rise
			if real and abs(other - walk) <= APART and (own or not height or abs(other - walk) < abs(height - walk) - STAIR)
				and (own or not floored or other - followed <= APART) then return other, true, true end
		end
	elseif walk then
		height, sure, own = Terrain.Floor(map, x, y, walk, SEEK)
	end
	if not (height and sure) then return height, false end
	if own and not floored then
		-- from the ground one goes round what is too high to step on to, unless the walking map says to stand there
		local ground = Terrain.Height(map, x, y)
		if ground and walk and height - ground > STAIR
			and (followed and abs(ground - walk) <= ROUND or abs(ground - walk) < abs(height - walk)) then
			height, own = ground, false
		end
	elseif floored and not own and followed - height > STAIR then
		return height, false
	end
	local rise = followed and height - followed or 0
	local goes = followed and (own and abs(rise) <= APART or rise <= STEEP and rise >= -APART)
	return height, goes or rise <= APART and walk and abs(height - walk) <= FLOOR, own
end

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

-- The walking map's floor under sample i, followed along its leg from the height of the route's point the leg
-- starts at, so that it keeps to a deck however straight the line between the leg's ends runs. followed is where the
-- march has got to. The second value is true while the walking map there is still being decoded, the third where the
-- march is now, the fourth what the floor rises between cells there.
local function Floor(i, map, leg, followed)
	if not (Engine and Engine.Floor and leg.fromZ) then return false end
	local from = i == leg.first and leg.fromZ or followed
	local height, pending, rise = Engine.Floor(map, path.x[i], path.y[i], from, FLOOR)
	if pending then return false, true, from end
	return height or false, false, height or from, rise
end

-- A leg whose floor, followed from its start, does not come out at its end has a ledge or a drop in it: it is
-- followed from the end as well, and each sample takes whichever is nearer the straight line.
local function Meet(leg, map, followed)
	local floors, z = path.floors, path.z
	if not (Engine and Engine.Floor and leg.toZ and leg.fromZ) then return end
	if not followed or abs(followed - leg.toZ) <= APART then return end
	local from = leg.toZ
	for i = leg.last, leg.first, -1 do
		local height, pending = Engine.Floor(map, path.x[i], path.y[i], from, FLOOR)
		if pending then leg.late, path.late = true, true end
		from = height or from
		if height and z[i] and (not floors[i] or abs(height - z[i]) < abs(floors[i] - z[i])) then
			floors[i] = height
			-- what there is to stand on was chosen by the floor given up
			local exact = path.exact[i]
			if not exact or abs(exact - height) > FLOOR then
				local real, _, own = Terrain.Floor(map, path.x[i], path.y[i], height)
				if own and abs(real - height) <= APART then
					path.exact[i] = real
					if i == path.filled then path.stood, path.stoodAt, path.floored = real, i, true end
				end
			end
		end
	end
end

-- Whether the terrain at sample i is another floor than the one walked on: more than a floor from the walking map's,
-- or, next to where it is, not yet back to it. The walking map's cells are wide, so on a slope it takes more than
-- that to tell: by what the floor rises in half a cell, where the ground rises too. A level floor over sloping
-- ground is a deck.
local function Parted(i, beside)
	local t, height = path.terrain[i], path.floors[i]
	if not (t and height) then return false end
	local gap = abs(t - height)
	if beside and gap > APART then return true end
	if gap <= FLOOR then return false end
	-- what the floor changes by here, between the cells around the spot, and the steepest the ground is, both along the
	-- path for half a cell either way
	local start, change, slope = path.stretch[i].start, path.rise[i] or 0, 0
	for k = max(path.lo, start, i - HALF), min(path.filled, path.stretch[i].stop, i + HALF) do
		local floored, here, before = path.floors[k], path.terrain[k], k > start and path.terrain[k - 1]
		if floored then change = max(change, abs(floored - height)) end
		slope = max(slope, abs(path.across[k] or 0), here and before and abs(here - before) or 0)
	end
	return gap > FLOOR + min(HALF * min(STEEP, slope), change)
end

-- A dip in the ground too short for the walking map's cells to show: the terrain leaves the floor and is back at it
-- within a cell and a half, and can be walked all the way. Not where it falls away to a side as well: there the walk
-- may be along the edge. Gives the first sample changed.
local function Dips(leg)
	local far, t, arc, from = path.far, path.terrain, path.arc, leg.first
	local start = max(path.lo, path.stretch[leg.first].start)
	local first = leg.first
	while first > start and far[first - 1] do first = first - 1 end
	while first <= leg.last do
		local last = first
		if far[first] then
			while last < leg.last and far[last + 1] do last = last + 1 end
			if first > start and last < leg.last and arc[last + 1] - arc[first] <= DIP then
				local walked = true
				for k = max(start + 1, first - HALF), min(leg.last, last + HALF) do
					walked = walked and t[k] and t[k - 1] and abs(t[k] - t[k - 1]) <= STEEP
						and (not far[k] or abs(path.across[k]) <= ASLANT)
				end
				if walked then
					for k = first, last do far[k] = false end
					from = min(from, first)
				end
			end
		end
		first = last + 1
	end
	return from
end

-- The other way round: terrain that is at the floor's height for a few yards only, on its way past it too steeply to
-- be walked, as over the mouth of a cave. Gives the first sample changed.
local function Passes(leg)
	local far, t, from, first, steep = path.far, path.terrain, leg.first, nil, false
	for k = max(path.lo, path.stretch[leg.first].start, leg.first - HALF), leg.last do
		if far[k] then
			if first and steep and k - first <= HALF then
				for j = first, k - 1 do far[j] = true end
				from = min(from, first)
			end
			first, steep = k + 1, false
		elseif first and t[k] and t[k - 1] and abs(t[k] - t[k - 1]) > STEEP then
			steep = true
		end
	end
	return from
end

-- the height drawn at off the terrain: the straight line between the route's points, and the walking floor where
-- that is some way from it
local function Raised(i)
	local z, height = path.z[i], path.floors[i]
	if not (z and height) then return z or height end
	return z + (height - z) * max(0, min(1, abs(height - z) - 2))
end

-- A short gap in a floor is crossed straight, unless the ground is there to step on. Gives the first sample changed.
local function Spans(leg)
	local exact, from, last = path.exact, leg.first, nil
	for i = max(path.lo, path.stretch[leg.first].start, leg.first - GAP), leg.last do
		local height = exact[i]
		if height then
			local n = last and i - last or 0
			if n > 1 and n <= GAP and abs(height - exact[last]) <= STEEP * n then
				local slope, clear = (height - exact[last]) / n, true
				for k = last + 1, i - 1 do
					clear = clear and not (path.terrain[k] and abs(path.terrain[k] - exact[last] - slope * (k - last)) <= APART)
				end
				if clear then
					for k = last + 1, i - 1 do exact[k] = exact[last] + slope * (k - last) end
					from = min(from, last + 1)
				end
			end
			last = i
		end
	end
	return from
end

local function Level(leg)
	local ground, on, z, t, far = path.ground, path.on, path.z, path.terrain, path.far
	local map = path.map[leg.first]
	local parted = false
	local from = Spans(leg)
	for i = from, leg.last do
		local exact = path.exact[i]
		-- on a true floor there is nothing to guess
		if exact then
			far[i] = t[i] and abs(exact - t[i]) > APART
		else
			far[i] = Parted(i, i > path.lo and far[i - 1])
		end
		parted = parted or far[i]
	end
	-- and back from where it parts, into the leg before if it parted there: its heights are then worked out again
	for i = leg.last - 1, path.lo, -1 do
		if not far[i] and not path.exact[i] and far[i + 1] and Parted(i, true) then
			far[i] = true
			from = min(from, i)
		elseif i < leg.first then
			break
		end
	end
	from = min(from, Dips(leg))
	from = min(from, Passes(leg))
	local walked = not parted and Walked(leg, map)
	for i = from, leg.last do
		local before = i > path.lo and i > path.stretch[i].start and ground[i - 1] or nil
		local exact = path.exact[i]
		on[i] = (exact or t[i] and not far[i] and (path.floors[i] or walked or Near(t[i], z[i]))) and true or false
		-- the ribbon leans with the terrain, not with a floor over it
		path.lean[i] = on[i] and (not exact or t[i] and abs(exact - t[i]) < 0.5) and path.across[i] or 0
		if on[i] then
			ground[i] = exact or t[i]
			-- coming back to the ground: the samples before climb to meet it
			local short = before and not on[i - 1] and ground[i] - before or 0
			local k, lift = i - 1, abs(short) - BLEND
			while lift > 0 and k >= path.lo and k >= path.stretch[i].start and not on[k] and ground[k] do
				local height, under = ground[k] + (short > 0 and lift or -lift), path.floors[k]
				-- never off a floor the walking map has, unless the route leaves it too: there the line steps, as the walk does
				if under and abs(height - under) > FLOOR and abs(height - under) > abs(ground[k] - under)
					and not (z[k] and abs(height - z[k]) <= FLOOR) then break end
				ground[k] = height
				k, lift = k - 1, lift - BLEND
			end
		elseif Raised(i) then
			local height = Raised(i)
			if before then
				local off = before - (Raised(i - 1) or before)
				height = height + (off > 0 and max(0, off - BLEND) or min(0, off + BLEND))
				height = max(before - STEEP, min(before + STEEP, height))
			end
			ground[i] = height
		else
			ground[i] = before or false
		end
	end
end

---------------------------------------------------------------- a walking map that comes late
-- puts the heights still easing where they belong
local function Arrive()
	if not path.easing then return end
	for i in pairs(path.easing.by) do path.ground[i] = path.goal[i] end
	path.easing = nil
end

local function Ease(now)
	local easing = path.easing
	if not easing then return end
	local left = 1 - (now - easing.since) / ARRIVE
	if left <= 0 or left > 1 then return Arrive() end
	for i, by in pairs(easing.by) do path.ground[i] = path.goal[i] + by * left end
end

-- Works out every height in hand again, and eases the line from where it was drawn to where it now belongs.
local function Relevel(now)
	local drawn = {}
	Ease(now)
	for i = path.lo, path.hi do drawn[i] = path.ground[i] end
	path.easing = nil
	for n = path.leg[path.lo], path.leg[path.hi] do Level(path.legs[n]) end
	local by = {}
	for i = path.lo, path.hi do
		local old, new = drawn[i], path.ground[i]
		if old and new and abs(old - new) > 0.05 then
			path.goal[i], by[i], path.ground[i] = new, old - new, old
		end
	end
	if next(by) then path.easing = { since = now, by = by } end
end

-- Goes back over a leg whose walking map was not decoded when it was worked out, a few samples a frame.
local function Retry(map, now)
	if not (path.late and path.hi >= path.lo) then return end
	local redo = path.redo
	if not redo then
		for n = path.leg[path.lo], path.leg[path.hi] do
			local leg = path.legs[n]
			if leg.late then
				redo = { leg = leg, i = leg.first, floors = {}, rise = {} }
				break
			end
		end
		if not redo then
			path.late = nil
			return
		end
		path.redo = redo
	end
	local leg, budget = redo.leg, FILL
	while redo.i <= leg.last do
		if budget == 0 then return end
		local height, pending, followed, rise = Floor(redo.i, map, leg, redo.followed)
		if pending then return end -- asked for: looked at again next frame
		redo.floors[redo.i], redo.rise[redo.i], redo.followed = height, rise, followed
		redo.i, budget = redo.i + 1, budget - 1
	end
	for i = leg.first, leg.last do path.floors[i], path.rise[i] = redo.floors[i], redo.rise[i] end
	leg.late, path.redo = nil, nil
	Meet(leg, map, redo.followed)
	Relevel(now)
end

-- works the heights out from a little behind the player to past the end of the line, a few each frame
local function Prepare(segment, map, now)
	local first = max(path.stretch[segment].start, segment - KEEP)
	-- a leg still being filled is not started over, however far along it the player is
	if not path.lo or segment < path.lo or (first > path.hi + 1 and path.leg[first] > path.leg[path.hi + 1]) then
		path.lo = path.legs[path.leg[first]].first
		path.hi, path.filled = path.lo - 1, path.lo - 1
		path.easing, path.redo, path.late, path.stood = nil, nil, nil, nil
	end
	Ease(now)
	Retry(map, now)
	local need, last, budget = path.arc[segment] + REACH + LEAD, path.stretch[segment].stop, FILL
	while path.hi < last and (path.hi < segment or path.arc[path.hi] < need) do
		local leg = path.legs[path.leg[path.hi + 1]]
		if not leg.done then return end -- still being cut into samples
		while path.filled < leg.last and budget > 0 do
			local i = path.filled + 1
			if i == leg.first then leg.late = nil end
			local height, pending, followed, rise = Floor(i, map, leg, path.followed)
			path.followed = followed
			if pending then
				path.since = path.since or now
				if now - path.since < DECODE and now >= path.since then return end
				leg.late, path.late = true, true -- gone on without: the leg is worked out again when it comes
			else
				path.since = nil
			end
			path.floors[i], path.rise[i] = height, rise
			path.terrain[i] = Terrain.Height(map, path.x[i], path.y[i]) or false
			path.across[i] = path.terrain[i] and Across(i, map) or 0
			if i == path.stretch[i].start then path.stood = nil end
			local stands, known, own = True(map, path.x[i], path.y[i], path.stood, path.floored, height or path.z[i], FLOOR)
			path.exact[i] = known and stands or false
			if known then
				path.stood, path.stoodAt, path.floored = stands, i, own
			elseif path.stood and i - path.stoodAt >= GAP then
				path.stood = nil
			end
			path.filled, budget = i, budget - 1
		end
		if path.filled < leg.last then return end
		Meet(leg, map, path.followed)
		Arrive()
		Level(leg)
		path.hi = leg.last
	end
end

-- The height of the player's feet, which the walking map gives only to a yard and a cell of 8 yards. They stand on
-- the terrain where that is the same floor, else go by the line or the walking map, and never step.
local feetMap, feetX, feetY, feetTime, feetSource, feetTarget, feetOff, feetDropped, feetFloor, feetOwn, feetGap, feetDoubt
local feetAt, feetFrom -- the height last given, and the last one given on the ground, on a floor known there
local feetSure -- whether they came down on their floor: the walking map knows no roofs, and does not overrule that
local feetUp -- whether they were off the ground in the last frame

local function Feet(map, x, y, walk, segment, fraction, distance, now)
	local terrain = Terrain and Terrain.Height(map, x, y)
	local heights = path.ground or path.z
	local line, on, deck = nil, false, false
	-- the walking map's own height steps from cell to cell, so it is taken evened out between them
	-- A walk the walking map has no floor near here is left over from somewhere else.
	if walk and Engine and Engine.Floor then
		local even, pending = Engine.Floor(map, x, y, walk, FLOOR)
		walk = even or (pending and walk) or nil
	end
	if not path.ground or (path.hi and segment >= path.lo and segment <= path.hi) then
		local a = heights[segment]
		local b = segment < path.stretch[segment].stop and (not path.ground or segment < path.hi) and heights[segment + 1]
		line = a and (b and a + (b - a) * fraction or a) or nil
		on = b and terrain and distance <= BY and path.on[segment] and path.on[segment + 1]
			and abs(terrain - line) <= FLOOR + distance -- a slope may part them, a bridge more than that
			-- a walk far from the terrain is another floor, unless the walking map says the same under the line itself:
			-- on a steep slope its cells are that far out
			and (not walk or abs(terrain - walk) <= SLACK
				or (path.floors[segment] and abs(walk - path.floors[segment]) <= FLOOR))
		-- the line is off the terrain here, on a floor the player may well be on: the feet stay with it
		deck = path.ground and b and distance <= BY and path.terrain[segment]
			and not (path.on[segment] and path.on[segment + 1])
			-- where the walk has the floor the line is leaving, the feet leave it with the line
			and (not walk or abs(line - walk) <= FLOOR
				or (path.floors[segment] and abs(walk - path.floors[segment]) <= FLOOR)
				-- the walking map's step down from a floor the feet are on with the line, where the line has none
				or (feetSource == "line" and distance <= ON and line > walk and line - walk <= 2 * FLOOR))
	else
		-- the line is not worked out this far yet: the route's own height says which floor
		local a = path.z[segment]
		local b = segment < path.stretch[segment].stop and path.z[segment + 1]
		line = a and (b and a + (b - a) * fraction or a) or nil
	end
	local moved = feetMap == map and sqrt((x - feetX) ^ 2 + (y - feetY) ^ 2)
	local going = moved and moved <= LEFT and now >= feetTime and now - feetTime <= AWAY
	-- The true floor, where the floors are known: the walking map only says which, or the line where it goes on from
	-- the floor the feet are on. Where there is no walking map the line says which to start on.
	local falling = Air ~= nil and Air.Falling()
	local landed = going and feetUp and not falling
	feetUp = falling
	local by = line and feetAt and distance <= BY and abs(line - feetAt) <= FLOOR -- a line on their floor to go by
	-- come down from a glide, they are on the floor found there, and the line may still be up where it began
	local down, floored, beside
	if Air and not falling then down, floored, beside = Air.Landed(map, x, y, now) end
	if down then
		-- the walking map's height is evened out with the cells beside it, up at the edge: until they walk off it is the
		-- floor they came down on, as long as that goes on at the same height
		local under = beside and Terrain.Floor(map, x, y, down, STAIR)
		if under and abs(under - down) <= STAIR then walk = under end
		if not going then feetFloor, feetOwn, feetGap, moved = down, floored, 0, 0 end
		if line and abs(line - down) > FLOOR then line, by, on, deck = nil, nil, false, false end
	end
	local followed = (going or down) and feetFloor or nil
	feetSure = followed ~= nil and (down ~= nil or feetSure)
	local says, far = walk, LOSE
	if line and not falling then
		if distance <= HALF and (not walk or followed and abs(line - followed) <= FLOOR) then
			says, far = line, FLOOR
		elseif not (followed and feetOwn) and distance <= BY then
			says = walk or line
		end
	end
	-- a floor begun on by mistake is given up when the walking map keeps saying another
	if feetSure and feetOwn then far = math.huge end
	feetDoubt = followed and feetOwn and not feetSure and walk and says == walk and abs(walk - followed) > FLOOR and (feetDoubt or now) or nil
	if feetDoubt and now - feetDoubt >= DOUBT then far = FLOOR end
	local stands, known, own = True(map, x, y, followed, feetOwn, says, far)
	if not known and line and distance <= HALF and not falling then
		-- nothing where the walking map has the feet: then they are on the floor the line is on, if that is real
		stands, known, own = True(map, x, y, nil, nil, line, LOSE)
		known = known and abs(stands - line) <= STAIR
	end
	local exact = known and stands or nil
	if exact then
		if followed and abs(exact - followed) > FLOOR then feetSure = false end
		feetFloor, feetOwn, feetGap = exact, own, 0
	elseif followed and not falling then
		feetGap = feetGap + moved
		if feetGap >= GAP then feetFloor = nil end
	else
		-- down again at about the height jumped from, over a gap in the floor with no line by: it is still that floor
		feetFloor = landed and not by and feetFrom and abs(feetFrom - feetAt) <= APART and feetAt or nil
		feetGap = 0
	end
	local target, source
	-- where the walking map does not know the floor, the route's height stands in for it
	if exact then
		target, source = exact, own and "floor" or "terrain"
	elseif feetFloor and line and distance <= HALF and abs(line - feetFloor) <= FLOOR
		and not (terrain and abs(terrain - feetFloor) <= APART) then
		-- in a gap in the floor just stood on the feet keep to the line over it, not to the ground below
		target, source = line, "line"
	elseif feetFloor and not falling and terrain and feetFloor - terrain > LOSE
		and not by and not (walk and abs(walk - feetFloor) > SLACK) then
		-- with no line there either, to the floor itself: nothing says they have fallen a storey
		target, source = feetFloor, "floor"
	elseif terrain and (on or (not deck and Near(terrain, walk or line))) then
		target, source = terrain, "terrain"
	elseif line and distance <= BY and (not walk or abs(line - walk) <= FLOOR
		-- a step down off a low floor the feet take with the line; off a deck high over the ground, not before the walk
		or (deck and terrain and walk - terrain <= SLACK)) then
		target, source = line, "line"
	else
		target, source = walk or line, "walk"
	end
	if not target then return 0 end

	-- Nobody rises by a storey in a frame: found that far too low, the feet were on the wrong one, and are put right
	-- at once, with the line.
	local off = 0
	-- Off the ground the feet follow the jump or the fall, not the floor: nothing is eased or taken for a jump of the
	-- source. Coming down they make up what is left as they do after a drop.
	if Air then
		if not going then Air.Reset() end
		local height, left = Air.Feet(target, going and feetTarget + feetOff or target, now)
		if height or left then
			off = left and left - target >= -LOSE and max(-SLACK, min(SLACK, left - target)) or 0
			feetDropped = abs(off) > 1 and now - SURE or nil
			feetMap, feetX, feetY, feetTime, feetSource, feetTarget, feetOff = map, x, y, now, source, target, off
			feetAt = height or target + off
			return feetAt
		end
	end
	if going then
		off = feetOff
		-- Only what parts two sources at this spot is settled, not what the ground did under the player meanwhile.
		local was = target
		if source ~= feetSource then
			if feetSource == "floor" then
				was = exact or target
			elseif feetSource == "terrain" then
				-- the floors and the terrain are both exact: what parts them is the ground itself
				was = source == "floor" and target or terrain
			elseif feetSource == "line" then
				was = line
			else
				was = walk or line
			end
		end
		local change = (was or feetTarget) - feetTarget
		off = off - (target - (was or feetTarget))
		-- a jump is told by how far the player went for it, whatever the frame rate and speed
		if abs(change) > max(MOST, (feetSource == "walk" and STEEP or CLIFF) * moved) then
			off, change = off - change, 0
		end
		-- a kerb, or the side of a stair: the feet take what a slope would have given them, and settle the rest
		local step = 0
		if source == "floor" and feetSource == "floor" then
			step = max(0, abs(change) - max(MOST, WALKED * moved))
			if change < 0 then step = -step end
			off = off - step
		end
		-- After a drop the player ran down, the feet make it up quickly: once it is clear the client has them on the
		-- ground, not falling. Not between steps of the walking map.
		if source == "walk" or feetSource == "walk" or abs(off) < 0.25 then
			feetDropped = nil
		elseif abs(off) > 1 then
			feetDropped = feetDropped or now
		end
		local dt = now - feetTime
		-- settling never adds to a small move so as to make a step of it; a fast climb or fall hides it
		local settle = step == 0 and EASE * dt or 0
		if off * change < 0 and abs(change) < MOST then settle = min(settle, MOST - abs(change)) end
		if feetDropped and now - feetDropped >= SURE then settle = max(settle, abs(off) * min(1, CATCH * dt)) end
		if off < -LOSE then off = 0 end
		off = off > 0 and max(0, off - settle) or min(0, off + settle)
		off = max(-SLACK, min(SLACK, off))
	else
		feetDropped = nil
	end
	feetMap, feetX, feetY, feetTime, feetSource, feetTarget, feetOff = map, x, y, now, source, target, off
	feetAt = target + off
	feetFrom = feetFloor and feetAt
	return feetAt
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

---------------------------------------------------------------- the near end
-- The route begins where it is nearest, which may be the other side of the street, and may have a kink a few yards on.
-- What is drawn begins at the player, and is one long bend from there to the route some way ahead. Only the drawing:
-- nothing is planned anew.
local joinAt, joinLong = 0, 0 -- from where along the path, and over how many yards
local Bend, Beside, Join
do
	local JOIN = 15 -- yards off the line within which it is drawn from the player on: past that the trip is planned again
	local LONGS = { 36, 27, 20, 14, 10, 6 } -- yards ahead at which it is back on the route, the longest that can be walked
	local BENDS = 2 -- the same for each yard off it, where none of those can
	local STRAIGHT = 0.75 -- of the route's yards to there, how many it is away: less, and the route turns back on itself
	local CUT = 5 -- yards it may keep off the route on the way there, more than the player does
	local ROUNDS = 3 -- yards either side of where it is back that the route's direction there is taken over
	local GROW, SHRINK = 24, 20 -- yards a second along the route: how fast its far end moves on, and back
	local TRIED = 0.1 -- seconds between looks for how long it can be
	local REST = 1 -- yards of route there have to be left for that
	local TOWARDS = 3 -- a second: how fast it comes over to the player once it can
	local HOLD = 0.5 -- seconds it keeps to the route after a wall or a ledge was found between

	local joinX, joinY = 0, 0 -- where it begins
	local endX, endY, chordX, chordY, turnX, turnY = 0, 0, 0, 0, 0, 0 -- where it is back, and its directions at both ends
	local joinShare, joinTime, joinBarred = 0, nil, nil -- how much of the way it has come over, when, and when it could not
	local joinWant, joinTried = nil, nil -- the length it is getting to, and when that was looked for
	local joinEnd, joinPath -- how far along which path its far end was

	-- the place on the route `arc` yards along, looked for from sample i on
	local function Place(i, arc)
		local last = path.stretch[i].stop
		while i < last and path.arc[i + 1] < arc do i = i + 1 end
		if i >= last then return path.x[last], path.y[last] end
		local t = max(0, (arc - path.arc[i]) / (path.arc[i + 1] - path.arc[i]))
		return path.x[i] + (path.x[i + 1] - path.x[i]) * t, path.y[i] + (path.y[i + 1] - path.y[i]) * t
	end

	-- lays the bend from joinX, joinY to the route `long` yards on
	local function Lay(segment, long)
		joinLong = long
		endX, endY = Place(segment, joinAt + long)
		chordX, chordY = endX - joinX, endY - joinY
		local x1, y1 = Place(segment, joinAt + max(0, long - ROUNDS))
		local x2, y2 = Place(segment, joinAt + long + ROUNDS)
		turnX, turnY = x2 - x1, y2 - y1
		local n, chord = sqrt(turnX * turnX + turnY * turnY), sqrt(chordX * chordX + chordY * chordY)
		if n > 1e-6 then turnX, turnY = turnX / n * chord, turnY / n * chord else turnX, turnY = chordX, chordY end
	end

	-- where the bend is for `arc` yards along the path, its direction there, and what is left of it, 1 to 0
	function Bend(arc)
		local u = max(0, (arc - joinAt) / joinLong)
		local v = 1 - u
		-- a cubic that sets out straight for its end and comes in along the route
		local a, b, c, d = v * v * (1 + 2 * u), u * v * v, u * u * (3 - 2 * u), -u * u * v
		local e, f, g = 6 * u * v, v * (1 - 3 * u), u * (3 * u - 2)
		return joinX * a + chordX * b + endX * c + turnX * d, joinY * a + chordY * b + endY * c + turnY * d,
			chordX * (e + f) + turnX * g, chordY * (e + f) + turnY * g, v
	end

	-- How much higher the ground is where the line is moved to than under the route, at x1, y1 and of the height given.
	-- Floor to floor: what is recorded for the route is not quite the floor there, and on the route it is to stay as it is.
	function Beside(map, x, y, x1, y1, height)
		if not (Terrain and Terrain.Floor) or (x - x1) ^ 2 + (y - y1) ^ 2 < 1e-4 then return 0 end
		local there, own = Terrain.Floor(map, x, y, height, STAIR), Terrain.Floor(map, x1, y1, height, STAIR)
		return there and own and there - own or 0
	end

	-- whether one can walk along the bend: no wall between, no ledge, the ground is known to go on, and it keeps to about
	-- where the route is
	local function Passable(map, segment, off)
		local Walls, heights = Navi.Walls, path.ground
		local ground = heights and Terrain and Terrain.Floor and Terrain.Has(map)
		local walls = ground and Walls and Walls.Has(map)
		local x, y, z
		local i, last = segment, path.stretch[segment].stop
		while i <= last and path.arc[i] < joinAt + joinLong do
			-- a yard at a time is too far for a wall: half way between two samples as well
			for half = 0, i < last and 1 or 0 do
				local j = i + half
				local arc = (path.arc[i] + path.arc[j]) / 2
				if arc < joinAt + joinLong then
					local x2, y2 = Bend(arc)
					local rx, ry = (path.x[i] + path.x[j]) / 2, (path.y[i] + path.y[j]) / 2
					if (x2 - rx) ^ 2 + (y2 - ry) ^ 2 > (off + CUT) ^ 2 then return false end
					if ground then
						local height = heights[i]
						if not height then return false end
						local z2 = Terrain.Floor(map, x2, y2, height, STAIR)
						if not z2 or abs(z2 - height) > FLOOR then return false end
						if x then
							if abs(z2 - z) > APART then return false end
							if walls and Walls.Between(map, x, y, z, x2, y2, z2) then return false end
						end
						x, y, z = x2, y2, z2
					end
				end
			end
			i = i + 1
		end
		return true
	end

	-- the longest bend that can be walked, or nothing
	local function Longest(map, segment, rest, distance)
		for _, long in ipairs(LONGS) do
			Lay(segment, min(rest, long))
			if chordX * chordX + chordY * chordY >= (STRAIGHT * joinLong) ^ 2 and Passable(map, segment, distance) then return joinLong end
		end
		Lay(segment, min(rest, max(START, distance * BENDS)))
		return Passable(map, segment, distance) and joinLong or nil
	end

	function Join(map, x, y, segment, fraction, distance, now)
		local dt = joinTime and now - joinTime or 0
		-- another path is measured from elsewhere: the same length on is about the same place
		local was = joinLong > 0 and (joinPath == path.x and joinEnd or nil)
		local kept = joinLong
		if not joinTime or dt < 0 or dt > AWAY then joinShare, joinBarred, joinTried, was, kept, dt = 1, nil, nil, nil, 0, 0 end
		joinTime = now
		local arc, rest = path.arc[segment], path.arc[path.stretch[segment].stop]
		joinAt, joinLong = arc, 0
		if fraction > 0 then joinAt = arc + fraction * (path.arc[segment + 1] - arc) end
		rest = rest - joinAt
		if distance > JOIN or rest < REST then
			if distance > JOIN then joinShare = 0 end
			return
		end
		if joinBarred and now - joinBarred < HOLD and now >= joinBarred then return end
		joinShare = min(1, joinShare + TOWARDS * dt)
		if joinShare <= 0 then return end
		local px, py = path.x[segment], path.y[segment]
		if fraction > 0 then
			px, py = px + (path.x[segment + 1] - px) * fraction, py + (path.y[segment + 1] - py) * fraction
		end
		joinX, joinY = px + (x - px) * joinShare, py + (y - py) * joinShare
		if not joinTried or now - joinTried >= TRIED or now < joinTried then
			joinTried, joinWant = now, Longest(map, segment, rest, distance)
			if not joinWant then
				joinLong, joinShare, joinBarred, joinTried = 0, 0, now, nil
				return
			end
		end
		-- its far end glides along the route: where you are nearest to it may skip a corner, and the length may change
		local long = joinWant
		if not was and kept > 0 then was = joinAt + kept end
		if was then long = max(was - SHRINK * dt, min(was + GROW * dt, joinAt + long)) - joinAt end
		long = max(START, min(long, LONGS[1]))
		Lay(segment, min(rest, long))
		joinEnd, joinPath = joinAt + joinLong, path.x
	end
end

-- a cross-section of the ribbon in camera terms: its middle, and one yard to the left of it; and its middle in the world
local nearer, farther = {}, {}
local width, height = 0, 0 -- of the screen

-- the section at t of the way from sample i to the next
local function Section(s, i, t, feet)
	local j = t > 0 and i + 1 or i
	local x, y = path.x[i] + (path.x[j] - path.x[i]) * t, path.y[i] + (path.y[j] - path.y[i]) * t
	local nx, ny = path.nx[i] + (path.nx[j] - path.nx[i]) * t, path.ny[i] + (path.ny[j] - path.ny[i]) * t
	local heights = path.ground or path.z
	local z = heights[i] and heights[i] + (heights[j] - heights[i]) * t - feet or 0
	local across = path.lean
	local lean = across and across[i] and across[i] + ((across[j] or across[i]) - across[i]) * t or 0
	local arc = path.arc[i] + (path.arc[j] - path.arc[i]) * t
	if joinLong > 0 and arc < joinAt + joinLong then
		local x1, y1, dx, dy, left = x, y, nil, nil, nil
		x, y, dx, dy, left = Bend(arc)
		-- the ground there, and the route's own at the far end
		left = min(1, left * 4)
		if path.ground and heights[i] then
			z = z + Beside(path.map[i], x, y, x1, y1, z + feet) * left
		end
		local n = sqrt(dx * dx + dy * dy)
		if n > 1e-6 then
			nx, ny = nx + (-dy / n - nx) * left, ny + (dx / n - ny) * left
			n = sqrt(nx * nx + ny * ny)
			if n > 1e-6 then nx, ny = nx / n, ny / n end
		end
		lean = lean * (1 - left)
	end
	local r, u, d = Camera.View(x, y, z)
	local lr, lu, ld = Camera.View(x + nx, y + ny, z + lean)
	s[1], s[2], s[3], s[4], s[5], s[6], s[7], s[8] = r, u, d, lr - r, lu - u, ld - d, nx, ny
	s[9], s[10] = x, y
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
	if not (path.ground and path.hi) or not (onTerrain or path.hidden) then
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
	local looks = onTerrain and LOOKS or 0 -- off the terrain what was hidden fades back in, and is kept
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
			local want = onTerrain and path.hidden[k] and 0 or 1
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
	return 1 - (1 - BEHIND) * beyond * inside * inside * (3 - 2 * inside)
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

-- what the two strips are painted with, read from Line once a frame: half widths, strengths, and the core's colour
local glowHalf, coreHalf, glowAlpha, coreAlpha, paleR, paleG, paleB

-- a part of the colour as the core has it at rest: paler, such that the default blue's 0.10 is 0.35 and 0.65 is 0.85
local function Pale(c)
	if c < 0.65 then return 0.35 + (c - 0.10) * (0.50 / 0.55) end
	return 0.85 + (c - 0.65) * (0.15 / 0.35)
end

local function Style()
	glowHalf, coreHalf = GLOW * Line.thickness, CORE * Line.thickness
	glowAlpha, coreAlpha = 0.30 * Line.opacity, 0.85 * Line.opacity
	paleR, paleG, paleB = Pale(BLUE[1]), Pale(BLUE[2]), Pale(BLUE[3])
end

-- the two strips between the sections, which lie between sample i and the next, mid yards along
local function Paint(i, mid, from, to, now)
	-- where the route turns straight back the two ends face opposite ways, and the quad would be a bow tie
	local twisted = nearer[7] * farther[7] + nearer[8] * farther[8] < 0
	if twisted then return end
	local fade = min(1, (to - mid) / FADE_OUT) * min(1, (mid - from) / FADE_IN)
	local depth = (nearer[3] + farther[3]) / 2
	if body.on and depth >= NEAR then
		local sx, sy = Camera.Screen((nearer[1] + farther[1]) / 2, (nearer[2] + farther[2]) / 2, depth)
		fade = fade * Clear_of_body(sx, sy, (nearer[9] + farther[9]) / 2, (nearer[10] + farther[10]) / 2)
	end
	if path.hidden then
		fade = fade * (path.shade[floor(i / SPOT)] or 1)
		if fade <= 0 then return end
	end
	local pulse = max(0, 1 - abs((mid - now * PULSE_SPEED) % PULSE_EVERY - PULSE_HALF) / PULSE_HALF)
	Strip(1, glowHalf, BLUE[1], BLUE[2], BLUE[3], glowAlpha * fade)
	Strip(2, coreHalf, paleR + (1 - paleR) * pulse, paleG + (1 - paleG) * pulse, paleB + (1 - paleB) * pulse,
		coreAlpha * fade)
end

local function Ribbon(segment, fraction, feet, now)
	Line.feet = feet -- the height the line is drawn from
	Style()
	local arc, last = path.arc, path.stretch[segment].stop
	local at = arc[segment]
	if fraction > 0 then at = at + fraction * (arc[segment + 1] - at) end
	local from, to = at + START, min(arc[last], at + REACH)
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
				Paint(i, a + (b - a) * (k - 0.5) / pieces, from, to, now)
			end
		else
			joined = false
		end
		i = i + 1
	end
end

-- Puts the new path in the old one's place once it has a line to show where the player is, or never will have.
local function Swap(x, y, now)
	local kept, keptProgress, keptAbsent = path, progress, absent
	path, progress, absent = coming.path, coming.progress, nil
	Grow()
	local map = Usable(x) and Usable(y) and Usable(now) and Continent(now)
	local i = map and Track(map, x, y)
	local ready = not path.cut and not i
	if i then
		if Terrain and Terrain.Has(map) then
			if not path.ground then path.ground, path.on, path.terrain, path.across, path.floors, path.far, path.exact = {}, {}, {}, {}, {}, {}, {}
				path.lean, path.rise, path.goal = {}, {}, {} end
			local segment = Nearest(i, x, y)
			Prepare(segment, map, now)
			ready = path.hi > segment or path.hi >= path.stretch[segment].stop
		else
			ready = true
		end
	end
	coming.since = coming.since or now
	if ready or now - coming.since > SWAP or now < coming.since then
		coming, searched = nil, nil
	else
		coming.progress = progress
		path, progress, absent = kept, keptProgress, keptAbsent
	end
end

-- finds the player on the path: the continent, the segment and fraction of it nearest them, and the yards to it
local function Locate(x, y, now)
	if coming then Swap(x, y, now) end
	if path then Grow() end
	reached = nil
	local map = path and Usable(x) and Usable(y) and Usable(now) and Continent(now)
	local i = map and Track(map, x, y)
	if not i then return end
	local segment, fraction, distance = Nearest(i, x, y)
	-- the window only follows; after a short cut the player may be somewhere else along the path altogether
	if distance > LOST and (not searched or now - searched >= SEARCH_EVERY or now < searched) then
		searched = now
		local found, least = Search(map, x, y, progress, REJOIN)
		if found and distance - least >= GAIN then
			progress = found
			segment, fraction, distance = Nearest(found, x, y)
		end
	end
	reached = path.arc[segment]
	if fraction > 0 then reached = reached + fraction * (path.arc[segment + 1] - reached) end
	return map, segment, fraction, distance
end

-- How far along the path of that revision the player is, in yards: what the ground line found, or looked for here
-- while it is not being drawn. Nothing until the line has that path.
function Line.At(x, y, now, wanted)
	if not (located and now - located >= 0 and now - located < STALE) then Locate(x, y, now) end
	if not coming and revision == wanted then return reached end
end

-- With hidden nothing is drawn, but all is kept ready for the first frame that is.
function Line.Draw(x, y, feet, now, hidden)
	used = 0
	local map, segment, fraction, distance = Locate(x, y, now)
	located = now
	if map then
		width, height = Camera.overlay:GetWidth(), Camera.overlay:GetHeight()
		if (feet == nil or Usable(feet)) and Usable(width) and Usable(height) then
			if Terrain and Terrain.Has(map) then
				if not path.ground then path.ground, path.on, path.terrain, path.across, path.floors, path.far, path.exact = {}, {}, {}, {}, {}, {}, {}
				path.lean, path.rise, path.goal = {}, {}, {} end
				Prepare(segment, map, now)
			end
			if hidden then
				feetMap = nil
				HideFrom(1)
				Line.empty = true
				return distance
			end
			local standing = Feet(map, x, y, feet, segment, fraction, distance, now)
			if Navi.Jumps then
				Navi.Watched(Navi.Jumps.See, path, segment, map, x, y, standing, feetSource, feetDoubt ~= nil, feet, now)
			end
			Stand(x, y)
			local onTerrain = path.ground and (feetSource == "terrain" or feetSource == "floor")
			if not Hills(Look, segment, map, standing, now, onTerrain) then path.hidden = nil end
			Join(map, x, y, segment, fraction, distance, now)
			Ribbon(segment, fraction, standing, now)
		end
	end
	HideFrom(used + 1)
	Line.empty = used == 0
	return distance
end

function Line.Hide() HideFrom(1) end

local BESIDE_PATH = 8 -- yards from the path within which a spot takes its height

-- the height the path has at a spot, where it is worked out there
function Line.HeightAt(map, x, y)
	if not path then return end
	local heights = path.ground or path.z
	local best, height = BESIDE_PATH ^ 2, nil
	for i = path.lo or 1, path.ground and path.hi or path.n do
		local d = path.map[i] == map and heights[i] and (path.x[i] - x) ^ 2 + (path.y[i] - y) ^ 2
		if d and d <= best then best, height = d, heights[i] end
	end
	return height
end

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
	coming = nil
	path, revision, progress, absent, searched, checked = nil, nil, nil, nil, nil, nil
	reached, located = nil, nil
	Line.Hide()
end

-- a new path drops a fade under way; clearing finishes it
function Line.SetPath(points, newRevision)
	if points and #points > 0 then
		if newRevision ~= nil and newRevision == revision then return end
		EndFade()
		if path and shown > 0 then
			coming = { path = Resample(points) }
		else
			Clear()
			path = Resample(points)
		end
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

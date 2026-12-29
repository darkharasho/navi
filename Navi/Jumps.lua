-- A small record of the line jumping, as the player sees it: where their feet and a spot of the line some 10 yd ahead
-- are on the screen, against where they should be after the frame before. The newest are kept in NaviDB.jumps with what
-- moved them, and NaviDB.jumpKinds has how often each kind came and its largest, for finding the cause later.
-- The way the camera turns, tilts and the feet go up and down is not known in advance, only that it does not come in
-- single steps: a frame is judged once the next one is seen, and what either neighbour's pace explains is no jump.
-- Besides that the feet or a spot of the line going up or down faster than the way walked explains is one too.
local _, Navi = ...

local abs, sqrt, floor, sin, cos, pi = math.abs, math.sqrt, math.floor, math.sin, math.cos, math.pi
local max = math.max

local KEPT = 12
local SEEN = 2 -- percent of the screen's height that the line must jump
local NEAR = 1 -- yards in front of the camera from which a spot counts
local AGAIN = 0.5 -- seconds in which more of the same kind is the same jump
local WITHIN = 0.25 -- seconds in which it is a jump of the line
local MOST = 1.5 -- yards it may move in that time, and besides them
local SLOPE = 1.25 -- yards for each yard walked: the steepest there is to walk
local LEFT = 10 -- yards between two looks that are no walk
local AHEAD = 10 -- samples of the line, about a yard each, from the player to the spot watched
local REST = 1 -- seconds between two records
local RULES = { line = "route", walk = "map floor", floor = "real floor", terrain = "terrain" }

local Camera, Air = Navi.Camera, Navi.Air
local Jumps = {}
Navi.Jumps = Jumps

-- what was drawn at the last look but one at least half of WITHIN before, and at the last such look
local before, latest = {}, {}
-- the last three frames: the camera, the player, the spot ahead, and what changed on the way there
local older, old, new = {}, {}, {}
local run = 0 -- frames in a row
local lastOf = {} -- when each kind last came
local lastX, lastY, lastFeet
local flying, rested

local function Mark(m, path, spot, x, y, feet, now)
	m.path, m.spot, m.z, m.x, m.y, m.feet, m.at = path, spot, path.ground and path.ground[spot], x, y, feet, now
end

local function Round(v) return type(v) == "number" and floor(v * 100 + 0.5) / 100 or nil end

local function Is(ask, unit)
	local v = ask and ask(unit)
	if canaccessvalue and not canaccessvalue(v) then return nil end
	return v and true or false
end

local function Table(of, key)
	if type(of[key]) ~= "table" then of[key] = {} end
	return of[key]
end

local function Record(kind, size, now, entry)
	if type(NaviDB) ~= "table" then NaviDB = {} end
	local jumps, tally = Table(NaviDB, "jumps"), Table(Table(NaviDB, "jumpKinds"), kind)
	local same = lastOf[kind] and now >= lastOf[kind] and now - lastOf[kind] < AGAIN
	lastOf[kind] = now
	local most = type(tally.most) == "number" and tally.most or 0
	tally.most = max(most, Round(size))
	if same then return end
	tally.count, tally.at = (type(tally.count) == "number" and tally.count or 0) + 1, entry.at
	entry.kind, entry.size = kind, Round(size)
	jumps[#jumps + 1] = entry
	while #jumps > KEPT do table.remove(jumps, 1) end
end

local function Wrap(a) return (a + pi) % (2 * pi) - pi end

-- where a spot so far from the player's feet is on the screen
local function Place(focal, yaw, pitch, pivot, dist, x, y, z)
	local cy, sy, cp, sp = cos(yaw), sin(yaw), cos(pitch), sin(pitch)
	z = z - pivot
	local ahead = x * cy + y * sy
	local depth = ahead * cp - z * sp + dist
	if depth < NEAR then return end
	return focal * (x * sy - y * cy) / depth, focal * (ahead * sp + z * cp) / depth
end

local wide, high, focal = 1, 1, 1

-- how far a spot is on the screen from where it is with all these taken back, 0 for one that is not on the screen
local function Shift(f, x, y, z, nx, ny, nz, yaw, pitch, pivot, dist, feet)
	local ax, ay = Place(focal, f.yaw, f.pitch, f.pivot, f.dist, nx - f.x, ny - f.y, nz - f.feet)
	local bx, by = Place(focal, f.yaw - yaw, f.pitch - pitch, f.pivot - pivot, f.dist - dist, x - f.x, y - f.y,
		z - f.feet + feet)
	if not (ax and bx) or abs(bx) > wide / 2 or abs(by) > high / 2 then return 0 end
	return sqrt((ax - bx) ^ 2 + (ay - by) ^ 2)
end

-- how much of a change neither the frame before nor the one after explains by its own pace
local function Step(change, was, will, dt, wasDt, willDt)
	if change == 0 then return 0 end
	local sign = change > 0 and 1 or -1
	local pace = max(0, sign * was / wasDt, sign * will / willDt)
	return sign * max(0, abs(change) - pace * dt)
end

local function Entry(now, map, x, y, feet, was, source, doubt, walk, lineWas, line, moving)
	local pivot, pitch = Camera.Pose()
	return { at = time and time() or floor(now), map = map, x = Round(x), y = Round(y), feet = Round(feet), was = Round(was),
		rule = RULES[source] or source, doubt = doubt or nil, walk = Round(walk), lineWas = Round(lineWas), line = Round(line),
		camera = Round(pivot), pitch = Round(pitch), moving = moving, jumping = Is(IsFalling),
		glide = Air and Air.Glided(now) or nil }
end

-- nil where there is nothing to tell
local function Told(v)
	v = Round(v)
	return v ~= 0 and v or nil
end

-- the frame before the newest one, now that its neighbours are known
local function Judge(now)
	local f, b, n = old, older, new
	local yaw = Step(f.turned, b.turned, n.turned, f.dt, b.dt, n.dt)
	local pitch = Step(f.tilted, b.tilted, n.tilted, f.dt, b.dt, n.dt)
	local feet = Step(f.rose, b.rose, n.rose, f.dt, b.dt, n.dt)
	local pivot, pull, line = f.raised, f.pulled, f.lifted
	local rough = abs(yaw) + abs(pitch) + (abs(feet) + abs(pivot) + abs(pull) + abs(line) + f.aside) / NEAR
	if rough * focal < high * SEEN / 100 then return end
	local x, y, z, nx, ny, nz = b.sx, b.sy, b.sz, f.tx, f.ty, f.tz
	-- by all together, and by each alone
	local function Size(yaw, pitch, pivot, pull, feet, lifted)
		local ahead = z and Shift(f, x, y, z, lifted and nx or x, lifted and ny or y, lifted and nz or z, yaw, pitch, pivot,
			pull, feet) or 0
		local below = Shift(f, f.x, f.y, f.feet, f.x, f.y, f.feet, yaw, pitch, pivot, pull, 0)
		return max(ahead, below) / high * 100
	end
	local size = Size(yaw, pitch, pivot, pull, feet, true)
	if size < SEEN then return end
	local kind, most = "path", f.aside > 0 and Size(0, 0, 0, 0, 0, true) or -1
	local function Try(name, alone) if alone > most then kind, most = name, alone end end
	if f.aside == 0 then Try("line", Size(0, 0, 0, 0, 0, true)) end
	Try("feet", Size(0, 0, 0, 0, feet))
	Try("pitch", Size(0, pitch, 0, 0, 0))
	Try("yaw", Size(yaw, 0, 0, 0, 0))
	Try("pivot", Size(0, 0, pivot, 0, 0))
	Try("pull", Size(0, 0, 0, pull, 0))
	local entry = Entry(now, f.map, f.x, f.y, f.feet, b.feet, f.source, f.doubt, f.walk, z, nz, (f.x - b.x) ^ 2 + (f.y - b.y) ^ 2 > 1e-4)
	entry.turned, entry.tilted = Told(yaw * 180 / pi), Told(pitch * 180 / pi) -- degrees
	entry.raised, entry.pulled, entry.aside = Told(pivot), Told(pull), Told(f.aside) -- yards
	entry.away, entry.short = Round(f.dist), Told(f.zoom - f.dist) -- the camera's distance, and what it lacks of the zoom
	entry.offset, entry.offsetWas = Told(Wrap(f.yaw - f.facing) * 180 / pi), Told(Wrap(b.yaw - b.facing) * 180 / pi)
	entry.read, entry.readWas, entry.placed = f.read, b.read, Round(f.placed)
	entry.ms = Round(f.dt * 1000)
	Record(kind, size, now, entry)
end

-- the nearest place of the path to a spot, near where the player is on it
local function Nearest(path, segment, map, x, y)
	local best, at
	for i = segment, math.min(path.n, segment + 3 * AHEAD) do
		local d = path.map[i] == map and (path.x[i] - x) ^ 2 + (path.y[i] - y) ^ 2
		if d and (not best or d < best) then best, at = d, i end
	end
	if not at then return end
	-- between its samples
	local j = at
	for i = at - 1, at, 1 do
		if i >= 1 and i < path.n and path.map[i] == map and path.map[i + 1] == map then
			local dx, dy = path.x[i + 1] - path.x[i], path.y[i + 1] - path.y[i]
			local span = dx * dx + dy * dy
			local t = span > 0 and max(0, math.min(1, ((x - path.x[i]) * dx + (y - path.y[i]) * dy) / span)) or 0
			local px, py = path.x[i] + t * dx, path.y[i] + t * dy
			local d = (px - x) ^ 2 + (py - y) ^ 2
			if d <= best + 1e-9 then best, j, at = d, i, i + t end
		end
	end
	local t = at - floor(at)
	local g = path.ground or path.z
	local z = g[j] and (t > 0 and g[j + 1] and g[j] + t * (g[j + 1] - g[j]) or g[j])
	return path.x[j] + t * ((path.x[j + 1] or path.x[j]) - path.x[j]), path.y[j] + t * ((path.y[j + 1] or path.y[j]) - path.y[j]),
		z, sqrt(best)
end

-- What the newest frame shows, against the one before.
local function Watch(path, segment, map, x, y, feet, source, doubt, walk, now)
	older, old, new = old, new, older
	local f, b = new, old
	wide, high, focal = Camera.Lens()
	f.path, f.map, f.x, f.y, f.feet, f.source, f.doubt, f.walk, f.at = path, map, x, y, feet, source, doubt, walk, now
	f.yaw, f.pitch, f.pivot, f.dist, f.zoom, f.facing, f.read, f.placed = Camera.Look()
	local ground = path.ground or path.z
	local spot = segment + AHEAD
	f.spot, f.sx, f.sy, f.sz = spot, path.x[spot], path.y[spot], path.map[spot] == map and ground[spot] or nil
	local fresh = run == 0 or map ~= b.map or now <= b.at or now - b.at > WITHIN or (x - b.x) ^ 2 + (y - b.y) ^ 2 > LEFT ^ 2
	run = fresh and 1 or run + 1
	if fresh then return end
	f.dt = now - b.at
	local yaw, offset = Wrap(f.yaw - b.yaw), Wrap(f.yaw - f.facing - b.yaw + b.facing)
	f.turned = abs(offset) < abs(yaw) and offset or yaw -- turned by the player, or behind them as they turn
	f.tilted, f.raised, f.rose = f.pitch - b.pitch, f.pivot - b.pivot, feet - b.feet
	f.pulled = (f.dist - f.zoom) - (b.dist - b.zoom)
	f.tx, f.ty, f.tz, f.lifted, f.aside = b.sx, b.sy, b.sz, 0, 0
	if b.sz then
		if path == b.path then
			f.tz = ground[b.spot] or b.sz
		else
			local tx, ty, tz, aside = Nearest(path, segment, map, b.sx, b.sy)
			if tx and tz then f.tx, f.ty, f.tz, f.aside = tx, ty, tz, aside end
		end
		f.lifted = f.tz - b.sz
	end
	if run >= 4 then Judge(now) end
end

-- Looks at a frame of the line: the path it has, the sample the player is at, their feet and what gave their height.
function Jumps.See(path, segment, map, x, y, feet, source, doubt, walk, now)
	Watch(path, segment, map, x, y, feet, source, doubt, walk, now)
	local falling = Air ~= nil and Air.Falling()
	local far = lastX and sqrt((x - lastX) ^ 2 + (y - lastY) ^ 2) or 0
	local fresh = not before.at or path ~= latest.path or far > LEFT or now < latest.at or now - latest.at > WITHIN
	-- a flight explains its own way up and down; what comes after it is measured from where it ended
	if not fresh and flying and not falling then
		Mark(before, path, before.spot, lastX, lastY, lastFeet, now)
		Mark(latest, path, latest.spot, lastX, lastY, lastFeet, now)
	end
	flying, lastX, lastY, lastFeet = falling, x, y, feet
	local spot = segment + AHEAD
	if fresh then
		Mark(before, path, spot, x, y, feet, now)
		Mark(latest, path, spot, x, y, feet, now)
		return
	end
	if falling then
		latest.at = now
		return
	end
	local z = path.ground and path.ground[before.spot]
	local rise = feet - before.feet
	local moved = sqrt((x - before.x) ^ 2 + (y - before.y) ^ 2)
	local shift = z and before.z and z - before.z or 0
	if (abs(rise) > MOST + SLOPE * moved or abs(shift) > MOST) and not (rested and now - rested < REST and now >= rested) then
		rested = now
		local up = max(abs(rise), abs(shift))
		Record(abs(rise) >= abs(shift) and "feet" or "line", up * focal / (new.dist + AHEAD) / high * 100, now,
			Entry(now, map, x, y, feet, before.feet, source, doubt, walk, before.z, z, moved > 0.1))
		Mark(before, path, spot, x, y, feet, now)
		Mark(latest, path, spot, x, y, feet, now)
	elseif now - latest.at >= WITHIN / 2 then
		before, latest = latest, before
		Mark(latest, path, spot, x, y, feet, now)
	end
end

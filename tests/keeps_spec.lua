-- The line stays where it is, point for point, under a player who runs along it, on every kind of trip, though the
-- engine plans again all the while. Leaving the way or changing a setting does change it, and then not close ahead of
-- a player who is on it.
jit.off() -- the game's Lua has no compiler, and the planning budget is timed
local client, Navi, ns, Engine
local sqrt, max, min = math.sqrt, math.max, math.min

local failures = 0
local function case(name, fn)
	local ok, problem = pcall(fn)
	if not ok then failures = failures + 1 end
	print((ok and "ok   " or "FAIL ") .. name .. (ok and "" or ": " .. tostring(problem)))
end

local function use(c, navi)
	client, Navi, ns, Engine = c, navi, NaviPathData.ns, navi.Engine
	client.useZones(ns.Zones)
	assert(Engine.LoadMaps(), "maps did not load")
end

local function settle()
	for frame = 1, 7200 do
		client.step(1)
		local plan = Engine.Plan()
		if frame > 60 and plan and not plan.provisional and not Engine.Status() and not ns.JourneyStatus() then return end
	end
	error("still planning")
end

local function begin(from, to, taxi)
	NaviEngineDB, NaviEngineCharDB, NaviDB, NaviCharDB = nil, nil, nil, nil
	local c = dofile("tests/client.lua")
	use(c, c.login())
	client.player.level = 60
	for _, id in ipairs(taxi or {}) do ns.charDB.taxi[id] = true end
	ns.TravelPolicyChanged()
	local p = client.player
	p.map, p.x, p.y = from[1], from[2], from[3]
	client.step(5)
	Engine.Go({ map = to[1], x = to[2], y = to[3] })
	settle()
end

local function line()
	local plan, index = Engine.Plan()
	local leg = plan and plan.legs[index]
	if leg and leg.mode == "walk" and leg.measured then return leg.walkPoints, plan, index end
	return nil, plan, index
end

-- the segment of a line nearest a spot, how far along it, and how far off
local function nearest(points, x, y)
	local at, share, off
	for i = 2, #points do
		local a, b = points[i - 1], points[i]
		local dx, dy = b.x - a.x, b.y - a.y
		local long = dx * dx + dy * dy
		local t = long > 0 and max(0, min(1, ((x - a.x) * dx + (y - a.y) * dy) / long)) or 0
		local d = sqrt((a.x + dx * t - x) ^ 2 + (a.y + dy * t - y) ^ 2)
		if not off or d <= off then at, share, off = i, t, d end
	end
	return at, share, off
end

-- the spot so many yards on along a line from the player
local function ahead(points, yards)
	local p = client.player
	local at, share = nearest(points, p.x, p.y)
	while true do
		local a, b = points[at - 1], points[at]
		local d = sqrt((b.x - a.x) ^ 2 + (b.y - a.y) ^ 2)
		local rest = d * (1 - share)
		if rest >= yards or at == #points then
			local t = d > 0 and min(1, share + yards / d) or 1
			return a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t
		end
		yards, at, share = yards - rest, at + 1, 0
	end
end

local function copied(points)
	local copy = {}
	for i, q in ipairs(points) do copy[i] = { x = q.x, y = q.y, z = q.z or q.ground } end
	return copy
end

local function same(a, b)
	if #a ~= #b then return false end
	for i, q in ipairs(a) do
		if q.x ~= b[i].x or q.y ~= b[i].y or q.z ~= (b[i].z or b[i].ground) then return false end
	end
	return true
end

-- Runs so many yards along the line, which may not change. Returns how many it was, fewer where the walk ends.
local function along(yards, each)
	local p, points = client.player, line()
	assert(points, "no walk to run along")
	local kept, was, run = copied(points), points, 0
	p.speed = 7
	while run < yards do
		p.x, p.y = ahead(was, 7 / 60)
		client.step(1)
		run = run + 7 / 60
		if each then each(run) end
		local now = line()
		if not now then break end
		-- the same table may have been written into
		if now ~= was or math.floor(run) ~= math.floor(run - 7 / 60) then
			assert(same(kept, now), ("the line changed after %.0f yd"):format(run))
			was = now
		end
	end
	p.speed = 0
	return run
end

local IRONFORGE, MENETHIL = { 0, -5030, -830 }, { 0, -3750, -830 }

for _, trip in ipairs({
	{ name = "plain", from = { 0, -9464, 62 }, to = { 0, -10629, 1037 }, yards = 500, modes = "walk" },
	{ name = "by tram", from = { 0, -8850, 640 }, to = { 0, -4900, -900 }, yards = 400, modes = "tram" },
	{ name = "by tram and boats", from = IRONFORGE, to = MENETHIL, yards = 500, modes = "tram.*boat" },
	{ name = "by portal and boat", from = { 1, 9950, 2280 }, to = { 1, 6400, 500 }, yards = 400, modes = "portal.*boat" },
	{ name = "by boat", from = { 0, -8850, 640 }, to = { 1, 6400, 500 }, yards = 500, modes = "boat" },
	{ name = "by flight", from = IRONFORGE, to = MENETHIL, taxi = { 6, 7 }, yards = 300, modes = "flight" },
}) do
	case(trip.name .. ": running on the line leaves it as it is", function()
		begin(trip.from, trip.to, trip.taxi)
		local _, plan = line()
		local modes = {}
		for i, leg in ipairs(plan.legs) do modes[i] = leg.mode end
		modes = table.concat(modes, " ")
		assert(modes:find(trip.modes), "it goes another way: " .. modes)
		local run = along(trip.yards)
		assert(run > 150, "only " .. run .. " yd run")
	end)
end

case("past a portal, too", function()
	begin({ 1, 9950, 2280 }, { 1, 6400, 500 })
	local _, plan = line()
	local to
	for _, leg in ipairs(plan.legs) do to = to or leg.mode == "portal" and leg.to end
	along(1000)
	client.player.map, client.player.x, client.player.y = to.map, to.x, to.y
	settle()
	assert(along(250) > 100, "the walk is too short to tell")
end)

case("following quests, with the log telling of kills", function()
	local h = dofile("tests/questclient.lua")
	h.start({
		quests = { { id = 1, title = "Wolves", level = 18, objectives = { { text = "Wolf slain: 0/10" } } } },
		places = { [1] = { objectives = { { { h.at(-700, 600) } } }, finisher = { "Eagan", h.at(0, -400) } } },
	})
	use(h.client, h.Navi)
	h.follow()
	settle()
	local goal, told = Engine.Goal(), 0
	assert(along(400, function(run)
		if run > told + 50 then
			told = told + 50
			h.quest(1).objectives[1].text = ("Wolf slain: %d/10"):format(told / 50)
			h.event()
		end
	end) > 390, "the walk ended")
	assert(Engine.Goal() == goal, "the trip was begun again")
end)

---------------------------------------------------------------- what does change it
case("planned again for a setting, the line stays where it is for 40 yd ahead", function()
	begin(IRONFORGE, MENETHIL)
	local moved = 0
	for _ = 1, 8 do
		along(35)
		local before = line()
		ns.TravelPolicyChanged()
		settle()
		local after = line()
		if after ~= before then
			moved = moved + 1
			for yards = 0, 38, 2 do
				local x, y = ahead(before, yards)
				local _, _, off = nearest(after, x, y)
				assert(off < 0.1, ("%.1f yd to the side %d yd ahead"):format(off, yards))
			end
			-- and it still is a line, with no leap in it
			for i = 2, #after do
				local a, b = after[i - 1], after[i]
				assert(b.x ~= a.x or b.y ~= a.y or i == #after, "a point twice")
			end
		end
	end
	assert(moved > 0, "never planned again")
end)

case("preferring roads or not changes it", function()
	begin({ 0, -9464, 62 }, { 0, -10629, 1037 })
	along(50)
	local before = copied(line())
	Engine.PreferRoads(false)
	settle()
	assert(not same(before, line()), "the line is the same")
end)

case("a flight learnt under way is taken, on the line or not", function()
	begin(IRONFORGE, MENETHIL)
	along(30)
	ns.charDB.taxi[6], ns.charDB.taxi[7] = true, true
	ns.TravelPolicyChanged()
	settle()
	local _, plan = line()
	local flies
	for _, leg in ipairs(plan.legs) do flies = flies or leg.mode == "flight" end
	assert(flies, "the plan is the old one")
end)

case("leaving the way changes it, on a trip by tram as well", function()
	begin(IRONFORGE, MENETHIL)
	along(50)
	local before = copied(line())
	local p = client.player
	p.x, p.y = -4905, -900
	settle()
	for _ = 1, 600 do client.step(1) end
	local after = line()
	local _, _, off = nearest(after, p.x, p.y)
	assert(not same(before, after) and off < 3, ("the line passes %.0f yd from the player"):format(off))
end)

os.exit(failures == 0 and 0 or 1)

-- Planning with roads preferred, on the trips it once took half a minute of CPU for. Timed, so it runs alone.
jit.off() -- the game's Lua has no compiler

local function check(ok, message)
	if not ok then error(message, 2) end
end

local function start(followRoads)
	local client = dofile("tests/client.lua")
	NaviEngineDB, NaviDB, NaviEngineCharDB = nil, { preferRoads = followRoads }, nil
	local Navi = client.login()
	local ns = NaviPathData.ns
	client.useZones(ns.Zones)
	check(Navi.Engine.LoadMaps(), "maps did not load")
	return client, Navi.Engine, ns
end

local function plan(trip, followRoads)
	local client, Engine, ns = start(followRoads)
	client.step(5)
	local p = client.player
	p.map, p.x, p.y = 0, trip.from[1], trip.from[2]
	local cpu, first, result = Engine.PlanningTime(), nil, nil
	Engine.Go({ map = 0, x = trip.to[1], y = trip.to[2] })
	for frame = 1, 7200 do
		client.step(1)
		result = Engine.Plan()
		first = first or result and frame / 60
		if result and not result.provisional and not Engine.Status() and not ns.JourneyStatus() then
			break
		end
	end
	check(#Engine.errors == 0, "engine error: " .. tostring(Engine.errors[1]))
	local modes = {}
	for _, leg in ipairs(result and result.legs or {}) do modes[#modes + 1] = leg.mode end
	return table.concat(modes, " "), Engine.PlanningTime() - cpu, first or math.huge
end

-- Both once went straight over the mountains, for 994 and 803 yards on ground steeper than 50 degrees, where nobody
-- stands. The ways round are far longer, 8200 yards for the first, which the tram and two boats beat by four minutes,
-- and longer to search for. cpu, in milliseconds, and first, the seconds until the first route, are one and a half times
-- what was measured on the machine these specs are written on.
local TRIPS = {
	{ name = "Ironforge gate to Menethil", from = { -5050, -780 }, to = { -3750, -830 }, cpu = 4500, first = 27,
		modes = "walk passage walk tram walk passage walk boat walk boat walk" },
	{ name = "Ironforge to Thorium Point", from = { -4821, -1152 }, to = { -6510, -1160 }, cpu = 7500, first = 51,
		modes = "walk" },
}

for _, trip in ipairs(TRIPS) do
	local plain = plan(trip, false)
	local modes, cpu, first = plan(trip, true)
	print(string.format("planning: %s: %s, %.0f ms CPU, first route after %.1f s", trip.name, modes, cpu, first))
	check(plain == trip.modes, trip.name .. " with roads off: " .. plain)
	check(modes == plain, trip.name .. ": " .. modes .. ", with roads off " .. plain)
	check(cpu <= trip.cpu, trip.name .. ": " .. cpu .. " ms of planning")
	check(first <= trip.first, trip.name .. ": first route after " .. first .. " s")
end

-- The frames a road walk lands in. Its line is moved to the middle of what it walks on there, long work done in slices.
-- The best of three runs: another program's work can lengthen any one frame.
do
	local best = math.huge
	for _ = 1, 3 do
		local client, Engine, ns = start(true)
		client.step(5)
		local p = client.player
		p.map, p.x, p.y = 1, -6110, -1140
		Engine.Go({ map = 1, x = -4517, y = -780 })
		local worst, last = 0, Engine.PlanningTime()
		for _ = 1, 600 do
			local hurry = ns.Path.budget > 3 -- before the first way is there
			client.step(1)
			if not hurry then worst = math.max(worst, Engine.PlanningTime() - last) end
			last = Engine.PlanningTime()
		end
		best = math.min(best, worst)
	end
	print(string.format("planning: Marshal's Refuge to Thalanaar: longest frame %.1f ms", best))
	check(best < 4, "a frame of " .. best .. " ms")
end

-- Nothing is worked out for long without a pause: with next to no budget a frame is one such piece. Judging the walks
-- not yet measured, on a search that has spread wide, once took 9 ms here in one.
do
	local best, what = math.huge, nil
	for _ = 1, 2 do
		local client, Engine, ns = start(true)
		client.step(5)
		local p = client.player
		p.map, p.x, p.y = 0, -4840, -1100
		Engine.Go({ map = 0, x = -14300, y = 520 })
		client.step(1)
		ns.Path.budget = 0.3
		Engine.LongestPiece()
		local longest, kind, settled = 0, nil, false
		collectgarbage("stop") -- its own pauses are not planning
		for frame = 1, 30000 do
			client.step(1)
			local took, doing = Engine.LongestPiece()
			if took > longest then longest, kind = took, doing end
			if frame % 1000 == 0 then
				collectgarbage("collect")
				collectgarbage("stop")
			end
			settled = frame > 120 and Engine.Plan() and not Engine.Status() and not ns.JourneyStatus()
			if settled then break end
		end
		collectgarbage("restart")
		check(settled, "still planning")
		if longest < best then best, what = longest, kind end
	end
	print(string.format("planning: Ironforge to Booty Bay: %.1f ms at most without a pause (%s)", best, what))
	check(best < 4, best .. " ms without a pause")
end

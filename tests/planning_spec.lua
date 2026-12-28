-- Planning with roads preferred, on the trips it once took half a minute of CPU for, one of which it sent round by
-- tram and two boats. Timed, so it runs alone.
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
		if result and not result.provisional and not Engine.Status() and not ns.JourneyStatus()
			and not ns.JourneySearch.Walks.Upgrading() then
			break
		end
	end
	check(#Engine.errors == 0, "engine error: " .. tostring(Engine.errors[1]))
	local modes = {}
	for _, leg in ipairs(result and result.legs or {}) do modes[#modes + 1] = leg.mode end
	return table.concat(modes, " "), Engine.PlanningTime() - cpu, first or math.huge
end

-- cpu: twice the milliseconds it took before roads were preferred; first: one and a half times the seconds its first
-- route took to show then. Both were measured on the machine these specs are written on.
local TRIPS = {
	{ name = "Ironforge gate to Menethil", from = { -5050, -780 }, to = { -3750, -830 }, cpu = 1320, first = 8 },
	{ name = "Ironforge to Thorium Point", from = { -4821, -1152 }, to = { -6510, -1160 }, cpu = 5400, first = 31 },
}

for _, trip in ipairs(TRIPS) do
	local plain = plan(trip, false)
	local modes, cpu, first = plan(trip, true)
	print(string.format("planning: %s: %s, %.0f ms CPU, first route after %.1f s", trip.name, modes, cpu, first))
	check(plain == "walk", trip.name .. " with roads off: " .. plain)
	check(modes == plain, trip.name .. ": " .. modes .. ", with roads off " .. plain)
	check(cpu <= trip.cpu, trip.name .. ": " .. cpu .. " ms of planning")
	check(first <= trip.first, trip.name .. ": first route after " .. first .. " s")
end

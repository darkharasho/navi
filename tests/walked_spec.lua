-- A journey walked along the line, replans and all: preferring roads changes which way you walk, never how you
-- travel. A road walk is longer than the plain one, and pricing what is left of it by that length once had Navi
-- tell a player halfway to Thorium Point to use their Hearthstone.
jit.off() -- the game's Lua has no compiler

local function check(ok, message)
	if not ok then error(message, 2) end
end

local KHARANOS = { name = "Kharanos", map = 0, x = -5600, y = -480 }
local THORIUM = { -6510, -1160 }

-- the ways the journey was to be travelled, in the order they were first proposed, for the first `yards` of walking
local function walked(trip, preferRoads)
	local client = dofile("tests/client.lua")
	NaviEngineDB, NaviDB, NaviEngineCharDB = nil, { preferRoads = preferRoads }, nil
	if trip.hearth then
		GetBindLocation = function() return KHARANOS.name end
		C_Item.GetItemCount = function(item) return item == 6948 and 1 or 0 end
	end
	local Navi = client.login()
	local ns, Engine = NaviPathData.ns, Navi.Engine
	client.useZones(ns.Zones)
	check(Engine.LoadMaps(), "maps did not load")
	if trip.hearth then
		ns.charDB.bind = { name = KHARANOS.name, map = KHARANOS.map, x = KHARANOS.x, y = KHARANOS.y }
	end
	for _, id in ipairs(trip.taxi or {}) do ns.charDB.taxi[id] = true end
	ns.TravelPolicyChanged()
	local p = client.player
	p.map, p.x, p.y = 0, trip.from[1], trip.from[2]
	Engine.Go({ map = 0, x = trip.to[1], y = trip.to[2] })

	local ways, seen = {}, {}
	local function look()
		local plan, index = Engine.Plan()
		if not plan or plan.provisional or ns.JourneyStatus() then return plan, index end
		local modes = {}
		for at = index, #plan.legs do modes[#modes + 1] = plan.legs[at].mode end
		local way = table.concat(modes, " ")
		if way ~= "" and not seen[way] then
			seen[way], ways[#ways + 1] = true, way
		end
		return plan, index
	end

	local yards, still, frame = 0, 0, 0
	while yards < trip.yards and still < 60 * 30 and frame < 60 * 1200 do
		client.step(1)
		frame = frame + 1
		if frame % 10 == 0 then
			local plan, index = look()
			local leg = plan and plan.legs[index]
			local points = leg and leg.mode == "walk" and leg.measured and leg.walkPoints
			local moved = false
			if points and #points > 1 then
				-- a sixth of a second at a run, from the nearest point of the line
				local best, at, share = math.huge, nil, nil
				for i = 2, #points do
					local a, b = points[i - 1], points[i]
					local dx, dy = b.x - a.x, b.y - a.y
					local length = dx * dx + dy * dy
					local t = length > 0 and math.max(0, math.min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / length)) or 0
					local d = (a.x + dx * t - p.x) ^ 2 + (a.y + dy * t - p.y) ^ 2
					if d < best then best, at, share = d, i, t end
				end
				local left = 7 / 6
				while left > 0 and at <= #points do
					local a, b = points[at - 1], points[at]
					local d = math.sqrt((b.x - a.x) ^ 2 + (b.y - a.y) ^ 2)
					local rest = d * (1 - share)
					if rest > left then
						share = share + left / d
						left = 0
					else
						left, at, share = left - rest, at + 1, 0
					end
					local t = at <= #points and share or 1
					local i = math.min(at, #points)
					a, b = points[i - 1], points[i]
					p.x, p.y = a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t
				end
				moved = left < 7 / 6 - 0.01
				yards = yards + 7 / 6 - left
			end
			still = moved and 0 or still + 10
		end
		if not Engine.Goal() then break end
	end
	check(#Engine.errors == 0, "engine error: " .. tostring(Engine.errors[1]))
	return table.concat(ways, ", then "), yards
end

-- least: yards that are walked, up to the first ride where there is one, for a trip that stalls compares nothing
local TRIPS = {
	-- from Ironforge the Hearthstone does save a minute and a half of a walk by road; from here it saves nothing, on no way
	{ name = "to Thorium Point, Hearthstone at Kharanos", from = { -5560, -540 }, to = THORIUM, hearth = true, yards = 3000,
		least = 2900 },
	{ name = "to Menethil, flights known", from = { -5050, -780 }, to = { -3750, -830 }, hearth = true, taxi = { 6, 7 },
		yards = 3000, least = 450 },
	{ name = "to Menethil, by the tram and the boats", from = { -5050, -780 }, to = { -3750, -830 }, hearth = true,
		yards = 3000, least = 600 },
}

local failures = 0
for _, trip in ipairs(TRIPS) do
	local plain = walked(trip, false)
	local road, yards = walked(trip, true)
	print(string.format("walked: %s: %s (%.0f yd walked)", trip.name, road, yards))
	if road ~= plain or yards < trip.least then
		failures = failures + 1
		print("FAIL " .. trip.name .. ": " .. road .. "; with roads off: " .. plain .. "; " .. yards .. " yd walked")
	end
end
check(failures == 0, failures .. " journeys travelled another way for preferring roads")

-- Swimming is priced to be walked round where there is a way, not saved for a few seconds down a coast.
jit.off() -- the game's Lua has no compiler

local client = dofile("tests/client.lua")
local Navi = client.login()
local ns, Engine = NaviPathData.ns, Navi.Engine
client.useZones(ns.Zones)
Engine.LoadMaps()

local failures = {}
local function case(name, fn)
	local ok, problem = pcall(fn)
	if not ok then
		failures[#failures + 1] = name
		print("FAIL " .. name .. ": " .. tostring(problem))
	else
		print("ok   " .. name)
	end
end

local function decoded(map, st, k)
	if ns.PathGrid.Ready(st, k) then return end
	ns.Path.Decode(map, { k }, function() end)
	for _ = 1, 600 do
		client.step(1)
		if ns.PathGrid.Ready(st, k) then return end
	end
	error("never decoded")
end

-- yards of a walk, and how many of them are water on the walking map
local function measure(map, points)
	local st, length, wet = ns.PathGrid.State(map), 0, 0
	for i = 2, #points do
		local a, b = points[i - 1], points[i]
		local d = math.sqrt((b.x - a.x) ^ 2 + (b.y - a.y) ^ 2)
		local n = math.max(1, math.ceil(d / 4))
		for j = 1, n do
			local t = (j - .5) / n
			local x, y = a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t
			local k, cell = ns.PathGrid.locate(st, x, y)
			if k then
				decoded(map, st, k)
				local za, zb = a.z or a.ground, b.z or b.ground
				local node = ns.PathGrid.snap(st, k, cell, x, y, za and zb and za + (zb - za) * t)
				if node and st.val[k][node + 1] == 2 then wet = wet + d / n end
			end
		end
		length = length + d
	end
	return length, wet
end

local function route(map, from, to)
	Engine.Clear()
	client.player.map, client.player.x, client.player.y = map, from[1], from[2]
	client.step(90)
	Engine.Go({ map = map, x = to[1], y = to[2] })
	local plan
	for i = 1, 60 * 120 do
		client.step(1)
		plan = Engine.Plan()
		if i > 600 and plan and not plan.provisional and not Engine.Status() and not ns.JourneyStatus() then break end
	end
	assert(plan, "no route")
	local length, wet, last = 0, 0, nil
	for _, leg in ipairs(plan.legs) do
		assert(leg.mode == "walk", "not on foot: " .. leg.mode)
		local l, w = measure(map, leg.walkPoints)
		length, wet, last = length + l, wet + w, leg.walkPoints[#leg.walkPoints]
	end
	assert(math.abs(last.x - to[1]) < 30 and math.abs(last.y - to[2]) < 30, "stops short")
	print(("     %.0f yd, %.0f in water"):format(length, wet))
	return length, wet
end

local WESTFALL = { -10542.146, 1027.431 }

for name, from in pairs({ quay = { -8598.2, 1236.4 }, dock = { -8657, 1333 } }) do
	case("from Stormwind Harbor's " .. name .. " to Westfall is walked, not swum down the coast", function()
		local _, wet = route(0, from, WESTFALL)
		assert(wet < 30, "swims " .. wet)
	end)
end

case("a short swim that saves a long way round is still swum", function()
	local length, wet = route(0, { 660, -1943 }, { 769, -2008 })
	assert(wet > 25 and length < 300, "went round")
end)

case("a place only swimming reaches still gets a route", function()
	local _, wet = route(1, { -776, -4920 }, { -1180, -5450 })
	assert(wet > 100, "not swum")
end)

case("Friend of Fishes swims to Westfall, and either way plans the trip under way again", function()
	local from = { -8598.2, 1236.4 }
	Navi.Settings.Set("friendOfFishes", true)
	local _, wet = route(0, from, WESTFALL)
	assert(wet > 100, "walked: " .. wet)
	local function settled(want)
		for _ = 1, 60 * 120 do
			client.step(1)
			local plan = Engine.Plan()
			if plan and not plan.provisional and not Engine.Status() then
				local water = 0
				for _, leg in ipairs(plan.legs) do
					if leg.walkPoints then water = water + select(2, measure(0, leg.walkPoints)) end
				end
				if want(water) then return end
			end
		end
		error("never planned again")
	end
	Navi.Settings.Set("friendOfFishes", false)
	settled(function(water) return water < 30 end)
	Navi.Settings.Set("friendOfFishes", true)
	settled(function(water) return water > 100 end)
	Navi.Settings.Set("friendOfFishes", false)
end)

case("water walking still costs as land", function()
	assert(ns.JourneyWaterCost() == 3, "swim: " .. ns.JourneyWaterCost())
	C_UnitAuras.GetPlayerAuraBySpellID = function() return {} end
	assert(ns.JourneyWaterCost() == 1, "walking on water: " .. ns.JourneyWaterCost())
end)

if #failures > 0 then
	print(#failures .. " failed")
	os.exit(1)
end

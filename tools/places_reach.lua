-- Every place /navi knows by name can be walked to: from the nearest flight master on its continent, plan a trip and
-- see where the line ends. Run by hand, not by tests/run.sh: it plans about 75 trips.
--   nice -n 19 taskset -c 0-3 luajit tools/places_reach.lua [name ...]
-- FACTION=Horde plays it as the Horde (Alliance by default: Thunder Bluff's lifts are the Horde's, so it is flagged
-- then); FROM=<flight node> starts every trip at that flight master.
-- Prints one line a place; a place is flagged (!) when the line ends over 40 yd from it, or over 15 yd above or below
-- where it has a height, or no plan was found.
jit.off() -- the game's Lua has no compiler
package.path = "./?.lua;" .. package.path

local FAR, HIGH = 40, 15
local wanted = {}
for _, name in ipairs(arg) do wanted[name:lower()] = true end

local flagged = 0
local client = dofile("tests/client.lua")
client.faction = os.getenv("FACTION") or client.faction
NaviEngineDB, NaviDB, NaviEngineCharDB = nil, nil, nil
local Navi = client.login()
local ns = NaviPathData.ns
client.useZones(ns.Zones)
assert(Navi.Engine.LoadMaps(), "maps did not load")
client.step(5)

local function nearestTaxi(spot)
	local best, far
	for _, node in pairs(ns.TaxiNodes) do
		if node.map == spot.map and node.x then
			local d = (node.x - spot.x) ^ 2 + (node.y - spot.y) ^ 2
			if d > 30 ^ 2 and (not far or d < far) then best, far = node, d end
		end
	end
	return best
end

for _, entry in ipairs(Navi.Places.List()) do
	if next(wanted) == nil or wanted[entry.name:lower()] then
		local spot = Navi.Places.Spot(entry)
		local from = os.getenv("FROM") and ns.TaxiNodes[tonumber(os.getenv("FROM"))] or nearestTaxi(spot)
		local p = client.player
		p.map, p.x, p.y, p.z = from.map, from.x, from.y, from.z
		client.step(2)
		Navi.Engine.Clear()
		client.step(2)
		Navi.Engine.Go({ map = spot.map, x = spot.x, y = spot.y, z = spot.z })
		local result
		for _ = 1, 7200 do
			client.step(1)
			result = Navi.Engine.Plan()
			if result and not result.provisional and not Navi.Engine.Status() and not ns.JourneyStatus() then break end
		end
		local last
		for _, leg in ipairs(result and result.legs or {}) do
			local points = leg.walkPoints
			if points and #points > 0 then last = points[#points] end
		end
		local line
		if not last then
			line = "! " .. entry.name .. ": no walk found from " .. from.name
			flagged = flagged + 1
		else
			local off = math.sqrt((last.x - spot.x) ^ 2 + (last.y - spot.y) ^ 2)
			local rise = spot.z and last.z and math.abs(last.z - spot.z)
			local bad = off > FAR or (rise and rise > HIGH)
			if bad then flagged = flagged + 1 end
			line = ("%s %s: ends %.0f yd off%s, from %s"):format(bad and "!" or " ", entry.name, off,
				rise and (", %.0f yd up/down"):format(rise) or "", from.name)
		end
		print(line)
		io.stdout:flush()
	end
end
print(flagged .. " flagged")

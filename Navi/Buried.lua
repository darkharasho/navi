-- The ground a city is built over, which the walking maps took for ground people walk on: Stormwind's streets are at 97
-- and it lies under them at 60, with nothing in the way for the shortest walk there is. Navi_Maps/Buried.lua, written by
-- tools/buried.lua, says which nodes are on it; the engine asks here to have them taken out of what it decodes.
local ns = NaviPathData.ns

-- Takes the buried nodes out of a cluster's values. True where there are any.
function ns.Buried(map, k, val)
	local all = NaviPathData.buried
	local runs = all and all[map] and all[map][k]
	if not runs then return end
	local node = 0
	for i = 1, #runs, 2 do
		node = node + runs[i]
		for n = node + 1, node + runs[i + 1] do val[n] = 0 end
		node = node + runs[i + 1]
	end
	return true
end

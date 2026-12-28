-- /navi 45.8, 58.2: a trip to a place given by its map coordinates, in the zone the player is in or in one named first.
local _, Navi = ...

local Engine, Trip = Navi.Engine, Navi.Trip
local Usable = Engine.Usable

local ZONE = 3 -- Enum.UIMapType.Zone; what is above it is a map inside a zone
local EXAMPLE = "Type it like this: /navi 45.8, 58.2 or /navi Westfall 45.8, 58.2"

local Coords = {}
Navi.Coords = Coords

local function Here()
	local id = C_Map.GetBestMapForUnit("player")
	for _ = 1, 5 do
		local info = Usable(id) and id and C_Map.GetMapInfo(id)
		if not info then return end
		if info.mapType <= ZONE then return info.mapType == ZONE and id or nil end
		id = info.parentMapID
	end
end

-- the zone of that name, or the only one that begins so
local function Named(name)
	name = name:lower()
	local found, several
	for id in pairs(Engine.ZoneMaps()) do
		local info = C_Map.GetMapInfo(id)
		local full = info and info.name and info.name:lower()
		if full == name then return id end
		if full and full:sub(1, #name) == name then found, several = id, found end
	end
	return not several and found or nil
end

-- What was typed after /navi: true when it was a place, whether or not it could be gone to.
function Coords.Go(message)
	local zone, x, y = message:match("^%s*(%D-)%s*(%d+%.?%d*)%s*[,;%s]%s*(%d+%.?%d*)")
	if not x then return false end
	x, y = tonumber(x), tonumber(y)
	if x > 100 or y > 100 then
		print("Navi: map coordinates go from 0 to 100. " .. EXAMPLE)
		return true
	end
	local id
	if zone ~= "" then
		id = Named(zone)
		if not id then
			print("Navi: I don't know a zone called " .. zone .. ". " .. EXAMPLE)
			return true
		end
	else
		id = Here()
	end
	local map, wx, wy
	if id then map, wx, wy = Engine.MapPoint(id, x / 100, y / 100) end
	if map then
		Trip.Start({ map = map, x = wx, y = wy })
	else
		print("Navi: I can't tell which zone that is in. " .. EXAMPLE)
	end
	return true
end

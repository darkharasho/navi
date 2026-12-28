-- The picture for each kind of thing to do, the same on the card and on the sign.
local _, Navi = ...

local ZEPPELIN = "Interface\\AddOns\\Navi\\Media\\Zeppelin" -- the client has no zeppelin icon
local ATLAS = { boat = "flightmasterferry", tram = "poi-door-arrow-down", lift = "poi-door-arrow-up",
	portal = "TaxiNode_Continent_Neutral", passage = "questlog-questtypeicon-dungeon", teleport = "Innkeeper",
	finish = "Waypoint-MapPin-Tracked", message = "Waypoint-MapPin-Untracked" }

local Icons = {}
Navi.Icons = Icons

local worn = {} -- by texture, what it shows now

-- puts the icon for kind on a texture, its longer side `size`; does nothing when it shows that already
function Icons.Set(texture, kind, size)
	local name = ATLAS[kind]
	if kind == "flight" then
		local side = UnitFactionGroup("player")
		side = Navi.Engine.Usable(side) and side
		name = "taxinode_" .. ((side == "Alliance" or side == "Horde") and side:lower() or "neutral")
	end
	if worn[texture] == (name or kind) then return end
	worn[texture] = name or kind
	local width, tall = size, size
	if name then
		texture:SetAtlas(name)
		local info = C_Texture.GetAtlasInfo(name)
		if info then
			local k = size / math.max(info.width, info.height)
			width, tall = info.width * k, info.height * k
		end
	else
		texture:SetTexture(ZEPPELIN)
		texture:SetTexCoord(0, 1, 0, 1) -- an atlas leaves its crop behind
	end
	texture:SetSize(width, tall)
end

-- /navi deadmines, /navi dm, /navi bb: places known by name. A dungeon or raid leads to its door, a town to its inn.
-- Names are matched with case, spaces and punctuation left out: a short name first, then a full name, then the start
-- of either. Only places everyone knows are here; flight points, people and whole zones are not.
local _, Navi = ...

local Engine = Navi.Engine

local Places = {}
Navi.Places = Places

-- dungeon: the instance map, whose door Engine.Entrance has. inn: the innkeeper's creature, on map. taxi: a flight
-- master's node, for a town with no innkeeper who stands still.
-- stylua: ignore
local LIST = {
	-- dungeons and raids
	{ name = "Shadowfang Keep", short = { "sfk" }, dungeon = 33 },
	{ name = "Stormwind Stockade", short = { "stocks", "stockade", "stockades" }, dungeon = 34 },
	{ name = "Deadmines", short = { "dm", "vc" }, dungeon = 36 },
	{ name = "Wailing Caverns", short = { "wc" }, dungeon = 43 },
	{ name = "Razorfen Kraul", short = { "rfk" }, dungeon = 47 },
	{ name = "Blackfathom Deeps", short = { "bfd" }, dungeon = 48 },
	{ name = "Uldaman", short = { "ulda" }, dungeon = 70 },
	{ name = "Gnomeregan", short = { "gnomer" }, dungeon = 90 },
	{ name = "Sunken Temple", short = { "st", "temple" }, dungeon = 109 },
	{ name = "Razorfen Downs", short = { "rfd" }, dungeon = 129 },
	{ name = "Scarlet Monastery", short = { "sm", "smgy", "smlib", "smarm", "smcath" }, dungeon = 189 },
	{ name = "Zul'Farrak", short = { "zf" }, dungeon = 209 },
	{ name = "Blackrock Spire", short = { "brs", "lbrs", "ubrs" }, dungeon = 229 },
	{ name = "Blackrock Depths", short = { "brd" }, dungeon = 230 },
	{ name = "Onyxia's Lair", short = { "ony", "onyxia" }, dungeon = 249 },
	{ name = "Scholomance", short = { "scholo" }, dungeon = 289 },
	{ name = "Zul'Gurub", short = { "zg" }, dungeon = 309 },
	{ name = "Stratholme", short = { "strat" }, dungeon = 329 },
	{ name = "Maraudon", short = { "mara" }, dungeon = 349 },
	{ name = "Ragefire Chasm", short = { "rfc" }, dungeon = 389 },
	{ name = "Molten Core", short = { "mc" }, dungeon = 409 },
	{ name = "Dire Maul", short = { "dire", "diremaul", "dm east", "dm west", "dm north", "dme", "dmw", "dmn" },
		dungeon = 429 },
	{ name = "Blackwing Lair", short = { "bwl" }, dungeon = 469 },
	{ name = "Ruins of Ahn'Qiraj", short = { "aq20", "raq" }, dungeon = 509 },
	{ name = "Ahn'Qiraj Temple", short = { "aq40", "taq" }, dungeon = 531 },
	{ name = "Naxxramas", short = { "naxx" }, dungeon = 533 },
	-- cities
	{ name = "Stormwind", short = { "sw", "stormwind city" }, map = 0, inn = 6740 },
	{ name = "Ironforge", short = { "if" }, map = 0, inn = 5111 },
	{ name = "Darnassus", short = { "darn" }, map = 1, inn = 6735 },
	{ name = "Orgrimmar", short = { "org", "orgri" }, map = 1, inn = 6929 },
	{ name = "Undercity", short = { "uc" }, map = 0, inn = 6741 },
	{ name = "Thunder Bluff", short = { "tb" }, map = 1, inn = 6746 },
	-- Alliance towns
	{ name = "Goldshire", short = { "gs" }, map = 0, inn = 295 },
	{ name = "Kharanos", map = 0, inn = 1247 },
	{ name = "Lakeshire", map = 0, inn = 6727 },
	{ name = "Darkshire", map = 0, inn = 6790 },
	{ name = "Sentinel Hill", map = 0, inn = 8931 },
	{ name = "Southshore", short = { "ss" }, map = 0, inn = 2352 },
	{ name = "Menethil Harbor", short = { "menethil" }, map = 0, inn = 1464 },
	{ name = "Thelsamar", map = 0, inn = 6734 },
	{ name = "Auberdine", map = 1, inn = 6737 },
	{ name = "Astranaar", map = 1, inn = 6738 },
	{ name = "Theramore", short = { "theramore isle" }, map = 1, inn = 6272 },
	{ name = "Feathermoon Stronghold", short = { "feathermoon" }, map = 1, inn = 7736 },
	{ name = "Nijel's Point", short = { "nijels" }, map = 1, inn = 11103 },
	{ name = "Stonetalon Peak", map = 1, inn = 16458 },
	-- Horde towns
	{ name = "The Crossroads", short = { "xroads", "crossroads" }, map = 1, inn = 3934 },
	{ name = "Razor Hill", map = 1, inn = 6928 },
	{ name = "Bloodhoof Village", short = { "bloodhoof" }, map = 1, inn = 6747 },
	{ name = "Brill", map = 0, inn = 5688 },
	-- Innkeeper Shay walks about the inn, so the flight master stands in
	{ name = "Tarren Mill", short = { "tm" }, taxi = 13 },
	{ name = "Hammerfall", map = 0, inn = 9501 },
	{ name = "Kargath", map = 0, inn = 9356 },
	{ name = "The Sepulcher", short = { "sepulcher" }, map = 0, inn = 6739 },
	{ name = "Splintertree Post", short = { "splintertree" }, map = 1, inn = 12196 },
	{ name = "Camp Taurajo", short = { "taurajo" }, map = 1, inn = 7714 },
	{ name = "Freewind Post", short = { "freewind" }, map = 1, inn = 11116 },
	{ name = "Sun Rock Retreat", short = { "sun rock" }, map = 1, inn = 7731 },
	{ name = "Shadowprey Village", short = { "shadowprey" }, map = 1, inn = 11106 },
	{ name = "Camp Mojache", short = { "mojache" }, map = 1, inn = 7737 },
	{ name = "Stonard", map = 0, inn = 6930 },
	{ name = "Grom'gol Base Camp", short = { "gromgol" }, map = 0, inn = 5814 },
	{ name = "Revantusk Village", short = { "revantusk" }, map = 0, inn = 14731 },
	-- towns for everyone
	{ name = "Booty Bay", short = { "bb" }, map = 0, inn = 6807 },
	{ name = "Gadgetzan", short = { "gadget" }, map = 1, inn = 7733 },
	{ name = "Ratchet", map = 1, inn = 6791 },
	{ name = "Everlook", map = 1, inn = 11118 },
	{ name = "Cenarion Hold", map = 1, inn = 15174 },
	-- no innkeeper stands still in these: the flight master does
	{ name = "Light's Hope Chapel", short = { "lhc", "lights hope" }, taxi = 67 },
	{ name = "Thorium Point", taxi = 74 },
	{ name = "Nighthaven", short = { "moonglade" }, taxi = 62 },
}

local STARTED = 3 -- letters typed before the start of a name counts: "h" is not Hammerfall, nor "ah" Ahn'Qiraj

local function Compact(text)
	return (text:gsub("’", "'"):lower():gsub("[^%w]", ""))
end

for _, entry in ipairs(LIST) do
	entry.key = Compact(entry.name)
	entry.keys = {}
	for i, short in ipairs(entry.short or {}) do entry.keys[i] = Compact(short) end
end

function Places.List() return LIST end

-- the places a typed name fits: a short name, else a full name, else the start of either once three letters are typed.
-- Empty when none fits.
function Places.Find(text)
	local typed = Compact(text or "")
	if typed == "" then return {} end
	local short, full, started = {}, {}, {}
	for _, entry in ipairs(LIST) do
		local begins = entry.key:sub(1, #typed) == typed
		for _, key in ipairs(entry.keys) do
			if key == typed then short[#short + 1] = entry end
			begins = begins or key:sub(1, #typed) == typed
		end
		if entry.key == typed then full[#full + 1] = entry end
		if begins then started[#started + 1] = entry end
	end
	if #short > 0 then return short end
	if #full > 0 then return full end
	if #typed < STARTED then return {} end
	return started
end

-- what at a place it leads to, as said to the player
function Places.Kind(entry)
	if entry.dungeon then return "the way in" end
	if entry.inn then return "the inn" end
	return "the flight master"
end

-- where a place leads: a dungeon's door, a town's inn. A door past the end of the walking maps leads to where they end
-- instead, and the cave is the second value.
function Places.Spot(entry)
	if entry.dungeon then
		local door = Engine.Entrance(entry.dungeon)
		if not door then return nil end
		local cave = Navi.Unmapped and Navi.Unmapped.Door(door.map, door.x, door.y)
		if cave then return { map = cave.map, x = cave.x, y = cave.y, z = cave.z }, cave end
		return { map = door.map, x = door.x, y = door.y, z = door.z }
	end
	if entry.inn then
		local x, y, z = Engine.Spawn(entry.map, entry.inn)
		if x then return { map = entry.map, x = x, y = y, z = z } end
		return nil
	end
	if entry.taxi then
		local map, x, y, z = Engine.TaxiSpot(entry.taxi)
		if map then return { map = map, x = x, y = y, z = z } end
	end
end

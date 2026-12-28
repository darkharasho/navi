-- Flight points and flights: those OpenMap has already saved are brought in, a long walk with none known says how to
-- fix that, and the trip's flight is bought at the flight master.
local _, Navi = ...

local Engine, Trip, Prompt, Ride = Navi.Engine, Navi.Trip, Navi.Prompt, Navi.Ride
local Usable = Engine.Usable

local ASK = "Open any flight master's map once so I can use your flights"
local ASK_FOR = 5 -- seconds the words stay
local ON_FOOT = 180 -- seconds of walking that make a flight matter

local Flights = {}
Navi.Flights = Flights

-- OpenMapCharDB.worldmap.flightsKnown, by point name; only read. Returns the points added.
function Flights.Import()
	local db = OpenMapCharDB
	if type(db) ~= "table" then return 0 end
	local saved = db.flightsKnown
	local worldmap = db.worldmap
	if type(worldmap) == "table" then
		-- only version 2 is to be trusted: OpenMap wipes anything else, which held points only flown through
		local version = worldmap.flightsKnownV
		if version == 2 then saved = worldmap.flightsKnown end
	end
	if type(saved) ~= "table" then return 0 end
	return Engine.LearnFlights(saved)
end

local asked, lookedAt

-- called while a trip runs; says it once a login
function Flights.Remind()
	if asked or lookedAt and GetTime() - lookedAt < 1 then return end
	lookedAt = GetTime()
	if Engine.KnowsFlights() or Engine.Status() then return end
	local plan, index = Engine.Plan()
	if not plan or plan.provisional then return end
	local seconds = 0
	for i = index, #plan.legs do
		local leg = plan.legs[i]
		if leg.mode == "walk" and leg.arrive then seconds = seconds + (leg.arrive - leg.depart) / 1000 end
	end
	if seconds > ON_FOOT then
		asked = true
		Prompt.Flash(ASK, ASK_FOR)
	end
end

---------------------------------------------------------------- taking the flight
-- A flight costs money and cannot be undone. It is bought only with a trip under way, a proven plan with nothing
-- being searched, the flight next (Engine.TakeFlight), and Shift not down at any point of the visit. A visit starts
-- with the gossip or the flight map and ends when the flight map closes, or with another visit.
local SHIFT_CLICK = 1 -- seconds after Shift is let go that a click may still have been made with it
local TRY = 0.2 -- seconds between looks while the flight map is open

local who -- the GUID of the one visited
local shifted -- Shift was down during this visit
local shut -- its gossip has closed, so the next gossip is a new visit
local open, bought, ticker
local released -- when Shift was last let go

local function Shift()
	return IsShiftKeyDown() or released ~= nil and GetTime() - released < SHIFT_CLICK
end

-- the gossip line, which the engine picks (Transport/Taxi.lua)
local function Allow()
	Engine.AutoTaxi(Trip.Active() and not (shifted and not shut) and not Shift())
end

local function End()
	who, shifted, shut, open, bought = nil, nil, nil, nil, nil
	if ticker then ticker:Cancel() end
	ticker = nil
end

local function Meet()
	local guid = UnitGUID("npc")
	if not Usable(guid) then guid = nil end
	if guid and who and guid ~= who then End() end
	who = guid or who
	if Shift() then shifted = true end
end

local function Buy()
	if Shift() then shifted = true end
	if open and not bought and not shifted and Trip.Active() then bought = Engine.TakeFlight() end
end

local visits = CreateFrame("Frame")
for _, event in ipairs({ "GOSSIP_SHOW", "GOSSIP_CLOSED", "TAXIMAP_OPENED", "TAXI_NODE_STATUS_CHANGED",
	"TAXIMAP_CLOSED", "MODIFIER_STATE_CHANGED" }) do
	visits:RegisterEvent(event)
end
visits:SetScript("OnEvent", function(_, event, arg, down)
	if event == "GOSSIP_SHOW" then
		if shut then End() end
		Meet()
	elseif event == "GOSSIP_CLOSED" then
		-- the flight map may still be on its way, so the visit is not over
		if not arg then shut = true end
	elseif event == "TAXIMAP_OPENED" then
		Meet()
		open = true
		ticker = ticker or C_Timer.NewTicker(TRY, Buy)
		Buy()
	elseif event == "TAXI_NODE_STATUS_CHANGED" then
		Buy()
	elseif event == "TAXIMAP_CLOSED" then
		End()
	elseif arg == "LSHIFT" or arg == "RSHIFT" then
		if down == 0 then
			released = GetTime()
			C_Timer.After(SHIFT_CLICK + 0.1, Allow)
		elseif open or who then
			shifted = true
		end
	else
		return
	end
	Allow()
end)

---------------------------------------------------------------- naming the flight
-- whatever took it, the trip or the player
hooksecurefunc("TakeTaxiNode", function(slot)
	local name = TaxiNodeName(slot)
	Ride.Bound(Usable(name) and name:match("^[^,]*") or nil)
end)

Trip.OnChange(Allow)

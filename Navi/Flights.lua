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
-- with the gossip or the flight map and ends when the flight map closes, or with another visit. Opening the map asks
-- once: the first settled answer is the last, so that no flight is bought from a map left open. A new trip asks again.
local SHIFT_CLICK = 1 -- seconds after Shift is let go that a click may still have been made with it
local TRY = 0.2 -- seconds between looks while the flight map is open
local WAIT = 45 -- seconds after it opens that the answer may still come: some ways take a while after a login
local LEAST = 1 -- seconds before "no flight" is believed: a point this map teaches is not yet being planned with

local who -- the GUID of the one visited
local visiting
local shifted -- Shift was down during this visit
local shut -- its gossip has closed, so the next gossip is a new visit
local open, bought, ticker
local asking, answered -- when the map was asked, and whether that is over
local released -- when Shift was last let go

local function Shift()
	return IsShiftKeyDown() or released ~= nil and GetTime() - released < SHIFT_CLICK
end

-- the gossip line, which the engine picks (Transport/Taxi.lua)
local function Allow()
	Engine.AutoTaxi(Trip.Active() and not (shifted and not shut) and not Shift())
end

local function End()
	who, visiting, shifted, shut, open, bought, asking, answered = nil, nil, nil, nil, nil, nil, nil, nil
	if ticker then ticker:Cancel() end
	ticker = nil
	Engine.Hurry(false)
end

local function Meet()
	local guid = UnitGUID("npc")
	if not Usable(guid) then guid = nil end
	if guid and who and guid ~= who then End() end
	who, visiting = guid or who, true
	if Shift() then shifted = true end
end

local function Buy()
	if Shift() then shifted = true end
	if not open or bought or answered or shifted or not Trip.Active() then return end
	local age = GetTime() - asking
	if age > WAIT then
		answered = true
		return
	end
	local answer = Engine.TakeFlight()
	if answer then
		bought = true
	elseif answer == false and age >= LEAST then
		answered = true
	end
end

-- a look at the open flight map; the planning hurries while the answer is waited for
local function Look()
	Buy()
	Engine.Hurry(open and not (bought or answered or shifted) and Trip.Active())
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
		if not open then open, asking = true, GetTime() end
		ticker = ticker or C_Timer.NewTicker(TRY, Look)
		Look()
	elseif event == "TAXI_NODE_STATUS_CHANGED" then
		Look()
	elseif event == "TAXIMAP_CLOSED" then
		End()
	elseif arg == "LSHIFT" or arg == "RSHIFT" then
		if down == 0 then
			released = GetTime()
			C_Timer.After(SHIFT_CLICK + 0.1, Allow)
		elseif visiting then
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

hooksecurefunc(Trip, "Start", function()
	if open then asking, answered = GetTime(), nil end
end)

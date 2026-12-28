-- Flight points and flights: those OpenMap has already saved are brought in, a long walk with none known says how to
-- fix that, and the trip's flight is taken only while there is a trip, and not after a Shift-click.
local _, Navi = ...

local Engine, Trip, Prompt = Navi.Engine, Navi.Trip, Navi.Prompt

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
		-- before version 2 it also held points only flown through, and OpenMap forgets those itself
		local version = worldmap.flightsKnownV
		if type(version) ~= "number" or version >= 2 then saved = worldmap.flightsKnown end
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
-- The engine picks the gossip line and the flight (Transport/Taxi.lua). A flight costs money, so it may only with a
-- trip under way; and a Shift-click skips the whole visit, though Shift be let go before the flight map shows.
local skipped

local function Allow()
	Engine.AutoTaxi(Trip.Active() and not skipped)
end

local visits = CreateFrame("Frame")
visits:RegisterEvent("GOSSIP_SHOW")
visits:RegisterEvent("TAXIMAP_CLOSED")
visits:SetScript("OnEvent", function(_, event)
	skipped = event == "GOSSIP_SHOW" and IsShiftKeyDown()
	Allow()
end)

Trip.OnChange(Allow)

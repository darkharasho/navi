-- The client gives no height, and the camera goes up and down with the character, so how high a jump or a fall has
-- them is worked out from when it began. The figures are the client's well-known movement figures.
local _, Navi = ...

local abs, max, min, floor = math.abs, math.max, math.min, math.floor

local UP, DOWN = 7.9555, 9.6456 -- h = UP t - DOWN t^2 yards
local APEX = 1.64 -- yards, the top of a jump
local REACH = 0.5 -- yards above that a floor may still be and be landed on
local DEEP = 2 -- yards under where it began from which a flight is a fall to another floor
local FRESH = 0.25 -- seconds what is known of a flight stands without being looked at
local PRESSED = 0.3 -- seconds from the key to the falling being seen, at most
local LAG = 0.25 -- yards above the floor from which a key pressed is the next jump: the falling is said to last a frame more
local GLIDES = { "Walk on Air", "Slow Fall", "Levitate" }
local STEERED = GLIDES[1] -- glides from the moment it is up, whatever the client says of falling
local LATE = 0.4 -- seconds past where free fall ends after which one still falling must be gliding
local AFTER = 5 -- seconds a glide counts as just over
local KEPT = 2 -- seconds what the client last said of falling stands while it says nothing
local LOOKS = 0.3 -- seconds between two looks at the falling within one flight, at most
local HIGH = 1e4 -- yards: no ground is as high or as low
local STOOD = 0.25 -- seconds between the spots kept of where they stood
local LONGEST = 1 -- seconds a jump lasts at most
local SAME = 2 -- yards two heights of one storey may be apart
local LAUNCH = 35 -- yards the start of a steered glide may carry them up
local LOSE = 12 -- yards down to the terrain that are no step but another storey
local LEAP = 10 -- yards between two frames that are no walk
local BESIDE = 5 -- yards from where they came down that they are still beside it
local NEAR = 30 -- yards the engine follows a floor in one
local HOP = 0.7 -- seconds into a flight from which a key pressed is the next jump's
local LEVEL = 0.3 -- yards between take-off and landing of a jump that counts as level

local Air = {}
Navi.Air = Air

local pressed -- when the jump key was last pressed
local began, base, up, last -- of the flight under way
local deep -- whether it has gone further down than it began: a fall, and not a jump
local due -- when free fall would have had them on the lowest floor there is
local aura -- the glide the character has on them
local felt -- whether the client has said they fall since they got it
local aloft, aloftAt -- whether they glide, and when that was last looked at
local spot, former -- where they last stood, and a moment before that
local top -- the highest they can have begun at
local landing, landed, floored -- the floor the last fall, or glide the aura told of, came down on, when, and if it is no terrain
local landingMap, landingX, landingY -- where they were when it was last asked for
local atMap, atX, atY, atTime -- where they are, and when that was last said
local downX, downY -- where they came down on it
local rose -- whether a steered glide began with the floors still under them that they stood by: no edge did it
local told -- whether the aura told of the glide, and not only how long it goes on
local down -- when the last glide ended
local seen, stood -- when this was last looked at, and what the feet were then before
local fell, fellAt -- what the client last said of falling, and when
local key, left, looked, hopped -- the last press, and the flight as it goes whether or not anything is drawn

-- nil where the client withholds the answer
local function Flag(ask, unit)
	if not ask then return false end
	local v = ask(unit)
	if canaccessvalue and not canaccessvalue(v) then return nil end
	return v and true or false
end

function Air.Carried()
	return Flag(IsSwimming) or Flag(IsFlying) or Flag(UnitOnTaxi, "player") or Flag(UnitInVehicle, "player") or false
end

-- whether the character is off the ground by jumping or falling: not swimming, flying or carried
function Air.Falling()
	local now, falling = GetTime(), Flag(IsFalling)
	if falling ~= nil then
		fell, fellAt = falling, now
	else
		falling = fell and now >= fellAt and now - fellAt < KEPT
	end
	return falling and not Air.Carried() or false
end

-- Whether the flight has gone on for as long as it takes to be DEEP under where it began. Looked at in each frame drawn
-- and whenever the engine looks at the floor, so that it is known also where nothing is drawn.
local function Fallen(now)
	if not Air.Falling() then
		left, looked = nil, now
		return false
	end
	if not (left and now >= looked and now - looked <= LOOKS) then
		-- by the key, unless it was pressed well before the last look
		hopped = key ~= nil and now >= key and now - key <= LONGEST and not (looked and key < looked - PRESSED)
		left = hopped and key or now
	elseif key and key - left >= HOP then
		left, hopped = key, true -- down and up again between two looks
	end
	looked = now
	local t = now - left
	return (hopped and UP or 0) * t - DOWN * t * t < -DEEP
end

function Air.Reset() began, seen, stood = nil, nil, nil end

-- Whether free fall would long have had them down, from the highest floor there is where they set off to the lowest there
-- is at the spot: what the feet were taken to stand on may be another storey. Where that is not known it is not said.
local function Late(map, x, y, now)
	local Floor = Navi.Terrain.Floor
	if not began then return false end
	if not top then
		if not spot or now - spot.at > LONGEST then return false end
		local from = former or spot
		top = max(Floor(from.map, from.x, from.y, HIGH, 0) or HIGH, base)
	end
	local lowest, sure = Floor(map, x, y, -HIGH, 2 * HIGH)
	local t = now - began
	due = sure and top + up * t - DOWN * t * t < lowest and (due or now) or nil
	return due ~= nil and now - due >= LATE
end

local function Stand(map, x, y, now)
	top, due = nil, nil
	if spot and now - spot.at < STOOD and now >= spot.at then return end
	spot, former = former or {}, spot
	spot.map, spot.x, spot.y, spot.at, spot.z = map, x, y, now, Navi.Line.feet
end

-- The floor at a spot nearest to where they set off, and no storey above that. Beside a street that is high over the ground
-- the character may stand a step past where the data has it end: then it is the street, and not the ground far below.
local function Under(map, x, y, z)
	local Floor = Navi.Terrain.Floor
	local height, sure, own = Floor(map, x, y, z, SAME)
	if height and not own and z - height > LOSE then
		for i = 0, 3 do
			local beside, _, real = Floor(map, x + (i < 2 and 4 * i - 2 or 0), y + (i > 1 and 4 * i - 10 or 0), z, SAME)
			if real and z - beside <= LOSE then return beside, true, true end
		end
	end
	return height, sure, own
end

-- A glide the aura told of is over: the engine was not shown it, and what it takes to be under it on its own may be only
-- what the walking map has there. It is told the floor there is at or under the height they set off from.
local function Land(map, x, y, now)
	local from = former or spot
	local ns = NaviPathData and NaviPathData.ns
	if not (ns and ns.Floor) then return end
	local z, sure, own
	if from and from.z and from.map == map and not Air.Carried() then
		if rose then z, sure, own = Navi.Terrain.Floor(map, x, y, from.z + LAUNCH, 0) end
		if not z or z < from.z - SAME then z, sure, own = Under(map, x, y, from.z) end
	end
	if not sure then
		ns.Floor.Forget()
		Navi.Engine.Follow()
		return
	end
	landing, landed, floored = z, now, own
	landingMap, landingX, landingY = map, x, y
	downX, downY = x, y
	if abs(z - from.z) <= SAME and (x - from.x) ^ 2 + (y - from.y) ^ 2 < NEAR ^ 2 then
		Navi.Engine.Follow() -- the storey they set off from, which it still has
	else
		Navi.Engine.StandOn({ map = map, x = x, y = y, z = z })
	end
end

-- A fall is over: how long it took says how far down, and the engine is told the floor there. By the walking map alone it may
-- be on more than one storey, and a line that is still up at the edge would keep the feet up there.
local function Drop(map, x, y, now)
	if not (began and deep) or aura or Air.Carried() then return end
	local t = now - began
	local by = base + up * t - DOWN * t * t
	local z, sure, own = Navi.Terrain.Floor(map, x, y, by, SAME)
	if not z or abs(z - by) > (sure and SAME or 1) then return end
	landing, landed, floored = z, now, own
	landingMap, landingX, landingY = map, x, y
	downX, downY = x, y
	Navi.Engine.StandOn({ map = map, x = x, y = y, z = z })
end

-- the floor a glide or a fall has just come down on, for as long as the way may still lead from where it began, and whether it is
-- more than the terrain, and whether they are still beside where they came down; gone once something other than their feet has taken them elsewhere
function Air.Landed(map, x, y, now)
	if not landing then return end
	if now < landed or now - landed >= AFTER or map ~= landingMap or (x - landingX) ^ 2 + (y - landingY) ^ 2 > LEAP ^ 2
		or Air.Carried() or Flag(UnitIsDeadOrGhost, "player") then
		landing = nil
		return
	end
	landingX, landingY = x, y
	return landing, floored, (x - downX) ^ 2 + (y - downY) ^ 2 <= BESIDE ^ 2
end

-- Whether they went up from where they stood: the floor there is under them still. The feet may have been taken to be on a
-- lower one, so every floor over them there is looked at as well: one that has ended is the edge they stepped off.
local function Rose(map, x, y)
	if not (spot and spot.z and spot.map == map) then return false end
	local Floor = Navi.Terrain.Floor
	for up = 0, LAUNCH, SAME do
		local before = Floor(map, spot.x, spot.y, spot.z + up, up == 0 and SAME or 0)
		local under = before and Floor(map, x, y, before, SAME)
		if not under or abs(under - before) > SAME then return false end
	end
	return true
end

-- Whether the character glides, so that nobody can tell how high they are: asked each frame, before the engine is asked
-- where they stand. It lasts until they are down, also when the spell ends before that. The engine has not been shown a
-- glide the aura told of, and finds the floor afresh after it; any other it has followed as a fall.
function Air.Gliding(map, x, y, now)
	local was = aloft and now >= aloftAt and now - aloftAt < AFTER
	if not was then told = nil end
	atMap, atX, atY, atTime = map, x, y, now
	if Fallen(now) then landing = nil end
	if Air.Falling() then
		felt = true
		-- Slow Fall and Levitate slow only a fall faster than a jump's, which goes as any other
		if aura and (aura == STEERED or began and deep) then told = true end
		if rose == nil then rose = aura == STEERED and not hopped and Rose(map, x, y) end
		aloft = was or told or Late(map, x, y, now)
	else
		aloft = aura == STEERED and not felt
		told = told or aloft
	end
	aloftAt = now
	if was and not aloft then
		down = now
		Air.Reset()
		if told then Land(map, x, y, now) else Navi.Engine.Follow() end
	end
	if not (aloft or was or Air.Falling()) then Drop(map, x, y, now) end
	if not Air.Falling() then rose = nil end
	if not (aloft or Air.Falling()) then Stand(map, x, y, now) end
	return aloft
end

function Air.Aloft()
	local now = GetTime()
	return aloft == true and now >= aloftAt and now - aloftAt < FRESH
end

-- whether a glide is under way or was a moment ago
function Air.Glided(now) return Air.Aloft() or down ~= nil and now - down >= 0 and now - down < AFTER end

local function Auras()
	local ask, had = C_UnitAuras and C_UnitAuras.GetAuraDataBySpellName, aura
	aura = nil
	for _, name in ipairs(ask and GLIDES or {}) do
		local ok, data = pcall(ask, "player", name, "HELPFUL")
		if ok and data ~= nil and (not canaccessvalue or canaccessvalue(data)) then
			aura = name
			break
		end
	end
	if aura ~= had then felt = nil end
end
local watcher = CreateFrame("Frame")
watcher:RegisterUnitEvent("UNIT_AURA", "player")
watcher:RegisterEvent("PLAYER_ENTERING_WORLD")
watcher:SetScript("OnEvent", Auras)

-- whether the key was pressed once this flight was over the floor, which makes it the next jump's
local function Again(ground, now)
	if not (began and pressed and pressed > began) then return false end
	local t = pressed - began
	if base + up * t - DOWN * t * t > ground + LAG then return false end
	-- a key pressed in a fall is no jump: the ground may be the storey stepped off, which is not under them any more
	if not (atMap and now - atTime < FRESH) then return true end
	-- up from a jump it may be a hole in the data, by a floor they are on
	local under, sure = (up > 0 and Under or Navi.Terrain.Floor)(atMap, atX, atY, ground, SAME)
	return not (sure and ground - under > SAME)
end

-- floor is the ground at the spot, before what the feet were at the last frame. Off the ground this is the height of
-- the feet; on the frame they come down it is nil and the height they were last at.
function Air.Feet(ground, before, now)
	local previous, earlier = seen or now, stood or before
	seen, stood = now, before
	if not Air.Falling() then
		if not began then return end
		if up > 0 and abs(ground - base) < LEVEL and NaviDB and NaviDB.report then
			NaviDB.report.jumpS = floor((now - began) * 100 + 0.5) / 100
		end
		-- where the fall has got to by now, if the floor has not stopped it, is nearer than where it was a frame ago
		local t = now - began
		local left = min(last, max(ground, base + up * t - DOWN * t * t))
		if not Again(ground, now) then pressed = nil end
		began = nil
		return nil, left
	end
	if not began or Again(ground, now) then
		-- The falling is seen a frame or so after the character leaves the ground: a jump began with the key, a fall
		-- without one in the frame before.
		Fallen(now)
		local since = pressed and now >= pressed and now - pressed <= PRESSED and pressed
		if not (began or since) and hopped then since = left end -- a jump under way when the line came
		local jumped = since and true or false
		-- by then the feet have begun to follow the ground below the edge: the height before that is where it began
		began, up = since or previous, jumped and UP or 0
		base = jumped and before or earlier
		pressed, deep, due = nil, nil, nil
	end
	local t = now - began
	local height = base + up * t - DOWN * t * t
	if not deep and height < base - DEEP then
		deep = true
		if Navi.Engine and Navi.Engine.Follow then Navi.Engine.Follow() end -- the drop may be over before the engine next looks
	end
	-- never under the floor; one higher than the jump goes is not the floor under the character
	if ground <= base + APEX + REACH then
		height = max(height, ground)
	end
	last = height
	return height
end

if JumpOrAscendStart then
	hooksecurefunc("JumpOrAscendStart", function()
		pressed = GetTime()
		key = pressed
	end)
end

-- To the engine any falling is a way down to the storey below. Beside the streets of Stormwind the walking map has only
-- the ground 40 yards under them, so that a jump there put the player on it, and the route after them. It is not shown a
-- jump: only a flight that has gone down further than it began, and nothing of a glide by an aura until it is over.
local Floor = NaviPathData and NaviPathData.ns.Floor
if Floor then
	local sample = Floor.Sample
	function Floor.Sample(...)
		local now = GetTime()
		local fallen = Fallen(now)
		if Air.Falling() then
			local drawn = seen and now >= seen and now - seen < FRESH
			if drawn then fallen = began and deep end
			if not fallen or Air.Aloft() and told or aura and drawn then return end
		end
		return sample(...)
	end
end

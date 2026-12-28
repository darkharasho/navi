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
local LEVEL = 0.3 -- yards between take-off and landing of a jump that counts as level

local Air = {}
Navi.Air = Air

local pressed -- when the jump key was last pressed
local began, base, up, last -- of the flight under way
local deep -- whether it has gone further down than it began: a fall, and not a jump
local due -- when free fall would have had them on the floor
local aura -- the glide the character has on them
local felt -- whether the client has said they fall since they got it
local aloft, aloftAt -- whether they glide, and when that was last looked at
local down -- when the last glide ended
local seen, stood -- when this was last looked at, and what the feet were then before

local function Flag(ask, unit)
	if not ask then return false end
	local v = ask(unit)
	if canaccessvalue and not canaccessvalue(v) then return false end
	return v and true or false
end

-- whether the character is off the ground by jumping or falling: not swimming, flying or carried
function Air.Falling()
	return Flag(IsFalling) and not (Flag(IsSwimming) or Flag(IsFlying) or Flag(UnitOnTaxi, "player")
		or Flag(UnitInVehicle, "player"))
end

function Air.Reset() began, seen, stood = nil, nil, nil end

-- Whether the character glides, so that nobody can tell how high they are: asked each frame, before the engine is asked
-- where they stand. It lasts until they are down, also when the spell ends before that, and the floor is then found
-- afresh, as after a flight.
function Air.Gliding(now)
	local was = aloft
	if Air.Falling() then
		felt = true
		aloft = was or aura ~= nil or began ~= nil and due ~= nil and now - due >= LATE
	else
		aloft = aura == STEERED and not felt
	end
	aloftAt = now
	if was and not aloft then
		down = now
		Air.Reset()
		local ns = NaviPathData and NaviPathData.ns
		if ns and ns.Floor then
			ns.Floor.Forget()
			Navi.Engine.Follow()
		end
	end
	return aloft
end

function Air.Aloft() return aloft == true end

-- whether a glide is under way or was a moment ago
function Air.Glided(now) return aloft or down ~= nil and now - down >= 0 and now - down < AFTER end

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
local function Again(ground)
	if not (began and pressed and pressed > began) then return false end
	local t = pressed - began
	return base + up * t - DOWN * t * t <= ground + LAG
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
		if not Again(ground) then pressed = nil end
		began = nil
		return nil, left
	end
	if not began or Again(ground) then
		-- The falling is seen a frame or so after the character leaves the ground: a jump began with the key, a fall
		-- without one in the frame before.
		local jumped = pressed and now >= pressed and now - pressed <= PRESSED
		-- by then the feet have begun to follow the ground below the edge: the height before that is where it began
		began, up = jumped and pressed or previous, jumped and UP or 0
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
		due = height < ground and (due or now) or nil
		height = max(height, ground)
	end
	last = height
	return height
end

if JumpOrAscendStart then
	hooksecurefunc("JumpOrAscendStart", function() pressed = GetTime() end)
end

-- To the engine any falling is a way down to the storey below. Beside the streets of Stormwind the walking map has only
-- the ground 40 yards under them, so that a jump there put the player on it, and the route after them. It is not shown a
-- jump: only a flight that has gone down further than it began, and nothing of a glide until it is over.
local Floor = NaviPathData and NaviPathData.ns.Floor
if Floor then
	local sample = Floor.Sample
	function Floor.Sample(...)
		if Air.Falling() then
			local now = GetTime()
			if aloft and now - aloftAt < FRESH then return end
			if seen and now >= seen and now - seen < FRESH and not (began and deep) then return end
		end
		return sample(...)
	end
end

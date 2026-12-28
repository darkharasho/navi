-- The client gives no height, and the camera goes up and down with the character, so how high a jump or a fall has
-- them is worked out from when it began. The figures are the client's well-known movement figures.
local _, Navi = ...

local abs, max, min, floor = math.abs, math.max, math.min, math.floor

local UP, DOWN = 7.9555, 9.6456 -- h = UP t - DOWN t^2 yards
local APEX = 1.64 -- yards, the top of a jump
local REACH = 0.5 -- yards above that a floor may still be and be landed on
local PRESSED = 0.3 -- seconds from the key to the falling being seen, at most
local LEVEL = 0.3 -- yards between take-off and landing of a jump that counts as level

local Air = {}
Navi.Air = Air

local pressed -- when the jump key was last pressed
local began, base, up, last -- of the flight under way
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
		began, pressed = nil, nil
		return nil, left
	end
	if not began then
		-- The falling is seen a frame or so after the character leaves the ground: a jump began with the key, a fall
		-- without one in the frame before.
		local jumped = pressed and now >= pressed and now - pressed <= PRESSED
		-- by then the feet have begun to follow the ground below the edge: the height before that is where it began
		began, up = jumped and pressed or previous, jumped and UP or 0
		base = jumped and before or earlier
		pressed = nil
	end
	local t = now - began
	local height = base + up * t - DOWN * t * t
	-- never under the floor; one higher than the jump goes is not the floor under the character
	if ground <= base + APEX + REACH then height = max(height, ground) end
	last = height
	return height
end

if JumpOrAscendStart then
	hooksecurefunc("JumpOrAscendStart", function() pressed = GetTime() end)
end

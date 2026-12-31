-- While the marker is away nothing tells how far down the camera looks, and it only tilts there with a mouse button held.
-- Whether the client gives the mouse's movement in mouselook, and how much tilt a unit of it is, is not known: so it is
-- only recorded, in NaviDB.look, from frames with a button held in which the camera was read, this one and the last.
local _, Navi = ...

local Camera = Navi.Camera

local GAP = 0.5 -- seconds between two frames that follow each other
local MOST = 0.2 -- radians in a frame beyond which the camera was put right, not tilted
local CVARS = { "cameraPitchMoveSpeed", "mouseSpeed", "mouseInvertPitch" }
local KINDS = { "raw", "scaled" } -- GetCursorDelta, GetScaledCursorDelta

local Look = {}
Navi.Look = Look

-- the sums, not rounded; NaviDB.look has them rounded
local sums
local tilt, button, at -- the last frame's, when read with a button held
local moved = {} -- the mouse's movement up, by kind, of the frame before: the marker shows that camera now
local store

local function Round(value, places)
	local k = 10 ^ places
	return math.floor(value * k + 0.5) / k
end

local function Usable(v) return type(v) == "number" and (not canaccessvalue or canaccessvalue(v)) end

local function Delta(kind)
	local ask
	if kind == "raw" then ask = GetCursorDelta else ask = GetScaledCursorDelta end
	if type(ask) ~= "function" then return end
	local _, y = ask()
	if Usable(y) then return y end
end

-- goes on from what was recorded before
local function Open()
	if type(NaviDB.look) ~= "table" then NaviDB.look = {} end
	store, sums = NaviDB.look, {}
	for _, side in ipairs({ "left", "right" }) do
		if type(store[side]) ~= "table" then store[side] = {} end
		local kept, own = store[side], {}
		own.n, own.t, own.tt = tonumber(kept.n) or 0, tonumber(kept.t) or 0, tonumber(kept.tt) or 0
		for _, kind in ipairs(KINDS) do
			if type(kept[kind]) ~= "table" then kept[kind] = {} end
			local from, to = kept[kind], {}
			-- d and td go with the movement of the same frame, td1 with that of the frame before
			to.some, to.d, to.dd = tonumber(from.some) or 0, tonumber(from.d) or 0, tonumber(from.dd) or 0
			to.td, to.td1 = tonumber(from.td) or 0, tonumber(from.td1) or 0
			from.some, from.d, from.dd, from.td, from.td1 = to.some, to.d, to.dd, to.td, to.td1
			own[kind] = to
		end
		kept.n, kept.t, kept.tt = own.n, own.t, own.tt
		sums[side] = own
	end
	for _, name in ipairs(CVARS) do
		local value = GetCVar(name)
		if value ~= nil and (not canaccessvalue or canaccessvalue(value)) and tonumber(value) then
			store[name] = Round(tonumber(value), 3)
		end
	end
end

local function Count(side, change, now1, now2)
	local own, kept = sums[side], store[side]
	own.n, own.t, own.tt = own.n + 1, own.t + change, own.tt + change * change
	kept.n, kept.t, kept.tt = own.n, Round(own.t, 4), Round(own.tt, 6)
	for i = 1, #KINDS do
		local kind = KINDS[i]
		local d, to = i == 1 and now1 or now2, own[kind]
		if d then
			if d ~= 0 then to.some = to.some + 1 end
			to.d, to.dd = to.d + d, to.dd + d * d
			to.td, to.td1 = to.td + change * d, to.td1 + change * (moved[kind] or 0)
			local out = kept[kind]
			out.some, out.d, out.dd = to.some, Round(to.d, 1), Round(to.dd, 1)
			out.td, out.td1 = Round(to.td, 4), Round(to.td1, 4)
		end
	end
end

-- once a frame of a trip, after the camera
function Look.Frame()
	if type(NaviDB) ~= "table" then return end
	if not store or store ~= NaviDB.look then Open() end
	local now = GetTime()
	-- asked every frame, so that each answer is one frame's movement
	local raw, scaled = Delta("raw"), Delta("scaled")
	local right, left = IsMouseButtonDown("RightButton"), IsMouseButtonDown("LeftButton")
	local held = right and "right" or left and "left" or nil
	local read = Camera.Tilt()
	local follows = at and now - at <= GAP and now >= at
	if follows and held and read and tilt and button == held and math.abs(read - tilt) <= MOST then
		Count(held, read - tilt, raw, scaled)
	end
	tilt, button, at = read, held, now
	moved.raw, moved.scaled = raw, scaled
end

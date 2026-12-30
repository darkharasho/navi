-- Gliding down on "Walk on Air", Slow Fall, Levitate or a parachute: nobody knows how high the character is, so there is
-- no line on the ground until they are down, and then at once on the right floor. Run with: luajit tests/glide_spec.lua
local abs, max, sqrt = math.abs, math.max, math.sqrt
local UP, DOWN = 7.9555, 9.6456 -- the client's jump: yards a second, yards a second squared

local failures = 0
local function test(name, fn)
	local ok, err = pcall(fn)
	if ok then
		print("ok   " .. name)
	else
		failures = failures + 1
		print("FAIL " .. name .. "\n     " .. tostring(err))
	end
end

-- Navi whole, on a trip along a street of Stormwind
local function trip()
	local client = dofile("tests/client.lua")
	local Navi = client.login()
	client.useZones(NaviPathData.ns.Zones)
	local w = { client = client, Navi = Navi, aura = nil, asked = 0, said = {} }
	C_UnitAuras.GetAuraDataBySpellName = function(unit, name)
		w.asked = w.asked + 1
		assert(unit == "player")
		return w.aura == name and { name = name } or w.hidden
	end
	local p = client.player
	p.map, p.x, p.y, p.speed, p.facing = 0, -8724.4, 757, 0, 0
	client.camera.pitch, client.camera.zoom, client.camera.pivot = 0.35, 12, 1.8
	client.mouse.right = true
	local ns = NaviPathData.ns
	ns.charDB.floor = { map = 0, x = p.x, y = p.y, z = 98, nav = ns.NavVersion and ns.NavVersion() }
	Navi.Engine.LoadMaps()
	client.step(60)
	Navi.Trip.Start({ map = 1, x = 7075.7, y = 436.9 })
	for i = 1, 2400 do
		client.step(1)
		if i > 180 and not Navi.Engine.Status() then break end
	end
	client.step(60)
	local flash = Navi.Prompt.Flash
	Navi.Prompt.Flash = function(text, ...)
		w.said[#w.said + 1] = text
		return flash(text, ...)
	end
	-- the quads shown
	function w.drawn()
		for i = 1, 10 do
			local name, hide = debug.getupvalue(Navi.Line.Hide, i)
			if name == "HideFrom" then
				for k = 1, 10 do
					local which, count = debug.getupvalue(hide, k)
					if which == "shown" then return count end
				end
			end
		end
		error("the line no longer counts its quads in shown")
	end
	function w.buff(name)
		w.aura = name
		client.fire("UNIT_AURA", "player")
	end
	function w.learned()
		local all = {}
		for key, value in pairs(type(NaviDB.height) == "table" and NaviDB.height or {}) do all[#all + 1] = key .. value end
		return table.concat(all, " ")
	end
	assert(w.drawn() > 20, "no line to begin with")
	return w
end

-- Slow Fall and Levitate slow only a fall faster than a jump's: the first 2 yd, half a second, are as any fall's
local function glide(w, frames, from)
	from = from or w.aura == "Walk on Air" and 1 or 30
	for i = 1, frames do
		w.client.falling = true
		w.client.step(1)
		w.client.player.y = w.client.player.y + 4 / 60
		if i > from then assert(w.drawn() == 0, "a line is drawn in frame " .. i .. " of the glide") end
	end
end

for _, name in ipairs({ "Walk on Air", "Slow Fall", "Levitate" }) do
	test(name .. ": no line in the air, and it is back in the first frame down", function()
		local w = trip()
		local learned = w.learned()
		w.buff(name)
		glide(w, 600)
		assert(w.learned() == learned, "the camera has learned a height")
		assert(#w.said == 0, tostring(w.said[1]))
		assert(w.Navi.Trip.Snapshot().state == "walking" and w.Navi.Trip.Snapshot().path, "the trip is gone")
		w.client.falling = false
		w.client.step(1)
		assert(w.drawn() > 20, "no line on landing")
		-- they come down 7 yd past the end of the known floor, which is at 97.02 there (98.2 was the line's height, before it
		-- kept clear of walls and went by another way)
		assert(abs(w.Navi.Line.feet - 97) < 1.2, "landed at " .. w.Navi.Line.feet)
		local first = w.Navi.Line.feet
		w.client.step(30)
		assert(abs(w.Navi.Line.feet - first) < 0.3, "it moves after landing")
	end)
end

test("on the ground Slow Fall and Levitate leave the line alone", function()
	for _, name in ipairs({ "Slow Fall", "Levitate" }) do
		local w = trip()
		w.buff(name)
		for _ = 1, 60 do
			w.client.step(1)
			assert(w.drawn() > 20)
		end
	end
end)

test("Walk on Air hides it though the client does not say it falls, for as long as it lasts", function()
	local w = trip()
	w.buff("Walk on Air")
	for i = 1, 120 do
		w.client.step(1)
		assert(w.drawn() == 0, "drawn in frame " .. i)
	end
	w.buff(nil)
	w.client.step(1)
	assert(w.drawn() > 20)
end)

test("a fall that goes on long after free fall would have ended is a glide, whatever it is called", function()
	local w = trip()
	for i = 1, 300 do
		w.client.falling = true
		w.client.step(1)
		-- from the street it is 38 yd to the ground under the city, two seconds of free fall
		if i > 150 then assert(w.drawn() == 0, "drawn " .. i / 60 .. " s into it") end
	end
	w.client.falling = false
	w.client.step(1)
	assert(w.drawn() > 20)
end)

test("a jump is no glide, also with Slow Fall or Levitate on", function()
	for _, aura in ipairs({ "none", "Slow Fall", "Levitate" }) do
		local w = trip()
		w.buff(aura)
		for _ = 1, 3 do
			JumpOrAscendStart()
			for _ = 1, 48 do
				w.client.falling = true
				w.client.step(1)
				assert(w.drawn() > 20, "no line in a jump with " .. aura)
			end
			w.client.falling = false
			w.client.step(20)
		end
		assert(abs(w.Navi.Line.feet - 98.2) < 1.2 and w.Navi.Trip.Snapshot().path)
	end
end)

test("falling withheld for a moment in a glide leaves it one", function()
	local w = trip()
	w.buff("Slow Fall")
	glide(w, 120)
	w.client.secret("falling")
	for _ = 1, 60 do
		w.client.step(1)
		assert(w.drawn() == 0, "a line is drawn")
	end
	w.client.secret(false)
	glide(w, 5, 0)
	w.client.falling = false
	w.client.step(1)
	assert(w.drawn() > 20 and abs(w.Navi.Line.feet - 98.2) < 1.2)
end)

test("the floor come down on is held while they walk, and not once they are taken elsewhere", function()
	for _, how in ipairs({ "walk", "leap", "map", "taxi", "flight", "death" }) do
		local w = trip()
		w.buff("Slow Fall")
		glide(w, 60)
		w.client.falling = false
		w.client.step(1)
		w.buff(nil)
		local p, Air, fly = w.client.player, w.Navi.Air, IsFlying
		local function held() return Air.Landed(p.map, p.x, p.y, GetTime()) ~= nil end
		assert(held(), "nothing is held")
		for _ = 1, 120 do
			p.y = p.y - 7 / 60
			w.client.step(1)
		end
		assert(held(), "let go of in a walk")
		if how == "leap" then p.y = p.y - 12 elseif how == "map" then p.map = 1 elseif how == "taxi" then w.client.taxi = true
		elseif how == "flight" then IsFlying = function() return true end elseif how == "death" then w.client.dead = true end
		assert(held() == (how == "walk"), how)
		IsFlying, w.client.taxi, w.client.dead, p.map = fly, false, false, 0
		assert(held() == (how == "walk"), how .. ": it is back")
	end
end)

test("a glide nobody looks at any more is not one", function()
	local w = trip()
	w.buff("Walk on Air")
	glide(w, 60)
	assert(w.Navi.Air.Aloft())
	w.Navi.Trip.Cancel()
	w.client.step(60)
	assert(not w.Navi.Air.Aloft())
end)

test("auras are looked up when they change, not each frame", function()
	local w = trip()
	w.asked = 0
	w.client.step(120)
	assert(w.asked == 0, w.asked .. " looks in two seconds")
	w.buff("Slow Fall")
	assert(w.asked >= 1 and w.asked <= 3)
end)

test("auras withheld, or no way to ask, are none", function()
	local w = trip()
	w.client.secret("aura")
	w.hidden = setmetatable({}, { __index = function() error("read") end })
	local can = canaccessvalue
	canaccessvalue = function(v) return v ~= w.hidden and can(v) end
	w.buff("x")
	w.client.step(5)
	assert(w.drawn() > 20)
	C_UnitAuras.GetAuraDataBySpellName = nil
	w.buff("Walk on Air")
	w.client.step(5)
	C_UnitAuras.GetAuraDataBySpellName = function() error("not now") end
	w.buff("Walk on Air")
	w.client.step(5)
	assert(w.drawn() > 20)
	canaccessvalue = can
end)

test("the record of jumps says that a glide was just over", function()
	local w = trip()
	w.buff("Slow Fall")
	glide(w, 60)
	w.client.falling = false
	w.client.step(2)
	local path
	for i = 1, 60 do
		local name, value = debug.getupvalue(w.Navi.Line.Draw, i)
		if name == "path" then path = value end
	end
	for i = path.lo, path.hi do if path.ground[i] then path.ground[i] = path.ground[i] + 3 end end
	w.client.step(20)
	assert(NaviDB.jumps and #NaviDB.jumps >= 1 and NaviDB.jumps[1].glide == true)
end)

os.exit(failures == 0 and 0 or 1)

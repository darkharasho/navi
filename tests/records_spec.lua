-- What the owner's first records of the line leaving the ground (NaviDB.jumps) came from, on the real floors of Darkshore:
-- the jump key pressed in a fall, and a roof come down on. Run with: luajit tests/records_spec.lua
local abs, sqrt = math.abs, math.sqrt
local fall = dofile("tests/ledges.lua")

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

-- off the ledge in the cave the record is from, 17 yd down, and off others
test("the jump key pressed in a fall is no jump: the feet are down with the character", function()
	local wrong = {}
	for _, at in ipairs({ { 1, 6777, -697.45, 89.3, 1, 0 }, { 0, 1634.38, 238.36, -49.95, -0.443, 0.897 }, { 0, -8601.14, 1178.33, 22.1, 0.511, 0.859 },
		{ 1, 6363.5, 561.85, 17.5, 0.982, 0.187 } }) do
		for _, keys in ipairs({ { [10] = true }, { [16] = true, [36] = true }, { [14] = true, [28] = true, [42] = true, [56] = true } }) do
			local map, x, y, z, dx, dy = unpack(at)
			local off = fall(map, x, y, z, dx, dy, nil, nil, nil, nil, keys)
			-- by less for a moment: only a frame of the fall is known when the key comes
			local record
			for _, r in ipairs(NaviDB.jumps or {}) do
				if not record and abs(r.feet - r.was) > 1.5 then record = r end
			end
			if abs(off) >= 1 or record then
				wrong[#wrong + 1] = string.format("(%.0f, %.0f): %.1f yd off a second after landing, %s", x, y, off,
					record and "the feet went from " .. record.was .. " to " .. record.feet or "nothing recorded")
			end
		end
	end
	assert(#wrong == 0, table.concat(wrong, "\n     "))
end)

-- the walking map knows only the ground under the roof, and after a second and a half the feet were put there
test("come down on a roof from a glide, the feet stay on it", function()
	local client = dofile("tests/client.lua")
	local Navi = client.login()
	client.useZones(NaviPathData.ns.Zones)
	local p, Floor = client.player, Navi.Terrain.Floor
	p.map, p.x, p.y, p.speed = 1, 6577, 458, 0
	client.camera.pitch, client.camera.zoom, client.camera.pivot = 0.35, 12, 1.8
	client.mouse.right = true
	Navi.Engine.LoadMaps()
	client.step(60)
	Navi.Trip.Start({ map = 1, x = 6620, y = 520 })
	for i = 1, 2400 do
		client.step(1)
		if i > 180 and not Navi.Engine.Status() then break end
	end
	client.step(60)
	local aura = "Walk on Air"
	C_UnitAuras.GetAuraDataBySpellName = function(_, name) return name == aura and { name = name } or nil end
	client.fire("UNIT_AURA", "player")
	-- carried up beside the building and over its roof
	client.falling = true
	for _ = 1, 240 do
		local dx, dy = 6569 - p.x, 452 - p.y
		local left = sqrt(dx * dx + dy * dy)
		if left > 0.3 then p.x, p.y = p.x + dx / left * 7 / 60, p.y + dy / left * 7 / 60 end
		client.step(1)
	end
	aura, client.falling = nil, false
	client.fire("UNIT_AURA", "player")
	for i = 1, 240 do
		p.y = p.y - 2 / 60
		client.step(1)
		local roof = Floor(1, p.x, p.y, 21, 2)
		assert(roof > 18, "the walk has left the roof")
		assert(abs(Navi.Line.feet - roof) < 0.5, string.format("%.1f s after landing the feet are at %.1f, the roof at %.1f", i / 60,
			Navi.Line.feet, roof))
	end
end)

os.exit(failures == 0 and 0 or 1)

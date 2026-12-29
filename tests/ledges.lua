-- Walks and glides off ledges, for ledges_spec.lua and glide_ledges_spec.lua: Navi whole, on the real floors.
local abs, atan2, max = math.abs, math.atan2, math.max
local DOWN = 9.6456 -- the client's free fall: yards a second squared
local TICK = 0.02 -- ms from one look at the clock to the next
local AFTER = 60 -- frames from landing to when the feet must be right

-- Walks off the ledge. Returns how far the feet are off a second after landing, how far it was down, and the frames of
-- the fall in which the line was taken for a glide. With an aura on them the character comes down no faster than speed,
-- after being carried up by launch. With taxi one takes them back to the top a third of a second after landing, and it is a
-- second after there is a way from there, two seconds later at most.
-- keys: the frames of the fall in which the jump key is pressed, to no effect.
return function(map, x, y, z, dx, dy, aura, speed, launch, taxi, keys)
	local client = dofile("tests/client.lua")
	-- the engine searches for so long a frame: by a clock of its own, a busy computer does not make the new way late
	local clock = 0
	function debugprofilestop()
		clock = clock + TICK
		return clock
	end
	local Navi = client.login()
	client.useZones(NaviPathData.ns.Zones)
	local p, ns = client.player, NaviPathData.ns
	p.map, p.x, p.y, p.speed, p.facing = map, x, y, 0, atan2(dy, dx)
	client.camera.pitch, client.camera.zoom, client.camera.pivot = 0.35, 12, 1.8
	client.mouse.right = true
	ns.charDB.floor = { map = map, x = x, y = y, z = z, nav = ns.NavVersion and ns.NavVersion() }
	Navi.Engine.LoadMaps()
	client.step(60)
	-- the way leads back from the edge, so that nothing but the fall says where they are
	Navi.Trip.Start({ map = map, x = x - dx * 60, y = y - dy * 60 })
	for i = 1, 2400 do
		client.step(1)
		if i > 180 and not Navi.Engine.Status() then break end
	end
	client.step(60)
	C_UnitAuras.GetAuraDataBySpellName = function(_, name) return name == aura and { name = name } or nil end
	client.fire("UNIT_AURA", "player")
	local height, from, frames, landed, glided, taxied = z, nil, 0, nil, 0, nil
	if launch then height, from, frames = z + launch, z + launch, 1 end
	for i = 1, 1500 do
		-- a few steps on from where they came down
		local pace = (not landed or i - landed < 8) and 7 or 0
		p.speed, p.x, p.y = pace, p.x + dx * pace / 60, p.y + dy * pace / 60
		local ground = Navi.Terrain.Floor(map, p.x, p.y, height + 0.8, 0) or height
		if not from and ground < height - 0.9 then from, frames = height, 0 end
		if from then
			frames = frames + 1
			height = max(from - DOWN * (frames / 60) ^ 2, speed and height - speed / 60 or -1e4)
			if height <= ground then
				height = ground
				if from - ground > 2.5 then landed = landed or i end
				from = nil
			end
		else
			height = ground
		end
		client.falling = from ~= nil and frames > 1
		if from and keys and keys[frames] then JumpOrAscendStart() end
		client.step(1)
		if Navi.Air.Aloft() then glided = glided + 1 end
		if taxi and landed and i - landed == 20 then
			client.taxi = true
			client.step(120)
			client.taxi, p.x, p.y, height, landed, taxi, taxied = false, x, y, z, i, nil, i
			dx, dy = 0, 0
		end
		-- the way from where a taxi has put them down takes its time to find
		if taxied and Navi.Engine.Status() and i - taxied < 120 then landed = i end
		if landed and i - landed == AFTER then return (Navi.Line.feet or 999) - height, z - height, glided end
	end
	error("never came down")
end

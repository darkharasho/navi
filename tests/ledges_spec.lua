-- Stepping off a ledge is a fall and no glide: the line is not taken away, and once down it is on the ground stepped
-- down to, not on the storey above. Navi whole, off real ledges 3 to 22 yd high. These are the steps of 112 taken at
-- random that came out right before gliding was looked for at all. Run with: luajit tests/ledges_spec.lua
local abs, atan2 = math.abs, math.atan2
local DOWN = 9.6456 -- the client's free fall: yards a second squared
local TICK = 0.02 -- ms from one look at the clock to the next
local AFTER = 60 -- frames from landing to when the feet must be right

-- x, y and height a few steps before the edge, and which way to go
local LEDGES = {
	{ name = "Stormwind", map = 0,
		{ -8889.85, 604.54, 95.3, -1, 0.009 }, { -8908.75, 529.73, 96.91, 0.163, -0.987 }, { -8923.92, 552.1, 94.27, 0.17, 0.985 },
		{ -8784.04, 750.46, 97.86, 0.129, 0.992 }, { -8921.35, 554.05, 94.2, -0.497, 0.868 } },
	{ name = "the Old Town", map = 0,
		{ -8773.87, 420.43, 103.9, -0.597, 0.802 }, { -8701.11, 476.95, 99.7, 0.872, -0.49 }, { -8776.93, 418.62, 103.95, -0.823, 0.568 },
		{ -8688.68, 328.11, 98.2, -0.607, 0.795 }, { -8779.19, 415.41, 103.9, -0.433, 0.901 } },
	{ name = "Stormwind Harbor", map = 0,
		{ -8601.14, 1178.33, 22.1, 0.511, 0.859 }, { -8619.27, 1195.6, 18.65, 0.219, 0.976 }, { -8510.62, 1192.2, 17.2, 0.939, 0.345 },
		{ -8597.44, 1180.31, 25.2, 0.922, 0.387 }, { -8506.21, 1156.13, 22.36, 0.496, -0.868 }, { -8533.6, 1155.08, 22.5, 0.963, -0.271 } },
	{ name = "Ironforge", map = 0,
		{ -5022.97, -846.6, 505.57, 0.721, 0.692 }, { -5038.3, -926.46, 506.58, 0.051, -0.999 } },
	{ name = "Auberdine", map = 1,
		{ 6417.88, 537.75, 13.85, 0.412, -0.911 }, { 6463.79, 477.21, 10.27, 0.325, -0.946 }, { 6363.5, 561.85, 17.5, 0.982, 0.187 },
		{ 6435.48, 583.64, 11.03, 0.974, 0.228 }, { 6359.81, 539.31, 13.41, -0.079, -0.997 }, { 6417.15, 574.07, 13.14, -0.869, -0.494 },
		{ 6467.74, 526.59, 4.1, -0.546, -0.838 }, { 6360.27, 556.7, 15.2, 0.184, -0.983 } },
	{ name = "Booty Bay", map = 0,
		{ -14428.55, 459.19, 15.3, 0.346, 0.938 }, { -14315.49, 475.61, 17.96, -0.525, 0.851 }, { -14383.5, 405.76, 6.6, -0.366, 0.93 },
		{ -14422.4, 409.75, 15.1, -0.189, -0.982 }, { -14430.99, 461.86, 15.3, 0.105, 0.995 }, { -14433.32, 466.36, 15.4, 0.467, 0.884 } },
	{ name = "Thunder Bluff", map = 1,
		{ -1190.38, 21.28, 132.1, 0.999, -0.042 }, { -1191.5, 19.96, 132.1, 0.996, 0.088 }, { -1281.31, 161.91, 130.3, 0.464, 0.886 } },
	{ name = "Darnassus", map = 1,
		{ 9830.26, 2434.52, 1315.8, -0.661, 0.75 }, { 9873.87, 2477.63, 1315.4, -0.863, -0.505 }, { 9868.06, 2405.14, 1317.69, 1, -0.009 },
		{ 10029.11, 2508.51, 1318.4, 0.578, 0.816 }, { 9903.59, 2497.47, 1319.04, -0.577, -0.817 }, { 9880.74, 2421.87, 1318, 0.916, 0.401 },
		{ 10011.76, 2498.29, 1317.4, -0.919, -0.395 } },
	{ name = "the Undercity", map = 0,
		{ 1569.53, 381.83, -62.57, -0.315, 0.949 }, { 1634.38, 238.36, -49.95, -0.443, 0.897 }, { 1556.39, 249.46, -62.8, 0.226, 0.974 },
		{ 1518.12, 371.64, -51.32, -0.572, -0.821 }, { 1635.72, 250.06, -62.8, -0.571, 0.821 } },
	{ name = "Freewind Post", map = 1,
		{ -5413.66, -2457.65, 88.9, 0.624, 0.781 }, { -5425.49, -2468.24, 88.9, -0.707, -0.707 } },
	{ name = "Lakeshire", map = 0,
		{ -9296.84, -2163.41, 62.09, -0.137, -0.991 }, { -9324.83, -2216.8, 61.9, 0.318, -0.948 }, { -9318.88, -2203.59, 61.9, 0.006, 1 },
		{ -9329.62, -2187.93, 61.9, 0.981, 0.192 } },
	{ name = "Durnholde", map = 0,
		{ -422.08, -1478.58, 91.51, 0.187, 0.982 }, { -461.21, -1496.86, 91.61, 0.075, -0.997 }, { -466.56, -1493.6, 91.58, -0.255, -0.967 },
		{ -439.81, -1498.29, 92.24, -0.165, -0.986 }, { -446.54, -1444.75, 91.71, -0.986, -0.169 } },
	{ name = "Orgrimmar", map = 1,
		{ 1693.49, -4443.28, 18.8, 0.994, -0.107 }, { 1675.88, -4431.25, 25.04, 0.361, -0.933 }, { 1536.58, -4387.5, 15.63, 0.89, 0.457 },
		{ 1637.81, -4394.27, 23.9, -0.077, -0.997 } },
	{ name = "Astranaar", map = 1,
		{ 2666.14, -337.57, 107.5, -0.681, -0.732 }, { 2659.65, -320.45, 109.2, -0.972, -0.236 }, { 2661.92, -319.52, 109.66, -0.086, 0.996 },
		{ 2676.51, -304.75, 107.5, 0.683, -0.731 } },
	{ name = "Ratchet", map = 1,
		{ -970.04, -3782.94, 5.6, 0.888, -0.459 }, { -987.15, -3798.62, 5.01, -0.91, 0.415 }, { -977.43, -3799.33, 5.7, 0.883, 0.469 } },
}

-- Walks off the ledge. Returns how far the feet are off a second after landing, how far it was down, and the frames of
-- the fall in which the line was taken for a glide.
local function fall(map, x, y, z, dx, dy)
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
	local height, from, frames, landed, glided = z, nil, 0, nil, 0
	for i = 1, 600 do
		-- a few steps on from where they came down
		local pace = (not landed or i - landed < 8) and 7 or 0
		p.speed, p.x, p.y = pace, p.x + dx * pace / 60, p.y + dy * pace / 60
		local ground = Navi.Terrain.Floor(map, p.x, p.y, height + 0.8, 0) or height
		if not from and ground < height - 0.9 then from, frames = height, 0 end
		if from then
			frames = frames + 1
			height = from - DOWN * (frames / 60) ^ 2
			if height <= ground then
				height = ground
				if from - ground > 2.5 then landed = landed or i end
				from = nil
			end
		else
			height = ground
		end
		client.falling = from ~= nil and frames > 1
		client.step(1)
		if Navi.Air.Aloft() then glided = glided + 1 end
		if landed and i - landed == AFTER then return (Navi.Line.feet or 999) - height, z - height, glided end
	end
	error("never came down")
end

local steps, right, wrong = 0, 0, {}
for _, place in ipairs(LEDGES) do
	for _, at in ipairs(place) do
		steps = steps + 1
		local ok, off, down, glided = pcall(fall, place.map, unpack(at))
		if ok and abs(off) < 1 and glided == 0 then
			right = right + 1
		else
			wrong[#wrong + 1] = ok and string.format("%s (%.0f, %.0f), %.0f yd down: feet %.1f yd off, a glide for %d frames",
				place.name, at[1], at[2], down, off, glided) or string.format("%s (%.0f, %.0f): %s", place.name, at[1], at[2], off)
		end
	end
end
if #wrong > 0 then
	print(string.format("FAIL only %d of %d steps off a ledge are falls, and right a second after landing\n     %s", right, steps,
		table.concat(wrong, "\n     ")))
	os.exit(1)
end
print("ok   all " .. steps .. " steps off a ledge are falls, and right a second after landing")

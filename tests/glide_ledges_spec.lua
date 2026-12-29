-- Down from a glide the aura told of, the line is on the storey landed on and not on the one the glide began at. Navi
-- whole, off real ledges: some of those that came out right before the line was hidden in a glide, and wrong when it first
-- was. The speeds and the 35 yd are made up, but for Slow Fall's. Run with: luajit tests/glide_ledges_spec.lua
local abs = math.abs
local fall = dofile("tests/ledges.lua")

-- map, x, y and height a few steps before the edge, and which way to go
local GLIDES = {
	{ name = "Slow Fall off a ledge", aura = "Slow Fall", speed = 7,
		{ 0, -8889.85, 604.54, 95.3, -1, 0.009 }, { 0, -8701.11, 476.95, 99.7, 0.872, -0.49 },
		{ 0, -8779.19, 415.41, 103.9, -0.433, 0.901 }, { 0, -8510.62, 1192.2, 17.2, 0.939, 0.345 },
		{ 1, 6463.79, 477.21, 10.27, 0.325, -0.946 }, { 1, 6417.15, 574.07, 13.14, -0.869, -0.494 },
		{ 0, -14435.78, 494.44, 13.46, 0.923, 0.385 }, { 0, -14336.95, 435.8, 15.34, 0.562, 0.827 },
		{ 1, 9868.06, 2405.14, 1317.69, 1, -0.009 }, { 0, 1518.12, 371.64, -51.32, -0.572, -0.821 },
		{ 0, -9296.84, -2163.41, 62.09, -0.137, -0.991 }, { 0, -9324.83, -2216.8, 61.9, 0.318, -0.948 },
		{ 0, -9329.62, -2187.93, 61.9, 0.981, 0.192 }, { 0, -466.56, -1493.6, 91.58, -0.255, -0.967 },
		{ 1, 1693.49, -4443.28, 18.8, 0.994, -0.107 }, { 1, 1536.58, -4387.5, 15.63, 0.89, 0.457 },
		{ 1, 2666.14, -337.57, 107.5, -0.681, -0.732 }, { 1, 2661.92, -319.52, 109.66, -0.086, 0.996 },
		{ 1, -972.39, -3789.51, 5.69, 0.954, 0.299 }, { 1, -987.15, -3798.62, 5.01, -0.91, 0.415 } },
	{ name = "Walk on Air off a ledge", aura = "Walk on Air", speed = 4,
		{ 0, -8889.85, 604.54, 95.3, -1, 0.009 }, { 0, -8701.11, 476.95, 99.7, 0.872, -0.49 },
		{ 0, -14336.95, 435.8, 15.34, 0.562, 0.827 }, { 0, -14433.32, 466.36, 15.4, 0.467, 0.884 },
		{ 1, 9868.06, 2405.14, 1317.69, 1, -0.009 }, { 1, 10011.76, 2498.29, 1317.4, -0.919, -0.395 },
		{ 0, 1596.71, 212.16, -55.65, 0.81, 0.586 }, { 0, 1635.72, 250.06, -62.8, -0.571, 0.821 },
		{ 0, -9296.84, -2163.41, 62.09, -0.137, -0.991 }, { 0, -9324.83, -2216.8, 61.9, 0.318, -0.948 },
		{ 0, -9329.62, -2187.93, 61.9, 0.981, 0.192 }, { 0, -422.08, -1478.58, 91.51, 0.187, 0.982 },
		{ 1, 1693.49, -4443.28, 18.8, 0.994, -0.107 }, { 1, 1620.51, -4392.95, 23.27, 0.7, -0.714 },
		{ 1, 1637.81, -4394.27, 23.9, -0.077, -0.997 }, { 1, 2671.62, -314.03, 107.76, 0.947, 0.322 },
		{ 1, 2661.92, -319.52, 109.66, -0.086, 0.996 }, { 1, -972.39, -3789.51, 5.69, 0.954, 0.299 },
		{ 1, -977.43, -3799.33, 5.7, 0.883, 0.469 } },
	{ name = "Walk on Air, carried up 35 yd", aura = "Walk on Air", speed = 4, launch = 35,
		{ 0, -8908.75, 529.73, 96.91, 0.163, -0.987 }, { 0, -8916.45, 516.75, 93.82, -1, -0.03 },
		{ 0, -8923.92, 552.1, 94.27, 0.17, 0.985 }, { 0, -8942.76, 553.65, 94.4, -0.528, -0.849 },
		{ 0, -8778.14, 418, 103.9, -0.924, -0.383 }, { 0, -8755.43, 404.43, 101.1, -0.994, 0.112 },
		{ 0, -8601.14, 1178.33, 22.1, 0.511, 0.859 }, { 0, 1634.38, 238.36, -49.95, -0.443, 0.897 },
		{ 0, 1635.72, 250.06, -62.8, -0.571, 0.821 }, { 0, -9296.84, -2163.41, 62.09, -0.137, -0.991 },
		{ 0, -422.08, -1478.58, 91.51, 0.187, 0.982 }, { 0, -439.86, -1469.1, 93.04, 0.75, 0.661 },
		{ 0, -440.69, -1467.76, 93, 0.884, 0.468 }, { 1, 1521.13, -4376.71, 18.39, -0.877, 0.481 },
		{ 1, 2671.62, -314.03, 107.76, 0.947, 0.322 } },
	{ name = "Walk on Air off an edge, the feet taken to be below it", aura = "Walk on Air", speed = 4,
		{ 0, 1634.38, 238.36, -49.95, -0.443, 0.897 }, { 1, 1675.88, -4431.25, 25.04, 0.361, -0.933 } },
	{ name = "a taxi back up right after", aura = "Slow Fall", speed = 7, taxi = true,
		{ 0, -8773.87, 420.43, 103.9, -0.597, 0.802 }, { 0, -8601.14, 1178.33, 22.1, 0.511, 0.859 },
		{ 0, -8510.62, 1192.2, 17.2, 0.939, 0.345 } },
}

local failures = 0
for _, glide in ipairs(GLIDES) do
	local wrong = {}
	for _, at in ipairs(glide) do
		local map, x, y, z, dx, dy = unpack(at)
		local ok, off, down, glided = pcall(fall, map, x, y, z, dx, dy, glide.aura, glide.speed, glide.launch, glide.taxi)
		if not (ok and abs(off) < 1 and glided > 0) then
			wrong[#wrong + 1] = ok and string.format("map %d (%.0f, %.0f), %.0f yd down: feet %.1f yd off, a glide for %d frames",
				map, x, y, down, off, glided) or string.format("map %d (%.0f, %.0f): %s", map, x, y, off)
		end
	end
	if #wrong > 0 then
		failures = failures + 1
		print(string.format("FAIL %s: %d of %d wrong a second after landing\n     %s", glide.name, #wrong, #glide,
			table.concat(wrong, "\n     ")))
	else
		print(string.format("ok   %s: all %d right a second after landing", glide.name, #glide))
	end
end
os.exit(failures == 0 and 0 or 1)

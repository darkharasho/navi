-- The generated engine: what tools/import_engine.py writes, and that nothing it needs is missing.
local PIN = "7f1ae769716c79d08562c2b92cdee5d31dec1212"
-- The road data as tools/import_engine.py writes it from PIN. Baking the edges takes a minute, so that is not done
-- here: after changing the import's road data, run it in full twice, compare, and record both hashes.
local ROAD_CELLS = "cf36a17eacf32991e84f70ad34cfc3b4c6d33aadb11ee15d0c6ed89eed9ef971"
local ROAD_EDGES = "fdc3992e80d248854822a8a8e1be18473b10d147d0bd233aa4ed921bab4b8145"
local upstreams = os.getenv("HOME") .. "/dev/navi-upstream"
local source = os.getenv("NAVI_SPF_SOURCE") or upstreams .. "/shortest-path-forever"
-- only where nobody has ever put a checkout; one that is wrong, or is named and not there, fails
local checkout = os.getenv("NAVI_SPF_SOURCE") ~= nil or io.open(upstreams) ~= nil

local function check(ok, message)
	if not ok then error(message, 2) end
end

local function quote(path) return "'" .. path:gsub("'", "'\\''") .. "'" end

local function output(command)
	local pipe = assert(io.popen(command .. " && echo OK"))
	local text = pipe:read("*a")
	pipe:close()
	check(text:sub(-3) == "OK\n", "failed: " .. command)
	return text:sub(1, -4)
end

local function lines(text)
	local list = {}
	for line in text:gmatch("[^\r\n]+") do list[#list + 1] = line end
	return list
end

local function read(path)
	local file = assert(io.open(path, "rb"), path)
	local text = file:read("*a")
	file:close()
	return text
end

if not checkout then
	print("skipped: the comparison with the original engine, for there is no checkout of it at " .. source
		.. " (set NAVI_SPF_SOURCE)")
else
check(io.open(source .. "/ShortestPathForever.toc"), "no checkout of the engine at " .. source .. " (set NAVI_SPF_SOURCE)")

---------------------------------------------------------------- the same bytes every time, and as committed
local first, second = output("mktemp -d"):gsub("\n", ""), output("mktemp -d"):gsub("\n", "")
for _, out in ipairs({ first, second }) do
	output("mkdir " .. quote(out .. "/Navi") .. " && cp Navi/Navi.toc " .. quote(out .. "/Navi/"))
	output("nice -n 19 python3 -I tools/import_engine.py --no-bake --source " .. quote(source) .. " --out " .. quote(out))
end
output("diff -r " .. quote(first) .. " " .. quote(second))
for _, path in ipairs({ "Navi/Navi.toc", "Navi/Engine/spf", "Navi_Maps/Nav" }) do
	output("diff -r " .. quote(first .. "/" .. path) .. " " .. quote(path))
end
output("rm -rf " .. quote(first) .. " " .. quote(second))

---------------------------------------------------------------- a patch that no longer fits writes nothing
local broken = output("mktemp -d"):gsub("\n", "")
output("mkdir -p " .. quote(broken .. "/Navi/Engine/spf") .. " && cp Navi/Navi.toc " .. quote(broken .. "/Navi/")
	.. " && echo old > " .. quote(broken .. "/Navi/Engine/spf/old.lua"))
local script = [==[
import sys; sys.path.insert(0, "tools"); import import_engine as i
i.PATCHES["Routing/Path.lua"] += (("no such text", ""),)
sys.argv = ["", "--no-bake", "--source", sys.argv[1], "--out", sys.argv[2]]
i.main()
]==]
output("! nice -n 19 python3 -I -B -c " .. quote(script) .. " " .. quote(source) .. " " .. quote(broken) .. " 2>/dev/null")
check(output("find " .. quote(broken .. "/Navi/Engine/spf") .. " -type f"):match("^[^\n]*old%.lua\n$"),
	"a failed import left a half-written engine")
output("rm -rf " .. quote(broken))
end

---------------------------------------------------------------- the road data is the recorded one
local function sha(path) return output("sha256sum < " .. quote(path)):match("^%x+") end
local cells, edges = sha("Navi/Engine/spf/Data/RoadCells.lua"), sha("Navi_Maps/RoadEdges.lua")
check(cells == ROAD_CELLS, "RoadCells.lua is " .. cells .. ": rebake RoadEdges.lua and record both")
check(edges == ROAD_EDGES, "RoadEdges.lua is " .. edges .. ", not the recorded bake")

---------------------------------------------------------------- the upstream names are gone
local engine = lines(output("find Navi/Engine -name '*.lua' | sort"))
local generated = lines(output("find Navi/Engine/spf Navi_Maps -type f | sort"))
generated[#generated + 1] = "Navi/Navi.toc"
for _, path in ipairs(generated) do
	local code = read(path):gsub("%-%-[^\n]*", "")
	check(not code:find("ShortestPathForever", 1, true), path .. " names ShortestPathForever")
	check(not code:find("%f[%w_]ForeverCore%f[^%w_]"), path .. " names ForeverCore")
end

---------------------------------------------------------------- the TOC lists every file, in upstream order
local upstream = {}
if checkout then for i, line in ipairs(lines(output("git -C " .. quote(source) .. " show " .. PIN .. ":ShortestPathForever.toc"))) do
	if line:sub(1, 1) ~= "#" then upstream[line:gsub("\\", "/")] = i end
end end
local block = lines(assert(read("Navi/Navi.toc"):match("\n# engine\n(.-)# /engine\n"), "no engine block"))
check(block[1] == "Engine\\Host.lua" and block[#block] == "Engine\\Ready.lua", "Host.lua and Ready.lua go round the engine")
local listed, previous = {}, 0
for i = 2, #block - 1 do
	local file = assert(block[i]:match("^Engine\\spf\\(.+)$"), block[i]):gsub("\\", "/")
	if checkout then
		check(upstream[file] and upstream[file] > previous, file .. " is out of upstream order")
		previous = upstream[file]
	end
	listed["Navi/Engine/spf/" .. file] = true
end
local count = 0
for _, path in ipairs(lines(output("find Navi/Engine/spf -type f"))) do
	check(listed[path], path .. " is not in Navi.toc")
	count = count + 1
end
check(count == #block - 2, "Navi.toc lists a file that is not there")

---------------------------------------------------------------- every name the engine uses is there
-- names whose every use first checks that they, or what leads to them, are there
local OPTIONAL = {}
for name in ([[APIInput AdvanceGuide Credits Farming FocusedTrackingChanged FocusedTrackingReset
	FocusedWaypointChanged JourneyLegChanged JourneyStopObserved JourneyStopsEditor NavVersion NextJourneyStop
	RefreshHearthPin RefreshJourneyPin ReportLines RestedXPHasActiveSteps RestedXPOwnsWaypoint ServicesChanged
	broken]]):gmatch("%S+") do
	OPTIONAL[name] = true
end

local used, defined, guideUsed, guideDefined = {}, {}, {}, {}
engine[#engine + 1] = "Navi_Maps/RoadEdges.lua" -- loads onto the engine's table with the maps
engine[#engine + 1] = "Navi/Climb.lua" -- puts itself on the engine's table, which prices and mends by it
engine[#engine + 1] = "Navi/Buried.lua" -- and so does this, which takes the buried ground out of what it decodes
for _, path in ipairs(engine) do
	local code = read(path):gsub("%-%-[^\n]*", "")
	for name in code:gmatch("%f[%w_]ns%.([%a_][%w_]*)") do used[name] = path end
	for name in code:gmatch("function ns[%.:]([%a_][%w_]*)") do defined[name] = true end
	-- assignments, including several names at once: ns.a, ns.b = x, y
	for line in code:gmatch("[^\n]+") do
		local targets = line:match("^%s*(ns%.[%w_%., ]-)%s*=%f[^=]")
		for name in (targets or ""):gmatch("ns%.([%a_][%w_]*)") do defined[name] = true end
	end
	for name in code:gmatch("%f[%w_][Gg]uide%.([A-Z][%w_]*)") do guideUsed[name] = path end
	for name in code:gmatch("ns%.JourneyGuide%.([A-Z][%w_]*)") do guideUsed[name] = path end
	for name in code:gmatch("function Guide%.([%a_][%w_]*)") do guideDefined[name] = true end
end

local function missing(uses, has, optional)
	local list = {}
	for name, path in pairs(uses) do
		if not has[name] and not optional[name] then list[#list + 1] = name .. " (" .. path .. ")" end
	end
	table.sort(list)
	return table.concat(list, ", ")
end

check(missing(used, defined, OPTIONAL) == "", "missing: " .. missing(used, defined, OPTIONAL))
check(missing(guideUsed, guideDefined, {}) == "", "missing from the guide: " .. missing(guideUsed, guideDefined, {}))
for name in pairs(OPTIONAL) do
	check(used[name] and not defined[name], name .. " is no longer an optional name")
end

print(string.format("import: %d engine files, same bytes twice, nothing missing", count))

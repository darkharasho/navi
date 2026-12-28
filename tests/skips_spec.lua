-- What needs the game or a checkout of the original engine is skipped where there is none, and says so; one that is
-- there and wrong fails.
local failures = 0
local function case(name, fn)
	local ok, problem = pcall(fn)
	print((ok and "ok   " or "FAIL ") .. name .. (ok and "" or ": " .. tostring(problem)))
	if not ok then failures = failures + 1 end
end

local function output(command)
	local pipe = assert(io.popen("(" .. command .. ") 2>&1; echo \"exit $?\""))
	local text = pipe:read("*a")
	pipe:close()
	return text, tonumber(text:match("exit (%d+)\n$"))
end

local home = output("mktemp -d"):match("[^\n]+")
local NONE = "env -u NAVI_SPF_SOURCE HOME=" .. home .. " "
local NAMED = "NAVI_SPF_SOURCE=" .. home .. "/nowhere "

local function skipped(command)
	local text, code = output(command)
	assert(code == 0, text)
	assert(text:find("skipped: ", 1, true), text)
	return text
end

local function fails(command)
	local text, code = output(command)
	assert(code ~= 0 and not text:find("skipped", 1, true), text)
end

for _, command in ipairs({ "luajit tests/import_spec.lua", "tests/upstream.sh" }) do
	case(command .. ": skipped without a checkout", function() skipped(NONE .. command) end)
	case(command .. ": fails for a checkout that is named and not there", function() fails(NAMED .. command) end)
end
output("mkdir -p " .. home .. "/dev/navi-upstream/shortest-path-forever")
for _, command in ipairs({ "luajit tests/import_spec.lua", "tests/upstream.sh" }) do
	case(command .. ": fails for a checkout that is empty", function() fails(NONE .. command) end)
end

-- the game's folder is hidden from the spec
local function floors(pattern)
	return "luajit -e 'local open = io.open function io.open(path, ...) if not path:find(\"World of Warcraft" .. pattern
		.. "\") then return open(path, ...) end end' tests/floors_spec.lua"
end
case("floors_spec: the real places are skipped without the game, the rest is run", function()
	local text = skipped(floors(""))
	assert(text:find("ok   ", 1, true), text)
end)
case("floors_spec: fails for a game that is not whole", function() fails(floors("/")) end)

output("rm -r " .. home)
os.exit(failures == 0 and 0 or 1)

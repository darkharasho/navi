-- Reads the installed QuestieDB with its own code, for the spec that checks real quests. Nothing is written there.
local ffi = require("ffi")

-- CBOR as the database stores it: integers, strings, arrays, maps, floats, true, false and null
local function cbor(bytes)
	local at = 1
	local function byte()
		local b = bytes:byte(at)
		at = at + 1
		return b
	end
	local function uint(n)
		if n < 24 then return n end
		local v = 0
		for _ = 1, 2 ^ (n - 24) do v = v * 256 + byte() end
		return v
	end
	local BREAK = {}
	local function item()
		local head = byte()
		local major, n = math.floor(head / 32), head % 32
		if major == 7 then
			if n == 20 then return false elseif n == 21 then return true elseif n == 31 then return BREAK
			elseif n == 25 then
				local v = uint(n)
				local e, f = math.floor(v / 1024) % 32, v % 1024
				local value = e == 0 and f * 2 ^ -24 or (f + 1024) * 2 ^ (e - 25)
				return v >= 32768 and -value or value
			elseif n == 26 or n == 27 then
				local size = n == 26 and 4 or 8
				local raw = bytes:sub(at, at + size - 1):reverse()
				at = at + size
				return tonumber(ffi.cast(size == 4 and "float *" or "double *", raw)[0])
			end
			return nil
		end
		if major == 0 then return uint(n) end
		if major == 1 then return -1 - uint(n) end
		if major == 2 or major == 3 then
			if n == 31 then
				local parts = {}
				for part in item, nil do
					if part == BREAK then break end
					parts[#parts + 1] = part
				end
				return table.concat(parts)
			end
			local size = uint(n)
			at = at + size
			return bytes:sub(at - size, at - 1)
		end
		if major == 6 then
			uint(n)
			return item()
		end
		local t, count = {}, n ~= 31 and uint(n)
		local i = 0
		while not count or i < count do
			i = i + 1
			local k = item()
			if k == BREAK then break end
			if major == 4 then
				t[i] = k
			else
				local v = item()
				if k ~= nil then t[k] = v end
			end
		end
		return t
	end
	return item()
end

-- loads the library the way the client would; the pretend client must already be there
local function load(folder)
	local meta, files = {}, {}
	for line in io.lines(folder .. "QuestieDB_Forever.toc") do
		line = line:gsub("\r$", "")
		local key, value = line:match("^## ([^:]+): (.*)$")
		if key then
			meta[key] = value
		elseif line ~= "" and line:sub(1, 1) ~= "#" then
			files[#files + 1] = (line:gsub("\\", "/"))
		end
	end
	C_AddOns.GetAddOnMetadata = function(_, key) return meta[key] end
	C_EncodingUtil.DeserializeCBOR = cbor
	-- the pretend client's buffer is too small for the lists of ids
	ffi.cdef("int uncompress(unsigned char *dest, unsigned long *destLen, const unsigned char *source, unsigned long sourceLen);")
	local zlib = ffi.load("z")
	-- one buffer for every call: the walking maps go through here too, and one each ran memory away
	local buffer, size = ffi.new("unsigned char[?]", 2 ^ 22), ffi.new("unsigned long[1]")
	C_EncodingUtil.DecompressString = function(source)
		size[0] = 2 ^ 22
		assert(zlib.uncompress(buffer, size, source, #source) == 0, "could not decompress")
		return ffi.string(buffer, tonumber(size[0]))
	end
	UnitClassBase = UnitClassBase or function() return "DRUID" end
	local ns = {}
	for _, file in ipairs(files) do assert(loadfile(folder .. file))("QuestieDB", ns) end
	return ns
end

return load

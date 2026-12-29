-- What a trip can do without: the sign, the reminder, the hills, the message and the map's drawing. Each is run through a
-- guard of its own, so that one that fails is switched off until the next trip and the line goes on.
local _, Navi = ...

-- Returns what runs the part's functions: it gives back whether they ran, and what they returned. An error is recorded
-- once, down takes away whatever the part had on the screen, and nothing of it runs again until there is another goal.
function Navi.Extra(name, down)
	local broken -- the goal of the trip it failed on, or false for none
	return function(fn, ...)
		if broken ~= nil then
			local goal = Navi.Trip.Snapshot().goal
			if not goal or goal == broken then return false end
			broken = nil
		end
		local ok, result = pcall(fn, ...)
		if ok then return true, result end
		broken = Navi.Trip.Snapshot().goal or false
		pcall(Navi.Record, name .. ": " .. tostring(result))
		if down then pcall(down) end
		return false
	end
end

Navi.Hills = Navi.Extra("hills") -- shared by the line and the sign
Navi.Watched = Navi.Extra("jumps")

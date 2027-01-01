-- The settings, the panel and the minimap button, on the whole addon.
jit.off() -- the game's Lua has no compiler

local client, Navi, Settings, Line, Camera
local say = print
local failures = {}
local function case(name, fn)
	local ok, problem = pcall(fn)
	if not ok then
		failures[#failures + 1] = name
		say("FAIL " .. name .. ": " .. tostring(problem))
	else
		say("ok   " .. name)
	end
end

local function is(got, want, what)
	if got ~= want then error((what or "") .. " wanted " .. tostring(want) .. ", got " .. tostring(got), 2) end
end
local function near(got, want, what)
	if not (got and math.abs(got - want) < 1e-6) then
		error((what or "") .. " wanted " .. tostring(want) .. ", got " .. tostring(got), 2)
	end
end

---------------------------------------------------------------- what the fake client lacks for a panel and a button
local function widgets()
	local Region = getmetatable(UIParent)
	local function Nothing() end
	for _, name in ipairs({ "SetMovable", "SetClampedToScreen", "SetUserPlaced", "RegisterForDrag", "RegisterForClicks",
		"SetHighlightTexture", "StartMoving", "StopMovingOrSizing", "SetTexCoord", "SetColorTexture",
		"SetFixedFrameStrata", "SetFixedFrameLevel", "SetBackdrop",
		"SetBackdropColor", "SetBackdropBorderColor", "SetValueStep", "SetObeyStepOnDrag", "SetJustifyH" }) do
		Region[name] = Region[name] or Nothing
	end
	function Region:GetName() return self.name end
	function Region:GetNumPoints() return self.point and 1 or 0 end
	function Region:GetPoint() if self.point then return unpack(self.point) end end
	function Region:SetParent(parent)
		local old = self.parent and self.parent.children or {}
		for i = #old, 1, -1 do if old[i] == self then table.remove(old, i) end end
		self.parent = parent
		parent.children = parent.children or {}
		parent.children[#parent.children + 1] = self
	end
	function Region:IsObjectType(kind) return self.kind == kind end
	function Region:IsProtected() return false end
	function Region:HasFixedFrameStrata() return false end
	function Region:HasFixedFrameLevel() return false end
	function Region:GetRegions() return unpack(self.textures or {}) end
	function Region:SetChecked(on) self.checked = on and true or false end
	function Region:GetChecked() return self.checked end
	function Region:SetMinMaxValues(low, high) self.low, self.high = low, high end
	function Region:GetMinMaxValues() return self.low, self.high end
	function Region:SetValue(v)
		v = math.max(self.low, math.min(self.high, v))
		if v == self.value then return end
		self.value = v
		if self.scripts.OnValueChanged then self.scripts.OnValueChanged(self, v, false) end
	end
	function Region:GetValue() return self.value end

	local create = CreateFrame
	function CreateFrame(kind, name, parent, template)
		local f = create(kind, name, parent)
		f.kind, f.name, f.template = kind, name, template
		if template == "UICheckButtonTemplate" then f.Text = f:CreateFontString() end
		if template == "UIRadioButtonTemplate" then f.text = f:CreateFontString() end
		if template == "BasicFrameTemplateWithInset" then
			f.TitleText = f:CreateFontString()
			f.CloseButton = create("Button", nil, f)
			f.CloseButton:SetScript("OnClick", function() f:Hide() end)
		end
		return f
	end
	function GameTooltip:SetText(text) self.lines_ = { text } end
	function GameTooltip:AddLine(text) self.lines_[#self.lines_ + 1] = text end
	UISpecialFrames = {}
	Minimap = create("Frame", nil, UIParent)
	Minimap.left, Minimap.top = 1100, 760
	Minimap:SetSize(140, 140)
	ColorPickerFrame = create("Frame", nil, UIParent)
	ColorPickerFrame:Hide()
	function ColorPickerFrame:SetupColorPickerAndShow(info)
		self.info, self.rgb = info, { info.r, info.g, info.b }
		info.swatchFunc()
		self:Show()
	end
	function ColorPickerFrame:GetColorRGB() return unpack(self.rgb) end
	function ColorPickerFrame:pick(r, g, b)
		self.rgb = { r, g, b }
		self.info.swatchFunc()
	end
	function ColorPickerFrame:cancel()
		self.info.cancelFunc({ r = self.info.r, g = self.info.g, b = self.info.b })
		self:Hide()
	end
end

-- a fresh session, with what was saved before it
local function session(saved, combat, affecting)
	client = dofile("tests/client.lua")
	widgets()
	client.combat = combat or false
	if affecting then UnitAffectingCombat = function() return true end end
	NaviDB, NaviSettingsFrame, LibDBIcon10_Navi, OmniGrid = saved, nil, nil, nil
	Navi = client.login()
	Settings, Line, Camera = Navi.Settings, Navi.Line, Navi.Camera
	local ns = NaviPathData.ns
	client.useZones(ns.Zones)
	client.player.map, client.player.x, client.player.y = 0, -8833, 628
	client.player.facing, client.camera.yaw = 0, 0
end

local function fight(on)
	-- the game says so before lockdown begins, and after it has ended
	if on then
		client.fire("PLAYER_REGEN_DISABLED")
		client.combat = true
	else
		client.combat = false
		client.fire("PLAYER_REGEN_ENABLED")
	end
end

---------------------------------------------------------------- the panel
local function panel()
	if not (NaviSettingsFrame and NaviSettingsFrame:IsShown()) then Settings.Toggle() end
	return NaviSettingsFrame
end

local function control(kind, words)
	for _, child in ipairs(panel().children) do
		if child.kind == kind then
			if child.Text and child.Text:GetText() == words then return child end
			if child.text == words then return child end
			for _, s in ipairs(child.strings or {}) do
				if s:GetText() == words then return child end
			end
		end
	end
	error("no " .. kind .. " " .. words)
end

local function click(button) button.scripts.OnClick(button, "LeftButton") end
local function tick(words)
	local box = control("CheckButton", words)
	box:SetChecked(not box:GetChecked())
	click(box)
end

local function style(words)
	for _, child in ipairs(panel().children) do
		if child.template == "UIRadioButtonTemplate" and child.text:GetText() == words then return child end
	end
	error("no style " .. words)
end

---------------------------------------------------------------- the line
-- the shown quads of the ground line, those of the glow and of the core
local function quads()
	local glow, core = {}, {}
	for _, frame in ipairs(client.frames) do
		if frame.parent == Camera.overlay then
			for _, t in ipairs(frame.textures or {}) do
				if t.shown then
					local list = t.sublevel == 1 and glow or core
					list[#list + 1] = t
				end
			end
		end
	end
	return glow, core
end

local function walk()
	Navi.Trip.Start({ map = 0, x = -8700, y = 628 })
	for _ = 1, 1200 do
		client.step(1)
		if #quads() > 20 then break end
	end
	assert(#quads() > 20, "no line drawn: " .. Camera.status)
end

local function dims()
	client.step(1)
	local glow, core = quads()
	local alpha, coreAlpha, width = 0, 0, 0
	for i, t in ipairs(glow) do
		alpha = math.max(alpha, t.color[4])
		-- the near end of each quad, in pixels
		local o = t.offsets
		if i <= 10 then
			width = width + math.sqrt((o[4][1] + 1 - o[2][1]) ^ 2 + (o[4][2] - o[2][2]) ^ 2)
		end
	end
	for _, t in ipairs(core) do coreAlpha = math.max(coreAlpha, t.color[4]) end
	return alpha, coreAlpha, width, glow, core
end

local DEFAULTS = { preferRoads = true, lineColor = { 0.10, 0.65, 1 }, opacity = 100, thickness = 100,
	hideInCombat = false, minimap = true, friendOfFishes = false, topMessage = "floating",
	minimapPin = "navi", curve = 36, softness = 8, pull = 35, convenience = 5 }

local function defaults()
	for key, want in pairs(DEFAULTS) do
		local got = Settings.Get(key)
		if type(want) == "table" then
			for i = 1, 3 do near(got[i], want[i], key) end
		else
			is(got, want, key)
		end
	end
end

----------------------------------------------------------------
case("Top message: four names, one chosen, saved, and Reset puts it back", function()
	session()
	local names = { "Fairy", "Plaque", "GPS", "Floating words" }
	local function chosen()
		local list = {}
		for _, name in ipairs(names) do
			if style(name):GetChecked() then list[#list + 1] = name end
		end
		return table.concat(list, ", ")
	end
	local label
	for _, s in ipairs(panel().strings) do
		if s:GetText() == "Top message" then label = s end
	end
	assert(label, "no heading")
	is(chosen(), "Floating words")
	-- the game's own button unchecks on a second click, before its handler runs
	local function pick(name)
		local button = style(name)
		button:SetChecked(not button:GetChecked())
		click(button)
	end
	pick("Floating words")
	is(chosen(), "Floating words")
	pick("Plaque")
	is(chosen(), "Plaque")
	is(Settings.Get("topMessage"), "plaque")
	is(Navi.Prompt.look, Navi.Prompt.looks.plaque)
	is(Navi.Prompt.frame:IsShown(), true, "no sample:")
	session(NaviDB)
	is(chosen(), "Plaque")
	click(control("Button", "Reset all"))
	is(chosen(), "Floating words")
	is(Settings.Get("topMessage"), "floating")
end)

case("Minimap pin: Navi or a dot, one chosen, beside Show on minimap, and Reset puts Navi back", function()
	session()
	local function chosen()
		return (style("Navi"):GetChecked() and "Navi" or "") .. (style("Dot"):GetChecked() and "Dot" or "")
	end
	is(chosen(), "Navi")
	is(style("Navi").point[5], style("Dot").point[5], "on two rows:")
	assert(style("Navi").point[4] < style("Dot").point[4], "Navi is not first")
	local label
	for _, s in ipairs(panel().strings) do
		if s:GetText() == "Minimap pin" then label = s end
	end
	assert(label, "no heading")
	for _, name in ipairs({ "Dot", "Dot", "Navi", "Dot" }) do
		style(name):SetChecked(not style(name):GetChecked())
		click(style(name))
		is(chosen(), name)
		is(NaviDB.settings.minimapPin, name:lower())
	end
	Settings.Set("minimapPin", "fairy")
	is(Settings.Get("minimapPin"), "dot", "nonsense was taken:")
	is(Settings.Get("topMessage"), "floating")
	click(control("Button", "Reset all"))
	is(chosen(), "Navi")
end)

case("a first session has the defaults, and builds no panel until asked", function()
	session()
	defaults()
	is(NaviSettingsFrame, nil, "panel")
	is(NaviPathData.ns.db.followRoads, true, "roads")
	is(Camera.overlay:GetAlpha(), 1)
end)

case("the panel: words, order, tooltips, defaults", function()
	session()
	local p = panel()
	is(p.TitleText:GetText(), "Navi")
	local tips = {
		{ "Prefer roads", "Keep to roads, even where cutting across is a good deal shorter.", true },
		{ "Hide in combat", "Hides the line while you're fighting.", false },
		{ "Show on minimap", "Shows your route on the minimap too.", true },
		{ "Friend of Fishes", "Lets Navi send you on long swims when they're quicker.", false },
		{ "Show the way to your body", "When you die, draws the line back to your body.", true },
	}
	for _, t in ipairs(tips) do
		local box = control("CheckButton", t[1])
		is(box:GetChecked(), t[3], t[1])
		box.scripts.OnEnter(box)
		is(GameTooltip.lines_[#GameTooltip.lines_], t[2])
		box.scripts.OnLeave(box)
	end
	local opacity, thickness = control("Slider", "Opacity"), control("Slider", "Thickness")
	is(table.concat({ opacity.low, opacity.high, opacity.value, thickness.low, thickness.high, thickness.value }, " "),
		"20 100 100 50 250 100")
	local columns = {
		{ control("Button", "Line color"), opacity, thickness, control("Slider", "Curve from you"),
			control("Slider", "Corner softness"), control("Slider", "Pull towards you"), control("Button", "Reset curve") },
		{ control("CheckButton", "Prefer roads"), control("Slider", "Efficiency"), control("CheckButton", "Hide in combat"),
			control("CheckButton", "Show on minimap"), style("Navi"), control("CheckButton", "Friend of Fishes"),
			control("CheckButton", "Show the way to your body"), style("Fairy"), style("Plaque"), style("GPS"),
			style("Floating words") },
	}
	for n, order in ipairs(columns) do
		for i, c in ipairs(order) do
			is(c.point[1] .. " " .. c.point[3], "TOPLEFT TOPLEFT", "anchor " .. i)
			is(c.point[2], p, "anchored to the panel " .. i)
			assert((c.point[4] > 235) == (n == 2), "in the other column: " .. i)
			assert(c.point[5] < -185, "over the picture: " .. i)
			if i > 1 then assert(c.point[5] < order[i - 1].point[5], "order " .. i) end
		end
	end
end)

case("Efficiency or convenience: minutes the engine is told, saved, and said in the tooltip", function()
	session()
	local ns = NaviPathData.ns
	is(ns.Convenience(), 300000, "at first")
	local slider = control("Slider", "Efficiency")
	is(table.concat({ slider.low, slider.high, slider.value }, " "), "0 10 5")
	for minutes, words in pairs({ [0] = "Always the quickest way", [1] = "saves 1 minute or more", [8] = "saves 8 minutes or more" }) do
		slider:SetValue(minutes)
		is(ns.Convenience(), minutes * 60000)
		is(Settings.Get("convenience"), minutes)
		slider.scripts.OnEnter(slider)
		assert(GameTooltip.lines_[#GameTooltip.lines_]:find(words, 1, true), GameTooltip.lines_[#GameTooltip.lines_])
	end
end)

case("Reset curve puts back the curve's three, and nothing else", function()
	session()
	panel()
	Settings.Set("curve", 60) Settings.Set("softness", 2) Settings.Set("pull", 90) Settings.Set("opacity", 40)
	click(control("Button", "Reset curve"))
	is(table.concat({ Settings.Get("curve"), Settings.Get("softness"), Settings.Get("pull"), Settings.Get("opacity") }, " "),
		"36 8 35 40")
	is(control("Slider", "Curve from you").value, 36, "its slider")
end)

-- the picture's strokes now: how many, and the first of the line itself
local function picture()
	local count, first = 0, nil
	for _, f in ipairs(NaviSettingsFrame.children) do
		for _, scene in ipairs(f.clips and f.children or {}) do
			for _, l in ipairs(scene.lines or {}) do
				if l.shown ~= false then
					count = count + 1
					first = first or l
				end
			end
		end
	end
	return count, first
end

case("the picture: it moves while the panel is open, and has the line as it is set", function()
	session()
	panel()
	client.step(10)
	local count, first = picture()
	assert(count > 60, "strokes: " .. count .. " " .. tostring(NaviDB.errors and (NaviDB.errors[1].text or NaviDB.errors[1])))
	is(table.concat({ first.color[1], first.color[2], first.color[3] }, " "), "0.1 0.65 1", "colour")
	local x, thick = first.from[3], first.thickness
	client.step(30)
	local _, later = picture()
	assert(later.from[3] ~= x, "it stands still")
	Settings.Set("thickness", 200)
	Settings.Set("lineColor", { 1, 0, 0 })
	client.step(4)
	_, later = picture()
	assert(later.thickness > thick * 1.8, "thickness " .. later.thickness .. " after " .. thick)
	is(later.color[1], 1, "red")
	for _, curve in ipairs({ 4, 80 }) do
		for _, softness in ipairs({ 0, 1, 20 }) do
			Settings.Set("curve", curve)
			Settings.Set("softness", softness)
			client.step(4)
		end
	end
	is(NaviDB.errors, nil, "errors")
end)

case("the picture's line is the one Sweep draws on open ground", function()
	session()
	local Place, Sweep = Navi.Preview.Place, Navi.Sweep
	for _, set in ipairs({ { 36, 8, 0.35 }, { 36, 0, 1 }, { 70, 14, 0.5 }, { 10, 4, 0 } }) do
		local curve, softness, pull = set[1], set[2], set[3]
		local path = { x = {}, y = {}, z = {}, nx = {}, ny = {}, arc = {}, stretch = {}, map = {}, n = 200 }
		local stretch = { start = 1, stop = 200 }
		for i = 1, 200 do
			path.x[i], path.y[i] = Place(i - 1, 0, 1, 0, 0)
			path.z[i], path.nx[i], path.ny[i], path.map[i], path.stretch[i] = 0, 0, 1, 0, stretch
			path.arc[i] = i == 1 and 0 or path.arc[i - 1]
				+ math.sqrt((path.x[i] - path.x[i - 1]) ^ 2 + (path.y[i] - path.y[i - 1]) ^ 2)
		end
		Sweep.Length(curve) Sweep.Softness(softness) Sweep.Pull(pull)
		for _ = 1, 40 do Sweep.Soften(path, 0, 61) end
		local px, py = Place(60, 0, 1, 0, 1)
		local off = math.sqrt((px - path.x[61]) ^ 2 + (py - path.y[61]) ^ 2)
		for f = 1, 200 do Sweep.Lay(path, 0, px, py, 61, 0, off, 5000 + f / 60) end
		local worst = 0
		for ahead = 1, 40 do
			local x, y = Sweep.Place(path, 61 + ahead, 0)
			local wx, wy = Place(60, ahead, curve, softness, pull)
			worst = math.max(worst, math.sqrt((x - wx) ^ 2 + (y - wy) ^ 2))
		end
		print(string.format("     curve %d, softness %d, pull %.2f: %.2f yd apart at most", curve, softness, pull, worst))
		assert(worst < 0.6, "apart " .. worst)
	end
end)

case("it opens right of the middle, off the line ahead", function()
	session()
	local p = panel()
	is(p.point[1] .. " " .. p.point[3], "LEFT CENTER")
	assert(p.point[4] >= 180 and p.point[5] == 0, "over the line: " .. p.point[4])
end)

case("Escape and the X close it, and where it was put is kept", function()
	session()
	local p = panel()
	is(UISpecialFrames[1], "NaviSettingsFrame")
	click(p.CloseButton)
	is(p:IsShown(), false)
	p = panel()
	p:ClearAllPoints()
	p:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 40, -50)
	p.scripts.OnDragStop(p)
	session(NaviDB)
	p = panel()
	is(table.concat({ p.point[1], p.point[3], p.point[4], p.point[5] }, " "), "TOPLEFT TOPLEFT 40 -50")
end)

case("/navi settings opens it; /navi alone does what it did", function()
	session()
	local printed
	print = function(text) printed = text end
	SlashCmdList.NAVI("")
	print = say
	is(printed, "Hold Alt and click a spot on your map, then follow the line.")
	is(NaviSettingsFrame, nil)
	SlashCmdList.NAVI(" Settings ")
	is(NaviSettingsFrame:IsShown(), true)
	SlashCmdList.NAVI("settings")
	is(NaviSettingsFrame:IsShown(), true)
end)

case("every setting is saved through a reload", function()
	session()
	local heard = {}
	Settings.OnChange(function(key) heard[#heard + 1] = key end)
	Settings.Set("preferRoads", false)
	Settings.Set("lineColor", { 1, 0, 0 })
	Settings.Set("opacity", 40)
	Settings.Set("thickness", 200)
	Settings.Set("hideInCombat", true)
	Settings.Set("minimap", false)
	Settings.Set("minimapPin", "dot")
	Settings.Set("friendOfFishes", true)
	is(table.concat(heard, " "), "preferRoads lineColor opacity thickness hideInCombat minimap minimapPin friendOfFishes")
	is(NaviDB.preferRoads, false)
	is(NaviDB.settings.preferRoads, nil, "one record of roads")
	session(NaviDB, true)
	is(Settings.Get("preferRoads"), false)
	is(NaviPathData.ns.db.followRoads, false)
	near(Line.BLUE[1], 1)
	near(Line.BLUE[3], 0)
	near(Line.opacity, 0.4)
	near(Line.thickness, 2)
	is(Settings.Get("friendOfFishes"), true)
	is(Settings.Get("minimap"), false)
	is(Settings.Get("minimapPin"), "dot")
	is(style("Dot"):GetChecked(), true)
	is(control("CheckButton", "Show on minimap"):GetChecked(), false)
	assert(NaviPathData.ns.PlanContext.SwimCost() < 3, "swim price")
	is(Camera.overlay:GetAlpha(), 0, "reloaded in a fight")
	is(control("CheckButton", "Prefer roads"):GetChecked(), false)
	is(control("Slider", "Opacity").value, 40)
end)

case("damaged saves fall back to the defaults", function()
	for _, settings in ipairs({ "nonsense", 7, {}, { lineColor = { 1, "x", 0 }, opacity = 5, thickness = 0 / 0,
		hideInCombat = "yes", friendOfFishes = 1, minimap = 0, minimapPin = 1, curve = 81, softness = -1, pull = "35" }, { curve = 0 / 0, softness = {}, pull = 101 }, { minimapPin = "plaque" }, { minimapPin = false }, { lineColor = { 2, 0, 0 }, opacity = "50", thickness = 9000 } }) do
		session({ settings = settings, preferRoads = "no", button = "x", panel = { "x" } })
		defaults()
		near(Line.BLUE[2], 0.65)
		panel()
		Settings.Set("opacity", 50)
		is(Settings.Get("opacity"), 50)
	end
end)

case("after a reload in a fight, before lockdown says so", function()
	session({ settings = { hideInCombat = true } }, false, true)
	is(Camera.overlay:GetAlpha(), 0)
	fight(false)
	is(Camera.overlay:GetAlpha(), 1)
end)

case("a NaviDB that is no table is the defaults, and the engine is set up all the same", function()
	for _, damaged in ipairs({ 7, true, "nonsense" }) do
		session(damaged)
		defaults()
		is(NaviPathData.ns.db.arrivalDistance, 8, tostring(damaged))
		is(NaviPathData.ns.db.followRoads, true)
		local b = LibDBIcon10_Navi
		b.scripts.OnDragStart(b)
		b.scripts.OnUpdate(b, 0.1)
		b.scripts.OnDragStop(b)
		is(type(NaviDB.button), "number")
	end
end)

case("colour, opacity and thickness change the drawn quads at once, and Reset puts them back", function()
	session()
	walk()
	local alpha, coreAlpha, width, glow, core = dims()
	near(glow[1].color[1], 0.10)
	near(glow[1].color[2], 0.65)
	for _, t in ipairs(core) do
		-- the pale core of the default blue, as it was: 0.35, 0.85, 1 rising to white with the pulse
		local pulse = (t.color[1] - 0.35) / 0.65
		near(t.color[2], 0.85 + 0.15 * pulse, "core green")
		near(t.color[3], 1, "core blue")
	end

	click(control("Button", "Line color"))
	ColorPickerFrame:pick(1, 0, 0)
	glow, core = select(4, dims())
	near(glow[1].color[1], 1)
	near(glow[1].color[2], 0)
	for _, t in ipairs(core) do
		near(t.color[1], 1, "red core")
		near(t.color[2], t.color[3], "red core, not blue")
	end
	ColorPickerFrame:cancel()
	glow = select(4, dims())
	near(glow[1].color[1], 0.10, "cancel")
	near(glow[1].color[3], 1, "cancel")
	near(Settings.Get("lineColor")[2], 0.65)

	control("Slider", "Opacity"):SetValue(40)
	local a, c = dims()
	near(a, alpha * 0.4, "glow alpha")
	near(c, coreAlpha * 0.4, "core alpha")

	control("Slider", "Thickness"):SetValue(200)
	local _, _, wide = dims()
	assert(math.abs(wide / width - 2) < 0.05, "width " .. wide / width)

	Settings.Set("lineColor", { 0, 1, 0 })
	click(control("Button", "Reset all"))
	defaults()
	local a2, c2, w2, g2 = dims()
	near(a2, alpha)
	near(c2, coreAlpha)
	assert(math.abs(w2 / width - 1) < 0.02, "width " .. w2 / width)
	near(g2[1].color[2], 0.65)
	is(control("Slider", "Thickness").value, 100)
end)

-- what the line is drawn with: the sweep's yards, the corners' and the part of the way over to the player
local function shape()
	local function held(fn, name)
		for i = 1, 20 do
			local n, value = debug.getupvalue(fn, i)
			if n == name then return value end
		end
		error("no " .. name)
	end
	local sweep = Navi.Sweep
	return table.concat({ held(sweep.Length, "LONGS")[1], held(sweep.Softness, "WIDTHS")[1] or 0, held(sweep.Pull, "pull") * 100 }, " ")
end

case("Curve from you, Corner softness and Pull towards you shape the line at once, are saved, and Reset puts them back", function()
	session()
	is(shape(), "36 8 35")
	local curve, softness, pull = control("Slider", "Curve from you"), control("Slider", "Corner softness"), control("Slider", "Pull towards you")
	is(table.concat({ curve.low, curve.high, curve.value, softness.low, softness.high, softness.value, pull.low, pull.high, pull.value }, " "),
		"4 80 36 0 20 8 0 100 35")
	walk()
	-- each end of each, with the line on the ground
	for _, ends in ipairs({ { 4, 0, 0 }, { 80, 20, 100 }, { 80, 0, 100 }, { 4, 20, 0 } }) do
		curve:SetValue(ends[1])
		softness:SetValue(ends[2])
		pull:SetValue(ends[3])
		is(shape(), table.concat(ends, " "))
		dims()
		assert(#quads() > 0, "no line")
	end
	curve:SetValue(50)
	softness:SetValue(3)
	pull:SetValue(60)
	session(NaviDB)
	is(shape(), "50 3 60", "after a reload")
	is(control("Slider", "Curve from you").value, 50)
	click(control("Button", "Reset all"))
	defaults()
	is(shape(), "36 8 35", "after Reset")
	is(control("Slider", "Corner softness").value, 8)
	is(control("Slider", "Pull towards you").value, 35)
end)

case("the map's route and dot take the colour, drawn already or not", function()
	session()
	walk()
	client.openMap(1429)
	local function colours(r, g)
		local lines = Navi.Map.layer.lines
		assert(#lines > 0, "no map route")
		for _, line in ipairs(lines) do
			near(line.color[1], r)
			near(line.color[2], g)
		end
		near(Navi.Map.marker.dot.color[1], r)
		near(Navi.Map.marker.dot.color[2], g)
	end
	colours(0.10, 0.65)
	Settings.Set("lineColor", { 1, 0.5, 0 })
	colours(1, 0.5)
end)

case("hide in combat, in every order", function()
	session()
	walk()
	local function shown() return Camera.overlay:GetAlpha() end
	fight(true)
	is(shown(), 1, "off by default")
	tick("Hide in combat")
	is(shown(), 0, "turned on in a fight")
	tick("Hide in combat")
	is(shown(), 1, "turned off in a fight")
	tick("Hide in combat")
	fight(false)
	is(shown(), 1, "after the fight")
	fight(true)
	is(shown(), 0, "a fight")
	client.step(5)
	is(shown(), 0, "stays hidden while drawn")
	Navi.Trip.Cancel()
	fight(false)
	is(shown(), 1, "trip ended in a fight")
	fight(true)
	-- nothing is planned until the fight ends
	Navi.Trip.Start({ map = 0, x = -8700, y = 628 })
	client.step(60)
	is(shown(), 0, "trip started in a fight")
	fight(false)
	is(shown(), 1)
	walk()
	fight(true)
	client.step(1)
	is(shown(), 0)
	fight(false)
	is(shown(), 1)
	assert(Camera.overlay:IsShown() and #quads() > 20, "the line did not come back")
	assert(Navi.Trip.Active(), "routing")
end)

local function minimapLines()
	local n = 0
	for _, line in ipairs(Navi.Minimap.frame.lines or {}) do
		if line:IsShown() then n = n + 1 end
	end
	return n
end

case("Show on minimap takes the minimap's route away and back at once, and Reset turns it on", function()
	session()
	walk()
	client.step(3)
	assert(minimapLines() > 0, "no line on the minimap")
	tick("Show on minimap")
	is(minimapLines(), 0, "off")
	assert(#quads() > 20, "the ground line went with it")
	client.step(60)
	is(minimapLines(), 0, "stays off")
	tick("Show on minimap")
	client.step(1)
	assert(minimapLines() > 0, "not back")
	tick("Show on minimap")
	click(control("Button", "Reset all"))
	client.step(1)
	assert(minimapLines() > 0, "Reset did not bring it back")
	is(control("CheckButton", "Show on minimap"):GetChecked(), true)
end)

case("hide in combat leaves the minimap's route", function()
	session()
	walk()
	tick("Hide in combat")
	fight(true)
	client.step(5)
	is(Camera.overlay:GetAlpha(), 0)
	assert(minimapLines() > 0, "the minimap's line went too")
	is(Navi.Minimap.frame:GetAlpha(), 1)
end)

case("changing roads or swims plans again, and an unchanged one does not", function()
	session()
	local ns, plans = NaviPathData.ns, 0
	local changed = ns.TravelPolicyChanged
	ns.TravelPolicyChanged = function() plans = plans + 1 return changed() end
	click(control("Button", "Reset all"))
	is(plans, 0, "nothing changed")
	tick("Prefer roads")
	is(plans, 1)
	is(ns.db.followRoads, false)
	tick("Friend of Fishes")
	is(plans, 2)
end)

case("Follow my quests: off, turned on by its box or a right-click, remembered per character", function()
	session()
	local b = LibDBIcon10_Navi
	local box = control("CheckButton", "Follow my quests")
	is(box:GetChecked(), false)
	box.scripts.OnEnter(box)
	is(GameTooltip.lines_[#GameTooltip.lines_], "Draws the way to the quest you focus, or your nearest watched one.")
	tick("Follow my quests")
	is(NaviCharDB.followQuests, true)
	is(NaviDB and NaviDB.settings and NaviDB.settings.followQuests, nil, "saved for the account:")
	click(control("Button", "Reset all"))
	is(NaviCharDB.followQuests, false)
	panel():Hide()
	b.mouseOver = true
	b.scripts.OnEnter(b)
	b.scripts.OnClick(b, "RightButton")
	is(NaviCharDB.followQuests, true)
	is(NaviSettingsFrame:IsShown(), false, "right-click opens nothing:")
	is(GameTooltip.lines_[#GameTooltip.lines_], "Right-click to stop following your quests")
	is(control("CheckButton", "Follow my quests"):GetChecked(), true)
	b.scripts.OnClick(b, "RightButton")
	is(NaviCharDB.followQuests, false)
end)

case("the minimap button: its name, place, tooltip, click and drag", function()
	session()
	local b = LibDBIcon10_Navi
	assert(b and b.parent == Minimap, "no button")
	b.scripts.OnEnter(b)
	is(table.concat(GameTooltip.lines_, "/"), "Navi/Click for settings/Right-click to follow your quests")
	click(b)
	is(NaviSettingsFrame:IsShown(), true)
	click(b)
	is(NaviSettingsFrame:IsShown(), false)
	local function at() return b.point[4], b.point[5] end
	local mx, my = Minimap:GetCenter()
	local scale = Minimap:GetEffectiveScale()
	b.scripts.OnDragStart(b)
	GetCursorPosition = function() return mx * scale, (my + 100) * scale end
	b.scripts.OnUpdate(b, 0.1)
	b.scripts.OnDragStop(b)
	is(b.scripts.OnUpdate, nil, "idle after a drag")
	local x, y = at()
	near(x, 0)
	near(y, 75)
	session(NaviDB)
	b = LibDBIcon10_Navi
	x, y = at()
	near(x, 0)
	near(y, 75)
	click(control("Button", "Reset all"))
	near(select(2, at()), 75, "Reset leaves it")
end)

case("Omni gathers the button, and it still opens the panel", function()
	local file = io.open(os.getenv("HOME") .. "/Documents/GitHub/omni/Omni/Omni.lua")
	if not file then return say("     Omni is not here: skipped") end
	local source = file:read("*a")
	file:close()
	session()
	issecurevariable = function() return false end
	OmniDB = nil
	assert(loadstring(source, "Omni.lua"))()
	client.fire("PLAYER_LOGIN")
	client.step(120)
	local b = LibDBIcon10_Navi
	is(b.parent, OmniGrid, "not gathered")
	click(b)
	is(NaviSettingsFrame:IsShown(), true)
end)

if #failures > 0 then
	print(#failures .. " failed")
	os.exit(1)
end

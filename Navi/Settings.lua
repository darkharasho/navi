-- The player's choices, saved in NaviDB, and the one small panel that changes them.
local _, Navi = ...

local Engine, Line, Camera, Map = Navi.Engine, Navi.Line, Navi.Camera, Navi.Map

local LEFT, RIGHT = 20, 250 -- the panel's two columns: how the line looks, and the rest
local ASIDE = 200 -- how far right of the middle the panel opens, clear of the line ahead of the character

local DEFAULTS = {
	preferRoads = true, -- saved as NaviDB.preferRoads, which the engine reads; the rest in NaviDB.settings
	lineColor = { Line.BLUE[1], Line.BLUE[2], Line.BLUE[3] },
	opacity = 100, -- percent
	thickness = 100, -- percent
	curve = 36, -- yards
	softness = 8, -- yards
	pull = 35, -- percent
	hideInCombat = false,
	minimap = true,
	minimapPin = "navi",
	convenience = 5, -- minutes
	friendOfFishes = false,
	topMessage = "floating",
	wayToBody = true,
	followQuests = false, -- per character: saved as NaviCharDB.followQuests
}
local RANGES = { opacity = { 20, 100, 5 }, thickness = { 50, 250, 10 }, curve = { 4, 80, 2 }, softness = { 0, 20, 1 }, pull = { 0, 100, 5 }, convenience = { 0, 10, 1 } } -- lowest, highest, step
local UNITS = { curve = " yd", softness = " yd", convenience = " min" }
local PINS = { navi = "Navi", dot = "Dot", order = { "navi", "dot" } }
local ORDER = { "preferRoads", "convenience", "lineColor", "opacity", "thickness", "curve", "softness", "pull", "hideInCombat", "minimap",
	"minimapPin", "friendOfFishes", "followQuests", "wayToBody", "topMessage" }

local Settings = {}
Navi.Settings = Settings

local listeners = {}
local fighting = false
local panel
local controls = {} -- [key] = function that shows the value on its control

local function Usable(v) return v ~= nil and (not canaccessvalue or canaccessvalue(v)) end

---------------------------------------------------------------- the values
local function Valid(key, value)
	local range = RANGES[key]
	if range then return type(value) == "number" and value >= range[1] and value <= range[2] end
	local styles = key == "topMessage" and Navi.Styles or key == "minimapPin" and PINS
	if styles then return type(value) == "string" and value ~= "order" and styles[value] ~= nil end
	if key ~= "lineColor" then return type(value) == "boolean" end
	if type(value) ~= "table" then return false end
	for i = 1, 3 do
		local part = value[i]
		if not (type(part) == "number" and part >= 0 and part <= 1) then return false end
	end
	return true
end

function Settings.Get(key)
	local db = type(NaviDB) == "table" and NaviDB or nil
	local value
	if key == "preferRoads" then
		return not (db and db.preferRoads == false)
	elseif key == "followQuests" then
		value = type(NaviCharDB) == "table" and NaviCharDB.followQuests
	elseif db and type(db.settings) == "table" then
		value = db.settings[key]
	end
	if not Valid(key, value) then value = DEFAULTS[key] end
	if key == "lineColor" then return { value[1], value[2], value[3] } end
	return value
end

-- the line is hidden by the overlay's alpha, so that showing and hiding the overlay stays the camera's business
local function Combat()
	Camera.overlay:SetAlpha(fighting and Settings.Get("hideInCombat") and 0 or 1)
end

local function Colour()
	local colour, blue = Settings.Get("lineColor"), Line.BLUE
	blue[1], blue[2], blue[3] = colour[1], colour[2], colour[3]
	Map.Recolor()
	Navi.Prompt.Recolor()
end

local APPLY = {
	lineColor = Colour,
	opacity = function() Line.opacity = Settings.Get("opacity") / 100 end,
	thickness = function() Line.thickness = Settings.Get("thickness") / 100 end,
	curve = function() Navi.Sweep.Length(Settings.Get("curve")) end,
	softness = function() Navi.Sweep.Softness(Settings.Get("softness")) end,
	pull = function() Navi.Sweep.Pull(Settings.Get("pull") / 100) end,
	hideInCombat = Combat,
	minimap = function() Navi.Minimap.Refresh() end,
	minimapPin = function() end, -- read as the pin is covered, in every frame
	convenience = function() Engine.Convenience(Settings.Get("convenience")) end,
	friendOfFishes = function() Engine.LongSwims(Settings.Get("friendOfFishes")) end,
	wayToBody = function() Navi.Corpse.SetOn(Settings.Get("wayToBody")) end,
	topMessage = function() return Navi.Prompt.SetStyle(Settings.Get("topMessage")) end,
	followQuests = function() Navi.Quests.SetOn(Settings.Get("followQuests")) end,
}

function Settings.Set(key, value)
	if DEFAULTS[key] == nil or not Valid(key, value) then return end
	NaviDB = type(NaviDB) == "table" and NaviDB or {}
	if key == "preferRoads" then
		if value ~= Settings.Get(key) then Engine.PreferRoads(value) end
	else
		if key == "followQuests" then
			NaviCharDB = type(NaviCharDB) == "table" and NaviCharDB or {}
			NaviCharDB.followQuests = value
		else
			if type(NaviDB.settings) ~= "table" then NaviDB.settings = {} end
			if key == "lineColor" then value = { value[1], value[2], value[3] } end
			NaviDB.settings[key] = value
		end
		local changed = APPLY[key]()
		if key == "topMessage" and changed then Navi.Prompt.Sample() end
	end
	if controls[key] then controls[key]() end
	for _, fn in ipairs(listeners) do
		local ok, problem = pcall(fn, key, Settings.Get(key))
		if not ok then Navi.Record("settings: " .. tostring(problem)) end
	end
end

function Settings.OnChange(fn)
	listeners[#listeners + 1] = fn
end

---------------------------------------------------------------- the panel
local function Tooltip(frame, text)
	frame:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetText(self.Text:GetText())
		GameTooltip:AddLine(text, 1, 1, 1, true)
		GameTooltip:Show()
	end)
	frame:SetScript("OnLeave", function() GameTooltip:Hide() end)
end

local function Label(frame, words, point, x, y)
	local label = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	label:SetPoint(point, frame, point, x, y)
	label:SetText(words)
	return label
end

local function Checkbox(key, words, tip, y)
	local box = CreateFrame("CheckButton", nil, panel, "UICheckButtonTemplate")
	box:SetSize(26, 26)
	box:SetPoint("TOPLEFT", panel, "TOPLEFT", RIGHT - 4, y)
	box.Text:SetText(words)
	Tooltip(box, tip)
	box:SetScript("OnClick", function(self) Settings.Set(key, self:GetChecked() and true or false) end)
	controls[key] = function() box:SetChecked(Settings.Get(key)) end
end

local function PickColour()
	local before = Settings.Get("lineColor")
	ColorPickerFrame:SetupColorPickerAndShow({
		r = before[1], g = before[2], b = before[3], hasOpacity = false,
		swatchFunc = function()
			local r, g, b = ColorPickerFrame:GetColorRGB()
			if Usable(r) and Usable(g) and Usable(b) then Settings.Set("lineColor", { r, g, b }) end
		end,
		cancelFunc = function() Settings.Set("lineColor", before) end,
	})
end

local function Swatch(y)
	local button = CreateFrame("Button", nil, panel)
	button:SetSize(200, 22)
	button:SetPoint("TOPLEFT", panel, "TOPLEFT", LEFT, y)
	local rim = button:CreateTexture(nil, "BACKGROUND")
	rim:SetColorTexture(1, 1, 1, 1)
	rim:SetSize(18, 18)
	rim:SetPoint("LEFT", button, "LEFT", 0, 0)
	local swatch = button:CreateTexture(nil, "ARTWORK")
	swatch:SetSize(16, 16)
	swatch:SetPoint("CENTER", rim, "CENTER", 0, 0)
	Label(button, "Line color", "LEFT", 26, 0)
	button:SetScript("OnClick", PickColour)
	controls.lineColor = function()
		local colour = Settings.Get("lineColor")
		swatch:SetColorTexture(colour[1], colour[2], colour[3], 1)
	end
end

-- most: what the far end is called, for a choice between two things
local function Slider(key, words, y, x, most)
	local low, high, step = unpack(RANGES[key])
	local slider = CreateFrame("Slider", nil, panel, "UISliderTemplate")
	slider:SetSize(200, 17)
	slider:SetPoint("TOPLEFT", panel, "TOPLEFT", x or LEFT, y)
	slider:SetMinMaxValues(low, high)
	slider:SetValueStep(step)
	slider:SetObeyStepOnDrag(true)
	Label(slider, words, "TOPLEFT", 0, 16)
	if most then Label(slider, most, "TOPRIGHT", 0, 16) end
	local amount = Label(slider, "", most and "TOP" or "TOPRIGHT", most and -6 or 0, 16)
	local showing
	slider:SetScript("OnValueChanged", function(_, value)
		if not showing then Settings.Set(key, math.floor(value / step + 0.5) * step) end
	end)
	controls[key] = function()
		local value = Settings.Get(key)
		showing = true
		slider:SetValue(value)
		showing = false
		amount:SetText(value .. (UNITS[key] or "%"))
	end
	return slider
end

-- one button of each style, the chosen one marked
local function Choice(key, order)
	local buttons = {}
	for i, style in ipairs(order) do
		buttons[i] = CreateFrame("CheckButton", nil, panel, "UIRadioButtonTemplate")
		buttons[i]:SetScript("OnClick", function() Settings.Set(key, style) end)
	end
	controls[key] = function()
		local chosen = Settings.Get(key)
		for i, style in ipairs(order) do buttons[i]:SetChecked(style == chosen) end
	end
	return buttons
end

local function Styles(y)
	Label(panel, "Top message", "TOPLEFT", RIGHT, y)
	for i, button in ipairs(Choice("topMessage", Navi.Styles.order)) do
		button:SetPoint("TOPLEFT", panel, "TOPLEFT", RIGHT, y - 20 * i)
		button.text:SetText(Navi.Styles[Navi.Styles.order[i]].name)
	end
end

local function Pins(y)
	Label(panel, "Minimap pin", "TOPLEFT", RIGHT, y)
	for i, button in ipairs(Choice("minimapPin", PINS.order)) do
		button:SetPoint("TOPLEFT", panel, "TOPLEFT", RIGHT + 36 + 56 * i, y + 2)
		button.text:SetText(PINS[PINS.order[i]])
	end
end

-- a button that puts some of the settings back
local function Reset(words, x, keys)
	local button = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
	button:SetSize(95, 22)
	button:SetPoint("TOPLEFT", panel, "TOPLEFT", x, -456)
	button:SetText(words)
	button:SetScript("OnClick", function()
		for _, key in ipairs(keys) do Settings.Set(key, DEFAULTS[key]) end
	end)
end

local function SavePlace(self)
	self:StopMovingOrSizing()
	local point, _, relative, x, y = self:GetPoint(1)
	if not (Usable(point) and Usable(relative) and Usable(x) and Usable(y)) then return end
	NaviDB = NaviDB or {}
	NaviDB.panel = { point, relative, x, y }
end

local function Restore()
	local saved = type(NaviDB) == "table" and NaviDB.panel
	if type(saved) == "table" and type(saved[3]) == "number" and type(saved[4]) == "number" then
		local ok = pcall(panel.SetPoint, panel, saved[1], UIParent, saved[2], saved[3], saved[4])
		if ok then return end
	end
	panel:ClearAllPoints()
	panel:SetPoint("LEFT", UIParent, "CENTER", ASIDE, 0)
end

local function Build()
	panel = CreateFrame("Frame", "NaviSettingsFrame", UIParent, "BasicFrameTemplateWithInset")
	panel:Hide()
	panel:SetSize(470, 555)
	panel:SetFrameStrata("HIGH")
	panel:SetClampedToScreen(true)
	panel:SetMovable(true)
	panel:EnableMouse(true)
	panel:RegisterForDrag("LeftButton")
	panel:SetScript("OnDragStart", panel.StartMoving)
	panel:SetScript("OnDragStop", SavePlace)
	panel.TitleText:SetText("Navi")
	Restore()

	-- the panel does without its picture if need be
	local drawn, picture = pcall(Navi.Preview.Make, panel, 430, 150)
	if drawn then picture:SetPoint("TOPLEFT", panel, "TOPLEFT", LEFT, -32) else Navi.Record("preview: " .. tostring(picture)) end

	Swatch(-196)
	Slider("opacity", "Opacity", -240)
	Slider("thickness", "Thickness", -284)
	Slider("curve", "Curve from you", -328)
	Slider("softness", "Corner softness", -372)
	Slider("pull", "Pull towards you", -416)

	Checkbox("preferRoads", "Prefer roads", "Keep to roads, even where cutting across is a good deal shorter.", -192)
	local ease = Slider("convenience", "Efficiency", -240, RIGHT, "Convenience")
	ease:SetScript("OnEnter", function(self)
		local minutes = Settings.Get("convenience")
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetText("Efficiency or convenience")
		GameTooltip:AddLine(minutes == 0 and "Always the quickest way, however many changes it has."
			or ("One flight all the way, unless changing on the way saves %d minute%s or more."):format(minutes, minutes == 1 and "" or "s"),
			1, 1, 1, true)
		GameTooltip:Show()
	end)
	ease:SetScript("OnLeave", function() GameTooltip:Hide() end)
	Checkbox("hideInCombat", "Hide in combat", "Hides the line while you're fighting.", -270)
	Checkbox("minimap", "Show on minimap", "Shows your route on the minimap too.", -298)
	Pins(-330)
	Checkbox("friendOfFishes", "Friend of Fishes", "Lets Navi send you on long swims when they're quicker.", -354)
	Checkbox("followQuests", "Follow my quests", "Draws the way to the quest you focus, or your nearest watched one.", -382)
	Checkbox("wayToBody", "Show the way to your body", "When you die, draws the line back to your body.", -410)
	Styles(-442)

	Reset("Reset curve", LEFT, { "curve", "softness", "pull" })
	Reset("Reset all", LEFT + 105, ORDER)

	UISpecialFrames[#UISpecialFrames + 1] = "NaviSettingsFrame" -- Escape closes it
end

function Settings.Open()
	if not panel then Build() end
	for _, key in ipairs(ORDER) do controls[key]() end
	panel:Show()
end

function Settings.Toggle()
	if panel and panel:IsShown() then return panel:Hide() end
	Settings.Open()
end

---------------------------------------------------------------- the game
-- at login lockdown may not yet be in force after a reload in a fight
local function Fighting()
	if InCombatLockdown() then return true end
	local fights = UnitAffectingCombat("player")
	return Usable(fights) and fights and true or false
end

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_LOGIN")
events:RegisterEvent("PLAYER_ENTERING_WORLD")
events:RegisterEvent("PLAYER_REGEN_DISABLED")
events:RegisterEvent("PLAYER_REGEN_ENABLED")
events:SetScript("OnEvent", function(_, event)
	if event == "PLAYER_ENTERING_WORLD" then
		fighting = Fighting()
		return Combat()
	elseif event ~= "PLAYER_LOGIN" then
		-- lockdown does not yet say so when the event does
		fighting = event == "PLAYER_REGEN_DISABLED"
		return Combat()
	end
	fighting = Fighting()
	for _, key in ipairs(ORDER) do
		if APPLY[key] then
			local ok, problem = pcall(APPLY[key])
			if not ok then Navi.Record("settings: " .. tostring(problem)) end
		end
	end
end)

-- The minimap button that opens the settings. It is named as the button libraries name theirs, so that addons which
-- gather minimap buttons take it too.
local _, Navi = ...

local ICON = "Interface\\AddOns\\Navi\\Media\\Fairy" -- drawn from art/fairy.svg
local ANGLE = 200 -- degrees round the minimap, anticlockwise from the east

local button

local function Usable(v) return v ~= nil and (not canaccessvalue or canaccessvalue(v)) end

local function Angle()
	local saved = type(NaviDB) == "table" and NaviDB.button
	return type(saved) == "number" and saved >= -360 and saved <= 360 and saved or ANGLE
end

local function Place()
	local angle = math.rad(Angle())
	local x, y = math.cos(angle), math.sin(angle)
	local width, height = Minimap:GetWidth(), Minimap:GetHeight()
	if not (Usable(width) and Usable(height)) then return end
	if GetMinimapShape and GetMinimapShape() == "SQUARE" then
		local reach = math.max(math.abs(x), math.abs(y))
		x, y = x / reach, y / reach
	end
	button:ClearAllPoints()
	button:SetPoint("CENTER", Minimap, "CENTER", x * (width / 2 + 5), y * (height / 2 + 5))
end

-- runs only while the button is being dragged
local function Drag()
	local mx, my = Minimap:GetCenter()
	local cx, cy = GetCursorPosition()
	local scale = Minimap:GetEffectiveScale()
	if not (Usable(mx) and Usable(my) and Usable(cx) and Usable(cy) and Usable(scale)) then return end
	NaviDB = NaviDB or {}
	NaviDB.button = math.deg(math.atan2(cy / scale - my, cx / scale - mx))
	Place()
end

local function Build()
	button = CreateFrame("Button", "LibDBIcon10_Navi", Minimap)
	button:SetSize(31, 31)
	button:SetFrameStrata("MEDIUM")
	button:SetFrameLevel(8)
	button:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	button:RegisterForDrag("LeftButton")
	button:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
	local icon = button:CreateTexture(nil, "ARTWORK")
	icon:SetTexture(ICON)
	icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
	icon:SetSize(18, 18)
	icon:SetPoint("TOPLEFT", button, "TOPLEFT", 7, -6)
	local ring = button:CreateTexture(nil, "OVERLAY")
	ring:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
	ring:SetSize(53, 53)
	ring:SetPoint("TOPLEFT", button, "TOPLEFT", 0, 0)
	local function Tip(self)
		GameTooltip:SetOwner(self, "ANCHOR_LEFT")
		GameTooltip:SetText("Navi")
		GameTooltip:AddLine("Click for settings")
		GameTooltip:AddLine(Navi.Settings.Get("followQuests") and "Right-click to stop following your quests"
			or "Right-click to follow your quests")
		GameTooltip:Show()
	end
	button:SetScript("OnClick", function(self, mouse)
		if mouse ~= "RightButton" then return Navi.Settings.Toggle() end
		Navi.Settings.Set("followQuests", not Navi.Settings.Get("followQuests"))
		if self:IsMouseOver() then Tip(self) end
	end)
	button:SetScript("OnEnter", Tip)
	button:SetScript("OnLeave", function() GameTooltip:Hide() end)
	button:SetScript("OnDragStart", function(self)
		GameTooltip:Hide()
		self:SetScript("OnUpdate", Drag)
	end)
	button:SetScript("OnDragStop", function(self) self:SetScript("OnUpdate", nil) end)
	Place()
end

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_LOGIN")
events:SetScript("OnEvent", function()
	if not Minimap then return end
	local ok, problem = pcall(Build)
	if not ok then Navi.Record("button: " .. tostring(problem)) end
end)

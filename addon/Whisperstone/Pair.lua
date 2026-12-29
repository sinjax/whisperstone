-- /ws pair, the round button on the minimap, or the add-on menu beside it: the code a phone scans once. The program on the PC writes it into
-- Pairing.lua. After DeckChat's PairFrame.lua (MIT).
local _, ns = ...

local MODULE = 5 -- pixels per square
local QUIET = 4 -- white squares around the code
local PAD = 12

-- It holds the key to this chat: take it out of other add-ons' sight.
local pairing = DeckChatPairing
DeckChatPairing = nil

local function square(parent, layer, x, y, w, h, shade)
	local tex = parent:CreateTexture(nil, layer)
	tex:SetColorTexture(shade, shade, shade, 1)
	tex:SetPoint("TOPLEFT", x, -y)
	tex:SetSize(w, h)
end

local function build()
	local size = (pairing.size + 2 * QUIET) * MODULE
	local f = CreateFrame("Frame", "WhisperstonePairFrame", UIParent)
	f:SetSize(size + 2 * PAD, size + 2 * PAD + 24)
	f:SetPoint("CENTER")
	f:SetFrameStrata("DIALOG")
	f:EnableMouse(true)
	table.insert(UISpecialFrames, "WhisperstonePairFrame") -- Escape closes it

	local back = f:CreateTexture(nil, "BACKGROUND")
	back:SetAllPoints()
	back:SetColorTexture(0, 0, 0, 0.85)
	square(f, "BORDER", PAD, PAD, size, size, 1)
	local origin = PAD + QUIET * MODULE
	for y, row in ipairs(pairing.rows) do
		for from, to in row:gmatch("()1+()") do
			square(f, "ARTWORK", origin + (from - 1) * MODULE, origin + (y - 1) * MODULE, (to - from) * MODULE, MODULE, 0)
		end
	end

	local hint = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	hint:SetPoint("BOTTOM", 0, PAD)
	hint:SetText("Scan this with your phone")
	CreateFrame("Button", nil, f, "UIPanelCloseButton"):SetPoint("TOPRIGHT", 2, 2)
	return f
end

local frame
function ns.Pair()
	if type(pairing) ~= "table" or type(pairing.rows) ~= "table" or #pairing.rows ~= pairing.size then
		return ns.Print("No pairing code yet. Start Whisperstone on the PC, then /reload.")
	end
	frame = frame or build()
	frame:Show()
end

-- A second click puts the code away. Wanting a phone means wanting the connection too.
local function toggle()
	if frame and frame:IsShown() then return frame:Hide() end
	if not ns.db.active then
		ns.db.auto = true
		ns.Letters.Start()
	end
	ns.Pair()
end

local ICON = "Interface\\Icons\\INV_Misc_Note_01"
local ANGLE = 180 -- where on the minimap's edge, in degrees, until the player drags it

local function minimapButton()
	local button = CreateFrame("Button", "WhisperstoneMinimapButton", Minimap)
	button:SetSize(31, 31)
	button:SetFrameStrata("MEDIUM")
	button:SetFrameLevel(8)
	button:RegisterForClicks("AnyUp")
	button:RegisterForDrag("LeftButton")
	button:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
	local icon = button:CreateTexture(nil, "ARTWORK")
	icon:SetTexture(ICON)
	icon:SetTexCoord(0.05, 0.95, 0.05, 0.95)
	icon:SetSize(17, 17)
	icon:SetPoint("TOPLEFT", button, "TOPLEFT", 7, -6)
	local ring = button:CreateTexture(nil, "OVERLAY")
	ring:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
	ring:SetSize(53, 53)
	ring:SetPoint("TOPLEFT", button, "TOPLEFT", 0, 0)

	local function place()
		local angle = math.rad(ns.db.angle or ANGLE)
		button:SetPoint("CENTER", Minimap, "CENTER",
			math.cos(angle) * (Minimap:GetWidth() / 2 + 5), math.sin(angle) * (Minimap:GetHeight() / 2 + 5))
	end
	place()
	button:SetScript("OnClick", toggle)
	button:SetScript("OnDragStart", function()
		button:SetScript("OnUpdate", function()
			local x, y = GetCursorPosition()
			local mx, my = Minimap:GetCenter()
			local scale = Minimap:GetEffectiveScale()
			ns.db.angle = math.deg(math.atan2(y / scale - my, x / scale - mx))
			place()
		end)
	end)
	button:SetScript("OnDragStop", function() button:SetScript("OnUpdate", nil) end)
	button:SetScript("OnEnter", function()
		GameTooltip:SetOwner(button, "ANCHOR_LEFT")
		GameTooltip:SetText("Whisperstone")
		GameTooltip:AddLine("Click to pair a phone. Drag to move.", 1, 1, 1)
		GameTooltip:Show()
	end)
	button:SetScript("OnLeave", function() GameTooltip:Hide() end)
end

ns.On("ADDON_LOADED", function(name)
	if name ~= "Whisperstone" then return end
	if Minimap then minimapButton() end
	if AddonCompartmentFrame and AddonCompartmentFrame.RegisterAddon then
		AddonCompartmentFrame:RegisterAddon({ text = "Whisperstone: pair a phone", icon = ICON, func = toggle })
	end
end)

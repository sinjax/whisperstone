-- /ws pair, or Whisperstone in the add-on menu by the minimap: the code a phone scans once. The program on the PC writes it into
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
ns.On("PLAYER_LOGIN", function()
	if not (AddonCompartmentFrame and AddonCompartmentFrame.RegisterAddon) then return end
	AddonCompartmentFrame:RegisterAddon({
		text = "Whisperstone: pair a phone",
		icon = "Interface\\Icons\\INV_Misc_Note_01",
		func = function()
			if frame and frame:IsShown() then return frame:Hide() end
			if not ns.db.active then
				ns.db.auto = true
				ns.Letters.Start()
			end
			ns.Pair()
		end,
	})
end)

-- Paints the current state and the latest records as coloured blocks in the top left
-- corner, for a program on the PC to read. Painter after wow-ai's (MIT, see Codec.lua).
--
-- The payload is lines of text:
--   W1|token|boot|beat|next letter|flags|focus|job
--   seq|kind|...                      the newest records that fit, oldest first
-- flags: C in combat, L chat lockdown, - neither.
local _, ns = ...
local Codec = ns.Codec

local CELL, PER_ROW, MAX_ROWS = 4, 200, 12
local MAX_BYTES = 800
local strip, cells, shown, frameId, ticker = nil, {}, nil, 0, nil

local function ensure()
	if strip then return end
	strip = CreateFrame("Frame", nil, UIParent)
	strip:SetFrameStrata("TOOLTIP")
	strip:SetFrameLevel(10000)
	local _, height = GetPhysicalScreenSize()
	strip:SetIgnoreParentScale(true)
	strip:SetScale(768 / height) -- one unit is now one pixel
	strip:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 0, 0)
	strip:SetSize(PER_ROW * CELL, MAX_ROWS * CELL)
end

local function paint(payload)
	ensure()
	frameId = (frameId + 1) % 65536
	local values = Codec.Encode(frameId, payload)
	local total = math.ceil(#values / PER_ROW) * PER_ROW
	for i = 1, total do
		local cell = cells[i]
		if not cell then
			cell = strip:CreateTexture(nil, "OVERLAY")
			cell:SetSize(CELL, CELL)
			cell:SetPoint("TOPLEFT", strip, "TOPLEFT",
				(i - 1) % PER_ROW * CELL, -math.floor((i - 1) / PER_ROW) * CELL)
			cells[i] = cell
		end
		local r, g, b = Codec.CellColor(values[i] or 0)
		cell:SetColorTexture(r, g, b, 1)
		cell:Show()
	end
	for i = total + 1, #cells do
		cells[i]:Hide()
	end
	strip:Show()
end

local function payload()
	local flags = (InCombatLockdown() and "C" or "") .. (ns.Lockdown() and "L" or "")
	local head = table.concat({ "W1", ns.db.token, ns.boot, math.floor(GetTime()), ns.db.nextLetter,
		flags == "" and "-" or flags, ns.Focus(), ns.job or "-" }, "|")
	local lines, size = {}, #head
	for i = #ns.records, 1, -1 do
		size = size + #ns.records[i] + 1
		if size > MAX_BYTES then break end
		table.insert(lines, 1, ns.records[i])
	end
	table.insert(lines, 1, head)
	return table.concat(lines, "\n")
end

ns.Strip = {}

function ns.Strip.Refresh()
	local text = payload()
	if text ~= shown then
		shown = text
		paint(text)
	end
end

function ns.Strip.Start()
	ticker = ticker or C_Timer.NewTicker(0.05, ns.Strip.Refresh)
end

function ns.Strip.Stop()
	if ticker then ticker:Cancel() end
	ticker, shown = nil, nil
	if strip then strip:Hide() end
end

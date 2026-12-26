-- Paints the current state and the latest records as coloured blocks in the top left
-- corner, for a program on the PC to read. Painter after wow-ai's (MIT, see Codec.lua).
--
-- The payload is lines of text:
--   W2|token|boot|beat|next letter|flags
--   seq|M|channel|1 if ours, whispered|sender|text
--   seq|R|message id|what became of it
--   seq|S|bells or nobells            whether letters work
--   seq|X|letter|n|why                a letter that could not be read
-- flags: C in combat, L chat lockdown, - neither.
local _, ns = ...
local Codec = ns.Codec

local PER_ROW, MAX_ROWS = 200, 12
local SIZE = 2 -- pixels per block, unless /ws size says otherwise
local MAX_BYTES = 800
local SHOW_FOR = 0.4 -- seconds a record stays up before a waiting one may take its place
local KEEP_FOR = 5 -- and how long at most, so that the strip is one thin line when nobody speaks
local MAX_WAITING = 200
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
	strip:SetSize(PER_ROW, MAX_ROWS)
end

local function size()
	return ns.db.size or SIZE
end

local function place(cell, i)
	local px = size()
	cell:SetSize(px, px)
	cell:SetPoint("TOPLEFT", strip, "TOPLEFT", (i - 1) % PER_ROW * px, -math.floor((i - 1) / PER_ROW) * px)
end

local function paint(payload)
	ensure()
	frameId = (frameId + 1) % 65536
	local values = Codec.Encode(frameId, payload)
	for i = 1, #values do
		local cell = cells[i]
		if not cell then
			cell = strip:CreateTexture(nil, "OVERLAY")
			place(cell, i)
			cells[i] = cell
		end
		local r, g, b = Codec.CellColor(values[i])
		cell:SetColorTexture(r, g, b, 1)
		cell:Show()
	end
	for i = #values + 1, #cells do
		cells[i]:Hide()
	end
	strip:Show()
end

-- Each record has a number, so a gap shows that one was lost.
local seq, records, waiting = 0, {}, 0
function ns.Record(kind, ...)
	seq = seq + 1
	local fields = { tostring(seq), kind }
	for i = 1, select("#", ...) do
		fields[#fields + 1] = (tostring((select(i, ...))):gsub("\n", " "))
	end
	local text = table.concat(fields, "|")
	table.insert(records, { text = text })
	waiting = waiting + #text + 1
	if #records > MAX_WAITING then waiting = waiting - #table.remove(records, 1).text - 1 end
end

local function payload()
	local now = GetTime()
	local flags = (InCombatLockdown() and "C" or "") .. (ns.Lockdown() and "L" or "")
	local head = table.concat({ "W2", ns.db.token, ns.boot, math.floor(now), ns.db.nextLetter,
		flags == "" and "-" or flags }, "|")
	while records[1] and records[1].since
		and now - records[1].since >= (#head + waiting > MAX_BYTES and SHOW_FOR or KEEP_FOR) do
		waiting = waiting - #table.remove(records, 1).text - 1
	end
	local lines, used = { head }, #head
	for _, record in ipairs(records) do
		used = used + #record.text + 1
		if used > MAX_BYTES then break end
		record.since = record.since or now
		lines[#lines + 1] = record.text
	end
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

function ns.Strip.Resize(px)
	ns.db.size = px
	if not strip then return end
	strip:SetSize(PER_ROW * px, MAX_ROWS * px)
	for i, cell in ipairs(cells) do place(cell, i) end
end

function ns.Strip.Start()
	ticker = ticker or C_Timer.NewTicker(0.05, ns.Strip.Refresh)
end

function ns.Strip.Stop()
	if ticker then ticker:Cancel() end
	ticker, shown = nil, nil
	if strip then strip:Hide() end
end

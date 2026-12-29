-- Chat both ways. What the game shows becomes records on the strip; what the phone
-- writes arrives in letters and is sent from here.
--
-- Whisper, party, guild and raid need no key press. Say, yell and General do, so they are held
-- until the player next presses a gamepad button (measured: docs/plan.md, Results).
-- The press still does its normal job.
local _, ns = ...

local HOLD_FOR = 60 -- seconds a message waits for a button
local ECHO_WITHIN = 8 -- seconds for the game to show a sent message
local MAX_TEXT = 400 -- bytes of one incoming line

ns.Chat = {}
local held, sent = {}, {} -- messages waiting for a button, and for their echo
local sending -- the message being handed to the game right now

---------------------------------------------------------------------------
-- From the game
---------------------------------------------------------------------------

local CHANNELS = {
	CHAT_MSG_SAY = "say", CHAT_MSG_YELL = "yell",
	CHAT_MSG_WHISPER = "whisper", CHAT_MSG_WHISPER_INFORM = "whisper",
	CHAT_MSG_PARTY = "party", CHAT_MSG_PARTY_LEADER = "party_leader",
	CHAT_MSG_INSTANCE_CHAT = "party", CHAT_MSG_INSTANCE_CHAT_LEADER = "party_leader",
	CHAT_MSG_RAID = "raid", CHAT_MSG_RAID_LEADER = "raid_leader", CHAT_MSG_RAID_WARNING = "raid_warning",
	CHAT_MSG_GUILD = "guild", CHAT_MSG_OFFICER = "officer",
	CHAT_MSG_EMOTE = "emote", CHAT_MSG_TEXT_EMOTE = "emote",
}
-- Which events show that a message of ours went out.
local ECHO = {
	CHAT_MSG_SAY = "SAY", CHAT_MSG_YELL = "YELL", CHAT_MSG_WHISPER_INFORM = "WHISPER",
	CHAT_MSG_PARTY = "PARTY", CHAT_MSG_PARTY_LEADER = "PARTY",
	CHAT_MSG_INSTANCE_CHAT = "PARTY", CHAT_MSG_INSTANCE_CHAT_LEADER = "PARTY",
	CHAT_MSG_RAID = "RAID", CHAT_MSG_RAID_LEADER = "RAID",
	CHAT_MSG_GUILD = "GUILD", CHAT_MSG_TEXT_EMOTE = "EMOTE",
}

-- Links, colours and pictures become plain words.
local function plain(text)
	text = text:gsub("||", "\1"):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|cn[^:]*:", ""):gsub("|r", "")
		:gsub("|H.-|h(.-)|h", "%1"):gsub("|T.-|t", ""):gsub("|A.-|a", ""):gsub("|K.-|k", "?")
		:gsub("\1", "|"):gsub("[\r\n]", " ")
	if #text <= MAX_TEXT then return text end
	local cut = MAX_TEXT
	while cut > 0 and text:byte(cut + 1) >= 0x80 and text:byte(cut + 1) < 0xC0 do cut = cut - 1 end
	return text:sub(1, cut) .. "..."
end

local function report(item, state)
	ns.Record("R", item.id, state)
end

local function mine(guid)
	return not ns.Sealed(guid) and guid ~= nil and guid == UnitGUID("player")
end

-- The first message of this kind still waiting for its echo is the one it belongs to:
-- the game keeps them in order, and may change the text (links, filtered words).
local function echoed(kind, to)
	for i, item in ipairs(sent) do
		if item.kind == kind and (not to or item.to == to) then
			table.remove(sent, i)
			report(item, "seen")
			return
		end
	end
end

for event, channel in pairs(CHANNELS) do
	ns.On(event, function(text, sender, _, _, _, _, _, _, _, _, _, guid)
		if not ns.db.active then return end
		local out = event == "CHAT_MSG_WHISPER_INFORM"
		if ECHO[event] and (out or mine(guid)) then echoed(ECHO[event]) end
		if ns.Sealed(text) or ns.Sealed(sender) or type(text) ~= "string" then return end
		-- "/e grins" comes as "grins"; the game's own emotes come as whole sentences.
		if event == "CHAT_MSG_EMOTE" then text = (sender or "") .. " " .. text end
		ns.Record("M", channel, out and "1" or "0", (plain(sender or ""):gsub("|", "/")), plain(text))
	end)
end

-- General and the like: only our own lines. Everybody else's would keep the strip thick.
ns.On("CHAT_MSG_CHANNEL", function(text, sender, _, name, _, _, _, index, _, _, _, guid)
	if not ns.db.active or not mine(guid) then return end
	echoed("CHANNEL", tostring(index))
	if ns.Sealed(text) or ns.Sealed(sender) or type(text) ~= "string" then return end
	ns.Record("M", "channel:" .. plain(name or ""):gsub("|", "/"), "0", (plain(sender or ""):gsub("|", "/")), plain(text))
end)

-- "No player named ..." is the answer to a whisper that found nobody. It names them in
-- its own way, so any such line while a whisper is out belongs to the oldest one.
ns.On("CHAT_MSG_SYSTEM", function(text)
	if not ns.db.active or ns.Sealed(text) or type(text) ~= "string" then return end
	local pattern = ERR_CHAT_PLAYER_NOT_FOUND_S and ERR_CHAT_PLAYER_NOT_FOUND_S
		:gsub("[%(%)%.%+%-%*%?%[%]%^%$]", "%%%0"):gsub("%%%%?s", ".+")
	if not pattern or not text:match(pattern) then return end
	for i, item in ipairs(sent) do
		if item.kind == "WHISPER" then
			table.remove(sent, i)
			report(item, "noplayer")
			return
		end
	end
end)

---------------------------------------------------------------------------
-- To the game
---------------------------------------------------------------------------

local function hold(item)
	table.insert(held, item)
	report(item, "held")
end

-- A name typed on the phone has a space where the game wants its own separator.
local function fullName(name)
	local parts = Constants and Constants.CharacterNameSeparatorConsts
	local separator = parts and parts.CHARACTERNAME_SURNAME_SEPARATOR or " "
	return (strtrim(name):gsub("%s+", (separator:gsub("%%", "%%%%"))))
end

-- Hands one message to the game. pressed: we are inside a real button press.
local function send(item, pressed)
	if ns.Lockdown() then return report(item, "locked") end
	local kind = item.kind
	local target
	if kind == "PARTY" then
		if not IsInGroup() then return report(item, "nogroup") end
		if LE_PARTY_CATEGORY_INSTANCE and IsInGroup(LE_PARTY_CATEGORY_INSTANCE) then kind = "INSTANCE_CHAT" end
	elseif kind == "RAID" and not IsInRaid() then
		return report(item, "nogroup")
	elseif kind == "GUILD" and not IsInGuild() then
		return report(item, "noguild")
	elseif kind == "CHANNEL" then
		target = tonumber(item.to)
		if not target or (GetChannelName(target) or 0) == 0 then return report(item, "nochannel") end
	elseif kind == "WHISPER" then
		target = fullName(item.to)
	end
	item.at = GetTime()
	table.insert(sent, item) -- first: the echo can come before the call returns
	item.blocked, sending = nil, item
	local ok
	if kind == "EMOTE" then
		ok = pcall(C_ChatInfo.PerformEmote, item.text)
	else
		ok = pcall(C_ChatInfo.SendChatMessage, item.text, kind, nil, target)
	end
	sending = nil
	if ok and not item.blocked then return end
	for i, other in ipairs(sent) do
		if other == item then table.remove(sent, i) break end
	end
	if item.blocked and not pressed then return hold(item) end -- it wants a press after all
	report(item, "refused")
end

local function blocked(addon)
	if addon == "Whisperstone" and sending then sending.blocked = true end
end
ns.On("ADDON_ACTION_BLOCKED", blocked)
ns.On("ADDON_ACTION_FORBIDDEN", blocked)

local NEEDS_PRESS = { SAY = true, YELL = true, CHANNEL = true }
local KINDS = { SAY = true, YELL = true, WHISPER = true, PARTY = true, RAID = true, GUILD = true, EMOTE = true,
	CHANNEL = true }

-- One letter: a line per message, "id<tab>kind<tab>to<tab>text".
function ns.Chat.Deliver(text)
	for id, kind, to, body in text:gmatch("([^\t\n]*)\t([^\t\n]*)\t([^\t\n]*)\t([^\n]*)") do
		local item = { id = id, kind = kind, to = to, text = body, born = GetTime() }
		if kind == "CANCEL" then
			for i, other in ipairs(held) do
				if other.id == to then
					table.remove(held, i)
					report(other, "cancelled")
					break
				end
			end
		elseif not KINDS[kind] or body == "" then
			report(item, "refused")
		elseif NEEDS_PRESS[kind] then
			hold(item)
		else
			send(item, false)
		end
	end
end

-- Topmost, to hear a button before the game's own controller bars can keep it, and
-- always listening: starting to in a fight seems not to work.
local pad = CreateFrame("Frame", nil, UIParent)
pad:SetAllPoints(UIParent)
pad:SetFrameStrata("TOOLTIP")
pad:EnableGamePadButton(true)
pad:SetPropagateKeyboardInput(true)
pad:SetScript("OnGamePadButtonDown", function()
	local item = table.remove(held, 1)
	if item then send(item, true) end
end)

C_Timer.NewTicker(1, function()
	local now = GetTime()
	while held[1] and now - held[1].born > HOLD_FOR do
		report(table.remove(held, 1), "expired")
	end
	while sent[1] and now - sent[1].at > ECHO_WITHIN do
		report(table.remove(sent, 1), "unseen")
	end
end)
